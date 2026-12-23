import AppKit

enum JSONValue: Codable, Equatable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case array([JSONValue])
  case object([String: JSONValue])
  case null

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null; return }
    if let b = try? c.decode(Bool.self) { self = .bool(b); return }
    if let n = try? c.decode(Double.self) { self = .number(n); return }
    if let s = try? c.decode(String.self) { self = .string(s); return }
    if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
    if let o = try? c.decode([String: JSONValue].self) { self = .object(o); return }
    throw DecodingError.dataCorruptedError(in: c, debugDescription: "unsupported JSON value")
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .string(let s): try c.encode(s)
    case .number(let n): try c.encode(n)
    case .bool(let b): try c.encode(b)
    case .array(let a): try c.encode(a)
    case .object(let o): try c.encode(o)
    case .null: try c.encodeNil()
    }
  }
}

struct AnnotationPoint: Codable, Equatable {
  var x: Double
  var y: Double
}

struct AnnotationRect: Codable, Equatable {
  var x: Double
  var y: Double
  var width: Double
  var height: Double
}

enum AnnotationInteraction: String, Codable {
  case passThrough = "pass-through"
  case callback
  case ui
}

enum AnnotationLifetime: String, Codable {
  case momentary
  case persistent
  case tracking
}

enum AnnotationKind: String, Codable {
  case rect
  case circle
  case path
  case arrow
  case component
  case image
}

struct AnnotationAnchor: Codable, Equatable {
  var kind: String
  var role: String? = nil
  var title: String? = nil
  var rect: AnnotationRect? = nil
  var point: AnnotationPoint? = nil
}

struct AnnotationStyle: Codable, Equatable {
  var stroke: String? = nil
  var fill: String? = nil
  var strokeWidth: Double? = nil
  var opacity: Double? = nil
  var label: String? = nil
}

struct Annotation: Codable, Equatable {
  var id: String
  var kind: AnnotationKind
  var interaction: AnnotationInteraction
  var style: AnnotationStyle? = nil
  var createdAt: String
  var lifetime: AnnotationLifetime? = nil
  var ttlMs: Double? = nil
  var anchor: AnnotationAnchor? = nil
  var rect: AnnotationRect? = nil
  var cornerRadius: Double? = nil
  var centre: AnnotationPoint? = nil
  var radius: Double? = nil
  var points: [AnnotationPoint]? = nil
  var closed: Bool? = nil
  var from: AnnotationPoint? = nil
  var to: AnnotationPoint? = nil
  var component: String? = nil
  var props: [String: JSONValue]? = nil
  var src: String? = nil
}

struct DrawingFeed: Codable {
  var at: String
  var annotations: [Annotation]
  var anchors: [String: AnnotationRect]

  init(at: String, annotations: [Annotation], anchors: [String: AnnotationRect] = [:]) {
    self.at = at
    self.annotations = annotations
    self.anchors = anchors
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    at = try c.decodeIfPresent(String.self, forKey: .at) ?? ""
    annotations = try c.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
    anchors = try c.decodeIfPresent([String: AnnotationRect].self, forKey: .anchors) ?? [:]
  }

  enum CodingKeys: String, CodingKey { case at, annotations, anchors }
}

enum DrawingFeedFile {
  static let fileName = "annotations.json"

  static func path(in dir: URL) -> URL {
    dir.appendingPathComponent(fileName)
  }

  static func read(dir: URL) throws -> DrawingFeed? {
    let file = path(in: dir)
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    let data = try Data(contentsOf: file)
    return try JSONDecoder().decode(DrawingFeed.self, from: data)
  }

  static func line(_ annotation: Annotation) -> String {
    let life = annotation.lifetime ?? .persistent
    let label = annotation.style?.label ?? annotation.component ?? annotation.kind.rawValue
    return "[\(life.rawValue)] \(annotation.kind.rawValue) \(annotation.id) — \(annotation.interaction.rawValue) — \(label)"
  }
}

enum ISODate {
  private static let withFractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()
  private static let plain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }()

  static func parse(_ text: String) -> Date? {
    if let d = withFractional.date(from: text) { return d }
    return plain.date(from: text)
  }

  static func string(_ date: Date) -> String {
    withFractional.string(from: date)
  }
}

struct DrawingLayerModel {
  static let defaultTtlMs: Double = 4000

  private(set) var annotations: [Annotation] = []
  private(set) var anchors: [String: AnnotationRect] = [:]

  mutating func replace(with feed: DrawingFeed) {
    annotations = feed.annotations
    anchors = feed.anchors
  }

  mutating func add(_ annotation: Annotation) {
    annotations.append(annotation)
  }

  @discardableResult
  mutating func remove(id: String) -> Bool {
    let before = annotations.count
    annotations.removeAll { $0.id == id }
    guard annotations.count != before else { return false }
    anchors.removeValue(forKey: id)
    return true
  }

  @discardableResult
  mutating func setAnchor(_ rect: AnnotationRect, for id: String) -> Bool {
    guard annotations.contains(where: { $0.id == id }) else { return false }
    anchors[id] = rect
    return true
  }

  static func lifetime(of annotation: Annotation) -> AnnotationLifetime {
    annotation.lifetime ?? .persistent
  }

  static func expiresAt(_ annotation: Annotation, defaultTtlMs: Double = defaultTtlMs) -> Date? {
    guard lifetime(of: annotation) == .momentary else { return nil }
    guard let created = ISODate.parse(annotation.createdAt) else { return nil }
    return created.addingTimeInterval((annotation.ttlMs ?? defaultTtlMs) / 1000)
  }

  static func isExpired(_ annotation: Annotation, now: Date, defaultTtlMs: Double = defaultTtlMs) -> Bool {
    guard let at = expiresAt(annotation, defaultTtlMs: defaultTtlMs) else { return false }
    return now >= at
  }

  @discardableResult
  mutating func prune(now: Date, defaultTtlMs: Double = defaultTtlMs) -> Int {
    let before = annotations.count
    annotations.removeAll { DrawingLayerModel.isExpired($0, now: now, defaultTtlMs: defaultTtlMs) }
    return before - annotations.count
  }

  static func anchorCentre(_ anchor: AnnotationAnchor?) -> AnnotationPoint? {
    guard let anchor else { return nil }
    if let r = anchor.rect {
      return AnnotationPoint(x: r.x + r.width / 2, y: r.y + r.height / 2)
    }
    if let p = anchor.point { return p }
    return nil
  }

  static func follow(_ annotation: Annotation, anchorRect: AnnotationRect) -> Annotation {
    guard lifetime(of: annotation) == .tracking, let before = anchorCentre(annotation.anchor) else { return annotation }
    let after = AnnotationPoint(x: anchorRect.x + anchorRect.width / 2, y: anchorRect.y + anchorRect.height / 2)
    let dx = after.x - before.x
    let dy = after.y - before.y
    var out = annotation
    switch annotation.kind {
    case .rect, .component, .image:
      out.rect = anchorRect
    case .circle:
      if var c = out.centre { c.x += dx; c.y += dy; out.centre = c }
    case .path:
      out.points = (out.points ?? []).map { AnnotationPoint(x: $0.x + dx, y: $0.y + dy) }
    case .arrow:
      if var f = out.from { f.x += dx; f.y += dy; out.from = f }
      if var t = out.to { t.x += dx; t.y += dy; out.to = t }
    }
    return out
  }

  func resolved(now: Date, defaultTtlMs: Double = defaultTtlMs) -> [Annotation] {
    annotations
      .filter { !DrawingLayerModel.isExpired($0, now: now, defaultTtlMs: defaultTtlMs) }
      .map { annotation in
        guard DrawingLayerModel.lifetime(of: annotation) == .tracking,
              let rect = anchors[annotation.id] else { return annotation }
        return DrawingLayerModel.follow(annotation, anchorRect: rect)
      }
  }

  static func rectContains(_ rect: AnnotationRect, _ point: AnnotationPoint) -> Bool {
    point.x >= rect.x && point.x <= rect.x + rect.width && point.y >= rect.y && point.y <= rect.y + rect.height
  }

  static func distanceToSegment(_ p: AnnotationPoint, _ a: AnnotationPoint, _ b: AnnotationPoint) -> Double {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lenSq = dx * dx + dy * dy
    if lenSq == 0 { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
  }

  static func hitTest(_ annotation: Annotation, point: AnnotationPoint, tolerance: Double = 8) -> Bool {
    switch annotation.kind {
    case .rect, .component, .image:
      guard let r = annotation.rect else { return false }
      return rectContains(r, point)
    case .circle:
      guard let c = annotation.centre, let radius = annotation.radius else { return false }
      return hypot(point.x - c.x, point.y - c.y) <= radius + tolerance
    case .arrow:
      guard let f = annotation.from, let t = annotation.to else { return false }
      return distanceToSegment(point, f, t) <= tolerance
    case .path:
      let pts = annotation.points ?? []
      if pts.count == 1 { return hypot(point.x - pts[0].x, point.y - pts[0].y) <= tolerance }
      if pts.count < 2 { return false }
      for i in 0..<(pts.count - 1) {
        if distanceToSegment(point, pts[i], pts[i + 1]) <= tolerance { return true }
      }
      if annotation.closed == true, pts.count > 2,
         distanceToSegment(point, pts[pts.count - 1], pts[0]) <= tolerance { return true }
      return false
    }
  }

  func topmost(at point: AnnotationPoint, now: Date, tolerance: Double = 8) -> Annotation? {
    for annotation in resolved(now: now).reversed() {
      if DrawingLayerModel.hitTest(annotation, point: point, tolerance: tolerance) { return annotation }
    }
    return nil
  }
}

enum DrawingImageCache {
  private static var cache: [String: (mtime: Date, image: NSImage?)] = [:]

  static func image(path: String) -> NSImage? {
    let file = path.hasPrefix("file://") ? (URL(string: path)?.path ?? path) : path
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: file),
      let mtime = attrs[.modificationDate] as? Date
    else { return nil }
    if let hit = cache[file], hit.mtime == mtime { return hit.image }
    let img = NSImage(contentsOfFile: file)
    cache[file] = (mtime, img)
    return img
  }
}

final class DrawingLayerView: NSView {
  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  var look = SkinLook(skin: nil)
  var annotations: [Annotation] = [] { didSet { needsDisplay = true } }
  var interactive = false
  var onDrawPath: (([AnnotationPoint]) -> Void)?
  var onCallback: ((Annotation) -> Void)?
  var onUI: ((Annotation) -> Void)?
  var onLog: ((String) -> Void)?
  var onExitInteractive: (() -> Void)?

  private var stroke: [AnnotationPoint] = []
  private var drawingStroke = false

  private func exitInteractive() {
    drawingStroke = false
    stroke = []
    needsDisplay = true
    onExitInteractive?()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      exitInteractive()
      return
    }
    if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "d" {
      exitInteractive()
      return
    }
    super.keyDown(with: event)
  }

  override func cancelOperation(_ sender: Any?) {
    exitInteractive()
  }

  override func rightMouseDown(with event: NSEvent) {
    if interactive { exitInteractive(); return }
    super.rightMouseDown(with: event)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    for annotation in annotations { draw(annotation, in: ctx) }
    if stroke.count >= 2 {
      ctx.setStrokeColor(look.accent.cgColor)
      ctx.setLineWidth(3)
      ctx.setLineCap(.round)
      ctx.setLineJoin(.round)
      ctx.beginPath()
      ctx.move(to: CGPoint(x: stroke[0].x, y: stroke[0].y))
      for p in stroke.dropFirst() { ctx.addLine(to: CGPoint(x: p.x, y: p.y)) }
      ctx.strokePath()
    }
  }

  private func strokeColor(_ annotation: Annotation) -> NSColor {
    if let hex = annotation.style?.stroke { return SkinLook.color(hex, fallback: look.accent) }
    return look.accent
  }

  private func fillColor(_ annotation: Annotation) -> NSColor {
    if let hex = annotation.style?.fill { return SkinLook.color(hex, fallback: look.accentSoft) }
    return look.accentSoft
  }

  private func draw(_ annotation: Annotation, in ctx: CGContext) {
    let stroke = strokeColor(annotation)
    let fill = fillColor(annotation)
    let width = CGFloat(annotation.style?.strokeWidth ?? 2)
    ctx.saveGState()
    if let opacity = annotation.style?.opacity { ctx.setAlpha(CGFloat(opacity)) }
    ctx.setStrokeColor(stroke.cgColor)
    ctx.setFillColor(fill.cgColor)
    ctx.setLineWidth(width)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    switch annotation.kind {
    case .rect:
      if let r = annotation.rect {
        let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
        let radius = CGFloat(annotation.cornerRadius ?? 10)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.strokePath()
      }
    case .component:
      if let r = annotation.rect {
        let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
        let path = CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.strokePath()
      }
    case .image:
      if let r = annotation.rect, let src = annotation.src, let img = DrawingImageCache.image(path: src) {
        let rect = CGRect(x: r.x, y: r.y, width: r.width, height: r.height)
        ctx.saveGState()
        let path = CGPath(roundedRect: rect, cornerWidth: CGFloat(annotation.cornerRadius ?? 10), cornerHeight: CGFloat(annotation.cornerRadius ?? 10), transform: nil)
        ctx.addPath(path)
        ctx.clip()
        var proposed = rect
        if let cg = img.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
          ctx.translateBy(x: rect.minX, y: rect.maxY)
          ctx.scaleBy(x: 1, y: -1)
          ctx.draw(cg, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        }
        ctx.restoreGState()
      }
    case .circle:
      if let c = annotation.centre, let radius = annotation.radius {
        let rect = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
        ctx.fillEllipse(in: rect)
        ctx.strokeEllipse(in: rect)
      }
    case .path:
      let pts = annotation.points ?? []
      if pts.count >= 2 {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: pts[0].x, y: pts[0].y))
        for p in pts.dropFirst() { ctx.addLine(to: CGPoint(x: p.x, y: p.y)) }
        if annotation.closed == true { ctx.closePath() }
        ctx.strokePath()
      }
    case .arrow:
      if let f = annotation.from, let t = annotation.to {
        ctx.beginPath()
        ctx.move(to: CGPoint(x: f.x, y: f.y))
        ctx.addLine(to: CGPoint(x: t.x, y: t.y))
        ctx.strokePath()
        let angle = atan2(t.y - f.y, t.x - f.x)
        let head = max(10, width * 5)
        for delta in [Double.pi * 5 / 6, -Double.pi * 5 / 6] {
          let hx = t.x + cos(angle + delta) * head
          let hy = t.y + sin(angle + delta) * head
          ctx.beginPath()
          ctx.move(to: CGPoint(x: t.x, y: t.y))
          ctx.addLine(to: CGPoint(x: hx, y: hy))
          ctx.strokePath()
        }
      }
    }

    if let label = annotation.style?.label ?? annotation.component {
      let shadow = NSShadow()
      shadow.shadowColor = NSColor.black.withAlphaComponent(0.85)
      shadow.shadowBlurRadius = 3
      shadow.shadowOffset = .zero
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor.white,
        .shadow: shadow,
      ]
      let anchor = labelOrigin(annotation)
      (label as NSString).draw(at: NSPoint(x: anchor.x, y: anchor.y), withAttributes: attrs)
    }
    ctx.restoreGState()
  }

  private func labelOrigin(_ annotation: Annotation) -> AnnotationPoint {
    switch annotation.kind {
    case .rect, .component, .image:
      if let r = annotation.rect { return AnnotationPoint(x: r.x + 6, y: r.y - 18) }
    case .circle:
      if let c = annotation.centre, let radius = annotation.radius {
        return AnnotationPoint(x: c.x - radius, y: c.y - radius - 18)
      }
    case .arrow:
      if let f = annotation.from { return AnnotationPoint(x: f.x, y: f.y - 18) }
    case .path:
      if let p = annotation.points?.first { return AnnotationPoint(x: p.x, y: p.y - 18) }
    }
    return AnnotationPoint(x: 0, y: 0)
  }

  private func point(_ event: NSEvent) -> AnnotationPoint {
    let p = convert(event.locationInWindow, from: nil)
    return AnnotationPoint(x: Double(p.x), y: Double(p.y))
  }

  override func mouseDown(with event: NSEvent) {
    let p = point(event)
    if interactive {
      drawingStroke = true
      stroke = [p]
      needsDisplay = true
      return
    }
    let hit = annotations.reversed().first { DrawingLayerModel.hitTest($0, point: p) }
    guard let hit else {
      onLog?("drawing: pass-through area at (\(Int(p.x)), \(Int(p.y)))")
      return
    }
    switch hit.interaction {
    case .callback:
      let label = hit.style?.label ?? hit.component ?? hit.kind.rawValue
      onLog?("drawing: callback \(hit.id) — \(label)")
      onCallback?(hit)
    case .ui:
      onLog?("drawing: ui drawer \(hit.id) — \(hit.component ?? hit.kind.rawValue)")
      onUI?(hit)
    case .passThrough:
      onLog?("drawing: pass-through \(hit.id)")
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard drawingStroke else { return }
    stroke.append(point(event))
    needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    guard drawingStroke else { return }
    drawingStroke = false
    let points = stroke
    stroke = []
    needsDisplay = true
    if points.count >= 2 { onDrawPath?(points) }
  }
}

final class DrawingLayerPanel: NSPanel {
  var acceptsKey = false
  override var canBecomeKey: Bool { acceptsKey }
  override var canBecomeMain: Bool { false }
}

final class DrawingLayerPanelController {
  let panel: DrawingLayerPanel
  let view: DrawingLayerView
  private(set) var interactive = false

  var onDrawPath: (([AnnotationPoint]) -> Void)? { get { view.onDrawPath } set { view.onDrawPath = newValue } }
  var onCallback: ((Annotation) -> Void)? { get { view.onCallback } set { view.onCallback = newValue } }
  var onUI: ((Annotation) -> Void)? { get { view.onUI } set { view.onUI = newValue } }
  var onLog: ((String) -> Void)? { get { view.onLog } set { view.onLog = newValue } }
  var onInteractiveChange: ((Bool) -> Void)?

  init() {
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let frame = screen.frame

    let panel = DrawingLayerPanel(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = true
    let view = DrawingLayerView(frame: NSRect(origin: .zero, size: frame.size))
    panel.contentView = view
    self.panel = panel
    self.view = view
    view.onExitInteractive = { [weak self] in self?.exitInteractive() }
  }

  func show() {
    panel.orderFrontRegardless()
  }

  func hide() {
    panel.orderOut(nil)
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }

  func render(_ annotations: [Annotation]) {
    view.annotations = annotations
  }

  func setInteractive(_ on: Bool) {
    interactive = on
    view.interactive = on
    panel.ignoresMouseEvents = !on
    panel.acceptsKey = on
    if on {
      panel.makeKey()
      panel.makeFirstResponder(view)
    } else if panel.isKeyWindow {
      panel.resignKey()
    }
    onInteractiveChange?(on)
  }

  func exitInteractive() {
    guard interactive else { return }
    setInteractive(false)
    onLog?("drawing: interactive off → click-through (esc/right-click)")
  }
}

final class DrawingUIDrawer: NSObject {
  private var panel: NSPanel?

  func show(for annotation: Annotation, look: SkinLook, at point: AnnotationPoint) {
    close()
    let frame = NSRect(x: point.x + 12, y: point.y + 12, width: 280, height: 108)
    let p = NSPanel(
      contentRect: frame,
      styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
      backing: .buffered,
      defer: false
    )
    p.title = "Drawing — \(annotation.component ?? annotation.kind.rawValue)"
    p.level = .floating
    p.isReleasedWhenClosed = false

    let label = NSTextField(labelWithString: annotation.style?.label ?? annotation.id)
    label.frame = NSRect(x: 14, y: 58, width: 250, height: 22)
    label.textColor = .labelColor
    label.font = .systemFont(ofSize: 13, weight: .medium)

    let detail = NSTextField(labelWithString: "\(annotation.kind.rawValue) · \(annotation.interaction.rawValue) · \(annotation.lifetime?.rawValue ?? "persistent")")
    detail.frame = NSRect(x: 14, y: 36, width: 250, height: 18)
    detail.textColor = .secondaryLabelColor
    detail.font = .systemFont(ofSize: 11)

    let dismiss = NSButton(title: "Dismiss", target: self, action: #selector(dismissPressed))
    dismiss.frame = NSRect(x: 14, y: 8, width: 90, height: 26)
    dismiss.bezelStyle = .rounded

    let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
    content.addSubview(label)
    content.addSubview(detail)
    content.addSubview(dismiss)
    p.contentView = content
    p.orderFrontRegardless()
    panel = p
  }

  @objc private func dismissPressed() {
    close()
  }

  func close() {
    panel?.orderOut(nil)
    panel = nil
  }
}

final class DrawingLayerController {
  let root: URL
  private let log: (String) -> Void
  private var model = DrawingLayerModel()
  private var watcher: FSWatcher?
  private var timer: Timer?
  private(set) var annotations: [Annotation] = []
  private var lastSignature: String?
  private var lastFeedStamp: String?
  var onChange: (([Annotation]) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  static func drawingsDir(root: URL) -> URL {
    SkysuitPaths.dataDir(root: root).appendingPathComponent("drawings", isDirectory: true)
  }

  var dir: URL { DrawingLayerController.drawingsDir(root: root) }

  private func feedStamp() -> String? {
    let file = DrawingFeedFile.path(in: dir)
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
    let m = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
    return "\(m)|\(size)"
  }

  func reload() {
    lastFeedStamp = feedStamp()
    do {
      if let feed = try DrawingFeedFile.read(dir: dir) {
        model.replace(with: feed)
      }
    } catch {
      log("drawing: cannot read \(DrawingFeedFile.path(in: dir).path) — \(error.localizedDescription)")
      return
    }
    publish(force: false)
  }

  func addLocal(_ annotation: Annotation) {
    model.add(annotation)
    publish(force: true)
  }

  func startWatching() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reload() }
    reload()
    let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
    timer?.invalidate()
    timer = nil
  }

  private func tick() {
    if feedStamp() != lastFeedStamp {
      reload()
      return
    }
    let now = Date()
    let removed = model.prune(now: now)
    if removed > 0 || signature(model.resolved(now: now)) != lastSignature {
      publish(force: true)
    }
  }

  private func signature(_ list: [Annotation]) -> String {
    list.map { a in
      var line = "\(a.id)|\(a.kind.rawValue)|\(a.interaction.rawValue)|\(a.lifetime?.rawValue ?? "persistent")|\(a.rect?.x ?? 0),\(a.rect?.y ?? 0)"
      if a.kind == .image { line += "|\(a.src ?? "")|\(Self.fileStamp(a.src))" }
      return line
    }.joined(separator: "\n")
  }

  static func fileStamp(_ src: String?) -> String {
    guard let src, !src.isEmpty else { return "" }
    let file = src.hasPrefix("file://") ? (URL(string: src)?.path ?? src) : src
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: file),
      let m = attrs[.modificationDate] as? Date
    else { return "missing" }
    return "\(m.timeIntervalSince1970)"
  }

  private func publish(force: Bool) {
    let live = model.resolved(now: Date())
    let sig = signature(live)
    if !force && sig == lastSignature { return }
    lastSignature = sig
    annotations = live
    let detail = live.isEmpty ? "none" : live.map { a in
      let at = a.rect.map { " at \(Int($0.x)),\(Int($0.y))" } ?? ""
      return "\(DrawingFeedFile.line(a))\(at)"
    }.joined(separator: " · ")
    log("drawing: \(live.count) live annotation(s) — \(detail)")
    let callback = onChange
    if Thread.isMainThread { callback?(live) } else { DispatchQueue.main.async { callback?(live) } }
  }
}

enum DrawingCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--drawing") else { return nil }
    let root = SkysuitPaths.root()
    let dir = DrawingLayerController.drawingsDir(root: root)
    do {
      guard let feed = try DrawingFeedFile.read(dir: dir) else {
        print("drawing: empty — no \(DrawingFeedFile.fileName) under \(dir.path)")
        return 0
      }
      var model = DrawingLayerModel()
      model.replace(with: feed)
      let live = model.resolved(now: Date())
      if live.isEmpty {
        print("drawing: empty feed")
        return 0
      }
      for annotation in live { print(DrawingFeedFile.line(annotation)) }
      return 0
    } catch {
      print("drawing: cannot read \(DrawingFeedFile.path(in: dir).path): \(error.localizedDescription)")
      return 1
    }
  }
}
