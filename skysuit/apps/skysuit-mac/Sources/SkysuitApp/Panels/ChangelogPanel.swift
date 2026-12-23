import AppKit
import Foundation

/// THE CHANGELOG FLOATY: hovering the version label at the top-left
/// of the screen opens a second floaty BELOW IT with what changed — the app's own
/// changelog, one section per shipped version, built at build time from the
/// repository history (`Scripts/write-changelog.mjs` → `CHANGELOG.json`, bundled in
/// Contents/Resources and mirrored in `skysuit/apps/skysuit-mac/build/` for a dev run),
/// newest first.
///
/// Pure geometry first (`ChangelogLayout`) so the blocks, the height cap and the
/// placement are testable without a window; the view and panel below are only the
/// drawing and the window.

struct ChangelogItem: Equatable, Decodable {
  let date: String
  let text: String
}

struct ChangelogRelease: Equatable, Decodable {
  let version: String
  let build: String
  let date: String
  let items: [ChangelogItem]
}

struct ChangelogCurrent: Equatable, Decodable {
  let version: String
  let build: String
}

struct ChangelogDoc: Equatable, Decodable {
  let generatedAt: String
  let current: ChangelogCurrent
  let releases: [ChangelogRelease]
}

/// Where the changelog comes from: the app bundle's resource, then the runtime root
/// (`<root>/CHANGELOG.json`), then the build dir beside the app sources.
enum ChangelogStore {
  static func candidates(root: URL = SkysuitPaths.root()) -> [URL] {
    var out: [URL] = []
    if let res = Bundle.main.resourceURL {
      out.append(res.appendingPathComponent("CHANGELOG.json"))
    }
    out.append(root.appendingPathComponent("CHANGELOG.json"))
    out.append(
      root.appendingPathComponent("skysuit/apps/skysuit-mac/build/CHANGELOG.json"))
    return out
  }

  static func load(root: URL = SkysuitPaths.root()) -> ChangelogDoc? {
    for url in candidates(root: root) {
      guard let data = try? Data(contentsOf: url), let doc = decode(data) else { continue }
      return doc
    }
    return nil
  }

  static func decode(_ data: Data) -> ChangelogDoc? {
    try? JSONDecoder().decode(ChangelogDoc.self, from: data)
  }
}

enum ChangelogLayout {
  static let width: CGFloat = 460
  static let padX: CGFloat = 14
  static let padTop: CGFloat = 11
  static let padBottom: CGFloat = 11
  static let corner: CGFloat = 12
  /// the gap between the version label and the changelog floaty below it
  static let gap: CGFloat = 6
  static let screenInset: CGFloat = 8
  static let blockGap: CGFloat = 5
  static let headHeight: CGFloat = 16
  /// the floaty never takes more than this share of the screen's visible height
  static let maxHeightFraction: CGFloat = 0.62

  static let headFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold)
  static let itemFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
  static let moreFont = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)

  enum Role: Equatable { case head, item, more }

  struct Block: Equatable {
    let role: Role
    let text: String
    let height: CGFloat
  }

  struct Placed: Equatable {
    let role: Role
    let text: String
    let rect: NSRect
  }

  /// `v0.2.41 · 299 · 2026-12-26` — version, build (when known) and date.
  static func head(for release: ChangelogRelease) -> String {
    var parts: [String] = ["v\(release.version)"]
    if !release.build.isEmpty { parts.append(release.build) }
    if !release.date.isEmpty { parts.append(release.date) }
    return parts.joined(separator: " · ")
  }

  /// One bullet: the change, one line of text (the layout wraps it).
  static func itemLine(_ item: ChangelogItem) -> String {
    "• \(item.text)"
  }

  static func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
    guard !text.isEmpty, width > 0 else { return 0 }
    let attrs: [NSAttributedString.Key: Any] = [.font: font]
    let r = (text as NSString).boundingRect(
      with: NSSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
    return ceil(r.height)
  }

  static func maxHeight(screen: NSRect) -> CGFloat {
    max(120, floor(screen.height * maxHeightFraction))
  }

  /// The blocks that fit inside `maxHeight`: releases newest first, each its head
  /// and its bullets. When the next release would overflow, stop and say how many
  /// older releases were left out. The first release is always drawn whole enough
  /// to be read (the head + its first bullet).
  static func blocks(for doc: ChangelogDoc, maxHeight: CGFloat, width: CGFloat = width)
    -> [Block]
  {
    let inner = max(1, width - padX * 2)
    var out: [Block] = []
    var used = padTop + padBottom
    var omitted = 0
    for (ri, release) in doc.releases.enumerated() {
      var group: [Block] = [
        Block(role: .head, text: head(for: release), height: headHeight)
      ]
      for item in release.items {
        let text = itemLine(item)
        group.append(
          Block(
            role: .item, text: text,
            height: textHeight(text, font: itemFont, width: inner)))
      }
      let groupHeight =
        group.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(group.count) * blockGap
      if !out.isEmpty && used + groupHeight > maxHeight {
        omitted = doc.releases.count - ri
        break
      }
      out.append(contentsOf: group)
      used += groupHeight
    }
    if omitted > 0 {
      let text = "… \(omitted) older release" + (omitted == 1 ? "" : "s")
      out.append(
        Block(role: .more, text: text, height: textHeight(text, font: moreFont, width: inner)))
    }
    return out
  }

  static func size(of blocks: [Block], width: CGFloat = width) -> NSSize {
    var h = padTop + padBottom
    for b in blocks { h += b.height + blockGap }
    return NSSize(width: width, height: ceil(h))
  }

  /// Lay the blocks out inside a floaty of `size` (view coords, origin bottom-left).
  static func place(_ blocks: [Block], in size: NSSize) -> [Placed] {
    var out: [Placed] = []
    var y = size.height - padTop
    for b in blocks {
      y -= blockGap
      let rect = NSRect(x: padX, y: y - b.height, width: size.width - padX * 2, height: b.height)
      out.append(Placed(role: b.role, text: b.text, rect: rect))
      y -= b.height
    }
    return out
  }

  /// Where the changelog floaty goes: straight BELOW the version label, left edges
  /// aligned (the label hangs at the top-left of the screen, so the changelog reads
  /// as its own panel), always clamped inside the screen's visible frame.
  ///
  /// `labelFrame` (the version label) is in screen coordinates; `screen` the
  /// visible frame.
  static func placement(labelFrame: NSRect, size: NSSize, screen: NSRect) -> NSRect {
    let minX = screen.minX + screenInset
    let maxX = max(minX, screen.maxX - size.width - screenInset)
    let x = min(max(labelFrame.minX, minX), maxX)
    let minY = screen.minY + screenInset
    let maxY = max(minY, screen.maxY - size.height - screenInset)
    var y = labelFrame.minY - gap - size.height
    y = min(max(y, minY), maxY)
    return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
  }
}

final class ChangelogView: NSView {
  var blocks: [ChangelogLayout.Block] = [] { didSet { needsDisplay = true } }
  var look = SkinLook(skin: nil)

  override var isOpaque: Bool { false }

  private var headAttrs: [NSAttributedString.Key: Any] {
    [.font: ChangelogLayout.headFont, .foregroundColor: look.accent]
  }
  private var itemAttrs: [NSAttributedString.Key: Any] {
    [.font: ChangelogLayout.itemFont, .foregroundColor: look.ink.withAlphaComponent(0.88)]
  }
  private var moreAttrs: [NSAttributedString.Key: Any] {
    [.font: ChangelogLayout.moreFont, .foregroundColor: look.inkDim]
  }

  override func draw(_ dirtyRect: NSRect) {
    // the app's own card look (skin surface + accent-soft stroke) so it reads as
    // one family with the timings/workboard floaties
    let card = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: ChangelogLayout.corner,
      yRadius: ChangelogLayout.corner)
    look.surface.setFill()
    card.fill()
    look.accentSoft.setStroke()
    card.lineWidth = 1
    card.stroke()

    for p in ChangelogLayout.place(blocks, in: bounds.size) {
      switch p.role {
      case .head:
        (p.text as NSString).draw(
          at: NSPoint(x: p.rect.minX, y: p.rect.midY - p.rect.height / 2),
          withAttributes: headAttrs)
      case .item:
        (p.text as NSString).draw(
          with: p.rect, options: [.usesLineFragmentOrigin, .usesFontLeading],
          attributes: itemAttrs)
      case .more:
        (p.text as NSString).draw(
          at: NSPoint(x: p.rect.minX, y: p.rect.midY - p.rect.height / 2),
          withAttributes: moreAttrs)
      }
    }
  }
}

/// The changelog floaty's window: borderless, never key, click-through (the mouse
/// stays on the version label — the floaty only tells), hung just below the label.
final class ChangelogPanel {
  private let panel: NSPanel
  private let view: ChangelogView

  init() {
    let size = NSSize(width: ChangelogLayout.width, height: 120)
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = true
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false

    let view = ChangelogView(frame: NSRect(origin: .zero, size: size))
    view.autoresizingMask = [.width, .height]
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  /// Show the changelog below the version label (`labelFrame`, screen coords).
  func show(doc: ChangelogDoc, labelFrame: NSRect, screen: NSRect, look: SkinLook? = nil) {
    if let look { view.look = look }
    let blocks = ChangelogLayout.blocks(
      for: doc, maxHeight: ChangelogLayout.maxHeight(screen: screen))
    let size = ChangelogLayout.size(of: blocks)
    let frame = ChangelogLayout.placement(labelFrame: labelFrame, size: size, screen: screen)
    view.blocks = blocks
    panel.setFrame(frame, display: true)
    view.frame = NSRect(origin: .zero, size: frame.size)
    view.needsDisplay = true
    panel.orderFrontRegardless()
  }

  func setLook(_ look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }

  func hide() {
    if panel.isVisible { panel.orderOut(nil) }
  }
}
