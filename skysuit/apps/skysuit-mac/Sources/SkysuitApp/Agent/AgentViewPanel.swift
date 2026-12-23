import AppKit
import ImageIO

struct AgentFocusPoint: Codable, Equatable {
  let at: String
  let x: Double
  let y: Double
  let w: Double?
  let source: String?
  let note: String?
}

enum AgentFocusFeed {
  static let fileName = "focus.jsonl"
  static let limit = 400
  static let maxAge: TimeInterval = 120
  static let halfLife: TimeInterval = 25

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL) -> [AgentFocusPoint] {
    guard let text = try? String(contentsOf: path(in: dir), encoding: .utf8) else { return [] }
    let decoder = JSONDecoder()
    return text.split(separator: "\n").compactMap { line in
      try? decoder.decode(AgentFocusPoint.self, from: Data(line.utf8))
    }
  }

  @discardableResult
  static func append(_ point: AgentFocusPoint, dir: URL) -> [AgentFocusPoint] {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var points = read(dir: dir)
    points.append(point)
    if points.count > limit { points = Array(points.suffix(limit)) }
    let encoder = JSONEncoder()
    var body = ""
    for p in points {
      guard let d = try? encoder.encode(p) else { continue }
      body += String(decoding: d, as: UTF8.self) + "\n"
    }
    try? body.write(to: path(in: dir), atomically: true, encoding: .utf8)
    return points
  }

  static func signature(dir: URL) -> String {
    let p = path(in: dir)
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: p.path),
      let size = attrs[.size] as? NSNumber,
      let mtime = attrs[.modificationDate] as? Date
    else { return "" }
    return "\(size)·\(Int(mtime.timeIntervalSince1970 * 1000))"
  }
}

struct AgentHeatBlob: Equatable {
  let x: Double
  let y: Double
  let radius: Double
  let power: Double
}

enum AgentHeat {
  static func blobs(
    _ points: [AgentFocusPoint],
    now: Date,
    halfLife: Double = AgentFocusFeed.halfLife,
    maxAge: Double = AgentFocusFeed.maxAge
  ) -> [AgentHeatBlob] {
    guard halfLife > 0 else { return [] }
    var out: [AgentHeatBlob] = []
    for p in points {
      guard let t = TranscriptFeed.instant(p.at) else { continue }
      let age = now.timeIntervalSince(t)
      guard age >= -1, age <= maxAge else { continue }
      let clampedAge = max(0, age)
      let w = (p.w ?? 1) * pow(0.5, clampedAge / halfLife)
      let power = min(1.0, max(0.0, w))
      guard power >= 0.02 else { continue }
      let radius = 0.045 + 0.045 * power
      out.append(
        AgentHeatBlob(
          x: min(1, max(0, p.x)), y: min(1, max(0, p.y)),
          radius: radius, power: power
        )
      )
    }
    return out
  }
}

struct AgentCursor: Equatable {
  let x: Double
  let y: Double
}

enum AgentCursorTracker {
  static func point(mouse: NSPoint, screenFrame: NSRect) -> AgentCursor? {
    guard screenFrame.width > 0, screenFrame.height > 0 else { return nil }
    guard screenFrame.contains(mouse) else { return nil }
    let x = (mouse.x - screenFrame.minX) / screenFrame.width
    let y = (screenFrame.maxY - mouse.y) / screenFrame.height
    return AgentCursor(
      x: min(1, max(0, Double(x))), y: min(1, max(0, Double(y))))
  }

  static func draw(_ cursor: AgentCursor, in rect: NSRect, ctx: CGContext) {
    let p = AgentViewLayout.viewPoint(x: cursor.x, y: cursor.y, in: rect)
    let k = max(0.7, min(1.6, rect.width / 260))
    let pts: [CGPoint] = [
      CGPoint(x: p.x, y: p.y),
      CGPoint(x: p.x, y: p.y - 14 * k),
      CGPoint(x: p.x + 3.4 * k, y: p.y - 10.6 * k),
      CGPoint(x: p.x + 6.0 * k, y: p.y - 15.6 * k),
      CGPoint(x: p.x + 8.0 * k, y: p.y - 14.7 * k),
      CGPoint(x: p.x + 5.4 * k, y: p.y - 9.7 * k),
      CGPoint(x: p.x + 9.8 * k, y: p.y - 9.7 * k),
    ]
    let path = CGMutablePath()
    path.move(to: pts[0])
    for pt in pts.dropFirst() { path.addLine(to: pt) }
    path.closeSubpath()
    ctx.setFillColor(NSColor(white: 0.05, alpha: 0.92).cgColor)
    ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.95).cgColor)
    ctx.setLineWidth(1.2)
    ctx.setLineJoin(.round)
    ctx.addPath(path)
    ctx.drawPath(using: .fillStroke)
  }
}

enum AgentViewText {
  static let title = "WHAT I SEE"
  static let empty = "waiting for screen"
  static let offNote = "vision off"

  static func visionToggleLabel(enabled: Bool) -> String {
    enabled ? "vision on" : "vision off"
  }

  static func clock(_ iso: String?) -> String {
    guard let iso else { return "—" }
    let tail = iso.split(separator: "T").last.map(String.init) ?? iso
    let parts = tail.split(separator: ".")
    guard let first = parts.first else { return tail }
    return first.hasSuffix("Z") ? String(first) : String(first) + "Z"
  }

  static func age(_ seconds: Double?) -> String {
    guard let s = seconds, s.isFinite, s >= 0 else { return "—" }
    if s < 1 { return "just now" }
    if s < 60 { return "\(Int(s)) s ago" }
    if s < 3600 { return "\(Int(s / 60)) m ago" }
    if s < 86_400 { return "\(Int(s / 3600)) h ago" }
    return "\(Int(s / 86_400)) d ago"
  }

  static func liveHeader(at: Date?, now: Date, enabled: Bool = true) -> String {
    guard enabled else { return "\(title) · \(offNote)" }
    guard let at else { return "\(title) · \(empty)" }
    return "\(title) · live · \(age(now.timeIntervalSince(at)))"
  }

  static func lines(
    live: ScreenLiveStatus?, blobs: [AgentHeatBlob], frame: NSRect?, now: Date
  ) -> [String] {
    var out: [String] = []
    if let live, live.ok, let at = live.instant {
      out.append(
        "agentview: live screen \(live.width)x\(live.height) · \(age(now.timeIntervalSince(at))) · \(blobs.count) focus blob(s)"
      )
    } else if let live, let err = live.error, !err.isEmpty {
      out.append("agentview: live screen unavailable — \(err) · \(blobs.count) focus blob(s)")
    } else {
      out.append("agentview: no live screen yet · \(blobs.count) focus blob(s)")
    }
    if let frame {
      out.append(
        String(
          format: "frame: x=%.0f y=%.0f %.0fx%.0f",
          frame.minX, frame.minY, frame.width, frame.height
        )
      )
    }
    return out
  }
}

struct AgentViewFrame: Codable, Equatable {
  let x: Double
  let y: Double
  let width: Double
  let height: Double

  static let fileName = "agentview.json"
  static let cameraFileName = "cameraview.json"

  static func path(in dir: URL, fileName: String = AgentViewFrame.fileName) -> URL {
    dir.appendingPathComponent(fileName)
  }

  static func read(dir: URL, fileName: String = AgentViewFrame.fileName) -> NSRect? {
    guard let data = try? Data(contentsOf: path(in: dir, fileName: fileName)),
      let f = try? JSONDecoder().decode(AgentViewFrame.self, from: data),
      f.width >= Double(AgentViewLayout.minSize.width),
      f.height >= Double(AgentViewLayout.minSize.height)
    else { return nil }
    return NSRect(x: f.x, y: f.y, width: f.width, height: f.height)
  }

  static func write(_ rect: NSRect, dir: URL, fileName: String = AgentViewFrame.fileName) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let f = AgentViewFrame(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    guard let data = try? JSONEncoder().encode(f) else { return }
    try? data.write(to: path(in: dir, fileName: fileName), options: .atomic)
  }
}

struct PanelVisibility: Codable, Equatable {
  let visible: Bool
  let at: String?

  static let agentViewFileName = "agentview-visible.json"
  static let cameraViewFileName = "cameraview-visible.json"
  static let timingsFileName = "timings-visible.json"
  static let workbarFileName = "workbar-visible.json"
  static let workboardFileName = "workboard-visible.json"

  static func path(in dir: URL, fileName: String) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL, fileName: String) -> PanelVisibility? {
    guard let data = try? Data(contentsOf: path(in: dir, fileName: fileName)) else { return nil }
    return try? JSONDecoder().decode(PanelVisibility.self, from: data)
  }

  @discardableResult
  static func write(in dir: URL, visible: Bool, fileName: String, now: Date = Date())
    -> PanelVisibility
  {
    let state = PanelVisibility(visible: visible, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(in: dir, fileName: fileName), options: .atomic)
    }
    return state
  }
}

struct VisionToggleState: Codable, Equatable {
  let enabled: Bool
  let at: String?

  static let fileName = "vision.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> VisionToggleState? {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return nil }
    return try? JSONDecoder().decode(VisionToggleState.self, from: data)
  }

  @discardableResult
  static func write(in dir: URL, enabled: Bool, now: Date = Date()) -> VisionToggleState {
    let state = VisionToggleState(enabled: enabled, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
    return state
  }
}

enum AgentViewLayout {
  static let headerHeight: CGFloat = 20
  static let padding: CGFloat = 5
  static let margin: CGFloat = 16
  static let defaultWidth: CGFloat = 320
  static let defaultAspect: CGFloat = 1169.0 / 1800.0
  static let minSize = NSSize(width: 160, height: 110)
  static let handleSize: CGFloat = 22
  static let cornerRadius: CGFloat = 12
  static let visionToggleSize = NSSize(width: 70, height: 20)
  static let visionToggleInset: CGFloat = 8

  static func visionToggleRect(in bounds: NSRect, aspect: CGFloat) -> NSRect {
    let pic = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    return NSRect(
      x: pic.maxX - visionToggleSize.width - visionToggleInset,
      y: pic.maxY - visionToggleSize.height - visionToggleInset,
      width: visionToggleSize.width, height: visionToggleSize.height)
  }

  static func defaultSize(aspect: CGFloat = defaultAspect) -> NSSize {
    let innerW = defaultWidth - padding * 2
    let h = headerHeight + padding + innerW * max(aspect, 0.2) + padding
    return NSSize(width: defaultWidth, height: h)
  }

  static func height(forWidth width: CGFloat, aspect: CGFloat) -> CGFloat {
    let innerW = max(1, width - padding * 2)
    return headerHeight + padding + innerW * max(0.05, aspect) + padding
  }

  static func width(forHeight height: CGFloat, aspect: CGFloat) -> CGFloat {
    let innerH = max(1, height - headerHeight - padding * 2)
    return innerH / max(0.05, aspect) + padding * 2
  }

  static func sizedForAspect(width: CGFloat, aspect: CGFloat) -> NSSize {
    var w = max(minSize.width, width)
    var h = Self.height(forWidth: w, aspect: aspect)
    if h < minSize.height {
      h = minSize.height
      w = max(minSize.width, Self.width(forHeight: h, aspect: aspect))
    }
    return NSSize(width: w, height: h)
  }

  static func resizedSize(
    start: NSSize, dx: CGFloat, dy: CGFloat, aspect: CGFloat
  ) -> NSSize {
    if abs(dx) >= abs(dy) {
      return sizedForAspect(width: start.width + dx, aspect: aspect)
    }
    return sizedForAspect(width: Self.width(forHeight: start.height + dy, aspect: aspect), aspect: aspect)
  }

  static func defaultOrigin(size: NSSize, screen: NSScreen) -> NSPoint {
    let vis = screen.visibleFrame
    return NSPoint(x: vis.maxX - size.width - margin, y: vis.maxY - size.height - margin)
  }

  static func defaultCameraOrigin(size: NSSize, screen: NSScreen) -> NSPoint {
    let vis = screen.visibleFrame
    return NSPoint(x: vis.maxX - size.width - margin, y: vis.minY + margin)
  }

  static func imageRect(in bounds: NSRect, aspect: CGFloat) -> NSRect {
    let area = NSRect(
      x: bounds.minX + padding,
      y: bounds.minY + padding,
      width: max(1, bounds.width - padding * 2),
      height: max(1, bounds.height - headerHeight - padding)
    )
    let a = max(0.05, aspect)
    var w = area.width
    var h = w * a
    if h > area.height {
      h = area.height
      w = h / a
    }
    return NSRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
  }

  static func viewPoint(x: Double, y: Double, in imageRect: NSRect) -> CGPoint {
    CGPoint(
      x: imageRect.minX + CGFloat(x) * imageRect.width,
      y: imageRect.maxY - CGFloat(y) * imageRect.height
    )
  }

  static func clamp(_ frame: NSRect, aspect: CGFloat, to visible: NSRect) -> NSRect {
    let a = max(0.05, aspect)
    var w = max(minSize.width, frame.width)
    var h = Self.height(forWidth: w, aspect: a)
    if h < minSize.height { h = minSize.height; w = Self.width(forHeight: h, aspect: a) }
    if w > visible.width || h > visible.height {
      let s = min(visible.width / w, visible.height / h)
      w *= s
    }
    let size = sizedForAspect(width: w, aspect: a)
    var x = frame.maxX - size.width
    var y = frame.maxY - size.height
    if !x.isFinite { x = visible.minX }
    if !y.isFinite { y = visible.minY }
    x = min(max(x, visible.minX), max(visible.minX, visible.maxX - size.width))
    y = min(max(y, visible.minY), max(visible.minY, visible.maxY - size.height))
    return NSRect(x: x, y: y, width: size.width, height: size.height)
  }

  static func clamp(_ frame: NSRect, to visible: NSRect) -> NSRect {
    var w = max(minSize.width, min(frame.width, visible.width))
    var h = max(minSize.height, min(frame.height, visible.height))
    var x = min(max(frame.minX, visible.minX), visible.maxX - w)
    var y = min(max(frame.minY, visible.minY), visible.maxY - h)
    if !x.isFinite { x = visible.minX }
    if !y.isFinite { y = visible.minY }
    w = max(minSize.width, w)
    h = max(minSize.height, h)
    return NSRect(x: x, y: y, width: w, height: h)
  }
}

final class AgentViewView: NSView {
  var look = SkinLook(skin: nil)
  var shot: CGImage?
  var shotAt: Date?
  var blobs: [AgentHeatBlob] = []
  var cursor: AgentCursor?
  var now = Date()
  var visionEnabled = true {
    didSet { needsDisplay = true }
  }
  var onToggleVision: (() -> Void)?
  var aspect: CGFloat = AgentViewLayout.defaultAspect {
    didSet { needsDisplay = true }
  }

  static func drawShot(_ shot: CGImage, in rect: NSRect, ctx: CGContext) {
    ctx.draw(shot, in: rect)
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

    let header = AgentViewText.liveHeader(at: shotAt, now: now, enabled: visionEnabled)
    let font = SkysuitFont.monospaced(10, weight: .semibold)
    let regular = SkysuitFont.monospaced(10, weight: .regular)
    let headerRect = NSRect(
      x: bounds.minX + AgentViewLayout.padding + 2,
      y: bounds.maxY - AgentViewLayout.headerHeight,
      width: bounds.width - AgentViewLayout.padding * 2 - 4,
      height: AgentViewLayout.headerHeight
    )
    let titleText = AgentViewText.title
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

    if let shot, visionEnabled {
      AgentViewView.drawShot(shot, in: rect, ctx: ctx)

      for blob in blobs {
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
        else { continue }
        ctx.drawRadialGradient(
          grad, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: []
        )
      }

      if let cursor {
        AgentCursorTracker.draw(cursor, in: rect, ctx: ctx)
      }
    }
    ctx.restoreGState()

    ctx.setStrokeColor(look.accentSoft.cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(picPath)
    ctx.strokePath()

    let toggleRect = AgentViewLayout.visionToggleRect(in: bounds, aspect: aspect)
    let pill = CGPath(
      roundedRect: toggleRect, cornerWidth: toggleRect.height / 2,
      cornerHeight: toggleRect.height / 2, transform: nil)
    ctx.addPath(pill)
    ctx.setFillColor(
      (visionEnabled ? look.accent.withAlphaComponent(0.88) : look.surface.withAlphaComponent(0.82))
        .cgColor)
    ctx.fillPath()
    ctx.addPath(pill)
    ctx.setStrokeColor((visionEnabled ? look.accent : look.inkDim.withAlphaComponent(0.7)).cgColor)
    ctx.setLineWidth(1)
    ctx.strokePath()
    let pillLabel = AgentViewText.visionToggleLabel(enabled: visionEnabled) as NSString
    let pillAttrs: [NSAttributedString.Key: Any] = [
      .font: SkysuitFont.monospaced(9, weight: .semibold),
      .foregroundColor: visionEnabled ? look.surface : look.inkDim,
    ]
    let pillSize = pillLabel.size(withAttributes: pillAttrs)
    pillLabel.draw(
      at: NSPoint(
        x: toggleRect.midX - pillSize.width / 2, y: toggleRect.midY - pillSize.height / 2),
      withAttributes: pillAttrs)

    if shot == nil || !visionEnabled {
      let note = (visionEnabled ? AgentViewText.empty : AgentViewText.offNote) as NSString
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
    if AgentViewLayout.visionToggleRect(in: bounds, aspect: aspect).contains(p) {
      onToggleVision?()
      return
    }
    super.mouseDown(with: event)
  }

  override func resetCursorRects() {
    addCursorRect(
      AgentViewLayout.visionToggleRect(in: bounds, aspect: aspect), cursor: .pointingHand)
  }
}

protocol AgentViewPanelHost: AnyObject {
  var aspect: CGFloat { get }
  func frameChanged(save: Bool)
}

final class AgentResizeHandle: NSView {
  weak var panel: NSPanel?
  weak var owner: AgentViewPanelHost?
  var look = SkinLook(skin: nil)
  private var startFrame: NSRect = .zero
  private var startMouse: NSPoint = .zero

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.setStrokeColor(look.inkDim.withAlphaComponent(0.6).cgColor)
    ctx.setLineWidth(1.2)
    for i in 0..<3 {
      let o = CGFloat(5 + i * 4)
      ctx.move(to: CGPoint(x: bounds.maxX - o, y: bounds.minY + 4))
      ctx.addLine(to: CGPoint(x: bounds.maxX - 4, y: bounds.minY + o))
      ctx.strokePath()
    }
  }

  override func mouseDown(with event: NSEvent) {
    guard let panel else { return }
    startFrame = panel.frame
    startMouse = NSEvent.mouseLocation
  }

  override func mouseDragged(with event: NSEvent) {
    guard let panel else { return }
    let now = NSEvent.mouseLocation
    let dx = now.x - startMouse.x
    let dy = now.y - startMouse.y
    let aspect = owner?.aspect ?? AgentViewLayout.defaultAspect
    let size = AgentViewLayout.resizedSize(
      start: startFrame.size, dx: dx, dy: dy, aspect: aspect)
    let frame = NSRect(
      x: startFrame.maxX - size.width, y: startFrame.maxY - size.height,
      width: size.width, height: size.height)
    panel.setFrame(frame, display: true)
    owner?.frameChanged(save: false)
  }

  override func mouseUp(with event: NSEvent) {
    owner?.frameChanged(save: true)
  }

  override var acceptsFirstResponder: Bool { true }
}

final class AgentViewPanel: NSObject, NSWindowDelegate, AgentViewPanelHost {
  private let panel: NSPanel
  private let view: AgentViewView
  private let handle: AgentResizeHandle
  let root: URL

  init(root: URL) {
    self.root = root
    let dir = AgentStatusFile.dataDir(root: root)
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let vis = screen.visibleFrame
    let frame: NSRect
    if let saved = AgentViewFrame.read(dir: dir) {
      frame = AgentViewLayout.clamp(saved, to: vis)
    } else {
      let size = AgentViewLayout.defaultSize()
      frame = NSRect(origin: AgentViewLayout.defaultOrigin(size: size, screen: screen), size: size)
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

    let view = AgentViewView(frame: NSRect(origin: .zero, size: frame.size))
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
    handle.panel = panel
    handle.owner = self
    panel.delegate = self
    view.onToggleVision = { [weak self] in self?.onToggleVision?() }

    NotificationCenter.default.addObserver(
      self, selector: #selector(windowMoved(_:)), name: NSWindow.didMoveNotification, object: panel)
    NotificationCenter.default.addObserver(
      self, selector: #selector(windowResized(_:)), name: NSWindow.didResizeNotification, object: panel)
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }
  var windowNumber: Int { panel.windowNumber }
  var onToggleVision: (() -> Void)?
  var visionEnabled: Bool { view.visionEnabled }
  func setVisionEnabled(_ on: Bool) {
    view.visionEnabled = on
    view.needsDisplay = true
  }
  var aspect: CGFloat { view.aspect }
  private var snappedAspect: CGFloat?
  private var cursorTimer: Timer?
  private var lastCursor: AgentCursor?

  func startCursorTracking() {
    guard cursorTimer == nil else { return }
    let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
      self?.refreshCursor()
    }
    RunLoop.main.add(t, forMode: .common)
    cursorTimer = t
    refreshCursor()
  }

  func stopCursorTracking() {
    cursorTimer?.invalidate()
    cursorTimer = nil
  }

  func refreshCursor() {
    let screen =
      NSScreen.screens.first {
        ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
          == CGMainDisplayID()
      } ?? NSScreen.main ?? NSScreen.screens.first
    let next = screen.flatMap {
      AgentCursorTracker.point(mouse: NSEvent.mouseLocation, screenFrame: $0.frame)
    }
    guard next != lastCursor else { return }
    lastCursor = next
    view.cursor = next
    view.needsDisplay = true
  }

  func show() {
    panel.orderFrontRegardless()
    VisionGate.shared.setVisible(true)
    PanelVisibility.write(
      in: AgentStatusFile.dataDir(root: root), visible: true,
      fileName: PanelVisibility.agentViewFileName)
  }

  func hide() {
    panel.orderOut(nil)
    VisionGate.shared.setVisible(false)
    PanelVisibility.write(
      in: AgentStatusFile.dataDir(root: root), visible: false,
      fileName: PanelVisibility.agentViewFileName)
  }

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

  func render(shot: CGImage?, shotAt: Date?, blobs: [AgentHeatBlob]) {
    view.shot = shot
    view.shotAt = shotAt
    view.blobs = blobs
    if let shot {
      let a = CGFloat(shot.height) / CGFloat(max(1, shot.width))
      if abs(a - view.aspect) > 0.005 { view.aspect = a }
      if snappedAspect != view.aspect {
        snappedAspect = view.aspect
        snapToImageAspect()
      }
    }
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

  func tick(now: Date) {
    view.now = now
    view.needsDisplay = true
  }

  func frameChanged(save: Bool = false) {
    view.needsDisplay = true
    if save {
      let dir = AgentStatusFile.dataDir(root: root)
      let screen = NSScreen.main ?? NSScreen.screens[0]
      let clamped = AgentViewLayout.clamp(panel.frame, aspect: view.aspect, to: screen.visibleFrame)
      if clamped != panel.frame { panel.setFrame(clamped, display: true) }
      AgentViewFrame.write(panel.frame, dir: dir)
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

final class AgentViewController {
  let root: URL
  private let log: (String) -> Void
  private var watcher: FSWatcher?
  private var lastFocusSig: String?
  private(set) var focus: [AgentFocusPoint] = []
  private(set) var blobs: [AgentHeatBlob] = []
  private(set) var live: CGImage?
  private(set) var liveAt: Date?
  var onChange: ((CGImage?, Date?, [AgentHeatBlob]) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }

  func acceptLiveScreen(_ image: CGImage, at when: Date) {
    if live == nil {
      log("agentview: live screen \(image.width)×\(image.height)")
    }
    live = image
    liveAt = when
    if Thread.isMainThread {
      onChange?(live, liveAt, blobs)
    } else {
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.onChange?(self.live, self.liveAt, self.blobs)
      }
    }
  }

  func reload() {
    var changed = false
    let sig = AgentFocusFeed.signature(dir: dir)
    if sig != lastFocusSig {
      lastFocusSig = sig
      focus = AgentFocusFeed.read(dir: dir)
      changed = true
    }
    let nowBlobs = AgentHeat.blobs(focus, now: Date())
    if nowBlobs != blobs || changed {
      blobs = nowBlobs
      changed = true
    }
    guard changed else { return }
    let shot = live
    let at = liveAt
    let b = blobs
    let callback = onChange
    if Thread.isMainThread {
      callback?(shot, at, b)
    } else {
      DispatchQueue.main.async { callback?(shot, at, b) }
    }
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reload() }
    reload()
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}

enum AgentViewCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--agentview") else { return nil }
    let root = SkysuitPaths.root()
    let dir = AgentStatusFile.dataDir(root: root)
    let live = ScreenLiveStatus.read(dir: dir)
    let focus = AgentFocusFeed.read(dir: dir)
    let blobs = AgentHeat.blobs(focus, now: Date())
    let frame = AgentViewFrame.read(dir: dir)
    for line in AgentViewText.lines(live: live, blobs: blobs, frame: frame, now: Date()) {
      print(line)
    }
    return 0
  }
}
