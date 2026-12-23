import AppKit

final class LiveCaptionPanel {
  static let anchorFileName = "live-caption.json"
  static let width: CGFloat = 380
  static let padding: CGFloat = 12
  static let barWidth: CGFloat = 4
  static let barGap: CGFloat = 6
  static let headerHeight: CGFloat = 16
  static let headerGap: CGFloat = 4
  static let idleHeight: CGFloat = 44

  private let panel: NSPanel
  private let view: LiveCaptionView
  private let root: URL
  private(set) var anchor: PanelAnchor?
  private var lastEntries: [TranscriptEntry] = []
  private var expiryTimer: Timer?
  private(set) var suppressed = false
  var log: ((String) -> Void)?
  private var lastLogged: String?

  static var textWidth: CGFloat { width - padding * 2 - barWidth - barGap }

  static func captionLines(_ caption: String) -> Int {
    guard !caption.isEmpty else { return 0 }
    let words = TranscriptLayout.layoutWords(caption, width: textWidth)
    return max(1, (words.last?.line ?? 0) + 1)
  }

  static func height(for caption: String) -> CGFloat {
    let lines = captionLines(caption)
    guard lines > 0 else { return idleHeight }
    return padding + headerHeight + headerGap
      + CGFloat(lines) * TranscriptLayout.captionLineHeight + padding
  }

  static func captionEntry(_ entries: [TranscriptEntry], now: Date = Date()) -> TranscriptEntry? {
    let mic = entries.filter { TranscriptFeed.isMic($0) || TranscriptFeed.isDevice($0) }
    if let live = mic.filter({ $0.interim == true }).max(by: { $0.startedAt < $1.startedAt }) {
      return live
    }
    return mic.filter { $0.interim != true && TranscriptLayout.onScreen($0, now: now) }
      .max(by: { $0.startedAt < $1.startedAt })
  }

  init(root: URL = SkysuitPaths.root()) {
    self.root = root
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let size = NSSize(width: Self.width, height: Self.idleHeight)
    let saved = PanelAnchor.read(dir: AgentStatusFile.dataDir(root: root), fileName: Self.anchorFileName)
    anchor = saved
    let origin = saved.map {
      $0.clamped(size: size, screen: screen.frame).frame(size: size).origin
    } ?? NSPoint(x: vis.maxX - size.width - 16, y: vis.minY + 16)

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

    let view = LiveCaptionView(frame: NSRect(origin: .zero, size: size))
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

  func setMuted(_ muted: Bool) {
    view.muted = muted
    view.needsDisplay = true
  }

  func setSuppressed(_ on: Bool) {
    suppressed = on
    if on {
      panel.orderOut(nil)
    } else {
      render(lastEntries)
    }
  }

  func render(_ entries: [TranscriptEntry], now: Date = Date()) {
    lastEntries = entries
    let entry = Self.captionEntry(entries, now: now)
    let caption = entry.map { TranscriptLayout.caption($0) } ?? ""
    let live = entry?.interim == true
    view.caption = caption
    view.live = live
    view.rtl = entry.map { TranscriptFeed.isRTL($0) } ?? false
    view.needsDisplay = true
    let size = NSSize(width: Self.width, height: Self.height(for: caption))
    place(size: size)
    if !suppressed { panel.orderFrontRegardless() }
    let stamp = "\(live ? "LIVE" : (caption.isEmpty ? "resting" : "HEARD")) \(caption.prefix(60))"
    if stamp != lastLogged {
      lastLogged = stamp
      log?("live caption: \(stamp)")
    }
    scheduleExpiry(entry, now: now)
  }

  private func place(size: NSSize) {
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let origin: NSPoint
    if let anchor {
      origin = anchor.clamped(size: size, screen: screen.frame).frame(size: size).origin
    } else {
      origin = NSPoint(x: vis.maxX - size.width - 16, y: vis.minY + 16)
    }
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
    view.frame = NSRect(origin: .zero, size: size)
  }

  private func scheduleExpiry(_ entry: TranscriptEntry?, now: Date) {
    expiryTimer?.invalidate()
    expiryTimer = nil
    guard let entry, entry.interim != true else { return }
    guard let next = TranscriptLayout.nextEvent([entry], now: now) else { return }
    let timer = Timer(timeInterval: max(0.05, next.timeIntervalSince(now)), repeats: false) { [weak self] _ in
      guard let self else { return }
      self.render(self.lastEntries, now: Date())
    }
    RunLoop.main.add(timer, forMode: .common)
    expiryTimer = timer
  }
}

final class LiveCaptionView: DraggablePanelView {
  var look = SkinLook(skin: nil) {
    didSet { needsDisplay = true }
  }
  var caption: String = ""
  var live = false
  var muted = true
  var rtl = false

  static let liveTag = "● LIVE"
  static let heardTag = "HEARD"

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let box = CGPath(
      roundedRect: bounds.insetBy(dx: 1, dy: 0), cornerWidth: 12, cornerHeight: 12, transform: nil)

    ctx.setFillColor(look.surface.cgColor)
    ctx.addPath(box)
    ctx.fillPath()
    let pad = LiveCaptionPanel.padding
    if live {
      ctx.addPath(box)
      ctx.setFillColor(look.accentSoft.cgColor)
      ctx.fillPath()
    } else if !caption.isEmpty {
      ctx.addPath(box)
      ctx.setFillColor(look.ink.withAlphaComponent(0.10).cgColor)
      ctx.fillPath()
    }

    ctx.addPath(box)
    ctx.setStrokeColor(live ? look.accent.withAlphaComponent(0.9).cgColor : look.accentSoft.cgColor)
    ctx.setLineWidth(live ? 1.5 : 1)
    ctx.strokePath()

    let textX = pad + LiveCaptionPanel.barWidth + LiveCaptionPanel.barGap
    let tagFont = SkysuitFont.monospaced(10, weight: .semibold)
    let regular = SkysuitFont.monospaced(10, weight: .regular)
    let headY = bounds.maxY - pad - LiveCaptionPanel.headerHeight + 1
    let tag = (live ? Self.liveTag : (caption.isEmpty ? "LIVE" : Self.heardTag)) as NSString
    let tagColor: NSColor = live ? look.accent : (caption.isEmpty ? look.accent : look.inkDim)
    tag.draw(at: NSPoint(x: textX, y: headY), withAttributes: [.font: tagFont, .foregroundColor: tagColor])
    let state = (muted ? "muted" : "listening") as NSString
    let stateAttrs: [NSAttributedString.Key: Any] = [.font: regular, .foregroundColor: look.inkDim]
    let sw = state.size(withAttributes: stateAttrs).width
    state.draw(at: NSPoint(x: bounds.maxX - pad - sw, y: headY), withAttributes: stateAttrs)

    guard !caption.isEmpty else { return }
    let lines = LiveCaptionPanel.captionLines(caption)
    let captionH = CGFloat(lines) * TranscriptLayout.captionLineHeight
    let rect = NSRect(
      x: textX, y: bounds.minY + pad,
      width: LiveCaptionPanel.textWidth, height: captionH)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: TranscriptLayout.captionFont(),
      .foregroundColor: look.ink,
      .paragraphStyle: TranscriptLayout.captionStyle(rtl: rtl),
    ]
    (caption as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: attrs)
    if live {
      ctx.setFillColor(look.accent.cgColor)
      ctx.fill(
        NSRect(
          x: pad, y: bounds.minY + pad,
          width: LiveCaptionPanel.barWidth, height: captionH))
    }
  }
}
