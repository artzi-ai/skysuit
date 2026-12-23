import AppKit
import Foundation

/// The drop target for the Skins registry section: accepts a
/// `.skysuit` file, a skysuit.artzi.ai skin link, or a skin id dragged/pasted onto it.
final class SkinDropView: NSView {
  var onDrop: ((SkinRegistry.Target) -> Void)?
  var hint: String = "Drop a .skysuit file or skin link here" { didSet { needsDisplay = true } }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    registerForDraggedTypes([.fileURL, .URL, .string])
    wantsLayer = true
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    registerForDraggedTypes([.fileURL, .URL, .string])
    wantsLayer = true
  }

  static func target(from info: NSDraggingInfo) -> SkinRegistry.Target? {
    let pb = info.draggingPasteboard
    if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      let url = urls.first
    {
      if url.pathExtension.lowercased() == "skysuit" { return .file(url) }
      return nil
    }
    if let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL], let url = urls.first,
      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
    {
      return SkinRegistry.parseTyped(url.absoluteString)
    }
    if let text = pb.string(forType: .string) { return SkinRegistry.parseTyped(text) }
    return nil
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    Self.target(from: sender) == nil ? [] : .copy
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let target = Self.target(from: sender) else { return false }
    onDrop?(target)
    return true
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let rect = bounds.insetBy(dx: 1, dy: 1)
    let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
    path.lineWidth = 1
    NSColor.separatorColor.setStroke()
    let dash: [CGFloat] = [4, 3]
    path.setLineDash(dash, count: dash.count, phase: 0)
    path.stroke()
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11),
      .foregroundColor: NSColor.secondaryLabelColor,
    ]
    let text = NSAttributedString(string: hint, attributes: attrs)
    let size = text.size()
    let origin = NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2)
    text.draw(at: origin)
  }
}
