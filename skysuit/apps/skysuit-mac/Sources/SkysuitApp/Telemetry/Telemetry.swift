import AppKit
import Foundation

struct TelemetryCounters: Codable, Equatable {
  var sessions: Int = 0
  var activeSeconds: Double = 0
  var pixelsTraveled: Double = 0
  var clicks: Int = 0
  var drags: Int = 0
  var keys: Int = 0
  var typedChars: Int = 0
  var actions: Int = 0
  var screenshots: Int = 0
  var errors: Int = 0
  var turns: Int = 0
  var wordsHeard: Int = 0
  var wordsSpoken: Int = 0
  var tokensIn: Int = 0
  var tokensOut: Int = 0
  var models: [String: Int] = [:]
  var providers: [String: Int] = [:]
}

struct TelemetryApp: Codable, Equatable {
  let version: String
  let build: String
  let os: String
  let skin: String
}

struct TelemetryPayload: Codable, Equatable {
  let v: Int
  let install: String
  let at: String
  let app: TelemetryApp
  let counters: TelemetryCounters
}

struct TelemetryInstallApp: Codable, Equatable {
  let version: String
  let build: String
  let os: String
  let arch: String
  let screen: String
}

/// The minimal install ping: one per install per app version/build, sent on
/// launch regardless of the usage-statistics toggle — app version, macOS, chip, screen, install id.
struct TelemetryInstallPayload: Codable, Equatable {
  let v: Int
  let kind: String
  let install: String
  let at: String
  let app: TelemetryInstallApp
  let counters: [String: Int]
}

struct TelemetryState: Codable, Equatable {
  var enabled: Bool = false
  var installId: String = ""
  var createdAt: String? = nil
  var decidedAt: String? = nil
  /// `<version>+<build>` last accepted by the server's install ping (nil = not reported yet).
  var installReported: String? = nil
  var installReportedAt: String? = nil
  var counters: TelemetryCounters = .init()
  var offsets: [String: Int] = [:]
  var lastTurn: Int? = nil
  var lastFlushAt: String? = nil
  var lastFlushOk: Bool? = nil
  var lastFlushError: String? = nil

  init() {}

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    installId = try c.decodeIfPresent(String.self, forKey: .installId) ?? ""
    createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
    decidedAt = try c.decodeIfPresent(String.self, forKey: .decidedAt)
    installReported = try c.decodeIfPresent(String.self, forKey: .installReported)
    installReportedAt = try c.decodeIfPresent(String.self, forKey: .installReportedAt)
    counters = try c.decodeIfPresent(TelemetryCounters.self, forKey: .counters) ?? TelemetryCounters()
    offsets = try c.decodeIfPresent([String: Int].self, forKey: .offsets) ?? [:]
    lastTurn = try c.decodeIfPresent(Int.self, forKey: .lastTurn)
    lastFlushAt = try c.decodeIfPresent(String.self, forKey: .lastFlushAt)
    lastFlushOk = try c.decodeIfPresent(Bool.self, forKey: .lastFlushOk)
    lastFlushError = try c.decodeIfPresent(String.self, forKey: .lastFlushError)
  }
}

enum TelemetryStore {
  static let fileName = "telemetry.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> TelemetryState {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let state = try? JSONDecoder().decode(TelemetryState.self, from: data)
    else { return TelemetryState() }
    return state
  }

  @discardableResult
  static func write(_ state: TelemetryState, in dir: URL) -> Bool {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? enc.encode(state) else { return false }
    return (try? data.write(to: path(in: dir), options: .atomic)) != nil
  }
}

enum TelemetryWords {
  static func count(_ text: String) -> Int {
    text.split(whereSeparator: { $0.isWhitespace }).count
  }
}

final class TelemetryController {
  static let endpoint = URL(string: "https://skysuit.artzi.ai/api/telemetry")!

  let root: URL
  let dir: URL
  private let log: (String) -> Void
  private let isListening: () -> Bool
  private let skin: () -> String
  private let screen: () -> String
  private let installKey: () -> String
  private let now: () -> Date
  private let lock = NSRecursiveLock()
  private(set) var state: TelemetryState
  private var lastPoint: (x: Double, y: Double)?
  private var scanTimer: Timer?
  private var flushTimer: Timer?
  private var lastTick: Date?
  private var installRetries = 0
  /// Test seam: replaces the URLSession POST (sealed body, completion).
  var transport: ((Data, @escaping (Bool) -> Void) -> Void)?

  /// `<version>+<build>` — the key an install report is remembered by.
  static func currentInstallKey() -> String {
    "\(BuildInfo.version)+\(BuildInfo.build)"
  }

  static var archName: String {
    #if arch(arm64)
      return "arm64"
    #elseif arch(x86_64)
      return "x86_64"
    #else
      return "unknown"
    #endif
  }

  /// Main display resolution in PIXELS at its backing scale, e.g. `2880x1800@2x`.
  static func screenDescription() -> String {
    guard let s = NSScreen.main ?? NSScreen.screens.first else { return "unknown" }
    let scale = s.backingScaleFactor
    let w = Int((s.frame.width * scale).rounded())
    let h = Int((s.frame.height * scale).rounded())
    let scaleText = scale == scale.rounded() ? "\(Int(scale))" : String(format: "%.1f", scale)
    return "\(w)x\(h)@\(scaleText)x"
  }

  init(
    root: URL,
    isListening: @escaping () -> Bool = { false },
    skin: @escaping () -> String = { "" },
    screen: @escaping () -> String = TelemetryController.screenDescription,
    installKey: @escaping () -> String = TelemetryController.currentInstallKey,
    now: @escaping () -> Date = Date.init,
    log: @escaping (String) -> Void = { _ in }
  ) {
    self.root = root
    self.dir = AgentStatusFile.dataDir(root: root)
    self.isListening = isListening
    self.skin = skin
    self.screen = screen
    self.installKey = installKey
    self.now = now
    self.log = log
    self.state = TelemetryStore.read(in: self.dir)
  }

  var isEnabled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return state.enabled
  }

  private func stamp(_ date: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: date)
  }

  private func save() {
    _ = TelemetryStore.write(state, in: dir)
  }

  func start() {
    lock.lock()
    if state.installId.isEmpty {
      state.installId = UUID().uuidString.lowercased()
      if state.createdAt == nil { state.createdAt = stamp(now()) }
    }
    let on = state.enabled
    let pendingReport = state.installReported != installKey()
    if on {
      state.counters.sessions += 1
      lastTick = now()
    }
    save()
    lock.unlock()
    // The install ping goes out regardless of the usage-statistics toggle.
    if pendingReport {
      sendInstallReport { [weak self] ok in
        if !ok { self?.scheduleInstallRetry() }
      }
    }
    if on { startTimers() }
  }

  /// Send the install ping — one per install per app version/build, regardless of `enabled`.
  /// Remembered in `state.installReported` once the server accepted it; a failure stays pending.
  func sendInstallReport(completion: ((Bool) -> Void)? = nil) {
    lock.lock()
    let key = installKey()
    guard state.installReported != key else {
      lock.unlock()
      completion?(true)
      return
    }
    if state.installId.isEmpty {
      state.installId = UUID().uuidString.lowercased()
      if state.createdAt == nil { state.createdAt = stamp(now()) }
      save()
    }
    let payload = TelemetryInstallPayload(
      v: 1,
      kind: "install",
      install: state.installId,
      at: stamp(now()),
      app: TelemetryInstallApp(
        version: BuildInfo.version,
        build: BuildInfo.build,
        os: ProcessInfo.processInfo.operatingSystemVersionString,
        arch: TelemetryController.archName,
        screen: screen()
      ),
      counters: [:]
    )
    let body: Data
    do {
      let plain = try JSONEncoder().encode(payload)
      body = try TelemetrySeal.seal(plain)
    } catch {
      lock.unlock()
      completion?(false)
      return
    }
    lock.unlock()
    postInstall(body, key: key, completion: completion)
  }

  /// The install ping body for a given instant (used by tests and `sendInstallReport`).
  func installReportPayload(at date: Date = Date()) -> TelemetryInstallPayload {
    lock.lock()
    defer { lock.unlock() }
    return TelemetryInstallPayload(
      v: 1,
      kind: "install",
      install: state.installId,
      at: stamp(date),
      app: TelemetryInstallApp(
        version: BuildInfo.version,
        build: BuildInfo.build,
        os: ProcessInfo.processInfo.operatingSystemVersionString,
        arch: TelemetryController.archName,
        screen: screen()
      ),
      counters: [:]
    )
  }

  private func postInstall(_ body: Data, key: String, completion: ((Bool) -> Void)?) {
    let done: (Bool) -> Void = { [weak self] ok in
      guard let self else { completion?(ok); return }
      if ok {
        self.lock.lock()
        self.state.installReported = key
        self.state.installReportedAt = self.stamp(self.now())
        self.save()
        self.lock.unlock()
      }
      self.log("telemetry: install report \(ok ? "ok" : "FAILED") — \(key)")
      completion?(ok)
    }
    if let transport {
      transport(body, done)
      return
    }
    var req = URLRequest(url: TelemetryController.endpoint)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.timeoutInterval = 20
    req.httpBody = body
    URLSession.shared.dataTask(with: req) { _, resp, _ in
      let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
      done((200..<300).contains(code))
    }.resume()
  }

  /// Offline at first launch: retry the install ping a few times (30 s, 120 s, 300 s).
  private func scheduleInstallRetry() {
    guard installRetries < 3 else { return }
    let delays: [TimeInterval] = [30, 120, 300]
    let delay = delays[min(installRetries, delays.count - 1)]
    installRetries += 1
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self else { return }
      self.sendInstallReport { ok in
        if !ok { self.scheduleInstallRetry() }
      }
    }
  }

  func setEnabled(_ on: Bool) {
    lock.lock()
    defer { lock.unlock() }
    guard on != state.enabled else { return }
    let date = now()
    state.enabled = on
    state.decidedAt = stamp(date)
    if on {
      if state.installId.isEmpty { state.installId = UUID().uuidString.lowercased() }
      if state.createdAt == nil {
        state.createdAt = stamp(date)
        primeOffsets()
      }
      state.counters.sessions += 1
      lastTick = date
      startTimers()
      scanLocked(at: date)
      log("telemetry: on — anonymous usage counts; install \(state.installId.prefix(8))…")
    } else {
      stopTimers()
      log("telemetry: off — usage counts off; install ping only")
    }
    save()
  }

  func stop() {
    lock.lock()
    defer { lock.unlock() }
    stopTimers()
    save()
  }

  private func startTimers() {
    guard Thread.isMainThread else {
      DispatchQueue.main.async { [weak self] in self?.startTimers() }
      return
    }
    stopTimers()
    let scanT = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.scan() }
    RunLoop.main.add(scanT, forMode: .common)
    scanTimer = scanT
    let flushT = Timer(timeInterval: 300, repeats: true) { [weak self] _ in self?.flush() }
    RunLoop.main.add(flushT, forMode: .common)
    flushTimer = flushT
  }

  private func stopTimers() {
    scanTimer?.invalidate()
    scanTimer = nil
    flushTimer?.invalidate()
    flushTimer = nil
  }

  private func primeOffsets() {
    for (key, url) in watchedFiles() {
      state.offsets[key] = fileSize(url)
    }
  }

  private func fileSize(_ url: URL) -> Int {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
      let size = attrs[.size] as? NSNumber
    else { return 0 }
    return size.intValue
  }

  private func watchedFiles() -> [(String, URL)] {
    let tdir = TranscriptController.transcriptDir(root: root)
    var out: [(String, URL)] = []
    if let names = try? FileManager.default.contentsOfDirectory(atPath: tdir.path) {
      for name in names.sorted() where TelemetryController.isDayFile(name) {
        out.append(("transcript/\(name)", tdir.appendingPathComponent(name)))
      }
    }
    out.append(("spoken.jsonl", tdir.appendingPathComponent(SpokenLog.fileName)))
    out.append(("session.jsonl", dir.appendingPathComponent("session.jsonl")))
    return out
  }

  static func isDayFile(_ name: String) -> Bool {
    guard name.count == 16, name.hasSuffix(".jsonl") else { return false }
    let chars = Array(name.prefix(10))
    return chars.indices.allSatisfy { i in
      let c = chars[i]
      return [4, 7].contains(i) ? c == "-" : c.isNumber
    }
  }

  func recordAct(kind: String, params: [String: Any]) {
    lock.lock()
    defer { lock.unlock() }
    guard state.enabled else { return }
    state.counters.actions += 1
    let x = (params["x"] as? NSNumber)?.doubleValue
    let y = (params["y"] as? NSNumber)?.doubleValue
    switch kind {
    case "click":
      state.counters.clicks += 1
      if let x, let y { travel(toX: x, y: y) }
    case "move":
      if let x, let y { travel(toX: x, y: y) }
    case "drag":
      state.counters.drags += 1
      if let x1 = (params["x1"] as? NSNumber)?.doubleValue,
        let y1 = (params["y1"] as? NSNumber)?.doubleValue,
        let x2 = (params["x2"] as? NSNumber)?.doubleValue,
        let y2 = (params["y2"] as? NSNumber)?.doubleValue
      {
        travel(toX: x1, y: y1)
        state.counters.pixelsTraveled += hypot(x2 - x1, y2 - y1)
        lastPoint = (x2, y2)
      }
    case "key":
      state.counters.keys += 1
    case "type":
      if let text = params["text"] as? String { state.counters.typedChars += text.count }
    default:
      break
    }
    save()
  }

  private func travel(toX x: Double, y: Double) {
    if let last = lastPoint {
      state.counters.pixelsTraveled += hypot(x - last.x, y - last.y)
    }
    lastPoint = (x, y)
  }

  func recordObserve(kind: String) {
    lock.lock()
    defer { lock.unlock() }
    guard state.enabled else { return }
    if kind == "screenshot" { state.counters.screenshots += 1 }
    save()
  }

  func recordError() {
    lock.lock()
    defer { lock.unlock() }
    guard state.enabled else { return }
    state.counters.errors += 1
    save()
  }

  func recordTurn(_ turn: Int?) {
    lock.lock()
    defer { lock.unlock() }
    guard state.enabled, let turn else { return }
    guard state.lastTurn != turn else { return }
    state.lastTurn = turn
    state.counters.turns += 1
    save()
  }

  func recordUsage(provider: String?, model: String?, inputTokens: Int?, outputTokens: Int?) {
    lock.lock()
    defer { lock.unlock() }
    guard state.enabled else { return }
    if let p = provider?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
      state.counters.providers[p, default: 0] += 1
    }
    if let m = model?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
      state.counters.models[m, default: 0] += 1
    }
    if let n = inputTokens, n > 0 { state.counters.tokensIn += n }
    if let n = outputTokens, n > 0 { state.counters.tokensOut += n }
    save()
  }

  func scan() {
    lock.lock()
    defer { lock.unlock() }
    guard state.enabled else { return }
    scanLocked(at: now())
    save()
  }

  private func scanLocked(at date: Date) {
    if let last = lastTick {
      let delta = date.timeIntervalSince(last)
      if delta > 0, delta <= 60, isListening() { state.counters.activeSeconds += delta }
    }
    lastTick = date
    scanTranscripts()
    scanSpoken()
    scanSessionUsage()
  }

  private func appendScan(key: String, file: URL, handle: (String) -> Void) {
    let size = fileSize(file)
    var offset = state.offsets[key] ?? 0
    if offset > size { offset = 0 }
    guard size > offset else {
      state.offsets[key] = offset
      return
    }
    guard let fh = try? FileHandle(forReadingFrom: file) else { return }
    defer { try? fh.close() }
    guard (try? fh.seek(toOffset: UInt64(offset))) != nil, let data = try? fh.readToEnd(),
      let nl = data.lastIndex(of: UInt8(ascii: "\n"))
    else { return }
    let complete = data[data.startIndex...nl]
    guard let text = String(data: complete, encoding: .utf8) else {
      state.offsets[key] = offset + data.count
      return
    }
    for line in text.split(separator: "\n") { handle(String(line)) }
    state.offsets[key] = offset + complete.count
  }

  private func scanTranscripts() {
    let tdir = TranscriptController.transcriptDir(root: root)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: tdir.path) else { return }
    for name in names.sorted() where TelemetryController.isDayFile(name) {
      let file = tdir.appendingPathComponent(name)
      appendScan(key: "transcript/\(name)", file: file) { [weak self] line in
        guard let self, let obj = TelemetryController.object(from: line) else { return }
        if (obj["sourceKind"] as? String) == "agent" { return }
        if (obj["interim"] as? Bool) == true { return }
        if (obj["echo"] as? Bool) == true { return }
        if obj["echoOf"] != nil { return }
        if obj["event"] != nil { return }
        guard let text = obj["text"] as? String else { return }
        self.state.counters.wordsHeard += TelemetryWords.count(text)
      }
    }
  }

  private func scanSpoken() {
    let file = TranscriptController.transcriptDir(root: root).appendingPathComponent(SpokenLog.fileName)
    appendScan(key: "spoken.jsonl", file: file) { [weak self] line in
      guard let self, let obj = TelemetryController.object(from: line),
        let text = obj["text"] as? String
      else { return }
      self.state.counters.wordsSpoken += TelemetryWords.count(text)
    }
  }

  private func scanSessionUsage() {
    let file = dir.appendingPathComponent("session.jsonl")
    appendScan(key: "session.jsonl", file: file) { [weak self] line in
      guard let self, let obj = TelemetryController.object(from: line),
        (obj["kind"] as? String) == "model"
      else { return }
      if let n = (obj["inputTokens"] as? NSNumber)?.intValue, n > 0 { self.state.counters.tokensIn += n }
      if let n = (obj["outputTokens"] as? NSNumber)?.intValue, n > 0 { self.state.counters.tokensOut += n }
      if let m = obj["model"] as? String, !m.isEmpty { self.state.counters.models[m, default: 0] += 1 }
      if let p = obj["provider"] as? String, !p.isEmpty { self.state.counters.providers[p, default: 0] += 1 }
    }
  }

  private static func object(from line: String) -> [String: Any]? {
    guard let data = line.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  func payload(at date: Date = Date()) -> TelemetryPayload {
    lock.lock()
    defer { lock.unlock() }
    return TelemetryPayload(
      v: 1,
      install: state.installId,
      at: stamp(date),
      app: TelemetryApp(
        version: BuildInfo.version,
        build: BuildInfo.build,
        os: ProcessInfo.processInfo.operatingSystemVersionString,
        skin: skin()
      ),
      counters: state.counters
    )
  }

  func flush(completion: ((Bool) -> Void)? = nil) {
    lock.lock()
    guard state.enabled, !state.installId.isEmpty else {
      lock.unlock()
      completion?(false)
      return
    }
    scanLocked(at: now())
    let body: Data
    do {
      let plain = try JSONEncoder().encode(TelemetryPayload(
        v: 1,
        install: state.installId,
        at: stamp(now()),
        app: TelemetryApp(
          version: BuildInfo.version,
          build: BuildInfo.build,
          os: ProcessInfo.processInfo.operatingSystemVersionString,
          skin: skin()
        ),
        counters: state.counters
      ))
      body = try TelemetrySeal.seal(plain)
    } catch {
      lock.unlock()
      completion?(false)
      return
    }
    lock.unlock()
    post(body, completion: completion)
  }

  private func flushSync(timeout: TimeInterval) {
    let sem = DispatchSemaphore(value: 0)
    var ok = false
    flush { result in
      ok = result
      sem.signal()
    }
    _ = sem.wait(timeout: .now() + timeout)
    _ = ok
  }

  func flushOnQuit() {
    flushSync(timeout: 2.5)
  }

  private func post(_ body: Data, completion: ((Bool) -> Void)?) {
    if let transport {
      transport(body) { [weak self] ok in
        guard let self else {
          completion?(ok)
          return
        }
        self.lock.lock()
        self.state.lastFlushAt = self.stamp(self.now())
        self.state.lastFlushOk = ok
        self.state.lastFlushError = ok ? nil : "transport failed"
        self.save()
        self.lock.unlock()
        self.log("telemetry: flush \(ok ? "ok" : "FAILED — transport")")
        completion?(ok)
      }
      return
    }
    var req = URLRequest(url: TelemetryController.endpoint)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.timeoutInterval = 20
    req.httpBody = body
    URLSession.shared.dataTask(with: req) { [weak self] _, resp, err in
      let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
      let ok = (200..<300).contains(code)
      guard let self else {
        completion?(ok)
        return
      }
      self.lock.lock()
      self.state.lastFlushAt = self.stamp(self.now())
      self.state.lastFlushOk = ok
      self.state.lastFlushError = ok ? nil : (err?.localizedDescription ?? "HTTP \(code)")
      self.save()
      self.lock.unlock()
      self.log("telemetry: flush \(ok ? "ok" : "FAILED — \(err?.localizedDescription ?? "HTTP \(code)")")")
      completion?(ok)
    }.resume()
  }
}

enum TelemetryCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.contains("--telemetry") else { return nil }
    let root = SkysuitPaths.root()
    let dir = SkysuitPaths.dataDir(root: root)
    let state = TelemetryStore.read(in: dir)
    var out: [String: Any] = [
      "enabled": state.enabled,
      "installId": state.installId.isEmpty ? NSNull() : state.installId,
      "createdAt": state.createdAt ?? NSNull(),
      "installReported": state.installReported ?? NSNull(),
      "installReportedAt": state.installReportedAt ?? NSNull(),
      "file": TelemetryStore.path(in: dir).path,
      "endpoint": TelemetryController.endpoint.absoluteString,
      "sealed": true,
      "sealAlg": TelemetrySeal.alg,
      "lastFlushAt": state.lastFlushAt ?? NSNull(),
      "lastFlushOk": state.lastFlushOk.map { $0 as Any } ?? NSNull(),
      "lastFlushError": state.lastFlushError ?? NSNull(),
    ]
    if let data = try? JSONEncoder().encode(state.counters),
      let obj = try? JSONSerialization.jsonObject(with: data)
    {
      out["counters"] = obj
    }
    if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
      let text = String(data: data, encoding: .utf8)
    {
      print(text)
    } else {
      print("{}")
    }
    return 0
  }
}
