import AppKit

final class OverlayPanelController {
  private let panel: NSPanel

  init() {
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let frame = screen.frame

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
    panel.ignoresMouseEvents = false
    panel.contentView = OverlayView(frame: NSRect(origin: .zero, size: frame.size))
    self.panel = panel
  }

  func show() {
    panel.orderFrontRegardless()
  }

  func hide() {
    panel.orderOut(nil)
  }

  var isVisible: Bool {
    panel.isVisible
  }

  /// The demo box the overlay draws — the element this menu item shows/hides.
  static func exampleRect(in frame: NSRect) -> NSRect {
    NSRect(x: frame.midX - 180, y: frame.midY - 56, width: 360, height: 112)
  }

  var exampleFrame: NSRect { Self.exampleRect(in: panel.frame) }

  func apply(look: SkinLook) {
    (panel.contentView as? OverlayView)?.look = look
    panel.contentView?.needsDisplay = true
  }
}

final class OverlayView: NSView {
  override var acceptsFirstResponder: Bool { true }
  var look = SkinLook(skin: nil)

  private var exampleRect: NSRect {
    OverlayPanelController.exampleRect(in: bounds)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let box = exampleRect

    ctx.setFillColor(look.surface.cgColor)
    let path = CGPath(roundedRect: box, cornerWidth: 14, cornerHeight: 14, transform: nil)
    ctx.addPath(path)
    ctx.fillPath()

    ctx.setStrokeColor(look.accent.cgColor)
    ctx.setLineWidth(2)
    ctx.addPath(path)
    ctx.strokePath()

    let text = "Skysuit overlay — a drawn annotation (interaction: callback)"
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 15, weight: .medium),
      .foregroundColor: look.ink,
    ]
    let size = (text as NSString).size(withAttributes: attrs)
    (text as NSString).draw(
      at: NSPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2),
      withAttributes: attrs
    )
  }

  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    let hit = exampleRect.contains(p)
    print("overlay click at (\(Int(p.x)), \(Int(p.y))) — hit: \(hit ? "callback annotation" : "pass-through area")")
    fflush(stdout)
  }
}
