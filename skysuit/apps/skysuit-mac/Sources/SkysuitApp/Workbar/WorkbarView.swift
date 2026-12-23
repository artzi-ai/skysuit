import AppKit

/// THE WORKBAR'S OWN LINE GLYPHS: the mock's 16-unit line drawings
/// — a mouse + click box for computer use, an eye, a mic, a camera, a speaker — on
/// the mock's 1.3 stroke with round caps/joins, drawn as vectors in the icon box.
/// OFF forms carry the slash (the mock's mic/webcam) or the speaker's x. A spec
/// `icon` (an SF Symbol name) still resolves through SF Symbols.
enum WorkbarGlyph: Equatable {
  case computerUse(off: Bool)
  case vision(off: Bool)
  case mic(off: Bool)
  case webcam(off: Bool)
  case speaking(off: Bool)
  case symbol(String)
  case caret
  case circle

  /// The glyph for an item: an explicit spec `icon` wins (SF Symbol name), then the
  /// built-in toggle action's own line glyph in its state form.
  static func of(_ item: WorkbarItem, state: WorkbarItemState) -> WorkbarGlyph {
    if let icon = item.icon, !icon.isEmpty { return .symbol(icon) }
    switch item.action ?? "" {
    case "computer-use": return .computerUse(off: !state.on && !state.mixed)
    case "vision": return .vision(off: !state.on)
    case "mic": return .mic(off: !state.on)
    case "webcam": return .webcam(off: !state.on)
    case "speaking": return .speaking(off: !state.on)
    case "computer-use-mouse": return .symbol("computermouse")
    case "computer-use-keyboard": return .symbol("keyboard")
    default: return .circle
    }
  }

  // MARK: drawing

  func draw(in rect: NSRect, color: NSColor) {
    if case .symbol(let name) = self {
      WorkbarGlyph.drawSymbol(name, in: rect, color: color)
      return
    }
    guard let ctx = NSGraphicsContext.current else { return }
    let s = min(rect.width, rect.height) / 16
    guard s > 0 else { return }
    ctx.saveGraphicsState()
    let cg = ctx.cgContext
    // 16×16 y-down design grid, fitted to the rect (the mock's SVG viewBox)
    cg.translateBy(x: rect.minX, y: rect.minY + 16 * s)
    cg.scaleBy(x: s, y: -s)
    color.setStroke()

    switch self {
    case .computerUse(let off):
      stroke { p in
        p.appendRoundedRect(NSRect(x: 2, y: 2.5, width: 6, height: 10.5), xRadius: 3, yRadius: 3)
        p.move(to: CGPoint(x: 5, y: 5))
        p.line(to: CGPoint(x: 5, y: 7.4))
        p.move(to: CGPoint(x: 10.2, y: 6.2))
        p.line(to: CGPoint(x: 14.8, y: 6.2))
        p.line(to: CGPoint(x: 14.8, y: 10.4))
        p.line(to: CGPoint(x: 10.2, y: 10.4))
        p.close()
        p.move(to: CGPoint(x: 11.4, y: 8))
        p.line(to: CGPoint(x: 13.6, y: 8))
      }
      if off { slash() }

    case .vision(let off):
      stroke { p in
        p.move(to: CGPoint(x: 1.4, y: 8))
        p.curve(
          to: CGPoint(x: 8, y: 3.6), controlPoint1: CGPoint(x: 1.4, y: 8),
          controlPoint2: CGPoint(x: 3.9, y: 3.6))
        p.curve(
          to: CGPoint(x: 14.6, y: 8), controlPoint1: CGPoint(x: 12.1, y: 3.6),
          controlPoint2: CGPoint(x: 14.6, y: 8))
        p.curve(
          to: CGPoint(x: 8, y: 12.4), controlPoint1: CGPoint(x: 14.6, y: 8),
          controlPoint2: CGPoint(x: 12.1, y: 12.4))
        p.curve(
          to: CGPoint(x: 1.4, y: 8), controlPoint1: CGPoint(x: 3.9, y: 12.4),
          controlPoint2: CGPoint(x: 1.4, y: 8))
        p.close()
        p.appendOval(in: NSRect(x: 6.1, y: 6.1, width: 3.8, height: 3.8))
      }
      if off { slash() }

    case .mic(let off):
      stroke { p in
        p.appendRoundedRect(NSRect(x: 5.4, y: 1.9, width: 5.2, height: 8.2), xRadius: 2.6, yRadius: 2.6)
        arc(p, cx: 8, cy: 7.6, r: 4.6, from: .pi, to: 0)
        p.move(to: CGPoint(x: 8, y: 12.2))
        p.line(to: CGPoint(x: 8, y: 14.1))
      }
      if off { slash() }

    case .webcam(let off):
      stroke { p in
        p.appendRoundedRect(NSRect(x: 1.8, y: 4.2, width: 8.4, height: 7.6), xRadius: 2, yRadius: 2)
        p.move(to: CGPoint(x: 10.2, y: 7.3))
        p.line(to: CGPoint(x: 14.2, y: 5.1))
        p.line(to: CGPoint(x: 14.2, y: 10.9))
        p.line(to: CGPoint(x: 10.2, y: 8.7))
        p.close()
      }
      if off { slash() }

    case .speaking(let off):
      stroke { p in
        p.move(to: CGPoint(x: 2.2, y: 6))
        p.line(to: CGPoint(x: 4.5, y: 6))
        p.line(to: CGPoint(x: 7.7, y: 3.3))
        p.line(to: CGPoint(x: 7.7, y: 12.7))
        p.line(to: CGPoint(x: 4.5, y: 10))
        p.line(to: CGPoint(x: 2.2, y: 10))
        p.close()
      }
      if off {
        stroke { p in
          p.move(to: CGPoint(x: 10.4, y: 5.8))
          p.line(to: CGPoint(x: 14.8, y: 10.2))
          p.move(to: CGPoint(x: 14.8, y: 5.8))
          p.line(to: CGPoint(x: 10.4, y: 10.2))
        }
      } else {
        // the two sound arcs: r 3.6 to the first wave, r 6.4 to the second
        stroke { p in
          arc(p, cx: 7.71, cy: 8, r: 3.6, from: -0.806, to: 0.806)
          arc(p, cx: 7.55, cy: 8, r: 6.4, from: -0.8017, to: 0.8017)
        }
      }

    case .caret:
      stroke { p in
        p.move(to: CGPoint(x: 3, y: 5.4))
        p.line(to: CGPoint(x: 8, y: 10.8))
        p.line(to: CGPoint(x: 13, y: 5.4))
      }

    case .circle:
      stroke { p in p.appendOval(in: NSRect(x: 3.5, y: 3.5, width: 9, height: 9)) }

    case .symbol:
      break
    }
    ctx.restoreGraphicsState()
  }

  private func stroke(_ build: (NSBezierPath) -> Void) {
    let p = NSBezierPath()
    p.lineWidth = 1.3
    p.lineCapStyle = .round
    p.lineJoinStyle = .round
    build(p)
    p.stroke()
  }

  private func slash() {
    stroke { p in
      p.move(to: CGPoint(x: 2, y: 2))
      p.line(to: CGPoint(x: 14, y: 14))
    }
  }

  /// A circular arc from angle `from` to `to` (radians, y-down: P = c + r(cos a, sin a)),
  /// as cubic segments — exact enough at one segment per quarter turn.
  private func arc(_ p: NSBezierPath, cx: CGFloat, cy: CGFloat, r: CGFloat, from a0: CGFloat, to a1: CGFloat)
  {
    let steps = max(1, Int(ceil(abs(a1 - a0) / (.pi / 2))))
    let delta = (a1 - a0) / CGFloat(steps)
    let sign: CGFloat = delta >= 0 ? 1 : -1
    let k = 4 / 3 * tan(abs(delta) / 4)
    var a = a0
    for _ in 0..<steps {
      let b = a + delta
      let p0 = CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
      let p3 = CGPoint(x: cx + r * cos(b), y: cy + r * sin(b))
      let t0 = CGPoint(x: -sin(a), y: cos(a))
      let t1 = CGPoint(x: -sin(b), y: cos(b))
      let c1 = CGPoint(x: p0.x + sign * k * r * t0.x, y: p0.y + sign * k * r * t0.y)
      let c2 = CGPoint(x: p3.x - sign * k * r * t1.x, y: p3.y - sign * k * r * t1.y)
      p.move(to: p0)
      p.curve(to: p3, controlPoint1: c1, controlPoint2: c2)
      a = b
    }
  }

  /// An SF Symbol (a spec `icon` or a dropdown option), drawn at its natural size,
  /// centred in the rect — never stretched.
  static func drawSymbol(_ name: String, in rect: NSRect, color: NSColor, pointSize: CGFloat? = nil) {
    guard let image = symbolImage(name, pointSize: pointSize ?? rect.height, color: color) else { return }
    let s = image.size
    let fit = min(rect.width / max(s.width, 1), rect.height / max(s.height, 1), 1)
    let size = NSSize(width: s.width * fit, height: s.height * fit)
    let origin = NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
    image.draw(
      in: NSRect(origin: origin, size: size), from: .zero, operation: .sourceOver, fraction: 1.0,
      respectFlipped: true, hints: nil)
  }

  static func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .regular, color: NSColor)
    -> NSImage?
  {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
      .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
    return base.withSymbolConfiguration(config) ?? base
  }
}

private final class PickedOption: NSObject {
  let itemId: String
  let optionId: String
  init(itemId: String, optionId: String) {
    self.itemId = itemId
    self.optionId = optionId
  }
}

/// The workbar's content view: draws the laid-out elements and handles the clicks
/// (a toggle flips on click; a two-finger tap / right-click shows or hides its HUD
/// element; a toggle with options opens its dropdown on the chevron or a
/// right-click, each row toggling its own half).
final class WorkbarView: NSView {
  var spec: WorkbarSpec = .default { didSet { needsDisplay = true } }
  var theme: WorkbarTheme = .default { didSet { needsDisplay = true } }
  var stateFor: (String) -> WorkbarItemState = { _ in WorkbarItemState(on: false) }
  var onActivate: (WorkbarItem) -> Void = { _ in }
  var onOption: (WorkbarItem, WorkbarOption) -> Void = { _, _ in }
  /// A two-finger tap (secondary click) on a toggle: show/hide its HUD element.
  var onHud: (WorkbarItem, WorkbarHud) -> Void = { _, _ in }

  private var placed: [WorkbarLayout.Placed] = []
  private var hovered: String?
  private var hoverArea: NSTrackingArea?

  override var isOpaque: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    window?.acceptsMouseMovedEvents = true
  }

  private func relayout() {
    placed = WorkbarLayout.place(
      spec: spec, width: bounds.width, height: bounds.height, theme: theme)
  }

  private func placed(at point: NSPoint) -> WorkbarLayout.Placed? {
    placed.first { $0.rect.contains(point) }
  }

  // MARK: drawing

  override func draw(_ dirtyRect: NSRect) {
    relayout()
    // the fill: a themed colour when the style gives one; otherwise nothing — the
    // window is clear, so the strip is transparent over the desktop like the menubar
    if let background = theme.background {
      background.setFill()
      bounds.fill()
    }
    // the hairline along the bottom of the strip (OFF by default — the mac menu bar
    // draws none; a style can ask for it)
    if theme.separator {
      NSColor.separatorColor.withAlphaComponent(0.65).setFill()
      NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
    // the hover pill is a soft highlight, not an object on the desktop — no shadow
    if let hoverId = hovered, let p = placed.first(where: { $0.item.id == hoverId }) {
      theme.hoverFill().setFill()
      let h = min(WorkbarLayout.itemHeight, bounds.height)
      let pill = NSRect(x: p.rect.minX + 1, y: (bounds.height - h) / 2, width: p.rect.width - 2, height: h)
      NSBezierPath(roundedRect: pill, xRadius: 7, yRadius: 7).fill()
    }
    // on the transparent strip the items sit straight on the desktop, so give them the
    // soft dark drop shadow the macOS menu bar gives its own glyphs (only when there is
    // no themed fill behind them — a styled background isolates them already).
    // SOFT: the menu bar's shadow is a whisper — measured on my-mac 2026-12-25 (the
    // system menubar glyphs are 255 white, the shadow around them darkens the
    // wallpaper by only ~7/255) — the old 0.55 / blur 3 halo read as a hard outline
    // (suit 11:22Z: "kind of soften the drop shadow to resemble ... the default macOS").
    let ctx = NSGraphicsContext.current?.cgContext
    let shadowed = theme.background == nil
    if shadowed {
      ctx?.setShadow(
        offset: CGSize(width: 0, height: -1), blur: 4,
        color: NSColor.black.withAlphaComponent(0.28).cgColor)
    }
    for p in placed { drawItem(p) }
    if shadowed {
      ctx?.setShadow(offset: .zero, blur: 0, color: nil)
    }
  }

  private func drawItem(_ p: WorkbarLayout.Placed) {
    let item = p.item
    let state = stateFor(item.action ?? "")
    let ink = theme.stateInk(state)

    if let iconRect = p.iconRect {
      WorkbarGlyph.of(item, state: state).draw(in: iconRect, color: ink)
    }

    // the lit dot: ON (or mixed) marks the state, the mock's way
    if let dotRect = p.dotRect, state.on || state.mixed {
      let color = theme.dotColor(state)
      let dot = NSBezierPath(ovalIn: dotRect)
      color.setFill()
      dot.fill()
    }

    if let textRect = p.textRect {
      let text = (item.kind == "text" ? (item.text ?? item.label ?? "") : (item.label ?? "")) as NSString
      let attrs: [NSAttributedString.Key: Any] = [
        .font: WorkbarLayout.font(theme), .foregroundColor: ink,
      ]
      let size = text.size(withAttributes: attrs)
      text.draw(at: NSPoint(x: textRect.minX, y: (bounds.height - size.height) / 2), withAttributes: attrs)
    }

    if let chevronRect = p.chevronRect {
      let s = min(WorkbarLayout.chevronSize, bounds.height)
      let caret = NSRect(
        x: chevronRect.midX - s / 2, y: bounds.height / 2 - s / 2, width: s, height: s)
      WorkbarGlyph.caret.draw(in: caret, color: theme.inkDim)
    }
  }

  // MARK: hover

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseMoved(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    relayout()
    let id = placed(at: point)?.item.id
    if id != hovered {
      hovered = id
      needsDisplay = true
    }
  }

  override func mouseExited(with event: NSEvent) {
    if hovered != nil {
      hovered = nil
      needsDisplay = true
    }
  }

  // MARK: click

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    relayout()
    guard let hit = placed(at: point) else { return }
    if let chevron = hit.chevronRect, !hit.item.options.isEmpty, chevron.contains(point) {
      popupOptions(hit)
      return
    }
    onActivate(hit.item)
    needsDisplay = true
  }

  /// A two-finger tap (secondary click) shows/hides the HUD element the toggle
  /// controls — vision → what the agent sees, webcam → the webcam
  /// PiP — never the switch itself (that is the single click). A toggle with a
  /// dropdown and no HUD element (computer use) keeps its right-click menu.
  override func rightMouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    relayout()
    guard let hit = placed(at: point) else { return }
    if let hud = WorkbarHud.target(for: hit.item.action ?? "") {
      onHud(hit.item, hud)
      return
    }
    guard !hit.item.options.isEmpty else { return }
    popupOptions(hit)
  }

  private func popupOptions(_ hit: WorkbarLayout.Placed) {
    let menu = NSMenu()
    menu.autoenablesItems = false
    for option in hit.item.options {
      let row = NSMenuItem(title: option.label, action: #selector(optionChosen(_:)), keyEquivalent: "")
      row.target = self
      row.representedObject = PickedOption(itemId: hit.item.id, optionId: option.id)
      let state = stateFor(WorkbarSpec.optionAction(hit.item, option))
      row.state = state.on ? .on : .off
      if let icon = option.icon,
        let image = WorkbarGlyph.symbolImage(icon, pointSize: 13, color: .labelColor)
      {
        row.image = image
      }
      menu.addItem(row)
    }
    menu.popUp(positioning: nil, at: NSPoint(x: hit.rect.minX, y: hit.rect.minY - 2), in: self)
  }

  @objc private func optionChosen(_ sender: NSMenuItem) {
    guard let picked = sender.representedObject as? PickedOption,
      let item = spec.items.first(where: { $0.id == picked.itemId }),
      let option = item.options.first(where: { $0.id == picked.optionId })
    else { return }
    onOption(item, option)
    needsDisplay = true
  }
}
