import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

/// THE ASSIST SESSION — the ASSISTED machine's side:
/// the wearer asks for help, the relay hands back a 6-char code to read aloud, an agent
/// links onto this Mac, every action it wants is a card (Allow once · Allow for this
/// session (per category) · Deny), a live indicator says what is happening, and Stop
/// ends it. The relay is artzi-stack `skysuit-web` (`/api/assist/*`, live on staging).
///
/// What lives here:
///   · the relay shapes (AssistCreated · AssistRequestView · AssistAction · AssistPoll)
///   · AssistRelayClient — the URLSession calls (`X-Assist-Key` on every poll)
///   · AssistSessionModel — the pure state machine (phase, session categories, card
///     queue, which actions may run) so the behaviour is testable without a network
///   · AssistExecFiles — the bridge to hostd (the host's own tools): the app writes the
///     approved actions to `<data>/assist-exec.json`; hostd runs them and writes one
///     `<data>/assist-results/<id>.json` each; the app posts each result to the relay
///   · AssistSessionController — the wiring: poll every ~2 s, cards, indicator, exec

// MARK: — arbitrary JSON (the relay's `ask` / `result` are string-or-object)

enum AssistJSON: Codable, Equatable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case object([String: AssistJSON])
  case array([AssistJSON])
  case null

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Double.self) {
      self = .number(value)
    } else if let value = try? container.decode([String: AssistJSON].self) {
      self = .object(value)
    } else if let value = try? container.decode([AssistJSON].self) {
      self = .array(value)
    } else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON value")
    }
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .string(let value): try container.encode(value)
    case .number(let value): try container.encode(value)
    case .bool(let value): try container.encode(value)
    case .object(let value): try container.encode(value)
    case .array(let value): try container.encode(value)
    case .null: try container.encodeNil()
    }
  }

  var stringValue: String? {
    if case .string(let value) = self { return value }
    return nil
  }

  var objectValue: [String: AssistJSON]? {
    if case .object(let value) = self { return value }
    return nil
  }

  /// The JSON value as a Foundation object (for JSONSerialization bodies).
  var anyValue: Any {
    switch self {
    case .string(let value): return value
    case .number(let value): return value
    case .bool(let value): return value
    case .object(let value): return value.mapValues { $0.anyValue }
    case .array(let value): return value.map { $0.anyValue }
    case .null: return NSNull()
    }
  }
}

// MARK: — relay shapes

struct AssistCreated: Codable, Equatable {
  var id: String
  var code: String
  var key: String
  var expiresAt: String?
  var status: String?
  var pollSec: Int?
}

struct AssistRequestView: Codable, Equatable {
  var id: String
  var machine: String?
  var install: String?
  /// WHO is assisting (given by the assister at /link; ) — nil when it linked unnamed.
  var assisterName: String? = nil
  var status: String
  var sessionCategories: [String]?
  var createdAt: String?
  var expiresAt: String?
  var linkedAt: String?
  var endedAt: String?
}

struct AssistAction: Codable, Equatable {
  var id: String
  var requestId: String?
  var category: String
  var ask: AssistJSON?
  var status: String
  var decision: String?
  var result: AssistJSON?
  var createdAt: String?
  var answeredAt: String?
  var completedAt: String?
}

struct AssistPoll: Codable, Equatable {
  var role: String
  var request: AssistRequestView
  var actions: [AssistAction]
}

/// POST /api/assist/request/:id/link → the assister's own key.
struct AssistLinked: Codable, Equatable {
  var id: String?
  var key: String
  var status: String?
}

/// The latest frame the assisted machine pushed.
struct AssistFrame: Codable, Equatable {
  var jpegB64: String
  var at: String?
  var w: Int?
  var h: Int?
}

struct AssistFramePoll: Codable, Equatable {
  var role: String?
  var status: String?
  var frame: AssistFrame?
}

struct AssistAsked: Codable, Equatable {
  var action: AssistAction
}

enum AssistText {
  /// The categories that mean "let the assister look at this Mac's screen".
  static let screenCategories: Set<String> = ["screen-view", "screen-mac", "screen"]

  static func isScreenCategory(_ category: String) -> Bool {
    screenCategories.contains(category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
  }

  /// The plain-English name of an action category.
  static func categoryLabel(_ category: String) -> String {
    switch category.lowercased() {
    case "screen-mac", "screen", "screen-view": return "see your screen"
    case "shell": return "run a command"
    case "logs": return "read the system logs"
    default: return category
    }
  }

  /// The command/ask line a card leads with, when the ask carries one.
  static func askLine(_ action: AssistAction) -> String? {
    guard let ask = action.ask else { return nil }
    switch ask {
    case .string(let value):
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    case .object(let object):
      if let command = object["command"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
        !command.isEmpty
      {
        return command
      }
      if let text = object["ask"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
        !text.isEmpty
      {
        return text
      }
      return nil
    default:
      return nil
    }
  }

  /// The indicator's who-line: who is assisting (when the relay knows the name given at /link)
  /// + the assist id. Without a name it keeps the original "An agent is connected to …".
  static func connectedLine(assister: String?, machine: String, id: String) -> String {
    let name = assister?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if name.isEmpty { return "An agent is connected to \(machine) · assist \(id)" }
    return "\(name) is assisting this Mac · assist \(id)"
  }

  /// One line for the live indicator: what the agent is doing right now.
  static func actionLine(_ action: AssistAction) -> String {
    let label = categoryLabel(action.category)
    if let ask = askLine(action) { return "\(label) — \(ask)" }
    return label
  }

  /// The categorical WARNING under "Allow for this session".
  static func sessionWarning(_ category: String) -> String {
    "From now on: every “\(categoryLabel(category))” action runs without asking, for the rest of this assist session. It dies when the session ends."
  }
}

// MARK: — the relay client

struct AssistRelayError: Error, LocalizedError, Equatable {
  let status: Int
  let code: String
  var errorDescription: String? { code }

  /// 409 not_allowed_or_done — the action was already answered/completed: a stale result.
  var isAlreadyDone: Bool { status == 409 && code == "not_allowed_or_done" }
}

protocol AssistRelay {
  func create(machine: String, install: String) async throws -> AssistCreated
  func poll(id: String, key: String) async throws -> AssistPoll
  func answer(id: String, key: String, actionId: String, decision: String) async throws
  func result(id: String, key: String, actionId: String, result: AssistJSON) async throws
  func end(id: String, key: String) async throws
  /// the assister's side; name = who is assisting (shown on the assisted indicator)
  func link(id: String, code: String, name: String?) async throws -> AssistLinked
  func ask(id: String, key: String, category: String) async throws -> AssistAction
  func pushFrame(id: String, key: String, frame: AssistFrame) async throws
  func fetchFrame(id: String, key: String) async throws -> AssistFrame?
}

final class AssistRelayClient: AssistRelay {
  /// The prod relay (skysuit.artzi.ai, the skysuit-web service) — staging was the
  /// build-up default until the assist flow shipped.
  static let defaultBase = "https://skysuit.artzi.ai"

  let base: URL
  private let session: URLSession

  init(base: URL? = nil, session: URLSession = .shared) {
    let env = ProcessInfo.processInfo.environment["SKYSUIT_ASSIST_BASE"]
    let chosen = base ?? env.flatMap { URL(string: $0) } ?? URL(string: Self.defaultBase)!
    self.base = chosen
    self.session = session
  }

  func url(_ path: String) -> URL {
    let root = base.absoluteString.hasSuffix("/") ? String(base.absoluteString.dropLast()) : base.absoluteString
    return URL(string: root + path) ?? base
  }

  private func call(
    _ method: String,
    _ path: String,
    key: String? = nil,
    body: [String: Any]? = nil
  ) async throws -> [String: Any] {
    var request = URLRequest(url: url(path))
    request.httpMethod = method
    request.timeoutInterval = 20
    if let key { request.setValue(key, forHTTPHeaderField: "X-Assist-Key") }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    guard (200..<300).contains(status) else {
      let code = (parsed["error"] as? String) ?? "http_\(status)"
      throw AssistRelayError(status: status, code: code)
    }
    return parsed
  }

  private func decode<T: Decodable>(_ type: T.Type, _ object: [String: Any]) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: object)
    return try JSONDecoder().decode(type, from: data)
  }

  func create(machine: String, install: String) async throws -> AssistCreated {
    let body = try await call("POST", "/api/assist/request", body: ["machine": machine, "install": install])
    return try decode(AssistCreated.self, body)
  }

  func poll(id: String, key: String) async throws -> AssistPoll {
    let body = try await call("GET", "/api/assist/request/\(id)", key: key)
    return try decode(AssistPoll.self, body)
  }

  func answer(id: String, key: String, actionId: String, decision: String) async throws {
    _ = try await call(
      "POST", "/api/assist/request/\(id)/actions/\(actionId)/answer", key: key,
      body: ["decision": decision])
  }

  func result(id: String, key: String, actionId: String, result: AssistJSON) async throws {
    _ = try await call(
      "POST", "/api/assist/request/\(id)/actions/\(actionId)/result", key: key,
      body: ["result": result.anyValue])
  }

  func end(id: String, key: String) async throws {
    _ = try await call("POST", "/api/assist/request/\(id)/end", key: key)
  }

  func link(id: String, code: String, name: String?) async throws -> AssistLinked {
    var payload: [String: Any] = ["code": code]
    if let name, !name.isEmpty { payload["assisterName"] = name }
    let body = try await call("POST", "/api/assist/request/\(id)/link", body: payload)
    return try decode(AssistLinked.self, body)
  }

  func ask(id: String, key: String, category: String) async throws -> AssistAction {
    let body = try await call(
      "POST", "/api/assist/request/\(id)/actions", key: key, body: ["category": category])
    return try decode(AssistAsked.self, body).action
  }

  func pushFrame(id: String, key: String, frame: AssistFrame) async throws {
    var payload: [String: Any] = ["jpegB64": frame.jpegB64]
    if let at = frame.at { payload["at"] = at }
    if let w = frame.w { payload["w"] = w }
    if let h = frame.h { payload["h"] = h }
    _ = try await call("POST", "/api/assist/request/\(id)/frame", key: key, body: payload)
  }

  func fetchFrame(id: String, key: String) async throws -> AssistFrame? {
    do {
      let body = try await call("GET", "/api/assist/request/\(id)/frame", key: key)
      return try decode(AssistFramePoll.self, body).frame
    } catch let error as AssistRelayError where error.status == 404 {
      return nil  // no_frame yet (or the request is gone)
    }
  }
}

// MARK: — the assisted screen frame 

/// A small JPEG snapshot of THIS Mac's screen, pushed to the relay while the owner has
/// allowed a screen category — the assister's ASSISTED SCREEN panel draws it. Scaled to
/// `maxWidth` (the panel is a card, not a 5K desktop) and JPEG-encoded (~0.5).
enum AssistScreenCapture {
  struct Shot: Equatable {
    var jpegBase64: String
    var w: Int
    var h: Int
  }

  static func canCapture() -> Bool { CGPreflightScreenCaptureAccess() }

  static func encode(_ image: CGImage, quality: CGFloat = 0.5) -> Shot? {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    else { return nil }
    return Shot(jpegBase64: data.base64EncodedString(), w: image.width, h: image.height)
  }

  /// One snapshot of the main display (ScreenCaptureKit, macOS 14+), scaled + JPEG-encoded.
  @available(macOS 14.0, *)
  static func snapshot(maxWidth: CGFloat = 960, quality: CGFloat = 0.5) async -> Shot? {
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true)
      guard
        let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
          ?? content.displays.first
      else { return nil }
      let filter = SCContentFilter(display: display, excludingWindows: [])
      let config = SCStreamConfiguration()
      let scale = min(1, maxWidth / CGFloat(max(1, display.width)))
      config.width = max(1, Int(CGFloat(display.width) * scale))
      config.height = max(1, Int(CGFloat(display.height) * scale))
      config.showsCursor = false
      let image = try await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: config)
      return encode(image, quality: quality)
    } catch {
      return nil
    }
  }
}

// MARK: — the state machine (pure, no network, no UI)

enum AssistPhase: Equatable {
  case idle
  case open(id: String, code: String, expiresAt: String?)
  case linked(id: String)
  case ended
}

enum AssistEffect: Equatable {
  /// the assister just linked — the indicator goes up
  case linked(id: String)
  /// a pending action the owner must answer: show the approval card
  case card(AssistAction)
  /// the category is session-allowed — answer `session` with no card
  case autoAllow(AssistAction)
  /// allowed and not run yet: hand it to the executor
  case execute(AssistAction)
  /// the session ended (by either side) or expired
  case ended
}

final class AssistSessionModel {
  private(set) var phase: AssistPhase = .idle
  private(set) var requestId: String?
  private(set) var code: String?
  private(set) var expiresAt: String?
  /// who the assister said it is at /link (nil until linked, or when it linked unnamed)
  private(set) var assisterName: String?
  private(set) var sessionCategories: Set<String> = []
  private(set) var actions: [AssistAction] = []
  /// the action whose card is on screen
  private(set) var shownCard: String?
  /// pending actions waiting for their turn on the card
  private(set) var cardQueue: [AssistAction] = []
  /// actions this process already answered (so a poll never re-asks)
  private(set) var answered: Set<String> = []
  /// actions handed to the executor (or running)
  private(set) var executing: Set<String> = []
  /// actions whose result was posted (or denied)
  private(set) var completed: Set<String> = []

  var isActive: Bool {
    switch phase {
    case .idle, .ended: return false
    case .open, .linked: return true
    }
  }

  func opened(_ created: AssistCreated) {
    phase = .open(id: created.id, code: created.code, expiresAt: created.expiresAt)
    requestId = created.id
    code = created.code
    expiresAt = created.expiresAt
    assisterName = nil
  }

  /// Fold one poll into the state and say what the controller must do next.
  func apply(_ poll: AssistPoll) -> [AssistEffect] {
    actions = poll.actions
    var effects: [AssistEffect] = []
    let status = poll.request.status
    if status == "ended" || status == "expired" {
      if phase != .ended {
        phase = .ended
        shownCard = nil
        cardQueue = []
        effects.append(.ended)
      }
      return effects
    }
    if status == "linked" {
      sessionCategories = Set(poll.request.sessionCategories ?? [])
      if let name = poll.request.assisterName?.trimmingCharacters(in: .whitespacesAndNewlines),
        !name.isEmpty
      {
        assisterName = name
      }
      var wasLinked = false
      if case .linked = phase { wasLinked = true }
      phase = .linked(id: poll.request.id)
      if !wasLinked { effects.append(.linked(id: poll.request.id)) }
    }
    for action in poll.actions {
      switch action.status {
      case "pending":
        if sessionCategories.contains(action.category) {
          if !answered.contains(action.id) {
            answered.insert(action.id)
            effects.append(.autoAllow(action))
          }
        } else if !answered.contains(action.id), shownCard != action.id,
          !cardQueue.contains(where: { $0.id == action.id })
        {
          cardQueue.append(action)
        }
      case "allowed":
        if !completed.contains(action.id), !executing.contains(action.id) {
          executing.insert(action.id)
          effects.append(.execute(action))
        }
      case "denied":
        completed.insert(action.id)
      default:
        break
      }
    }
    if let next = popNextCard() { effects.append(.card(next)) }
    return effects
  }

  /// The owner answered the card: never ask again for this action.
  func decided(_ actionId: String, decision: String) {
    answered.insert(actionId)
    cardQueue.removeAll { $0.id == actionId }
    if shownCard == actionId { shownCard = nil }
  }

  /// The answer POST failed — let the next poll ask again.
  func unanswer(_ actionId: String) {
    answered.remove(actionId)
  }

  /// Take the next queued card, if the screen is free.
  func popNextCard() -> AssistAction? {
    guard shownCard == nil, let next = cardQueue.first else { return nil }
    cardQueue.removeFirst()
    shownCard = next.id
    return next
  }

  func markExecuting(_ actionId: String) { executing.insert(actionId) }

  func markCompleted(_ actionId: String) {
    executing.remove(actionId)
    completed.insert(actionId)
  }

  func end() {
    phase = .ended
    shownCard = nil
    cardQueue = []
    assisterName = nil
  }
}

// MARK: — the hostd bridge (the host's own tools run the allowed actions)

struct AssistExecAction: Codable, Equatable {
  var id: String
  var category: String
  var ask: AssistJSON?
}

struct AssistExecFile: Codable, Equatable {
  var at: String?
  var actions: [AssistExecAction]
}

struct AssistExecResult: Codable, Equatable {
  var id: String
  var ok: Bool
  var result: AssistJSON?
  var error: String?
  var at: String?
}

enum AssistExecFiles {
  static let execName = "assist-exec.json"
  static let resultsDirName = "assist-results"

  static func execPath(in dir: URL) -> URL { dir.appendingPathComponent(execName, isDirectory: false) }
  static func resultsDir(in dir: URL) -> URL { dir.appendingPathComponent(resultsDirName, isDirectory: true) }

  /// The same file name hostd writes (`assist-exec.ts` assistResultFileName).
  static func resultFileName(_ id: String) -> String {
    let safe = id.map { ch -> Character in
      if ch.isLetter || ch.isNumber || ch == "_" || ch == "." || ch == "-" { return ch }
      return "_"
    }
    return String(safe) + ".json"
  }

  @discardableResult
  static func writeExec(_ actions: [AssistExecAction], in dir: URL) -> Bool {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let body = AssistExecFile(at: TranscriptFeed.isoStamp(), actions: actions)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(body) else { return false }
    return (try? data.write(to: execPath(in: dir), options: .atomic)) != nil
  }

  static func readResults(in dir: URL) -> [AssistExecResult] {
    let resultsDir = resultsDir(in: dir)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: resultsDir.path) else { return [] }
    var out: [AssistExecResult] = []
    for name in names.sorted() where name.hasSuffix(".json") && !name.hasPrefix(".") {
      guard let data = try? Data(contentsOf: resultsDir.appendingPathComponent(name)),
        let result = try? JSONDecoder().decode(AssistExecResult.self, from: data)
      else { continue }
      out.append(result)
    }
    return out
  }

  static func removeResult(_ id: String, in dir: URL) {
    try? FileManager.default.removeItem(at: resultsDir(in: dir).appendingPathComponent(resultFileName(id)))
  }
}

// MARK: — the controller (relay poll + cards + indicator + exec bridge)

final class AssistSessionController {
  let root: URL
  private let log: (String) -> Void
  private let relay: AssistRelay
  let model = AssistSessionModel()

  private var window: AssistWindowController?
  private var cards: AssistCardController?
  private var timer: Timer?
  private var key: String?
  private var requesting = false
  private var polling = false
  private var pendingExec: [AssistExecAction] = []
  private var posting: Set<String> = []
  private var indicatorLine: String?
  private var frameTimer: Timer?
  private var pushingFrame = false
  private var screenDeniedLogged = false

  init(root: URL, relay: AssistRelay? = nil, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.relay = relay ?? AssistRelayClient()
    self.log = log
  }

  var dataDir: URL { AgentStatusFile.dataDir(root: root) }

  var isActive: Bool { model.isActive }

  /// The machine label the relay shows to the assister.
  func machineLabel() -> String {
    let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return name.isEmpty ? "this Mac" : name
  }

  /// The anonymous install id the app already keeps (telemetry.json), else a stable host id.
  func installId() -> String {
    let id = TelemetryStore.read(in: dataDir).installId
    if !id.isEmpty { return id }
    return "mac-\(machineLabel().lowercased().replacingOccurrences(of: " ", with: "-"))"
  }

  // MARK: — the request ceremony

  func startRequest() {
    guard !model.isActive, !requesting else { return }
    requesting = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let created = try await self.relay.create(machine: self.machineLabel(), install: self.installId())
        self.requesting = false
        self.key = created.key
        self.model.opened(created)
        self.log("assist: request \(created.id) open — code \(created.code)")
        self.windowController().showCode(
          code: created.code, machine: self.machineLabel(), expiresAt: created.expiresAt)
        self.startPolling(seconds: created.pollSec ?? 2)
      } catch {
        self.requesting = false
        self.log("assist: could not raise a request — \(error.localizedDescription)")
      }
    }
  }

  /// The user pressed Stop / Cancel: end the session on the relay and locally.
  func endSession() {
    guard let key, let id = model.requestId else { return }
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try await self.relay.end(id: id, key: key)
        self.log("assist: session \(id) ended by this Mac")
      } catch {
        self.log("assist: end failed — \(error.localizedDescription)")
      }
      self.finish()
    }
  }

  private func finish() {
    model.end()
    stopFrameTimer()
    timer?.invalidate()
    timer = nil
    windowController().hide()
    cards?.hide()
    clearExec()
    key = nil
    indicatorLine = nil
  }

  // MARK: — the poll

  private func startPolling(seconds: Int) {
    timer?.invalidate()
    let interval = TimeInterval(max(1, seconds))
    let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.pollOnce() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func pollOnce() {
    guard let key, let id = model.requestId, model.isActive, !polling else { return }
    polling = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.polling = false }
      do {
        let poll = try await self.relay.poll(id: id, key: key)
        self.apply(poll)
        self.drainExecResults()
        self.syncScreenPush()
      } catch {
        self.log("assist: poll failed — \(error.localizedDescription)")
      }
    }
  }

  private func apply(_ poll: AssistPoll) {
    for effect in model.apply(poll) {
      switch effect {
      case .linked(let id):
        log("assist: request \(id) linked — a session is active")
        updateIndicator()
      case .card(let action):
        presentCard(action)
      case .autoAllow(let action):
        answer(action, decision: "session")
      case .execute(let action):
        queueExec(action)
      case .ended:
        log("assist: session ended")
        finish()
      }
    }
  }

  // MARK: — the approval card

  private func cardController() -> AssistCardController {
    if let cards { return cards }
    let controller = AssistCardController(log: log)
    controller.onDecision = { [weak self] action, decision in self?.answer(action, decision: decision) }
    cards = controller
    return controller
  }

  private func presentCard(_ action: AssistAction) {
    cardController().show(action)
  }

  private func answer(_ action: AssistAction, decision: String) {
    guard let key, let id = model.requestId else { return }
    model.decided(action.id, decision: decision)
    cards?.hide()
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try await self.relay.answer(id: id, key: key, actionId: action.id, decision: decision)
        self.log("assist: action \(action.id) — \(decision)")
        if decision != "deny" {
          self.model.markExecuting(action.id)
          if AssistText.isScreenCategory(action.category) {
            self.runScreenAction(action, decision: decision)
          } else {
            self.queueExec(action)
          }
        }
        self.presentNextCard()
      } catch {
        self.log("assist: answer failed — \(error.localizedDescription)")
        self.model.unanswer(action.id)
        self.presentNextCard()
      }
    }
  }

  private func presentNextCard() {
    if let next = model.popNextCard() { presentCard(next) }
  }

  // MARK: — the assisted screen 

  /// While the session is linked AND a screen category is allowed for the session, push a
  /// small JPEG frame of this Mac's screen every ~1 s; otherwise push nothing.
  private func syncScreenPush() {
    var linked = false
    if case .linked = model.phase { linked = true }
    let wants = linked && model.sessionCategories.contains(where: AssistText.isScreenCategory)
    if wants { startFrameTimer() } else { stopFrameTimer() }
  }

  private func startFrameTimer() {
    guard frameTimer == nil else { return }
    let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.pushFrameOnce() }
    RunLoop.main.add(t, forMode: .common)
    frameTimer = t
    pushFrameOnce()
  }

  private func stopFrameTimer() {
    frameTimer?.invalidate()
    frameTimer = nil
  }

  /// Push ONE frame (a `once` grant, or one tick of the session timer).
  private func pushFrameOnce(then: ((Bool) -> Void)? = nil) {
    guard let key, let id = model.requestId, !pushingFrame else { return }
    pushingFrame = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.pushingFrame = false }
      guard AssistScreenCapture.canCapture() else {
        if !self.screenDeniedLogged {
          self.screenDeniedLogged = true
          self.log("assist: screen recording permission is not granted — the assister cannot see this screen")
        }
        then?(false)
        return
      }
      var shot: AssistScreenCapture.Shot?
      if #available(macOS 14.0, *) { shot = await AssistScreenCapture.snapshot() }
      guard let shot else {
        then?(false)
        return
      }
      let frame = AssistFrame(
        jpegB64: shot.jpegBase64, at: ISODate.string(Date()), w: shot.w, h: shot.h)
      do {
        try await self.relay.pushFrame(id: id, key: key, frame: frame)
        then?(true)
      } catch {
        self.log("assist: frame push failed — \(error.localizedDescription)")
        then?(false)
      }
    }
  }

  /// A screen-view action runs as the frame push itself (no hostd command): `session` →
  /// the 1 s timer (the relay adds the category; the next poll starts it) · `once` → ONE frame.
  private func runScreenAction(_ action: AssistAction, decision: String) {
    guard let key, let id = model.requestId else { return }
    if decision == "session" {
      indicatorLine = AssistText.actionLine(action)
      updateIndicator()
      syncScreenPush()
      return
    }
    pushFrameOnce { [weak self] ok in
      self?.reportScreenDone(action.id, key: key, id: id, ok: ok)
    }
  }

  private func reportScreenDone(_ actionId: String, key: String, id: String, ok: Bool) {
    let payload: AssistJSON = .object([
      "via": .string("frame"), "pushed": .bool(ok), "at": .string(ISODate.string(Date())),
    ])
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try await self.relay.result(id: id, key: key, actionId: actionId, result: payload)
        self.model.markCompleted(actionId)
      } catch let error as AssistRelayError where error.isAlreadyDone {
        self.model.markCompleted(actionId)
      } catch {
        self.log("assist: screen-view result failed — \(error.localizedDescription)")
      }
    }
  }

  // MARK: — the executor bridge (hostd runs the host's tools)

  private func queueExec(_ action: AssistAction) {
    let item = AssistExecAction(id: action.id, category: action.category, ask: action.ask)
    if !pendingExec.contains(where: { $0.id == item.id }) { pendingExec.append(item) }
    if !AssistExecFiles.writeExec(pendingExec, in: dataDir) {
      log("assist: could not write \(AssistExecFiles.execName) — action \(action.id) waits for the host")
    }
    indicatorLine = AssistText.actionLine(action)
    updateIndicator()
  }

  private func drainExecResults() {
    guard let key, let id = model.requestId else { return }
    for outcome in AssistExecFiles.readResults(in: dataDir) {
      guard !posting.contains(outcome.id) else { continue }
      posting.insert(outcome.id)
      let payload: AssistJSON =
        outcome.ok
        ? (outcome.result ?? .null)
        : .object(["error": .string(outcome.error ?? "action failed")])
      Task { @MainActor [weak self] in
        guard let self else { return }
        defer { self.posting.remove(outcome.id) }
        do {
          try await self.relay.result(id: id, key: key, actionId: outcome.id, result: payload)
          self.completeExec(outcome.id)
          self.log("assist: action \(outcome.id) result posted")
        } catch let error as AssistRelayError where error.isAlreadyDone {
          // a stale result — the relay already holds one: drop the file, never retry forever
          self.completeExec(outcome.id)
        } catch {
          self.log("assist: result post failed — \(error.localizedDescription)")
        }
      }
    }
  }

  private func completeExec(_ actionId: String) {
    AssistExecFiles.removeResult(actionId, in: dataDir)
    pendingExec.removeAll { $0.id == actionId }
    _ = AssistExecFiles.writeExec(pendingExec, in: dataDir)
    model.markCompleted(actionId)
    indicatorLine = nil
    updateIndicator()
  }

  private func clearExec() {
    pendingExec = []
    _ = AssistExecFiles.writeExec([], in: dataDir)
    for outcome in AssistExecFiles.readResults(in: dataDir) {
      AssistExecFiles.removeResult(outcome.id, in: dataDir)
    }
  }

  // MARK: — the indicator window

  private func windowController() -> AssistWindowController {
    if let window { return window }
    let controller = AssistWindowController(log: log)
    controller.onStop = { [weak self] in self?.endSession() }
    window = controller
    return controller
  }

  private func updateIndicator() {
    guard model.isActive else { return }
    if case .linked(let id) = model.phase {
      windowController().showLinked(
        id: id, machine: machineLabel(), assister: model.assisterName, action: indicatorLine,
        sessionCategories: Array(model.sessionCategories).sorted())
    }
  }

  /// Stop polling + hide everything (app termination).
  func stop() {
    timer?.invalidate()
    timer = nil
    stopFrameTimer()
    window?.hide()
    cards?.hide()
  }
}
