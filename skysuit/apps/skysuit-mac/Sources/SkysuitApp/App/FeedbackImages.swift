import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Images that ride with a report: the opt-in screenshot the app
/// generates (the user's whole screen, previewed in the form), plus any files the user
/// attaches — at most THREE in total, the screenshot counted among them
/// (`FeedbackImageRules.maxCount`).
///
/// One wire shape for both: JPEG bytes, base64 in the POST body (the app downscales
/// to `maxDimension` first — a display frame at full size is megabytes nobody needs).
struct FeedbackImage: Codable, Equatable {
  enum Kind: String {
    case screenshot
    case attached
  }

  var name: String
  var mime: String
  var kind: String
  /// Decoded byte count of `data`.
  var bytes: Int
  /// Base64 of the JPEG bytes.
  var data: String

  var isScreenshot: Bool { kind == Kind.screenshot.rawValue }
}

enum FeedbackImageRules {
  static let maxCount = 3
  static let maxDimension = 1600
  static let jpegQuality: CGFloat = 0.72
  /// One image on the wire, after downscale — the server refuses anything larger.
  static let maxBytesEach = 3_500_000

  /// Room left after `count` images are held (never negative).
  static func room(count: Int) -> Int { max(0, maxCount - count) }
  static func canAdd(count: Int) -> Bool { count < maxCount }
  static func allowed(_ count: Int) -> Int { min(max(0, count), maxCount) }

  /// What the form says under the image row.
  static func countLine(count: Int) -> String {
    switch count {
    case 0: return "No images — the screenshot is opt-in, and you can attach up to 3 images."
    case maxCount: return "\(count) of \(maxCount) images attached (full)."
    default: return "\(count) of \(maxCount) images attached."
    }
  }
}

/// The attachment set the feedback window holds: the opt-in screenshot (always first when
/// present) and the user's own files, capped at three together. A plain value so the rules
/// are testable without a window.
struct FeedbackAttachmentSet: Equatable {
  private(set) var images: [FeedbackImage] = []

  var count: Int { images.count }
  var room: Int { FeedbackImageRules.room(count: count) }
  var canAdd: Bool { FeedbackImageRules.canAdd(count: count) }
  var screenshotOn: Bool { images.contains { $0.isScreenshot } }
  var countLine: String { FeedbackImageRules.countLine(count: count) }

  /// Add one image — the screenshot goes to the front, attachments after. False when full.
  @discardableResult
  mutating func add(_ image: FeedbackImage) -> Bool {
    guard canAdd else { return false }
    if image.isScreenshot {
      images.insert(image, at: 0)
    } else {
      images.append(image)
    }
    return true
  }

  mutating func remove(at index: Int) {
    guard images.indices.contains(index) else { return }
    images.remove(at: index)
  }

  mutating func removeScreenshot() {
    images.removeAll { $0.isScreenshot }
  }

  /// Retake the screenshot: swap the held screenshot for a fresh capture in
  /// place — it keeps the lead slot, attached files stay untouched and the set never grows.
  /// With no screenshot held it is added at the front when there is room. False when the
  /// image is not a screenshot or the set is full.
  @discardableResult
  mutating func replaceScreenshot(with image: FeedbackImage) -> Bool {
    guard image.isScreenshot else { return false }
    if let idx = images.firstIndex(where: { $0.isScreenshot }) {
      images[idx] = image
      return true
    }
    guard canAdd else { return false }
    images.insert(image, at: 0)
    return true
  }

  mutating func reset() {
    images = []
  }
}

/// Decode → downscale → JPEG for the wire; and the opt-in screen capture itself.
enum FeedbackImagePrepare {
  /// The JPEG bytes for one image, downscaled so its long edge is at most `maxDimension`.
  static func jpeg(from cg: CGImage, maxDimension: Int = FeedbackImageRules.maxDimension) -> Data? {
    var quality = FeedbackImageRules.jpegQuality
    var data = AgentVisionPing.encodeJPEG(cg, maxDimension: maxDimension, quality: quality)
    // A busy screen can still be large at 0.72 — one more pass lower keeps it under the cap.
    while let d = data, d.count > FeedbackImageRules.maxBytesEach, quality > 0.3 {
      quality -= 0.15
      data = AgentVisionPing.encodeJPEG(cg, maxDimension: maxDimension, quality: quality)
    }
    guard let d = data, d.count <= FeedbackImageRules.maxBytesEach else { return nil }
    return d
  }

  /// A file the user picked (png/jpg/heic/tiff) as the wire image.
  static func image(
    from data: Data, name: String, kind: FeedbackImage.Kind = .attached,
    maxDimension: Int = FeedbackImageRules.maxDimension
  ) -> FeedbackImage? {
    guard !data.isEmpty, let ns = NSImage(data: data),
      let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let jpeg = jpeg(from: cg, maxDimension: maxDimension)
    else { return nil }
    return FeedbackImage(
      name: cleanName(name), mime: "image/jpeg", kind: kind.rawValue, bytes: jpeg.count,
      data: jpeg.base64EncodedString())
  }

  /// The opt-in screenshot: the user's ENTIRE screen exactly as it is when the box is
  /// ticked — nothing left out, and the form shows a preview of this same image before Send.
  static func captureScreenshot() async -> ScreenshotOutcome {
    switch await AgentVisionCapture.captureMainDisplay() {
    case .failure(let error):
      return .failed(error.description)
    case .success(let cg):
      guard let jpeg = jpeg(from: cg) else { return .failed("Could not encode the screenshot.") }
      return .captured(
        FeedbackImage(
          name: "screenshot.jpg", mime: "image/jpeg", kind: FeedbackImage.Kind.screenshot.rawValue,
          bytes: jpeg.count, data: jpeg.base64EncodedString()))
    }
  }

  enum ScreenshotOutcome: Equatable {
    case captured(FeedbackImage)
    case failed(String)
  }

  private static func cleanName(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let base = s.isEmpty ? "image.jpg" : (s as NSString).lastPathComponent
    return base.isEmpty ? "image.jpg" : String(base.prefix(120))
  }
}

// MARK: — drag & drop 

/// Dragging images onto the feedback form: a picture dropped from Finder
/// (file URLs) or dragged out of another app (raw png/tiff data) lands in the same
/// attachment set the Attach Image… button fills. Non-image files are skipped and counted.
enum FeedbackImageDrop {
  /// Is this file one we could decode as an image? (any image UTI, by extension — the
  /// bytes themselves are checked in `FeedbackImagePrepare.image(from:name:)`)
  static func isImageFile(_ url: URL) -> Bool {
    guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
    return type.conforms(to: .image)
  }

  /// Does this drag carry anything we can take — an image file, or raw png/tiff image data?
  static func carriesImages(_ pb: NSPasteboard) -> Bool {
    let urls = fileURLs(pb)
    if !urls.isEmpty { return urls.contains { isImageFile($0) } }
    return pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil
  }

  /// Decode the dragged images: image files first (Finder), else one raw image dragged
  /// from another app. Anything unreadable or not an image is counted in `skipped`.
  static func images(from pb: NSPasteboard) -> (images: [FeedbackImage], skipped: Int) {
    let urls = fileURLs(pb)
    var out: [FeedbackImage] = []
    var skipped = 0
    if !urls.isEmpty {
      for url in urls {
        guard isImageFile(url), let data = try? Data(contentsOf: url),
          let image = FeedbackImagePrepare.image(from: data, name: url.lastPathComponent)
        else {
          skipped += 1
          continue
        }
        out.append(image)
      }
      return (out, skipped)
    }
    if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
      if let image = FeedbackImagePrepare.image(from: data, name: "dragged-image.jpg") {
        out.append(image)
      } else {
        skipped += 1
      }
    }
    return (out, skipped)
  }

  private static func fileURLs(_ pb: NSPasteboard) -> [URL] {
    (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
  }
}

/// The visible dropzone box on the feedback form: a rounded, bordered
/// area that lights up while images are dragged over it. The dialog's content view is
/// this same view, so pictures dropped anywhere on the window land in the attachment set.
final class FeedbackDropView: NSView {
  var acceptsDrag: ((NSPasteboard) -> Bool)?
  var onDrop: ((NSPasteboard) -> Void)?
  private var highlighted = false {
    didSet { if highlighted != oldValue { needsDisplay = true } }
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1
    registerForDraggedTypes([.fileURL, .png, .tiff])
  }

  required init?(coder: NSCoder) {
    fatalError("FeedbackDropView does not support NSCoding")
  }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    super.updateLayer()
    layer?.borderColor = (highlighted ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
    layer?.backgroundColor = (highlighted ? NSColor.controlAccentColor.withAlphaComponent(0.10) : NSColor.clear).cgColor
  }

  private func canTake(_ info: any NSDraggingInfo) -> Bool {
    acceptsDrag?(info.draggingPasteboard) ?? false
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard canTake(sender) else { return [] }
    highlighted = true
    return .copy
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard canTake(sender) else { return [] }
    highlighted = true
    return .copy
  }

  override func draggingExited(_ sender: (any NSDraggingInfo)?) {
    highlighted = false
  }

  override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    canTake(sender)
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    guard canTake(sender) else { return false }
    highlighted = false
    onDrop?(sender.draggingPasteboard)
    return true
  }

  override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
    highlighted = false
  }
}

/// The feedback message box would otherwise swallow a file drag (NSTextView accepts file
/// drops as inserted paths); when the drag carries images it goes to the drop handler
/// instead, so dropping a picture anywhere on the dialog — the message box included —
/// attaches it. Text drags still behave as a text view's should.
final class FeedbackDropTextView: NSTextView {
  var acceptsImageDrag: ((NSPasteboard) -> Bool)?
  var onImageDrop: ((NSPasteboard) -> Void)?

  private func isImageDrag(_ info: any NSDraggingInfo) -> Bool {
    acceptsImageDrag?(info.draggingPasteboard) ?? false
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    if isImageDrag(sender) { return .copy }
    return super.draggingEntered(sender)
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    if isImageDrag(sender) { return .copy }
    return super.draggingUpdated(sender)
  }

  override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    if isImageDrag(sender) { return true }
    return super.prepareForDragOperation(sender)
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    if isImageDrag(sender) {
      onImageDrop?(sender.draggingPasteboard)
      return true
    }
    return super.performDragOperation(sender)
  }
}
