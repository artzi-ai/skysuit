import AppKit

enum VersionLabelLayout {
  static let fontSize: CGFloat = 10
  static let leading: CGFloat = 14
  static let top: CGFloat = 6

  static func label() -> String { BuildInfo.short() }

  static func size(text: String) -> NSSize {
    let font = SkysuitFont.monospaced(fontSize, weight: .semibold)
    let s = (text as NSString).size(withAttributes: [.font: font])
    return NSSize(width: ceil(s.width) + 2, height: ceil(s.height) + 2)
  }

  static func frame(text: String = label(), visibleFrame vis: NSRect) -> NSRect {
    let size = size(text: text)
    let x = vis.minX + leading
    let y = vis.maxY - top - size.height
    return NSRect(x: x, y: y, width: size.width, height: size.height)
  }

  static func frame(text: String = label(), screen: NSScreen) -> NSRect {
    frame(text: text, visibleFrame: screen.visibleFrame)
  }

  static let ink = NSColor(white: 0.78, alpha: 0.95)
  static let shadowBlurRadius: CGFloat = 2
  static let shadowOffset = NSSize(width: 0, height: -1)
  static let shadowAlpha: CGFloat = 0.75

  static func attributes() -> [NSAttributedString.Key: Any] {
    let para = NSMutableParagraphStyle()
    para.alignment = .left
    para.lineBreakMode = .byClipping
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(shadowAlpha)
    shadow.shadowBlurRadius = shadowBlurRadius
    shadow.shadowOffset = shadowOffset
    return [
      .font: SkysuitFont.monospaced(fontSize, weight: .semibold),
      .foregroundColor: ink,
      .shadow: shadow,
      .paragraphStyle: para,
    ]
  }
}

final class VersionLabelView: NSView {
  /// The pointer entered (true) or left (false) the label: the
  /// panel shows / hides the changelog floaty below it.
  var onHover: ((Bool) -> Void)?
  private var hoverArea: NSTrackingArea?
  private var inside = false

  override var isOpaque: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    (VersionLabelLayout.label() as NSString).draw(
      in: bounds, withAttributes: VersionLabelLayout.attributes())
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
      userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    guard !inside else { return }
    inside = true
    onHover?(true)
  }

  override func mouseExited(with event: NSEvent) {
    guard inside else { return }
    inside = false
    onHover?(false)
  }
}

final class VersionLabelPanel {
  private let panel: NSPanel
  private let view: VersionLabelView
  /// the changelog floaty the label's hover opens 
  private let changelog = ChangelogPanel()
  private let root: URL
  private let log: (String) -> Void

  init(root: URL = SkysuitPaths.root(), log: @escaping (String) -> Void = { _ in }) {
    let screen = NSScreen.screens.first ?? NSScreen.main ?? NSScreen.screens[0]
    let frame = VersionLabelLayout.frame(screen: screen)
    let panel = NSPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    // the label is hoverable now: it receives the pointer to open the
    // changelog floaty below it; the floaty itself is click-through
    panel.ignoresMouseEvents = false
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.acceptsMouseMovedEvents = true

    let view = VersionLabelView(frame: NSRect(origin: .zero, size: frame.size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    self.root = root
    self.log = log
    // the view's tracking area is created by AppKit only once it is in a window —
    // make sure it exists before the first hover
    view.updateTrackingAreas()
    // hovering the label opens the changelog floaty below it
    view.onHover = { [weak self] inside in self?.hoverChanged(inside) }
  }

  func show() { panel.orderFrontRegardless() }
  func hide() {
    changelog.hide()
    panel.orderOut(nil)
  }
  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
  /// test hook: the changelog floaty is on screen
  var changelogVisible: Bool { changelog.isVisible }

  /// The pointer entered or left the version label: show the changelog floaty
  /// below it (or hide it). A read that finds no changelog file shows nothing.
  func hoverChanged(_ inside: Bool) {
    guard inside else {
      if changelog.isVisible { log("changelog: hidden") }
      changelog.hide()
      return
    }
    guard let doc = ChangelogStore.load(root: root) else {
      log("changelog: no CHANGELOG.json found under \(root.path)")
      return
    }
    let screen =
      (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? panel.frame
    changelog.show(doc: doc, labelFrame: panel.frame, screen: screen)
    log("changelog: shown (\(doc.releases.count) releases, \(changelog.frame.width)x\(Int(changelog.frame.height)))")
  }

  func placeOnMainScreen() {
    let screen = NSScreen.screens.first ?? NSScreen.main ?? NSScreen.screens[0]
    let frame = VersionLabelLayout.frame(screen: screen)
    panel.setFrame(frame, display: true)
    view.frame = NSRect(origin: .zero, size: frame.size)
    view.needsDisplay = true
    changelog.hide()
  }
}
