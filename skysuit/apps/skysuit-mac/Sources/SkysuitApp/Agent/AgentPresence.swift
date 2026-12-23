import AppKit

enum AgentIdentity {
  /// The identity block of the suit's config (identity.agentSkin / identity.name):
  /// defaults "default" / "Skysuit"; a local config names the agent.
  private static var cfg: AppConfig { SkinController.readConfig(root: SkysuitPaths.root()) }
  static var skinId: String { cfg.agentSkin }
  static var defaultName: String { cfg.agentName }

  /// The agent's display name: the ACTIVE roster record's name (the name the user gave it in
  /// New/Edit agent; the wake word since ) — else config identity.name. The skin's own
  /// `name` is a LOOK, never the agent's name.
  static func displayName(dataDir: URL) -> String {
    AgentRosterStore.read(in: dataDir).active?.name ?? defaultName
  }
}

enum AgentPick {
  static let fileName = "agent-pick.json"

  static func dataDir(root: URL) -> URL { SkysuitPaths.dataDir(root: root) }

  static func path(root: URL) -> URL {
    dataDir(root: root).appendingPathComponent(fileName, isDirectory: false)
  }

  static func readEnabled(root: URL) -> Bool { readEnabled(url: path(root: root)) }

  static func readEnabled(url: URL) -> Bool {
    guard let data = try? Data(contentsOf: url),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let enabled = obj["enabled"] as? Bool else { return true }
    return enabled
  }

  static func writeEnabled(_ enabled: Bool, root: URL) { writeEnabled(enabled, url: path(root: root)) }

  static func writeEnabled(_ enabled: Bool, url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let obj: [String: Any] = ["enabled": enabled, "agent": AgentIdentity.skinId]
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
    try? data.write(to: url, options: .atomic)
  }
}

final class AgentPresenceController {
  let root: URL
  private let log: (String) -> Void
  private(set) var enabled: Bool
  private var watcher: FSWatcher?
  var onChange: ((Bool) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    self.enabled = AgentPick.readEnabled(root: root)
  }

  func startWatching() {
    let dir = AgentPick.path(root: root).deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    watcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reload() }
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }

  func reload() {
    let on = AgentPick.readEnabled(root: root)
    guard on != enabled else { return }
    enabled = on
    announce()
  }

  func setEnabled(_ on: Bool) {
    guard on != enabled else { return }
    enabled = on
    AgentPick.writeEnabled(on, root: root)
    announce()
  }

  private func announce() {
    log("agent: \(AgentIdentity.defaultName) \(enabled ? "enabled" : "disabled")")
    let callback = onChange
    let value = enabled
    if Thread.isMainThread { callback?(value) } else { DispatchQueue.main.async { callback?(value) } }
  }
}

enum AgentChatFeed {
  static let fileName = "agent.json"
  static let limit = 24

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(dir: URL) -> [TranscriptEntry] {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return [] }
    return (try? JSONDecoder().decode(LiveTranscriptFeed.self, from: data).entries) ?? []
  }

  static func write(dir: URL, entries: [TranscriptEntry]) {
    let feed = LiveTranscriptFeed(at: TranscriptFeed.isoStamp(), entries: entries)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(feed) else { return }
    try? data.write(to: path(in: dir), options: .atomic)
  }

  @discardableResult
  static func append(dir: URL, entry: TranscriptEntry, now: Date = Date()) -> TranscriptEntry {
    var list = read(dir: dir)
    list.append(entry)
    if list.count > limit {
      var excess = list.count - limit
      var kept: [TranscriptEntry] = []
      for e in list {
        if excess > 0 && !TranscriptFeed.speechPending(e, now: now) {
          excess -= 1
          continue
        }
        kept.append(e)
      }
      list = kept
    }
    write(dir: dir, entries: list)
    return entry
  }

  static func finish(
    dir: URL, startedAt: String, sourceId: String, endedAt: String,
    speech: String? = nil, speechMs: Int? = nil, cutWord: Int? = nil
  ) {
    var list = read(dir: dir)
    guard let i = list.lastIndex(where: { $0.startedAt == startedAt && $0.sourceId == sourceId }) else { return }
    let e = list[i]
    list[i] = TranscriptEntry(
      at: e.at, sourceId: e.sourceId, sourceKind: e.sourceKind,
      startedAt: e.startedAt, endedAt: endedAt,
      speaker: e.speaker, speakers: e.speakers, text: e.text,
      mark: e.mark, interim: e.interim, echo: e.echo, echoOf: e.echoOf, textOnly: e.textOnly,
      askAt: e.askAt, askAts: e.askAts, speech: speech, speechMs: speechMs, cutWord: cutWord,
      edited: e.edited
    )
    write(dir: dir, entries: list)
  }

  static func reconcilePendingOnLaunch(
    dir: URL, endedAt: String = TranscriptFeed.isoStamp()
  ) -> [TranscriptEntry] {
    var list = read(dir: dir)
    var cutRows: [TranscriptEntry] = []
    for i in list.indices {
      let e = list[i]
      guard TranscriptFeed.isSpokenAgent(e), e.speech == nil, e.endedAt == e.startedAt else { continue }
      let cut = TranscriptEntry(
        at: e.at, sourceId: e.sourceId, sourceKind: e.sourceKind,
        startedAt: e.startedAt, endedAt: endedAt,
        speaker: e.speaker, speakers: e.speakers, text: e.text,
        mark: e.mark, interim: e.interim, echo: e.echo, echoOf: e.echoOf, textOnly: e.textOnly,
        askAt: e.askAt, askAts: e.askAts, speech: "cut", speechMs: nil, cutWord: nil,
        edited: e.edited
      )
      list[i] = cut
      cutRows.append(cut)
    }
    if !cutRows.isEmpty { write(dir: dir, entries: list) }
    return cutRows
  }

  static func merged(live: [TranscriptEntry], agent: [TranscriptEntry]) -> [TranscriptEntry] {
    (live + agent).sorted {
      if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
      return $0.at < $1.at
    }
  }
}

/// Whether the small guest-agent badge draws beside the lens. Only when the guest agent is on
/// and no roster agent is active: an active roster agent IS the main avatar (the suit wears
/// its skin), so the badge would draw the same agent twice.
enum AgentBadgePolicy {
  static func showsGuestBadge(presenceEnabled: Bool, hasActiveRosterAgent: Bool) -> Bool {
    presenceEnabled && !hasActiveRosterAgent
  }
}

final class AgentAvatarPanel {
  static func diameter(lens: CGFloat) -> CGFloat { max(24, (lens * 0.42).rounded()) }

  static func origin(lensFrame: NSRect, lens: CGFloat) -> NSPoint {
    let d = diameter(lens: lens)
    let cx = lensFrame.maxX - 0.22 * lens + 1.5 * d
    let cy = lensFrame.maxY - 0.22 * lens
    return NSPoint(x: cx - d / 2, y: cy - d / 2)
  }

  private let panel: NSPanel
  private let view: AgentAvatarView

  init(lensFrame: NSRect, lens: CGFloat) {
    let d = AgentAvatarPanel.diameter(lens: lens)
    let panel = NSPanel(
      contentRect: NSRect(origin: AgentAvatarPanel.origin(lensFrame: lensFrame, lens: lens), size: NSSize(width: d, height: d)),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.ignoresMouseEvents = true
    panel.isMovableByWindowBackground = false

    let view = AgentAvatarView(frame: NSRect(origin: .zero, size: NSSize(width: d, height: d)))
    panel.contentView = view
    self.panel = panel
    self.view = view
  }

  var isVisible: Bool { panel.isVisible }
  var frame: NSRect { panel.frame }

  func show() { panel.orderFrontRegardless() }
  func hide() { panel.orderOut(nil) }
  func place(lensFrame: NSRect, lens: CGFloat) {
    panel.setFrameOrigin(AgentAvatarPanel.origin(lensFrame: lensFrame, lens: lens))
  }
  func apply(look: SkinLook) {
    view.look = look
    view.needsDisplay = true
  }
  func setSpeaking(_ speaking: Bool) {
    view.speaking = speaking
    view.needsDisplay = true
  }
  func react(_ emoji: String, now: CFTimeInterval = CACurrentMediaTime()) {
    view.reaction = emoji
    view.reactionStart = now
    view.needsDisplay = true
  }
  func setPhase(_ phase: Double) {
    view.phase = phase
    if view.speaking || view.reactionActive() || view.reaction != nil { view.needsDisplay = true }
  }
}

final class AgentAvatarView: NSView {
  var look = SkinLook(skin: nil)
  var speaking = false
  var phase: Double = 0
  var reaction: String?
  var reactionStart: CFTimeInterval = 0
  static let reactionSeconds: CFTimeInterval = 2.2

  func reactionActive(now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
    guard let r = reaction, !r.isEmpty else { return false }
    return now - reactionStart < Self.reactionSeconds
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let side = min(bounds.width, bounds.height)
    guard side > 0 else { return }
    let c = CGPoint(x: bounds.midX, y: bounds.midY)
    let r = side / 2
    let now = CACurrentMediaTime()
    let reacting = reactionActive(now: now)
    if !speaking && reaction != nil && !reacting {
      reaction = nil
    }

    if speaking {
      let pulse = 0.5 + 0.5 * sin(phase * 2 * .pi)
      ctx.setStrokeColor(look.accent.withAlphaComponent(CGFloat(0.30 + 0.55 * pulse)).cgColor)
      ctx.setLineWidth(max(1.2, r * 0.10))
      let hr = r * CGFloat(0.90 + 0.08 * pulse)
      ctx.strokeEllipse(in: CGRect(x: c.x - hr, y: c.y - hr, width: hr * 2, height: hr * 2))
      let inset = side * 0.14
      SkinGlyph.draw(
        in: ctx,
        rect: bounds.insetBy(dx: inset, dy: inset),
        look: look,
        state: "listening",
        level: pulse,
        phase: phase
      )
    } else if reacting {
      let pulse = 0.5 + 0.5 * sin(phase * 2 * .pi)
      ctx.setStrokeColor(look.accent.withAlphaComponent(CGFloat(0.40 + 0.45 * pulse)).cgColor)
      ctx.setLineWidth(max(1.2, r * 0.10))
      let hr = r * CGFloat(0.92 + 0.06 * pulse)
      ctx.strokeEllipse(in: CGRect(x: c.x - hr, y: c.y - hr, width: hr * 2, height: hr * 2))
      let inset = side * 0.10
      SkinGlyph.draw(
        in: ctx,
        rect: bounds.insetBy(dx: inset, dy: inset),
        look: look,
        state: "listening",
        level: pulse * 0.6,
        phase: phase
      )
      let glyph = reaction ?? ""
      let pill = side * 0.54
      let rect = CGRect(
        x: bounds.maxX - pill - side * 0.01,
        y: bounds.minY + side * 0.01,
        width: pill, height: pill
      )
      ctx.setFillColor(look.surface.cgColor)
      ctx.fillEllipse(in: rect)
      ctx.setFillColor(look.accent.withAlphaComponent(0.92).cgColor)
      ctx.fillEllipse(in: rect.insetBy(dx: 1.5, dy: 1.5))
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: pill * 0.62),
      ]
      let size = (glyph as NSString).size(withAttributes: attrs)
      (glyph as NSString).draw(
        at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
        withAttributes: attrs
      )
    } else {
      let inset = side * 0.08
      SkinGlyph.draw(
        in: ctx,
        rect: bounds.insetBy(dx: inset, dy: inset),
        look: look,
        state: "idle",
        level: 0,
        phase: phase
      )
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

enum AgentCLI {
  static func run(_ args: [String]) -> Int32? {
    guard let i = args.firstIndex(of: "--agent") else { return nil }
    let root = SkysuitPaths.root()
    let flag = i + 1 < args.count ? args[i + 1].lowercased() : nil
    if flag == "on" { AgentPick.writeEnabled(true, root: root) }
    else if flag == "off" { AgentPick.writeEnabled(false, root: root) }
    else if let flag, flag != "status" {
      print("usage: skysuit --agent [on|off|status]")
      return 2
    }
    let enabled = AgentPick.readEnabled(root: root)
    let cfg = SkinController.readConfig(root: root)
    var pool: [String: SkinManifest] = [:]
    for (id, skin) in Skins.loadDir(root.appendingPathComponent("skysuit/packages/skins/examples")) { pool[id] = skin }
    for (id, skin) in Skins.loadDir(root.appendingPathComponent(cfg.skinsDir)) { pool[id] = skin }
    let agentSkin = pool[AgentIdentity.skinId]
    let name = AgentIdentity.displayName(dataDir: AgentStatusFile.dataDir(root: root))
    let rate = agentSkin?.voice?.rate.map { "\(Int($0))" }
    let voice = (agentSkin?.voice?.say ?? "(suit voice)") + (rate.map { " · rate \($0)" } ?? "")
    print("agent: \(name) — \(enabled ? "enabled" : "disabled") · skin \(AgentIdentity.skinId)\(agentSkin == nil ? " (missing)" : "") · voice \(voice)")
    return 0
  }
}
