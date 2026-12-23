import AppKit
import Foundation
import ApplicationServices

struct AgentStatusFeed: Codable {
  let at: String
  let state: String
  let since: String?
  let turn: Int?
  let utterance: String?
  let tool: String?
  let note: String?
}

enum AgentStatusFile {
  static let fileName = "status.json"
  static let stopFileName = "stop.json"

  static func dataDir(root: URL) -> URL { SkysuitPaths.dataDir(root: root) }

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }
  static func stopPath(in dir: URL) -> URL { dir.appendingPathComponent(stopFileName) }

  static func read(dir: URL) throws -> AgentStatusFeed? {
    let file = path(in: dir)
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    return try JSONDecoder().decode(AgentStatusFeed.self, from: Data(contentsOf: file))
  }

  @discardableResult
  static func writeStop(dir: URL, by: String, now: Date = Date()) -> Double {
    let ms = (now.timeIntervalSince1970 * 1000).rounded()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let body: [String: Any] = ["at": ms, "by": by]
    if let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys]) {
      try? data.write(to: stopPath(in: dir), options: .atomic)
    }
    return ms
  }
}

enum BubblePresentation {
  static func state(agent: String?, muted: Bool) -> String {
    if let agent, agent == "thinking" || agent == "acting" || agent == "paused" || agent == "stopped" {
      return agent
    }
    return muted ? "idle" : "listening"
  }

  static func isAwake(_ state: String) -> Bool {
    state == "listening" || state == "thinking" || state == "acting" || state == "paused"
  }
}

final class AgentStatusController {
  let root: URL
  private let log: (String) -> Void
  private(set) var status: AgentStatusFeed?
  private var watcher: FSWatcher?
  private var lastSignature: String?
  var onChange: ((AgentStatusFeed?) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }
  var file: URL { AgentStatusFile.path(in: dir) }

  func reload(force: Bool = false) {
    let read: AgentStatusFeed?
    do {
      read = try AgentStatusFile.read(dir: dir)
    } catch {
      log("agent status: cannot read \(file.path) — \(error.localizedDescription)")
      return
    }
    let signature = read.map { "\($0.at)|\($0.state)|\($0.tool ?? "")|\($0.turn ?? 0)|\($0.note ?? "")" } ?? "none"
    guard force || signature != lastSignature else { return }
    lastSignature = signature
    status = read
    if let s = read {
      let tool = s.tool.map { " — \($0)" } ?? ""
      let turn = s.turn.map { " (turn \($0))" } ?? ""
      log("agent status: \(s.state)\(tool)\(turn)")
    } else {
      log("agent status: none — no \(AgentStatusFile.fileName) under \(dir.path)")
    }
    let callback = onChange
    if Thread.isMainThread { callback?(read) } else { DispatchQueue.main.async { callback?(read) } }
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

final class EscapeStopDetector {
  let window: TimeInterval
  private var lastEscape: Date?
  var onStop: ((String, Date) -> Void)?

  init(window: TimeInterval = 1.5) {
    self.window = window
  }

  @discardableResult
  func escape(at date: Date = Date()) -> Bool {
    if let last = lastEscape, date.timeIntervalSince(last) <= window {
      lastEscape = nil
      onStop?("escape-twice", date)
      return true
    }
    lastEscape = date
    return false
  }

  func reset() { lastEscape = nil }
}

final class StopController {
  let root: URL
  private let log: (String) -> Void
  let detector: EscapeStopDetector
  private var globalMonitor: Any?
  private var localMonitor: Any?
  private(set) var accessibilityTrusted = false
  var onStop: ((Double, String) -> Void)?

  init(root: URL, window: TimeInterval = 1.5, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    self.detector = EscapeStopDetector(window: window)
    self.detector.onStop = { [weak self] by, date in self?.fire(by: by, at: date) }
  }

  var dir: URL { AgentStatusFile.dataDir(root: root) }

  func start() {
    accessibilityTrusted = AXIsProcessTrusted()
    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
      if event.keyCode == 53 { self?.escape() }
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      if event.keyCode == 53 { self?.escape() }
      return event
    }
    if globalMonitor != nil {
      let note = accessibilityTrusted
        ? "Accessibility granted"
        : "Accessibility NOT granted yet — global Escape may not arrive (System Settings → Privacy & Security → Accessibility); the STOP button + menu item still work"
      log("stop: Escape twice armed — \(note)")
    } else {
      log("stop: global Escape monitor unavailable — Escape twice needs Accessibility; the STOP button + menu item still work")
    }
  }

  func stopMonitoring() {
    if let m = globalMonitor { NSEvent.removeMonitor(m) }
    if let m = localMonitor { NSEvent.removeMonitor(m) }
    globalMonitor = nil
    localMonitor = nil
  }

  func escape(at date: Date = Date()) { detector.escape(at: date) }

  private func fire(by: String, at date: Date) {
    requestStop(by: by, at: date)
  }

  @discardableResult
  func requestStop(by: String = "button", at date: Date = Date()) -> Double {
    let ms = AgentStatusFile.writeStop(dir: dir, by: by, now: date)
    log("stop: \(by) — stop signal written (at \(Int(ms)) ms)")
    onStop?(ms, by)
    return ms
  }
}

enum AgentStatusCLI {
  static func run(_ args: [String]) -> Int32? {
    let wantStatus = args.contains("--status")
    let wantStop = args.contains("--stop")
    guard wantStatus || wantStop else { return nil }
    let root = SkysuitPaths.root()
    let dir = AgentStatusFile.dataDir(root: root)

    if wantStop {
      let ms = AgentStatusFile.writeStop(dir: dir, by: "cli")
      print("stop: signal written (at \(Int(ms)) ms, by cli) — \(AgentStatusFile.stopPath(in: dir).path)")
      return 0
    }

    do {
      let feed = try AgentStatusFile.read(dir: dir)
      guard let feed else {
        print("status: none — no \(AgentStatusFile.fileName) under \(dir.path)")
        return 0
      }
      let parts = [
        feed.state,
        feed.turn.map { "turn \($0)" } ?? nil,
        feed.tool.map { "tool \($0)" } ?? nil,
        feed.utterance.map { "\"\($0)\"" } ?? nil,
      ].compactMap { $0 }
      print("status: \(parts.joined(separator: " — "))")
      return 0
    } catch {
      print("status: cannot read \(AgentStatusFile.path(in: dir).path): \(error.localizedDescription)")
      return 1
    }
  }
}
