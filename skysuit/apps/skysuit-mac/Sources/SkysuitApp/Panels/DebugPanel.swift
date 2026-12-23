import AppKit

final class DebugPanel: NSObject, NSWindowDelegate {
  static let width: CGFloat = 560
  static let height: CGFloat = 420
  static let margin: CGFloat = 24
  static let maxWakes = 5

  private let panel: NSPanel
  private let scroll: NSScrollView
  private let textView: NSTextView
  private let log: (String) -> Void
  private(set) var reading = DebugReading(wakes: [], records: 0, badLines: 0)
  private var lastShown = DebugPanel.maxWakes

  init(log: @escaping (String) -> Void = { _ in }) {
    self.log = log
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let size = NSSize(width: DebugPanel.width, height: DebugPanel.height)
    let origin = NSPoint(
      x: vis.maxX - size.width - DebugPanel.margin,
      y: vis.maxY - size.height - DebugPanel.margin
    )

    let p = NSPanel(
      contentRect: NSRect(origin: origin, size: size),
      styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
      backing: .buffered,
      defer: false
    )
    p.title = "Agent debug — ticks & turns"
    p.isFloatingPanel = true
    p.level = .floating
    p.isReleasedWhenClosed = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.minSize = NSSize(width: 320, height: 180)

    let s = NSScrollView(frame: NSRect(origin: .zero, size: size))
    s.hasVerticalScroller = true
    s.autohidesScrollers = true
    s.drawsBackground = false
    s.borderType = .noBorder

    let tv = NSTextView(frame: NSRect(origin: .zero, size: size))
    tv.isEditable = false
    tv.isSelectable = true
    tv.drawsBackground = true
    tv.font = SkysuitFont.monospaced(11, weight: .regular)
    tv.textColor = NSColor.labelColor
    tv.textContainerInset = NSSize(width: 8, height: 8)
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.autoresizingMask = [.width]
    tv.textContainer?.widthTracksTextView = true
    tv.minSize = NSSize(width: 0, height: size.height)
    tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    s.documentView = tv

    p.contentView = s
    self.panel = p
    self.scroll = s
    self.textView = tv
    super.init()
    p.delegate = self
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  func show() {
    render(reading)
    panel.orderFrontRegardless()
  }

  func hide() {
    panel.orderOut(nil)
  }

  func apply(look: SkinLook) {
    textView.textColor = look.ink
    textView.backgroundColor = look.surface
    textView.insertionPointColor = look.accent
  }

  func render(_ reading: DebugReading, last: Int? = nil) {
    self.reading = reading
    if let last { lastShown = last }
    textView.string = DebugText.text(for: reading, last: lastShown)
    if panel.isVisible { textView.scrollToEndOfDocument(nil) }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    panel.orderOut(nil)
    return false
  }
}
