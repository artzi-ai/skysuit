import AppKit

/// The transparent, click-through overlay that draws the menubar menu's hover preview
///. One panel spanning every screen, just above the floating panels and
/// below the open NSMenu itself (AppKit draws menus at `popUpMenu`).
final class MenuPreviewOverlay {
  private let panel: NSPanel
  private let view: MenuPreviewView
  private let screenFrames: () -> [NSRect]

  init(screenFrames: @escaping () -> [NSRect] = { NSScreen.screens.map(\.frame) }) {
    self.screenFrames = screenFrames
    let union = MenuPreviewOverlay.union(screenFrames())
    let panel = NSPanel(
      contentRect: union,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = MenuPreviewOverlay.panelLevel
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = true
    panel.isReleasedWhenClosed = false

    let view = MenuPreviewView(frame: NSRect(origin: .zero, size: union.size))
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  /// Floating panels sit at `.floating` (3), the drawing layer at `mainMenu + 1`; the
  /// preview has to be readable over all of them and under the open menu (`popUpMenu`).
  static let panelLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)

  static func union(_ frames: [NSRect]) -> NSRect {
    guard let first = frames.first else { return .zero }
    return frames.dropFirst().reduce(first) { $0.union($1) }
  }

  /// A screen-space rect → the overlay view's coordinates (origin = the screens' union).
  static func viewRect(_ frame: NSRect, union: NSRect) -> NSRect {
    NSRect(
      x: frame.minX - union.minX, y: frame.minY - union.minY,
      width: frame.width, height: frame.height)
  }

  var isShowing: Bool { panel.isVisible }

  func show(_ boxes: [MenuPreviewBox]) {
    let union = MenuPreviewOverlay.union(screenFrames())
    if panel.frame != union { panel.setFrame(union, display: false) }
    let size = union.size
    if view.frame.size != size { view.frame = NSRect(origin: .zero, size: size) }
    view.entries = boxes.map { box in
      MenuPreviewEntry(
        rect: MenuPreviewOverlay.viewRect(box.frame, union: union),
        phase: box.phase,
        caption: MenuPreviewModel.caption(title: box.title, phase: box.phase))
    }
    view.needsDisplay = true
    panel.orderFrontRegardless()
    view.display()
  }

  func clear() {
    view.entries = []
    view.needsDisplay = true
    view.display()
    panel.orderOut(nil)
  }
}

struct MenuPreviewEntry: Equatable {
  let rect: NSRect
  let phase: MenuPreviewBox.Phase
  let caption: String
}

final class MenuPreviewView: NSView {
  var entries: [MenuPreviewEntry] = []

  override var isOpaque: Bool { false }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let accent = NSColor.controlAccentColor
    for entry in entries {
      switch entry.phase {
      case .highlight:
        drawHighlight(entry, accent: accent, ctx: ctx)
      case .ghost:
        drawGhost(entry, accent: accent, ctx: ctx)
      }
    }
  }

  private func drawHighlight(_ entry: MenuPreviewEntry, accent: NSColor, ctx: CGContext) {
    let ring = entry.rect.insetBy(dx: -3, dy: -3)
    let path = CGPath(roundedRect: ring, cornerWidth: 14, cornerHeight: 14, transform: nil)
    ctx.setFillColor(accent.withAlphaComponent(0.10).cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.setStrokeColor(accent.withAlphaComponent(0.32).cgColor)
    ctx.setLineWidth(9)
    ctx.addPath(path)
    ctx.strokePath()
    ctx.setStrokeColor(accent.cgColor)
    ctx.setLineWidth(3)
    ctx.addPath(path)
    ctx.strokePath()
    drawCaption(entry.caption, for: entry, accent: accent)
  }

  private func drawGhost(_ entry: MenuPreviewEntry, accent: NSColor, ctx: CGContext) {
    let path = CGPath(
      roundedRect: entry.rect, cornerWidth: 12, cornerHeight: 12, transform: nil)
    ctx.setFillColor(accent.withAlphaComponent(0.07).cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.saveGState()
    ctx.setStrokeColor(accent.withAlphaComponent(0.85).cgColor)
    ctx.setLineWidth(2.5)
    ctx.setLineDash(phase: 0, lengths: [9, 7])
    ctx.addPath(path)
    ctx.strokePath()
    ctx.restoreGState()
    drawCaption(entry.caption, for: entry, accent: accent.withAlphaComponent(0.85))
  }

  private func drawCaption(_ text: String, for entry: MenuPreviewEntry, accent: NSColor) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    let string = NSAttributedString(
      string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
    let textSize = string.size()
    let padX: CGFloat = 10
    let padY: CGFloat = 5
    let size = NSSize(width: textSize.width + padX * 2, height: textSize.height + padY * 2)
    let origin = MenuPreviewModel.captionOrigin(
      for: entry.rect, phase: entry.phase, captionSize: size, bounds: bounds)
    let pill = NSRect(origin: origin, size: size)
    let path = CGPath(
      roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2,
      transform: nil)
    ctx.setFillColor(accent.cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    string.draw(at: NSPoint(x: pill.minX + padX, y: pill.minY + padY))
  }
}
