import AppKit

final class AudioLayerPanel {
  static let anchorFileName = "audio-layer.json"
  static let defaultSize = NSSize(width: 240, height: 54)

  private let panel: NSPanel
  private let view: AudioLayerView
  private let root: URL
  private(set) var anchor: PanelAnchor?

  init(root: URL = SkysuitPaths.root()) {
    self.root = root
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let size = Self.defaultSize
    let saved = PanelAnchor.read(dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
    anchor = saved
    let origin = saved.map {
      $0.clamped(size: size, screen: screen.frame).frame(size: size).origin
    } ?? NSPoint(x: vis.minX + 16, y: vis.minY + 16)

    let panel = NSPanel(
      contentRect: NSRect(origin: origin, size: size),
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
    panel.isMovableByWindowBackground = false
    panel.becomesKeyOnlyIfNeeded = true

    let view = AudioLayerView(frame: NSRect(origin: .zero, size: size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    view.onMoved = { [weak self] in
      guard let self else { return }
      self.anchor = PanelAnchor.of(self.panel.frame)
    }
    view.onDragged = { [weak self] in self?.saveAnchor() }
  }

  private func saveAnchor() {
    anchor = PanelAnchor.of(panel.frame)
    guard let anchor else { return }
    PanelAnchor.write(anchor, dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  func show() { panel.orderFrontRegardless() }
  func hide() { panel.orderOut(nil) }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }

  func setLevel(_ level: Double) {
    view.level = max(0, min(1, level))
    view.needsDisplay = true
  }

  func setPhase(_ phase: Double) {
    view.phase = phase
    view.needsDisplay = true
  }

  func setMuted(_ muted: Bool) {
    view.muted = muted
    view.needsDisplay = true
  }
}

final class AudioLayerView: DraggablePanelView {
  var look = SkinLook(skin: nil)
  var level: Double = 0
  var phase: Double = 0
  var muted = true

  static let barCount = 24

  static func barHeight(index i: Int, count: Int = barCount, level: Double, phase: Double) -> Double {
    let lvl = max(0, min(1, level))
    guard lvl > 0.02, count > 0 else { return 0.08 }
    let x = Double(i) / Double(max(1, count - 1))
    let wave = 0.5 + 0.5 * sin(phase * 2 * .pi + x * 6.283 * 1.5)
    let bell = 0.55 + 0.45 * sin(x * .pi)
    return min(1, 0.10 + 0.90 * lvl * bell * (0.35 + 0.65 * wave))
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let path = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
    ctx.setFillColor(look.surface.cgColor)
    ctx.addPath(path)
    ctx.fillPath()
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(path)
    ctx.strokePath()

    let pad: CGFloat = 12
    let font = SkysuitFont.monospaced(10, weight: .semibold)
    let regular = SkysuitFont.monospaced(10, weight: .regular)
    let headY = bounds.maxY - 18
    ("AUDIO" as NSString).draw(
      at: NSPoint(x: pad, y: headY),
      withAttributes: [.font: font, .foregroundColor: look.accent])
    let state = (muted ? "muted" : "listening") as NSString
    let sw = state.size(withAttributes: [.font: regular]).width
    state.draw(
      at: NSPoint(x: bounds.maxX - pad - sw, y: headY),
      withAttributes: [.font: regular, .foregroundColor: look.inkDim])

    let bandTop = bounds.maxY - 24
    let bandBottom = bounds.minY + 10
    let h = max(4, bandTop - bandBottom)
    let n = Self.barCount
    let gap: CGFloat = 3
    let usable = max(1, bounds.width - pad * 2 - gap * CGFloat(n - 1))
    let barW = usable / CGFloat(n)
    ctx.setFillColor((muted ? look.inkDim : look.accent).withAlphaComponent(muted ? 0.45 : 0.9).cgColor)
    for i in 0..<n {
      let v = CGFloat(Self.barHeight(index: i, level: muted ? 0 : level, phase: phase))
      let bh = max(2, h * v)
      let x = pad + CGFloat(i) * (barW + gap)
      let rect = CGRect(x: x, y: bandBottom, width: barW, height: bh)
      ctx.addPath(CGPath(roundedRect: rect, cornerWidth: min(barW, 2), cornerHeight: min(barW, 2), transform: nil))
      ctx.fillPath()
    }
  }
}
