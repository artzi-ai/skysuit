import Foundation

struct DebugStep: Codable {
  let at: String
  let kind: String
  let summary: String
  let isError: Bool
  /// how long this step took, when the journal records it (model, tool, hostd settle)
  var ms: Int? = nil
}

struct DebugWake: Codable {
  let index: Int
  let at: String
  let utterance: String?
  let sinceLastMs: Int?
  var steps: [DebugStep] = []
  var modelCalls: Int = 0
  var toolCalls: Int = 0
  var errors: Int = 0
  var annotations: Int = 0
  var reply: String?
  var stopRequested: Bool = false
  var elapsedMs: Int?
  /// hostd's own lines for this turn: the daemon that drives it
  var hostdStartAt: String?
  var hostdStartText: String?
  var hostdError: String?

  var isTick: Bool { utterance == nil }
  var trigger: String { isTick ? "tick" : "turn" }
}

struct DebugReading: Codable {
  let wakes: [DebugWake]
  let records: Int
  let badLines: Int

  var modelCalls: Int { wakes.reduce(0) { $0 + $1.modelCalls } }
  var toolCalls: Int { wakes.reduce(0) { $0 + $1.toolCalls } }
  var errors: Int { wakes.reduce(0) { $0 + $1.errors } }
  var annotations: Int { wakes.reduce(0) { $0 + $1.annotations } }
  var hostdTurns: Int { wakes.filter { $0.hostdStartAt != nil || $0.hostdError != nil }.count }
  var hostdFailed: Int { wakes.filter { $0.hostdError != nil }.count }

  var summary: String {
    var line = "debug — \(wakes.count) wake(s) · \(modelCalls) model · \(toolCalls) tool · \(errors) error(s)"
    if hostdTurns > 0 { line += " · hostd \(hostdTurns) turn(s)" }
    if hostdFailed > 0 { line += " · \(hostdFailed) failed" }
    if badLines > 0 { line += " · \(badLines) bad line(s)" }
    return line
  }
}

enum DebugJournal {
  static let sessionFileName = "session.jsonl"

  static func stateDir(root: URL) -> URL {
    let cfg = SkinController.readConfig(root: root)
    return stateDir(root: root, memoryFile: cfg.memoryFile, dataDir: cfg.dataDir)
  }

  static func stateDir(root: URL, memoryFile: String?, dataDir: String) -> URL {
    if let file = memoryFile, !file.isEmpty {
      let full = file.hasPrefix("/")
        ? URL(fileURLWithPath: file)
        : SkysuitPaths.dataDir(root: root, configDataDir: ".").appendingPathComponent(file)
      return full.deletingLastPathComponent().standardizedFileURL
    }
    return SkysuitPaths.dataDir(root: root, configDataDir: dataDir).standardizedFileURL
  }

  static func sessionFile(root: URL) -> URL {
    stateDir(root: root).appendingPathComponent(sessionFileName)
  }

  static func read(file: URL) throws -> DebugReading {
    guard FileManager.default.fileExists(atPath: file.path) else {
      return DebugReading(wakes: [], records: 0, badLines: 0)
    }
    let text = try String(contentsOf: file, encoding: .utf8)
    return parse(text)
  }

  static func parse(_ text: String) -> DebugReading {
    var wakes: [DebugWake] = []
    var current: DebugWake?
    var pendingHostd: (at: String, text: String?)?
    var records = 0
    var badLines = 0

    func close() {
      if let w = current { wakes.append(w) }
      current = nil
    }

    for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
      let line = String(raw)
      guard let data = line.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data),
            let record = obj as? [String: Any],
            let kind = record["kind"] as? String else {
        badLines += 1
        continue
      }
      records += 1
      let at = record["at"] as? String ?? ""

      if kind == "hostd" {
        // hostd's own lines (the daemon that runs the turn) — turn-start opens the
        // block, settle carries its ms, turn-failed marks a turn that threw
        let event = record["event"] as? String ?? ""
        switch event {
        case "turn-start":
          close()
          pendingHostd = (at, record["text"] as? String)
        case "settle":
          if var wake = current {
            var step = stepFor(kind: "hostd", at: at, record: record)
            step.ms = (record["ms"] as? NSNumber)?.intValue
            wake.steps.append(step)
            if (record["stopRequested"] as? Bool) == true { wake.stopRequested = true }
            current = wake
          }
        case "turn-failed":
          let message = record["error"] as? String ?? "turn failed"
          if current == nil {
            current = DebugWake(
              index: wakes.count + 1,
              at: pendingHostd?.at ?? at,
              utterance: pendingHostd?.text,
              sinceLastMs: nil
            )
          }
          if var wake = current {
            if let start = pendingHostd, wake.hostdStartAt == nil {
              wake.hostdStartAt = start.at
              wake.hostdStartText = start.text
            }
            wake.hostdError = message
            wake.errors += 1
            if wake.elapsedMs == nil, let s = ISODate.parse(wake.at), let e = ISODate.parse(at) {
              wake.elapsedMs = Int(e.timeIntervalSince(s) * 1000)
            }
            wake.steps.append(stepFor(kind: "hostd", at: at, record: record))
            current = wake
          }
        default:
          break
        }
        if event != "turn-start" { pendingHostd = nil }
        continue
      }

      if kind == "wake" {
        close()
        let utterance = record["utterance"] as? String
        let since = (record["sinceLastMs"] as? NSNumber)?.intValue
        var wake = DebugWake(index: wakes.count + 1, at: at, utterance: utterance, sinceLastMs: since)
        if let start = pendingHostd {
          wake.hostdStartAt = start.at
          wake.hostdStartText = start.text
        }
        pendingHostd = nil
        current = wake
        continue
      }

      if current == nil {
        current = DebugWake(index: wakes.count + 1, at: at, utterance: nil, sinceLastMs: nil)
      }
      guard var wake = current else { continue }

      var step = stepFor(kind: kind, at: at, record: record)
      if let ms = (record["ms"] as? NSNumber)?.intValue { step.ms = ms }
      wake.steps.append(step)

      switch kind {
      case "model":
        wake.modelCalls += 1
      case "tool":
        if step.isError { wake.errors += 1 } else { wake.toolCalls += 1 }
      case "draw":
        wake.toolCalls += 1
        wake.annotations += 1
      case "settle":
        wake.reply = record["reply"] as? String
        wake.stopRequested = (record["stopRequested"] as? Bool) ?? false
        if let start = ISODate.parse(wake.at), let end = ISODate.parse(at) {
          wake.elapsedMs = Int(end.timeIntervalSince(start) * 1000)
        }
      default:
        break
      }
      current = wake
    }
    close()
    return DebugReading(wakes: wakes, records: records, badLines: badLines)
  }

  static func stepFor(kind: String, at: String, record: [String: Any]) -> DebugStep {
    switch kind {
    case "utterance":
      let chars = (record["chars"] as? NSNumber)?.intValue ?? 0
      return DebugStep(at: at, kind: kind, summary: "\(chars) ch", isError: false)
    case "assemble":
      let messages = (record["messages"] as? NSNumber)?.intValue ?? 0
      let chars = (record["chars"] as? NSNumber)?.intValue ?? 0
      return DebugStep(at: at, kind: kind, summary: "\(messages) msgs · \(chars) ch", isError: false)
    case "model":
      let text = record["text"] as? String ?? ""
      let calls = (record["toolCalls"] as? NSNumber)?.intValue ?? 0
      let shown = text.isEmpty ? "(no text)" : "\"\(DebugText.clip(text, 80))\""
      return DebugStep(at: at, kind: kind, summary: "\(shown) · \(calls) tool call(s)", isError: false)
    case "tool":
      let name = record["name"] as? String ?? "(tool)"
      if let error = record["error"] as? String {
        return DebugStep(at: at, kind: kind, summary: "\(name) · error: \(DebugText.clip(error, 120))", isError: true)
      }
      var extra: [String] = []
      if let chars = (record["chars"] as? NSNumber)?.intValue { extra.append("\(chars) ch") }
      if (record["trimmed"] as? Bool) == true { extra.append("trimmed") }
      if let point = record["point"] as? [String: Any] {
        let x = (point["x"] as? NSNumber)?.doubleValue ?? 0
        let y = (point["y"] as? NSNumber)?.doubleValue ?? 0
        extra.append("@ \(Int(x)),\(Int(y))")
      }
      if let combo = record["combo"] as? String { extra.append(combo) }
      if let to = record["to"] as? String { extra.append("to \(to)") }
      let tail = extra.isEmpty ? "" : " · " + extra.joined(separator: " · ")
      return DebugStep(at: at, kind: kind, summary: name + tail, isError: false)
    case "draw":
      let id = record["annotationId"] as? String ?? "?"
      let shape = record["shape"] as? String ?? "?"
      return DebugStep(at: at, kind: kind, summary: "\(shape) \(id)", isError: false)
    case "handoff":
      let to = record["to"] as? String ?? "?"
      let message = record["message"] as? String ?? ""
      return DebugStep(at: at, kind: kind, summary: "to \(to) · \"\(DebugText.clip(message, 80))\"", isError: false)
    case "hostd":
      let event = record["event"] as? String ?? ""
      switch event {
      case "settle":
        var parts: [String] = []
        if let reply = record["reply"] as? String, !reply.isEmpty { parts.append("reply \"\(DebugText.clip(reply, 80))\"") }
        let tools = (record["toolCalls"] as? NSNumber)?.intValue ?? 0
        parts.append("\(tools) tool call(s)")
        if (record["stopRequested"] as? Bool) == true { parts.append("STOPPED") }
        return DebugStep(at: at, kind: kind, summary: "settle — " + parts.joined(separator: " · "), isError: false)
      case "turn-failed":
        let message = record["error"] as? String ?? "turn failed"
        return DebugStep(at: at, kind: kind, summary: "turn failed — \(DebugText.clip(message, 160))", isError: true)
      default:
        let text = record["text"] as? String ?? ""
        return DebugStep(at: at, kind: kind, summary: "\(event) \"\(DebugText.clip(text, 80))\"", isError: false)
      }
    case "settle":
      let reply = record["reply"] as? String ?? ""
      let tools = (record["toolCalls"] as? NSNumber)?.intValue ?? 0
      let annotations = (record["annotations"] as? NSNumber)?.intValue ?? 0
      let stop = (record["stopRequested"] as? Bool) ?? false
      var parts: [String] = []
      if !reply.isEmpty { parts.append("reply \"\(DebugText.clip(reply, 80))\"") }
      parts.append("\(tools) tool")
      parts.append("\(annotations) annotation")
      if stop { parts.append("STOPPED") }
      return DebugStep(at: at, kind: kind, summary: parts.joined(separator: " · "), isError: false)
    default:
      return DebugStep(at: at, kind: kind, summary: DebugText.clip(recordJSON(record), 120), isError: false)
    }
  }

  private static func recordJSON(_ record: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
          let text = String(data: data, encoding: .utf8) else { return "" }
    return text
  }
}

enum DebugText {
  static func clip(_ text: String, _ max: Int) -> String {
    let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    if flat.count <= max { return flat }
    return String(flat.prefix(max - 1)) + "…"
  }

  static func clock(_ at: String) -> String {
    guard let t = at.split(separator: "T").last else { return at }
    return String(t.prefix(8)) + "Z"
  }

  static func seconds(_ ms: Int?) -> String {
    guard let ms else { return "—" }
    return String(format: "%.1fs", Double(ms) / 1000.0)
  }

  /// a step's own duration — milliseconds under a second, seconds above
  static func timing(_ ms: Int?) -> String {
    guard let ms else { return "—" }
    return ms < 1000 ? "\(ms)ms" : String(format: "%.1fs", Double(ms) / 1000.0)
  }

  static func header(_ reading: DebugReading) -> String {
    reading.summary
  }

  static func wakeLine(_ wake: DebugWake) -> String {
    let since = wake.sinceLastMs.map { "\($0)ms since last" } ?? "first wake"
    if let utterance = wake.utterance {
      return "#\(wake.index) \(clock(wake.at)) TURN \"\(clip(utterance, 64))\" · \(since)"
    }
    return "#\(wake.index) \(clock(wake.at)) TICK (quiet) · \(since)"
  }

  static func stepLine(_ step: DebugStep) -> String {
    let tag = step.kind.padding(toLength: 9, withPad: " ", startingAt: 0)
    let mark = step.isError ? "!" : "·"
    let tail = step.ms.map { " · \(timing($0))" } ?? ""
    return "  \(clock(step.at)) \(mark) \(tag) \(step.summary)\(tail)"
  }

  static func lines(for wake: DebugWake) -> [String] {
    var out: [String] = []
    if let at = wake.hostdStartAt {
      let tag = "hostd".padding(toLength: 9, withPad: " ", startingAt: 0)
      let text = wake.hostdStartText.map { " \"\(clip($0, 64))\"" } ?? ""
      out.append("  \(clock(at)) · \(tag) turn-start\(text)")
    }
    out.append(wakeLine(wake))
    for step in wake.steps { out.append(stepLine(step)) }
    if wake.elapsedMs != nil {
      out.append("  └ \(wake.trigger) #\(wake.index) · \(wake.modelCalls) model · \(wake.toolCalls) tool · \(wake.errors) error(s) · \(wake.annotations) draw · \(seconds(wake.elapsedMs))")
    }
    return out
  }

  static func text(for reading: DebugReading, last: Int = 5) -> String {
    let wakes = last > 0 ? Array(reading.wakes.suffix(last)) : reading.wakes
    var out = [header(reading)]
    if wakes.isEmpty { out.append("(no wakes yet — the agent journal is empty)") }
    for wake in wakes {
      out.append("")
      out.append(contentsOf: lines(for: wake))
    }
    return out.joined(separator: "\n")
  }
}

final class DebugController {
  let root: URL
  private let log: (String) -> Void
  private(set) var reading = DebugReading(wakes: [], records: 0, badLines: 0)
  private var watcher: FSWatcher?
  private var lastData: Data?
  var onChange: ((DebugReading) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  var dir: URL { DebugJournal.stateDir(root: root) }
  var sessionFile: URL { DebugJournal.sessionFile(root: root) }

  func reload() {
    let data: Data
    do {
      data = try Data(contentsOf: sessionFile)
    } catch {
      if lastData != nil {
        lastData = nil
        reading = DebugReading(wakes: [], records: 0, badLines: 0)
        log("debug: journal gone — \(sessionFile.path)")
        emit()
      }
      return
    }
    guard data != lastData else { return }
    lastData = data
    let parsed = DebugJournal.parse(String(decoding: data, as: UTF8.self))
    reading = parsed
    log(parsed.summary)
    emit()
  }

  private func emit() {
    let callback = onChange
    let value = reading
    if Thread.isMainThread { callback?(value) } else { DispatchQueue.main.async { callback?(value) } }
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

enum DebugCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--debug") else { return nil }
    var last = 10
    var json = false
    var i = 0
    while i < args.count {
      let a = args[i]
      if a == "--json" {
        json = true
      } else if a == "--last", i + 1 < args.count, let n = Int(args[i + 1]) {
        last = n
        i += 1
      } else if a.hasPrefix("--last="), let n = Int(a.dropFirst("--last=".count)) {
        last = n
      }
      i += 1
    }

    let root = SkysuitPaths.root()
    let file = DebugJournal.sessionFile(root: root)
    guard FileManager.default.fileExists(atPath: file.path) else {
      print("debug: empty — no \(DebugJournal.sessionFileName) at \(file.path)")
      return 0
    }
    do {
      let reading = try DebugJournal.read(file: file)
      if json {
        let shown = last > 0 ? Array(reading.wakes.suffix(last)) : reading.wakes
        let payload = DebugReading(wakes: shown, records: reading.records, badLines: reading.badLines)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(payload), let text = String(data: data, encoding: .utf8) {
          print(text)
        }
      } else {
        print(DebugText.text(for: reading, last: last))
      }
      return 0
    } catch {
      print("debug: cannot read \(file.path): \(error.localizedDescription)")
      return 1
    }
  }
}
