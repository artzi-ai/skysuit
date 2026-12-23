import AppKit
import ImageIO

struct CameraPresence: Codable, Equatable {
  struct Box: Codable, Equatable {
    let x: Double
    let y: Double
    let w: Double
    let h: Double
  }
  struct Person: Codable, Equatable {
    let name: String?
    let bbox: Box?
  }
  let at: String?
  let object: String?
  let size: Double?
  let focus: Double?
  let focusRaw: Double?
  let bbox: Box?
  let people: [Person]?
  let who: String?

  init(
    at: String?, object: String?, size: Double?, focus: Double?, focusRaw: Double?, bbox: Box?,
    people: [Person]? = nil, who: String? = nil
  ) {
    self.at = at
    self.object = object
    self.size = size
    self.focus = focus
    self.focusRaw = focusRaw
    self.bbox = bbox
    self.people = people
    self.who = who
  }

  static let fileName = "presence.json"
  static func path(in cameraDir: URL) -> URL {
    cameraDir.appendingPathComponent(fileName)
  }
  static func read(cameraDir: URL) -> CameraPresence? {
    guard let data = try? Data(contentsOf: path(in: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(CameraPresence.self, from: data)
  }
}

struct CameraDepth: Codable, Equatable {
  let at: String?
  let width: Int?
  let height: Int?
  let min: Double?
  let max: Double?
  let mean: Double?
  let center: Double?
  let box: Double?

  static let fileName = "depth.json"
  static let imageName = "depth.png"
  static func path(in cameraDir: URL) -> URL { cameraDir.appendingPathComponent(fileName) }
  static func imagePath(in cameraDir: URL) -> URL { cameraDir.appendingPathComponent(imageName) }
  static func read(cameraDir: URL) -> CameraDepth? {
    guard let data = try? Data(contentsOf: path(in: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(CameraDepth.self, from: data)
  }
}

struct CameraDepthView: Codable, Equatable {
  let showsDepth: Bool
  let at: String?

  static let fileName = "depth-view.json"
  static func path(in cameraDir: URL) -> URL { cameraDir.appendingPathComponent(fileName) }
  static func read(in cameraDir: URL) -> CameraDepthView? {
    guard let data = try? Data(contentsOf: path(in: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(CameraDepthView.self, from: data)
  }
  @discardableResult
  static func write(in cameraDir: URL, showsDepth: Bool, now: Date = Date()) -> CameraDepthView {
    let view = CameraDepthView(
      showsDepth: showsDepth, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: cameraDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(view) {
      try? data.write(to: path(in: cameraDir), options: .atomic)
    }
    return view
  }
}

struct CameraToggleState: Codable, Equatable {
  let enabled: Bool
  let at: String?

  static let fileName = "enabled.json"
  static func path(in cameraDir: URL) -> URL { cameraDir.appendingPathComponent(fileName) }

  static func read(in cameraDir: URL) -> CameraToggleState? {
    guard let data = try? Data(contentsOf: path(in: cameraDir)) else { return nil }
    return try? JSONDecoder().decode(CameraToggleState.self, from: data)
  }

  @discardableResult
  static func write(in cameraDir: URL, enabled: Bool, now: Date = Date()) -> CameraToggleState {
    let state = CameraToggleState(enabled: enabled, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: cameraDir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(in: cameraDir), options: .atomic)
    }
    return state
  }
}

enum CameraHeat {
  static func blob(for presence: CameraPresence?) -> AgentHeatBlob? {
    guard let p = presence, let box = boxRect(p) else { return nil }
    let cx = min(1, max(0, box.x + box.w / 2))
    let cy = min(1, max(0, box.y + box.h / 2))
    let radius = max(0.03, min(0.6, 0.5 * (box.w * box.w + box.h * box.h).squareRoot()))
    let focus = min(1, max(0, p.focus ?? 0))
    return AgentHeatBlob(x: cx, y: cy, radius: radius, power: 0.20 + 0.80 * focus)
  }

  static func boxRect(_ presence: CameraPresence?) -> (x: Double, y: Double, w: Double, h: Double)? {
    guard let p = presence, let b = p.bbox else { return nil }
    let w = min(1, max(0, b.w))
    let h = min(1, max(0, b.h))
    guard w > 0, h > 0 else { return nil }
    let x = min(1, max(0, b.x))
    let yTop = 1 - min(1, max(0, b.y + h))
    return (x, max(0, min(1, yTop)), w, h)
  }

  static func drawBlob(_ blob: AgentHeatBlob, in rect: NSRect, ctx: CGContext) {
    let c = AgentViewLayout.viewPoint(x: blob.x, y: blob.y, in: rect)
    let r = max(10, CGFloat(blob.radius) * rect.width)
    let hot = NSColor(srgbRed: 1.0, green: 0.33, blue: 0.12, alpha: CGFloat(0.55 * blob.power))
    let mid = NSColor(srgbRed: 1.0, green: 0.72, blue: 0.15, alpha: CGFloat(0.28 * blob.power))
    let clear = NSColor(srgbRed: 1.0, green: 0.8, blue: 0.2, alpha: 0.0)
    guard
      let grad = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [hot.cgColor, mid.cgColor, clear.cgColor] as CFArray,
        locations: [0.0, 0.45, 1.0]
      )
    else { return }
    ctx.drawRadialGradient(
      grad, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
  }

  static func drawBox(
    _ presence: CameraPresence?, in rect: NSRect, ctx: CGContext
  ) {
    guard let p = presence, let b = boxRect(p) else { return }
    let focus = min(1, max(0, p.focus ?? 0))
    let tl = AgentViewLayout.viewPoint(x: b.x, y: b.y, in: rect)
    let br = AgentViewLayout.viewPoint(x: b.x + b.w, y: b.y + b.h, in: rect)
    let r = NSRect(x: tl.x, y: br.y, width: br.x - tl.x, height: tl.y - br.y)
    let alpha = CGFloat(0.28 + 0.57 * focus)
    ctx.setStrokeColor(NSColor(srgbRed: 1.0, green: 0.55, blue: 0.20, alpha: alpha).cgColor)
    ctx.setLineWidth(1.2)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil))
    ctx.strokePath()
  }
}

struct CameraSpeakerMark: Equatable {
  let speaker: String
  let box: CameraPresence.Box
}

enum CameraSpeaker {
  static let linger: TimeInterval = 1.5
  static let interimMaxAge: TimeInterval = 12
  static let badgeGlyph: CGFloat = 13
  static let badgeGap: CGFloat = 4
  static let badgePadX: CGFloat = 7
  static let badgeHeight: CGFloat = 19

  static func isNamedSpeaker(_ raw: String?) -> Bool {
    let name = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if name.isEmpty { return false }
    let lower = name.lowercased()
    if lower.hasPrefix("not ") { return false }
    return !["unknown", "mic", "system", "media", "agent", "echo", "unknown speaker"].contains(lower)
  }

  static func speaker(in entries: [TranscriptEntry], now: Date) -> String? {
    var best: (name: String, ended: Date)?
    for e in entries {
      guard e.sourceKind == "microphone", e.echo != true, e.event == nil else { continue }
      guard isNamedSpeaker(e.speaker) else { continue }
      guard let ended = TranscriptFeed.endedInstant(e) else { continue }
      let age = now.timeIntervalSince(ended)
      let liveInterim = e.interim == true && age <= interimMaxAge
      let justSpoke = age >= -1 && age <= linger
      guard liveInterim || justSpoke else { continue }
      if best == nil || ended > best!.ended {
        best = (e.speaker!.trimmingCharacters(in: .whitespacesAndNewlines), ended)
      }
    }
    return best?.name
  }

  static func mark(speaker: String?, presence: CameraPresence?) -> CameraSpeakerMark? {
    guard isNamedSpeaker(speaker), let name = speaker, let p = presence else { return nil }
    let people = p.people ?? []
    if let hit = people.first(where: {
      ($0.name ?? "").caseInsensitiveCompare(name) == .orderedSame
    }), let box = hit.bbox {
      return CameraSpeakerMark(speaker: name, box: box)
    }
    return nil
  }

  static let palette: [NSColor] = [
    NSColor(srgbRed: 1.00, green: 0.72, blue: 0.30, alpha: 1.0),
    NSColor(srgbRed: 0.35, green: 0.85, blue: 0.55, alpha: 1.0),
    NSColor(srgbRed: 0.76, green: 0.62, blue: 1.00, alpha: 1.0),
    NSColor(srgbRed: 1.00, green: 0.56, blue: 0.72, alpha: 1.0),
    NSColor(srgbRed: 0.35, green: 0.85, blue: 0.88, alpha: 1.0),
  ]
  static let paletteNames = ["amber", "green", "violet", "pink", "cyan"]

  static func badgeColor(for speaker: String, look: SkinLook) -> NSColor {
    let name = speaker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if name == "wearer" { return look.accent }
    var h = 0
    for u in name.unicodeScalars { h = (h &* 31 &+ Int(u.value)) % palette.count }
    return palette[h]
  }

  static func topBox(_ box: CameraPresence.Box) -> (x: Double, y: Double, w: Double, h: Double) {
    let w = min(1, max(0, box.w))
    let h = min(1, max(0, box.h))
    let x = min(1, max(0, box.x))
    let yTop = 1 - min(1, max(0, box.y + h))
    return (x, max(0, min(1, yTop)), w, h)
  }

  static func badgeRect(
    box: CameraPresence.Box, label: String, in pictureRect: NSRect, font: NSFont? = nil
  ) -> NSRect {
    let f = font ?? SkysuitFont.monospaced(10, weight: .semibold)
    let text = (label as NSString).size(withAttributes: [.font: f])
    let w = badgePadX + badgeGlyph + badgeGap + text.width + badgePadX
    let h = badgeHeight
    let b = topBox(box)
    let cx = pictureRect.minX + CGFloat(b.x + b.w / 2) * pictureRect.width
    let headTop = pictureRect.maxY - CGFloat(b.y) * pictureRect.height
    var r = NSRect(x: cx - w / 2, y: headTop + 4, width: w, height: h)
    if r.maxY > pictureRect.maxY - 2 { r.origin.y = pictureRect.maxY - 2 - h }
    if r.minY < pictureRect.minY + 2 { r.origin.y = pictureRect.minY + 2 }
    if r.minX < pictureRect.minX + 2 { r.origin.x = pictureRect.minX + 2 }
    if r.maxX > pictureRect.maxX - 2 { r.origin.x = pictureRect.maxX - 2 - w }
    return r
  }

  static func drawBadge(
    _ mark: CameraSpeakerMark, in pictureRect: NSRect, ctx: CGContext, look: SkinLook
  ) {
    let label = mark.speaker as NSString
    let font = SkysuitFont.monospaced(10, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: look.surface]
    let r = badgeRect(box: mark.box, label: mark.speaker, in: pictureRect)
    let pill = CGPath(
      roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)
    ctx.addPath(pill)
    ctx.setFillColor(badgeColor(for: mark.speaker, look: look).withAlphaComponent(0.92).cgColor)
    ctx.fillPath()
    let glyph = NSRect(
      x: r.minX + badgePadX, y: r.midY - badgeGlyph / 2, width: badgeGlyph, height: badgeGlyph)
    TranscriptLayout.drawReplayGlyph(in: ctx, rect: glyph, color: look.surface)
    let textSize = label.size(withAttributes: attrs)
    label.draw(
      at: NSPoint(x: glyph.maxX + badgeGap, y: r.midY - textSize.height / 2),
      withAttributes: attrs)
  }
}

enum CameraViewText {
  static let title = "WEBCAM"
  static let empty = "no camera frame yet"
  static let offNote = "camera off"

  /// The HUD is VIEW ONLY: the webcam
  /// PREFERENCE (`enabled`) and the presence of a frame decide what the panel
  /// says — the suit's mute master no longer turns the HUD off (capture runs off
  /// the preference, so a muted suit still has a frame to show).
  static func header(
    frameAt: Date?, hasFrame: Bool, now: Date, showsDepth: Bool = false,
    enabled: Bool = true
  ) -> String {
    guard enabled else { return "\(title) · \(offNote)" }
    guard hasFrame, let frameAt else { return "\(title) · \(empty)" }
    let base = "\(title) · live · \(AgentViewText.age(now.timeIntervalSince(frameAt)))"
    return showsDepth ? base + " · depth map" : base
  }

  static func enabledToggleLabel(enabled: Bool) -> String {
    enabled ? "webcam on" : "webcam off"
  }

  static func depthToggleLabel(showsDepth: Bool) -> String {
    showsDepth ? "depth on" : "depth off"
  }
}

final class CameraViewView: NSView {
  var look = SkinLook(skin: nil)
  var picture: CGImage?
  var pictureAt: Date?
  var presence: CameraPresence?
  var depth: CGImage?
  var showsDepth = true
  var onToggleDepth: (() -> Void)?
  var enabled = true {
    didSet { needsDisplay = true }
  }
  var onToggleEnabled: (() -> Void)?
  var speaking: String?
  var muted = false
  var now = Date()
  var aspect: CGFloat = CameraViewLayout.defaultAspect {
    didSet { needsDisplay = true }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }

    let panelPath = CGPath(
      roundedRect: bounds, cornerWidth: AgentViewLayout.cornerRadius,
      cornerHeight: AgentViewLayout.cornerRadius, transform: nil)
    ctx.setFillColor(look.surface.cgColor)
    ctx.addPath(panelPath)
    ctx.fillPath()
    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(panelPath)
    ctx.strokePath()

    let header = CameraViewText.header(
      frameAt: pictureAt, hasFrame: picture != nil, now: now, showsDepth: showsDepth,
      enabled: enabled)
    let font = SkysuitFont.monospaced(10, weight: .semibold)
    let regular = SkysuitFont.monospaced(10, weight: .regular)
    let headerRect = NSRect(
      x: bounds.minX + AgentViewLayout.padding + 2,
      y: bounds.maxY - AgentViewLayout.headerHeight,
      width: bounds.width - AgentViewLayout.padding * 2 - 4,
      height: AgentViewLayout.headerHeight
    )
    let titleText = CameraViewText.title
    let rest = header.hasPrefix(titleText + " · ") ? String(header.dropFirst(titleText.count + 3)) : header
    (titleText as NSString).draw(
      at: NSPoint(x: headerRect.minX, y: headerRect.minY + 4),
      withAttributes: [.font: font, .foregroundColor: look.accent]
    )
    let restPara = NSMutableParagraphStyle()
    restPara.alignment = .right
    (rest as NSString).draw(
      in: NSRect(x: headerRect.minX, y: headerRect.minY + 4, width: headerRect.width, height: 13),
      withAttributes: [.font: regular, .foregroundColor: look.inkDim, .paragraphStyle: restPara]
    )

    let rect = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    let picPath = CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil)
    ctx.saveGState()
    ctx.addPath(picPath)
    ctx.clip()
    ctx.setFillColor(look.surface.cgColor)
    ctx.fill(rect)
    if let picture, enabled {
      AgentViewView.drawShot(picture, in: rect, ctx: ctx)
      if showsDepth, let depth {
        ctx.saveGState()
        ctx.setAlpha(0.92)
        AgentViewView.drawShot(depth, in: rect, ctx: ctx)
        ctx.restoreGState()
        CameraHeat.drawBox(presence, in: rect, ctx: ctx)
      } else if let blob = CameraHeat.blob(for: presence) {
        CameraHeat.drawBlob(blob, in: rect, ctx: ctx)
        CameraHeat.drawBox(presence, in: rect, ctx: ctx)
      }
    }
    ctx.restoreGState()

    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(picPath)
    ctx.strokePath()

    if picture != nil,
      let mark = CameraSpeaker.mark(speaker: speaking, presence: presence)
    {
      CameraSpeaker.drawBadge(mark, in: rect, ctx: ctx, look: look)
    }

    let enableRect = CameraViewLayout.enabledToggleRect(in: bounds, aspect: aspect)
    let enablePill = CGPath(
      roundedRect: enableRect, cornerWidth: enableRect.height / 2,
      cornerHeight: enableRect.height / 2, transform: nil)
    ctx.addPath(enablePill)
    ctx.setFillColor(
      (enabled ? look.accent.withAlphaComponent(0.88) : look.surface.withAlphaComponent(0.82))
        .cgColor)
    ctx.fillPath()
    ctx.addPath(enablePill)
    ctx.setStrokeColor((enabled ? look.accent : look.inkDim.withAlphaComponent(0.7)).cgColor)
    ctx.setLineWidth(1)
    ctx.strokePath()
    let enableLabel = CameraViewText.enabledToggleLabel(enabled: enabled) as NSString
    let enableAttrs: [NSAttributedString.Key: Any] = [
      .font: SkysuitFont.monospaced(9, weight: .semibold),
      .foregroundColor: enabled ? look.surface : look.inkDim,
    ]
    let enableSize = enableLabel.size(withAttributes: enableAttrs)
    enableLabel.draw(
      at: NSPoint(
        x: enableRect.midX - enableSize.width / 2, y: enableRect.midY - enableSize.height / 2),
      withAttributes: enableAttrs)

    let toggleRect = CameraViewLayout.depthToggleRect(in: bounds, aspect: aspect)
    let pill = CGPath(
      roundedRect: toggleRect, cornerWidth: toggleRect.height / 2,
      cornerHeight: toggleRect.height / 2, transform: nil)
    ctx.addPath(pill)
    ctx.setFillColor(
      (showsDepth ? look.accent.withAlphaComponent(0.88) : look.surface.withAlphaComponent(0.82)).cgColor)
    ctx.fillPath()
    ctx.addPath(pill)
    ctx.setStrokeColor((showsDepth ? look.accent : look.inkDim.withAlphaComponent(0.7)).cgColor)
    ctx.setLineWidth(1)
    ctx.strokePath()
    let pillLabel = CameraViewText.depthToggleLabel(showsDepth: showsDepth) as NSString
    let pillAttrs: [NSAttributedString.Key: Any] = [
      .font: SkysuitFont.monospaced(9, weight: .semibold),
      .foregroundColor: showsDepth ? look.surface : look.inkDim,
    ]
    let pillSize = pillLabel.size(withAttributes: pillAttrs)
    pillLabel.draw(
      at: NSPoint(
        x: toggleRect.midX - pillSize.width / 2, y: toggleRect.midY - pillSize.height / 2),
      withAttributes: pillAttrs)

    if !enabled || picture == nil {
      let note = (enabled ? CameraViewText.empty : CameraViewText.offNote) as NSString
      let attrs: [NSAttributedString.Key: Any] = [
        .font: regular, .foregroundColor: look.inkDim,
      ]
      let size = note.size(withAttributes: attrs)
      note.draw(
        at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
        withAttributes: attrs
      )
    }
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    if CameraViewLayout.enabledToggleRect(in: bounds, aspect: aspect).contains(p) {
      onToggleEnabled?()
      return
    }
    if CameraViewLayout.depthToggleRect(in: bounds, aspect: aspect).contains(p) {
      onToggleDepth?()
      return
    }
    super.mouseDown(with: event)
  }

  override func resetCursorRects() {
    addCursorRect(
      CameraViewLayout.enabledToggleRect(in: bounds, aspect: aspect), cursor: .pointingHand)
    addCursorRect(
      CameraViewLayout.depthToggleRect(in: bounds, aspect: aspect), cursor: .pointingHand)
  }
}

enum CameraViewLayout {
  static let defaultAspect: CGFloat = 9.0 / 16.0
  static let depthToggleSize = NSSize(width: 64, height: 20)
  static let depthToggleInset: CGFloat = 8

  static func depthToggleRect(in bounds: NSRect, aspect: CGFloat) -> NSRect {
    let pic = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    return NSRect(
      x: pic.maxX - depthToggleSize.width - depthToggleInset,
      y: pic.maxY - depthToggleSize.height - depthToggleInset,
      width: depthToggleSize.width, height: depthToggleSize.height)
  }

  static let enabledToggleSize = NSSize(width: 74, height: 20)
  static let enabledToggleInset: CGFloat = 8

  static func enabledToggleRect(in bounds: NSRect, aspect: CGFloat) -> NSRect {
    let pic = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    return NSRect(
      x: pic.minX + enabledToggleInset,
      y: pic.maxY - enabledToggleSize.height - enabledToggleInset,
      width: enabledToggleSize.width, height: enabledToggleSize.height)
  }
}

final class CameraViewPanel: NSObject, NSWindowDelegate, AgentViewPanelHost {
  private let panel: NSPanel
  private let view: CameraViewView
  private let handle: AgentResizeHandle
  private(set) var depthReading: CameraDepth?
  let root: URL
  var onToggleDepth: (() -> Void)?
  var onToggleEnabled: (() -> Void)?

  init(root: URL) {
    self.root = root
    let dir = AgentStatusFile.dataDir(root: root)
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let aspect = CameraViewLayout.defaultAspect
    let frame: NSRect
    if let saved = AgentViewFrame.read(dir: dir, fileName: AgentViewFrame.cameraFileName) {
      let size = AgentViewLayout.sizedForAspect(width: saved.width, aspect: aspect)
      frame = AgentViewLayout.clamp(
        NSRect(
          x: saved.maxX - size.width, y: saved.maxY - size.height,
          width: size.width, height: size.height),
        aspect: aspect, to: vis)
    } else {
      let size = AgentViewLayout.sizedForAspect(width: AgentViewLayout.defaultWidth, aspect: aspect)
      frame = NSRect(
        origin: AgentViewLayout.defaultCameraOrigin(size: size, screen: screen), size: size)
    }

    let panel = NSPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel, .resizable],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = false
    panel.isMovableByWindowBackground = true
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    panel.acceptsMouseMovedEvents = false

    let view = CameraViewView(frame: NSRect(origin: .zero, size: frame.size))
    view.autoresizingMask = [.width, .height]

    let h = AgentViewLayout.handleSize
    let handle = AgentResizeHandle(
      frame: NSRect(x: frame.width - h, y: 0, width: h, height: h))
    handle.autoresizingMask = [.minXMargin, .maxYMargin]

    view.addSubview(handle)
    panel.contentView = view

    self.panel = panel
    self.view = view
    self.handle = handle
    super.init()
    view.onToggleDepth = { [weak self] in self?.onToggleDepth?() }
    view.onToggleEnabled = { [weak self] in self?.onToggleEnabled?() }
    handle.panel = panel
    handle.owner = self
    panel.delegate = self

    NotificationCenter.default.addObserver(
      self, selector: #selector(windowMoved(_:)), name: NSWindow.didMoveNotification, object: panel)
    NotificationCenter.default.addObserver(
      self, selector: #selector(windowResized(_:)), name: NSWindow.didResizeNotification, object: panel)
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
  var windowNumber: Int { panel.windowNumber }
  var aspect: CGFloat { view.aspect }
  private var snappedAspect: CGFloat?

  func show() {
    panel.orderFrontRegardless()
    WebcamGate.shared.set(true)
    PanelVisibility.write(
      in: AgentStatusFile.dataDir(root: root), visible: true,
      fileName: PanelVisibility.cameraViewFileName)
  }

  func hide() {
    panel.orderOut(nil)
    WebcamGate.shared.set(false)
    PanelVisibility.write(
      in: AgentStatusFile.dataDir(root: root), visible: false,
      fileName: PanelVisibility.cameraViewFileName)
  }

  func setEnabled(_ on: Bool) {
    view.enabled = on
    view.needsDisplay = true
  }

  var enabled: Bool { view.enabled }

  func toggle() -> Bool {
    if isVisible {
      hide()
      return false
    }
    show()
    return true
  }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
    handle.look = look
    handle.needsDisplay = true
  }

  func setMuted(_ muted: Bool) {
    view.muted = muted
    view.needsDisplay = true
  }

  func renderDepth(depth: CGImage?, depthAt: Date?, reading: CameraDepth?) {
    view.depth = depth
    self.depthReading = reading
    view.needsDisplay = true
  }

  func setShowsDepth(_ on: Bool) {
    view.showsDepth = on
    view.needsDisplay = true
  }

  var showsDepth: Bool { view.showsDepth }

  func render(frame: CGImage?, frameAt: Date?, presence: CameraPresence?) {
    view.picture = frame
    view.pictureAt = frameAt
    view.presence = presence
    if let frame {
      let a = CGFloat(frame.height) / CGFloat(max(1, frame.width))
      if abs(a - view.aspect) > 0.005 { view.aspect = a }
      if snappedAspect != view.aspect {
        snappedAspect = view.aspect
        snapToImageAspect()
      }
    }
    view.needsDisplay = true
  }

  var transcriptDir: URL {
    AgentStatusFile.dataDir(root: root).appendingPathComponent("transcript", isDirectory: true)
  }

  func tick(now: Date) {
    view.now = now
    let entries = (try? TranscriptFeed.read(dir: transcriptDir)) ?? []
    let speaker = CameraSpeaker.speaker(in: entries, now: now)
    if speaker != view.speaking { view.speaking = speaker }
    view.needsDisplay = true
  }

  private func snapToImageAspect() {
    let f = panel.frame
    let size = AgentViewLayout.sizedForAspect(width: f.width, aspect: view.aspect)
    guard abs(size.height - f.height) > 0.5 || abs(size.width - f.width) > 0.5 else { return }
    let candidate = NSRect(
      x: f.maxX - size.width, y: f.maxY - size.height, width: size.width, height: size.height)
    let screen = NSScreen.main ?? NSScreen.screens[0]
    panel.setFrame(
      AgentViewLayout.clamp(candidate, aspect: view.aspect, to: screen.visibleFrame), display: true)
    frameChanged(save: true)
  }

  func frameChanged(save: Bool = false) {
    view.needsDisplay = true
    if save {
      let dir = AgentStatusFile.dataDir(root: root)
      let screen = NSScreen.main ?? NSScreen.screens[0]
      let clamped = AgentViewLayout.clamp(panel.frame, aspect: view.aspect, to: screen.visibleFrame)
      if clamped != panel.frame { panel.setFrame(clamped, display: true) }
      AgentViewFrame.write(
        panel.frame, dir: dir, fileName: AgentViewFrame.cameraFileName)
    }
  }

  @objc private func windowMoved(_ notification: Notification) {
    frameChanged(save: true)
  }

  @objc private func windowResized(_ notification: Notification) {
    frameChanged(save: true)
  }

  func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
    let screen = sender.screen ?? NSScreen.main ?? NSScreen.screens[0]
    let size = AgentViewLayout.sizedForAspect(width: frameSize.width, aspect: view.aspect)
    return AgentViewLayout.clamp(
      NSRect(
        x: sender.frame.maxX - size.width, y: sender.frame.maxY - size.height,
        width: size.width, height: size.height),
      aspect: view.aspect, to: screen.visibleFrame).size
  }
}

final class CameraViewController {
  let root: URL
  private let log: (String) -> Void
  private var watcher: FSWatcher?
  private var lastSig = ""
  private var lastDepthSig = ""
  private(set) var frame: CGImage?
  private(set) var frameAt: Date?
  private(set) var presence: CameraPresence?
  private(set) var depth: CGImage?
  private(set) var depthAt: Date?
  private(set) var depthReading: CameraDepth?
  var onChange: ((CGImage?, Date?, CameraPresence?) -> Void)?
  var onDepth: ((CGImage?, Date?, CameraDepth?) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }
  var cameraDir: URL { dir.appendingPathComponent("camera", isDirectory: true) }

  static func frameURL(in cameraDir: URL) -> URL { cameraDir.appendingPathComponent("latest.png") }

  static func signature(_ url: URL) -> (String, Date?) {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
      let size = attrs[.size] as? NSNumber,
      let mtime = attrs[.modificationDate] as? Date
    else { return ("", nil) }
    return ("\(size)·\(Int(mtime.timeIntervalSince1970 * 1000))", mtime)
  }

  static func loadImage(_ url: URL) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
  }

  func reload() {
    var changed = false
    let nextPresence = CameraPresence.read(cameraDir: cameraDir)
    if nextPresence != presence {
      presence = nextPresence
      changed = true
    }
    let url = CameraViewController.frameURL(in: cameraDir)
    let (sig, mtime) = CameraViewController.signature(url)
    if !sig.isEmpty, sig != lastSig {
      lastSig = sig
      if let img = CameraViewController.loadImage(url) {
        frame = img
        frameAt = mtime
        changed = true
      } else {
        log("webcam: cannot read latest.png")
      }
    }
    var depthChanged = false
    let nextDepth = CameraDepth.read(cameraDir: cameraDir)
    if nextDepth != depthReading {
      depthReading = nextDepth
      depthChanged = true
    }
    let durl = CameraDepth.imagePath(in: cameraDir)
    let (dsig, dmtime) = CameraViewController.signature(durl)
    if !dsig.isEmpty, dsig != lastDepthSig {
      lastDepthSig = dsig
      if let img = CameraViewController.loadImage(durl) {
        depth = img
        depthAt = dmtime
        depthChanged = true
      } else {
        log("webcam: cannot read depth.png")
      }
    }

    guard changed || depthChanged else { return }
    if Thread.isMainThread {
      if changed { onChange?(frame, frameAt, presence) }
      if depthChanged { onDepth?(depth, depthAt, depthReading) }
    } else {
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        if changed { self.onChange?(self.frame, self.frameAt, self.presence) }
        if depthChanged { self.onDepth?(self.depth, self.depthAt, self.depthReading) }
      }
    }
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: cameraDir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [cameraDir.path]) { [weak self] in self?.reload() }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}

enum CameraViewCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--webcam") else { return nil }
    let root = SkysuitPaths.root()
    let dir = AgentStatusFile.dataDir(root: root)
    let cam = dir.appendingPathComponent("camera", isDirectory: true)
    let url = CameraViewController.frameURL(in: cam)
    let (sig, mtime) = CameraViewController.signature(url)
    print(CameraViewText.header(frameAt: mtime, hasFrame: !sig.isEmpty, now: Date()))
    if let p = CameraPresence.read(cameraDir: cam) {
      let kind = p.object ?? "none"
      let box =
        p.bbox.map { String(format: "x=%.2f y=%.2f %.2fx%.2f", $0.x, $0.y, $0.w, $0.h) } ?? "—"
      print(String(format: "camera focus: %.2f (%@) · box %@", p.focus ?? 0, kind, box))
      if let blob = CameraHeat.blob(for: p) {
        print(String(format: "focus heat: x=%.2f y=%.2f r=%.2f power=%.2f", blob.x, blob.y, blob.radius, blob.power))
      }
      if let b = CameraHeat.boxRect(p) {
        print(String(format: "focus box: x=%.2f y=%.2f %.2fx%.2f (top-left)", b.x, b.y, b.w, b.h))
      }
      let entries =
        (try? TranscriptFeed.read(dir: dir.appendingPathComponent("transcript", isDirectory: true)))
        ?? []
      if let sp = CameraSpeaker.speaker(in: entries, now: Date()) {
        let where_ = CameraSpeaker.mark(speaker: sp, presence: p) != nil ? "over face" : "no matching face"
        print("speaker: \(sp) · badge \(where_)")
      } else {
        print("speaker: —")
      }
    } else {
      print("camera focus: —")
    }
    if let d = CameraDepth.read(cameraDir: cam) {
      let box = d.box.map { String(format: "%.2f", $0) } ?? "—"
      let (dsig, _) = CameraViewController.signature(CameraDepth.imagePath(in: cam))
      print(
        String(
          format: "camera depth: mean %.2f · centre %.2f · box %@ · %dx%d",
          d.mean ?? 0, d.center ?? 0, box, d.width ?? 0, d.height ?? 0))
      print(
        "depth map: \(dsig.isEmpty ? "none" : CameraDepth.imageName) · near=warm far=cool · overlay \((CameraDepthView.read(in: cam)?.showsDepth ?? true) ? "on" : "off")")
    } else {
      print("camera depth: —")
    }
    return 0
  }
}
