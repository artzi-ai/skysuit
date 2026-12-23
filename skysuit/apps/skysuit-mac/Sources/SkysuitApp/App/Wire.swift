import CoreGraphics
import Foundation

final class WireServer {
  struct WireFailure: Error { let message: String; init(_ m: String) { message = m } }

  let root: URL
  private let log: (String) -> Void
  private let voice: () -> SkinVoice?
  private let agentSkin: () -> SkinManifest?
  private let setAgentEnabled: (Bool) -> Bool
  private let cleanState: () -> Bool
  private let setClean: (Bool) -> Bool
  private let avatarVisible: () -> Bool
  private let setAvatarVisible: (Bool) -> Bool
  private let disableState: () -> Bool
  private let setDisabled: (Bool) -> Bool
  private let depthState: () -> Bool
  private let setDepth: (Bool) -> Bool
  private let visionState: () -> Bool
  private let setVision: (Bool) -> Bool
  private let webcamState: () -> Bool
  private let setWebcam: (Bool) -> Bool
  private let timingsState: () -> Bool
  private let setTimings: (Bool) -> Bool
  private let hotkeys: () -> [String: String]
  private let setHotkey: (String, UInt32, UInt32) -> String?
  private let resetHotkeys: () -> Void
  private let onSpeaking: (Bool) -> Void
  private let onReact: (String) -> Void
  private let onChat: () -> Void
  private let onAudioModels: () -> Void
  private let onSpeechState: (String?, Bool) -> Void
  private let onKaraoke: (String, KaraokeTiming) -> Void
  private let micLevel: () -> Double
  private let onAct: (String, [String: Any]) -> Void
  private let onObserve: (String) -> Void
  private let onUsage: (String?, String?, Int?, Int?) -> Void
  private let onFeedback: (String, [String: Any]) -> [String: Any]
  private let onSkins: ([String: Any]) -> [String: Any]
  private let onUpdate: ([String: Any]) -> [String: Any]
  private let onWireError: () -> Void
  private var alignedSpeech: AlignedSpeech?
  private var speaking = false
  private var speechPaused = false
  private struct SpeechJob {
    let id: String
    let text: String
    let startedAt: String
    let active: SkinVoice?
    let isAgent: Bool
    let speaker: String
    let karaokeKey: String
    let isReplay: Bool
  }
  private final class SpeechRun {
    let job: SpeechJob
    let tokens: [String]
    var timing: KaraokeTiming?
    var stopped = false
    var stopReason: String?
    init(job: SpeechJob, tokens: [String]) {
      self.job = job
      self.tokens = tokens
    }
  }
  private var speechQueue: [SpeechJob] = []
  private var speechPlaying = false
  private var wearerVoiceAt: Date?
  private var feedInterimText: String?
  private var feedCheckedAt = Date.distantPast
  private var holdLogged = false
  private var micMonitorTimer: DispatchSourceTimer?
  private var speechRun: SpeechRun?
  private var speechProcess: VoicePlayback?
  private let lock = NSLock()
  private var seat: String?
  private var watchers: Set<Int32> = []
  private var seenSig: [String: String] = [:]
  private var listenFD: Int32 = -1
  private var transcriptWatcher: FSWatcher?
  private(set) var socketPath: URL
  var isRunning: Bool { listenFD >= 0 }

  init(
    root: URL,
    voice: @escaping () -> SkinVoice? = { nil },
    agentSkin: @escaping () -> SkinManifest? = { nil },
    setAgentEnabled: @escaping (Bool) -> Bool = { $0 },
    cleanState: @escaping () -> Bool = { false },
    setClean: @escaping (Bool) -> Bool = { $0 },
    avatarVisible: @escaping () -> Bool = { true },
    setAvatarVisible: @escaping (Bool) -> Bool = { $0 },
    disableState: @escaping () -> Bool = { false },
    setDisabled: @escaping (Bool) -> Bool = { $0 },
    depthState: @escaping () -> Bool = { true },
    setDepth: @escaping (Bool) -> Bool = { $0 },
    visionState: @escaping () -> Bool = { true },
    setVision: @escaping (Bool) -> Bool = { $0 },
    webcamState: @escaping () -> Bool = { true },
    setWebcam: @escaping (Bool) -> Bool = { $0 },
    timingsState: @escaping () -> Bool = { true },
    setTimings: @escaping (Bool) -> Bool = { $0 },
    hotkeys: @escaping () -> [String: String] = { [:] },
    setHotkey: @escaping (String, UInt32, UInt32) -> String? = { _, _, _ in nil },
    resetHotkeys: @escaping () -> Void = {},
    onSpeaking: @escaping (Bool) -> Void = { _ in },
    onReact: @escaping (String) -> Void = { _ in },
    onChat: @escaping () -> Void = {},
    onAudioModels: @escaping () -> Void = {},
    onKaraoke: @escaping (String, KaraokeTiming) -> Void = { _, _ in },
    onSpeechState: @escaping (String?, Bool) -> Void = { _, _ in },
    micLevel: @escaping () -> Double = { 0 },
    onAct: @escaping (String, [String: Any]) -> Void = { _, _ in },
    onObserve: @escaping (String) -> Void = { _ in },
    onUsage: @escaping (String?, String?, Int?, Int?) -> Void = { _, _, _, _ in },
    onFeedback: @escaping (String, [String: Any]) -> [String: Any] = { _, _ in
      ["ok": false, "error": "feedback is not wired in this host"]
    },
    onSkins: @escaping ([String: Any]) -> [String: Any] = { _ in
      ["ok": false, "error": "skins is not wired in this host"]
    },
    onUpdate: @escaping ([String: Any]) -> [String: Any] = { _ in
      ["ok": false, "error": "update is not wired in this host"]
    },
    onWireError: @escaping () -> Void = {},
    log: @escaping (String) -> Void = { _ in }
  ) {
    self.root = root
    self.voice = voice
    self.agentSkin = agentSkin
    self.setAgentEnabled = setAgentEnabled
    self.cleanState = cleanState
    self.setClean = setClean
    self.avatarVisible = avatarVisible
    self.setAvatarVisible = setAvatarVisible
    self.disableState = disableState
    self.setDisabled = setDisabled
    self.depthState = depthState
    self.setDepth = setDepth
    self.visionState = visionState
    self.setVision = setVision
    self.webcamState = webcamState
    self.setWebcam = setWebcam
    self.timingsState = timingsState
    self.setTimings = setTimings
    self.hotkeys = hotkeys
    self.setHotkey = setHotkey
    self.resetHotkeys = resetHotkeys
    self.onSpeaking = onSpeaking
    self.onReact = onReact
    self.onChat = onChat
    self.onAudioModels = onAudioModels
    self.onKaraoke = onKaraoke
    self.onSpeechState = onSpeechState
    self.micLevel = micLevel
    self.onAct = onAct
    self.onObserve = onObserve
    self.onUsage = onUsage
    self.onFeedback = onFeedback
    self.onSkins = onSkins
    self.onUpdate = onUpdate
    self.onWireError = onWireError
    self.log = log
    self.socketPath = WireServer.socketPathFor(root: root)
  }

  static func dataDir(root: URL) -> URL { AgentStatusFile.dataDir(root: root) }
  static func socketPathFor(root: URL) -> URL { dataDir(root: root).appendingPathComponent("wire.sock") }
  private var dataDir: URL { WireServer.dataDir(root: root) }
  /// The agent's display name: the active roster agent's name, else config identity.name —
  /// never the skin's name.
  private var agentDisplayName: String { AgentIdentity.displayName(dataDir: dataDir) }
  private var transcriptDir: URL { dataDir.appendingPathComponent("transcript", isDirectory: true) }
  private var speechCacheDir: URL { transcriptDir.appendingPathComponent(SpeechCache.dirName, isDirectory: true) }

  func start() {
    signal(SIGPIPE, SIG_IGN)
    try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: transcriptDir, withIntermediateDirectories: true)

    let path = socketPath.path
    if path.utf8.count >= 100 {
      log("wire: socket path too long (\(path.utf8.count) chars) — not started")
      return
    }
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      log("wire: socket() failed errno \(errno)")
      return
    }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let sunPathSize = MemoryLayout.size(ofValue: addr.sun_path)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: sunPathSize) { dst in strcpy(dst, path) }
    }
    let bound = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bound == 0 else {
      log("wire: bind failed errno \(errno) at \(path)")
      close(fd)
      return
    }
    chmod(path, 0o600)
    guard listen(fd, 16) == 0 else {
      log("wire: listen failed errno \(errno)")
      close(fd)
      return
    }
    listenFD = fd
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.acceptLoop(fd) }
    primeSeen()
    reconcilePendingSpeech()
    startMicMonitor()
    transcriptWatcher = FSWatcher(paths: [transcriptDir.path], debounce: 0.2) { [weak self] in
      self?.scanTranscript()
    }
    log("wire: listening on \(path) — one seat, socket mode 0600")
  }

  func stop() {
    transcriptWatcher?.stop()
    transcriptWatcher = nil
    stopMicMonitor()
    let fd = listenFD
    listenFD = -1
    if fd >= 0 { close(fd) }
    unlink(socketPath.path)
    lock.lock()
    watchers.removeAll()
    seat = nil
    lock.unlock()
  }

  private func acceptLoop(_ fd: Int32) {
    while listenFD >= 0 {
      let client = accept(fd, nil, nil)
      if client < 0 {
        if errno == EINTR { continue }
        break
      }
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.serve(client) }
    }
  }

  private func serve(_ fd: Int32) {
    log("wire: client connected fd \(fd)")
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 8192)
    while true {
      let n = read(fd, &chunk, chunk.count)
      if n <= 0 { break }
      buffer.append(contentsOf: chunk[0..<n])
      while let nl = buffer.firstIndex(of: 10) {
        let line = buffer.subdata(in: buffer.startIndex..<nl)
        buffer.removeSubrange(buffer.startIndex...nl)
        if line.isEmpty { continue }
        handleLine(line, fd: fd)
      }
    }
    lock.lock()
    watchers.remove(fd)
    lock.unlock()
    close(fd)
  }

  private func handleLine(_ data: Data, fd: Int32) {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      writeLine(fd, ["id": "", "ok": false, "error": "not a JSON object"])
      return
    }
    let id = obj["id"].map { "\($0)" } ?? ""
    let method = (obj["method"] as? String) ?? ""
    let params = (obj["params"] as? [String: Any]) ?? [:]
    log("wire: request \(method)")
    do {
      let result = try dispatch(method: method, params: params, fd: fd)
      writeLine(fd, ["id": id, "ok": true, "result": result])
    } catch let failure as WireFailure {
      onWireError()
      writeLine(fd, ["id": id, "ok": false, "error": failure.message])
    } catch {
      onWireError()
      writeLine(fd, ["id": id, "ok": false, "error": "\(error)"])
    }
  }

  private func dispatch(method: String, params: [String: Any], fd: Int32) throws -> Any {
    switch method {
    case "ping": return ["pong": true, "at": isoNow()]
    case "state": return stateSnapshot()
    case "hello": return try hello(params: params)
    case "bye": return try bye(params: params)
    case "ledger": return try ledger(params: params)
    case "say": return try say(params: params)
    case "react": return try react(params: params)
    case "chat": return try chatMethod(params: params)
    case "audio-models": return try audioModelsMethod(params: params)
    case "relate": return try relate(params: params)
    case "stop": return try stopSpeech(params: params)
    case "receipts": return try receiptsMethod(params: params)
    case "agent": return try agentMethod(params: params)
    case "clean": return try cleanMethod(params: params)
    case "avatar": return try avatarMethod(params: params)
    case "disable": return try disableMethod(params: params)
    case "hotkeys": return try hotkeysMethod(params: params)
    case "depth": return try depthMethod(params: params)
    case "vision": return try visionMethod(params: params)
    case "webcam": return try webcamMethod(params: params)
    case "timings": return try timingsMethod(params: params)
    case "usage": return try usageMethod(params: params)
    case "draw": return try draw(params: params)
    case "observe": return try observe(params: params)
    case "act": return try act(params: params)
    case "feedback": return try feedbackMethod(params: params)
    case "skins": return try skinsMethod(params: params)
    case "update": return try updateMethod(params: params)
    case "focus": return try focus(params: params)
    case "mark-handled": return try markHandled(params: params)
    case "watch": return try watch(fd: fd)
    default: throw WireFailure("unknown method \(method) — try ping · state · hello · bye · ledger · say · react · chat · audio-models · relate · stop · receipts · agent · clean · avatar · disable · hotkeys · depth · vision · webcam · timings · usage · draw · observe · act · feedback · skins · update · focus · mark-handled · watch")
    }
  }

  private func stateSnapshot() -> [String: Any] {
    lock.lock()
    let holder: Any = seat ?? NSNull()
    lock.unlock()
    let agent = agentSkin()
    return [
      "seat": holder,
      "version": BuildInfo.display(),
      "dataDir": dataDir.path,
      "socket": socketPath.path,
      "agent": [
        "enabled": agent != nil,
        "id": AgentIdentity.skinId,
        "name": agentDisplayName,
        "speaking": speaking,
      ] as [String: Any],
      "clean": cleanState(),
      "avatar": avatarVisible(),
      "disabled": disableState(),
      "hotkeys": hotkeys(),
      "depth": depthState(),
      "vision": visionState(),
      "webcam": webcamState(),
      "computerUse": [
        "mouse": ComputerUseGate.shared.mouse, "keyboard": ComputerUseGate.shared.keyboard,
      ],
      "speaking": SpeakingGate.shared.enabled,
      "timings": timingsState(),
      "at": isoNow(),
    ]
  }

  private func hello(params: [String: Any]) throws -> [String: Any] {
    let name = (params["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !name.isEmpty else { throw WireFailure("hello needs a name (params.name)") }
    lock.lock()
    if let holder = seat, holder != name {
      lock.unlock()
      throw WireFailure("seat taken: \(holder)")
    }
    seat = name
    lock.unlock()
    log("wire: seat given to \(name)")
    var result = stateSnapshot()
    result["granted"] = true
    return result
  }

  private func bye(params: [String: Any]) throws -> [String: Any] {
    let name = (params["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    lock.lock()
    if let holder = seat {
      if !name.isEmpty && holder != name {
        lock.unlock()
        throw WireFailure("seat held by \(holder) — not \(name)")
      }
      seat = nil
      lock.unlock()
      log("wire: seat freed by \(holder)")
      return ["seat": NSNull(), "at": isoNow()]
    }
    lock.unlock()
    return ["seat": NSNull(), "at": isoNow()]
  }

  private func readLiveEntries() -> [Any] {
    let file = transcriptDir.appendingPathComponent("live.json")
    guard let data = try? Data(contentsOf: file),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let entries = obj["entries"] as? [Any]
    else { return [] }
    return entries.map { raw in
      guard var e = raw as? [String: Any],
        let startedAt = e["startedAt"] as? String,
        let sourceId = e["sourceId"] as? String
      else { return raw }
      e["id"] = TranscriptFeed.messageId(startedAt: startedAt, sourceId: sourceId)
      return e
    }
  }

  private func ledger(params: [String: Any]) throws -> [String: Any] {
    let since = (params["since"] as? String) ?? ""
    let limit = (params["limit"] as? NSNumber)?.intValue ?? (params["limit"] as? Int)
    var entries = readLiveEntries().filter { entry in
      guard !since.isEmpty else { return true }
      let at = ((entry as? [String: Any])?["at"] as? String) ?? ""
      return at >= since
    }
    if let limit, limit > 0, entries.count > limit {
      entries = Array(entries.suffix(limit))
    }
    return ["entries": entries, "count": entries.count, "at": isoNow()]
  }

  private func agentMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["enabled"] as? Bool {
      let now = setAgentEnabled(want)
      log("wire: agent — \(now ? "enabled" : "disabled")")
      return ["enabled": now, "id": AgentIdentity.skinId, "name": agentDisplayName]
    }
    let skin = agentSkin()
    return ["enabled": skin != nil, "id": AgentIdentity.skinId, "name": agentDisplayName]
  }

  private func cleanMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["enabled"] as? Bool {
      let now = setClean(want)
      log("wire: clean — \(now ? "on" : "off")")
      return ["clean": now]
    }
    return ["clean": cleanState()]
  }

  private func avatarMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["visible"] as? Bool {
      let now = setAvatarVisible(want)
      log("wire: avatar — \(now ? "shown" : "hidden")")
      return ["avatar": now]
    }
    return ["avatar": avatarVisible()]
  }

  private func disableMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["enabled"] as? Bool {
      let now = setDisabled(want)
      log("wire: disable — \(now ? "on" : "off")")
      return ["disabled": now]
    }
    return ["disabled": disableState()]
  }

  private func hotkeysMethod(params: [String: Any]) throws -> [String: Any] {
    if let reset = params["reset"] as? Bool, reset {
      resetHotkeys()
      log("wire: hotkeys — reset to defaults")
      return ["hotkeys": hotkeys()]
    }
    if let action = params["action"] as? String {
      guard let keyCode = (params["keyCode"] as? NSNumber)?.uint32Value,
        let modifiers = (params["modifiers"] as? NSNumber)?.uint32Value
      else {
        throw WireFailure("hotkeys needs keyCode and modifiers (Carbon mask) beside action")
      }
      if let error = setHotkey(action, keyCode, modifiers) {
        throw WireFailure(error)
      }
      log("wire: hotkey — \(action) set")
      return ["hotkeys": hotkeys()]
    }
    return ["hotkeys": hotkeys()]
  }

  private func depthMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["on"] as? Bool {
      let now = setDepth(want)
      log("wire: depth — \(now ? "on" : "off")")
      return ["depth": now]
    }
    return ["depth": depthState()]
  }

  private func visionMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["enabled"] as? Bool {
      let now = setVision(want)
      log("wire: vision — \(now ? "on" : "off")")
      return ["vision": now]
    }
    return ["vision": visionState()]
  }

  private func webcamMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["enabled"] as? Bool {
      let now = setWebcam(want)
      log("wire: webcam — \(now ? "on" : "off")")
      return ["webcam": now]
    }
    return ["webcam": webcamState()]
  }

  private func timingsMethod(params: [String: Any]) throws -> [String: Any] {
    if let want = params["visible"] as? Bool {
      let now = setTimings(want)
      log("wire: timings — \(now ? "shown" : "hidden")")
      return ["timings": now]
    }
    return ["timings": timingsState()]
  }

  private func usageMethod(params: [String: Any]) throws -> [String: Any] {
    let provider = params["provider"] as? String
    let model = params["model"] as? String
    let input = (params["inputTokens"] as? NSNumber)?.intValue ?? (params["inputTokens"] as? Int)
    let output = (params["outputTokens"] as? NSNumber)?.intValue ?? (params["outputTokens"] as? Int)
    guard provider != nil || model != nil || input != nil || output != nil else {
      throw WireFailure("usage needs provider, model, inputTokens or outputTokens")
    }
    onUsage(provider, model, input, output)
    log("wire: usage \(provider ?? "?")/\(model ?? "?") — in \(input ?? 0) out \(output ?? 0)")
    return ["ok": true, "at": isoNow()]
  }

  private func say(params: [String: Any]) throws -> [String: Any] {
    let text = ((params["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { throw WireFailure("say needs params.text") }
    let speakRequested = (params["speak"] as? Bool) ?? true
    let rawAsk = (params["askAt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let askAts = ((params["askAts"] as? [String]) ?? [])
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let askAt = (rawAsk?.isEmpty == false) ? rawAsk : askAts.first
    let agent = agentSkin()
    let active = SuitVoice.effectiveVoice(agent?.voice ?? voice())
    let startedAt = isoNow()
    let speaker = agentDisplayName
    let isAgent = agent != nil
    // the workbar's speaking gate: a muted agent's line is written as
    // text only — it still lands in the transcript, nothing is read aloud
    let speak = speakRequested && (!isAgent || SpeakingGate.shared.enabled)
    if !speak && !isAgent {
      throw WireFailure("say with speak:false needs the agent on — the text rows live in agent.json")
    }
    let entry = TranscriptEntry(
      at: startedAt, sourceId: AgentIdentity.skinId, sourceKind: "agent",
      startedAt: startedAt, endedAt: startedAt,
      speaker: speaker, speakers: nil, text: text, mark: nil, interim: nil,
      textOnly: speak ? nil : true,
      askAt: askAt, askAts: askAts.isEmpty ? nil : askAts
    )
    let messageId = TranscriptFeed.messageId(entry)
    if isAgent {
      AgentChatFeed.append(dir: transcriptDir, entry: entry)
    }

    if !speak {
      log("wire: say (text only) — \(text.prefix(80)) · agent \(speaker)")
      var result: [String: Any] = ["said": text, "at": startedAt, "spoken": false]
      result["agent"] = speaker
      result["speaker"] = speaker
      result["id"] = messageId
      return result
    }

    let job = SpeechJob(
      id: messageId, text: text, startedAt: startedAt, active: active, isAgent: isAgent,
      speaker: speaker, karaokeKey: TranscriptLayout.entryKey(entry), isReplay: false
    )
    lock.lock()
    speechQueue.append(job)
    let ahead = speechQueue.count - 1
    lock.unlock()
    pumpSpeech()

    let source = isAgent ? "agent \(speaker)" : "suit"
    log("wire: say — \(text.prefix(80)) · \(source) · \(SuitVoice.describeVoice(text, voice: active)) · queued \(ahead)")
    let voiceName = SuitVoice.voiceName(active)
    var result: [String: Any] = ["said": text, "at": startedAt, "voice": voiceName, "queued": ahead]
    if isAgent {
      result["agent"] = speaker
      result["speaker"] = speaker
      result["id"] = messageId
    }
    return result
  }

  func replay(text: String, key: String, voice: SkinVoice?, isAgent: Bool, speaker: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    lock.lock()
    let run = speechRun
    let playing = speechPlaying
    lock.unlock()
    if playing, let run, !run.stopped {
      lock.lock()
      run.stopped = true
      run.stopReason = "interrupt"
      lock.unlock()
      log("wire: speech preempted by a replay — \(run.job.text.prefix(60))")
      if let speech = alignedSpeech {
        speech.stop()
      } else if let p = speechProcess {
        p.terminate()
      }
    }
    let job = SpeechJob(
      id: "replay-\(TranscriptFeed.messageId(startedAt: isoNow(), sourceId: key))", text: trimmed,
      startedAt: isoNow(), active: SuitVoice.effectiveVoice(voice), isAgent: isAgent, speaker: speaker,
      karaokeKey: key, isReplay: true
    )
    lock.lock()
    // the wearer clicked THIS row's speaker: it plays next, never behind the
    // says that are still waiting for a quiet gap.
    speechQueue.insert(job, at: 0)
    let ahead = 0
    lock.unlock()
    pumpSpeech()
    log("wire: replay — \(trimmed.prefix(60)) · queued \(ahead)")
    return true
  }

  @discardableResult
  func pauseSpeech() -> Bool {
    lock.lock()
    let run = speechRun
    let playing = speechPlaying
    let already = speechPaused
    lock.unlock()
    guard playing, let run, !run.stopped, !already else { return false }
    let ok: Bool
    if let speech = alignedSpeech {
      ok = speech.pause()
    } else if let p = speechProcess {
      ok = p.pause()
    } else {
      ok = false
    }
    guard ok else {
      log("wire: speech pause refused — this voice cannot pause (\(run.job.text.prefix(40)))")
      return false
    }
    lock.lock()
    speechPaused = true
    lock.unlock()
    log("wire: speech paused — \(run.job.text.prefix(60))")
    notifySpeechState()
    return true
  }

  @discardableResult
  func resumeSpeech() -> Bool {
    lock.lock()
    let run = speechRun
    let playing = speechPlaying
    let paused = speechPaused
    lock.unlock()
    guard playing, let run, !run.stopped, paused else { return false }
    let ok: Bool
    if let speech = alignedSpeech {
      ok = speech.resume()
    } else if let p = speechProcess {
      ok = p.resume()
    } else {
      ok = false
    }
    guard ok else {
      log("wire: speech resume refused — this voice cannot resume (\(run.job.text.prefix(40)))")
      return false
    }
    lock.lock()
    speechPaused = false
    lock.unlock()
    log("wire: speech resumed — \(run.job.text.prefix(60))")
    notifySpeechState()
    return true
  }

  @discardableResult
  func toggleSpeechPause() -> Bool {
    lock.lock()
    let paused = speechPaused
    lock.unlock()
    return paused ? resumeSpeech() : pauseSpeech()
  }

  private func notifySpeechState() {
    lock.lock()
    let key: String? = (speechPlaying && speechRun != nil) ? speechRun?.job.karaokeKey : nil
    let paused = speechPaused
    lock.unlock()
    onSpeechState(key, paused)
  }

  private func chatMethod(params: [String: Any]) throws -> [String: Any] {
    let callback = onChat
    if Thread.isMainThread { callback() } else { DispatchQueue.main.async { callback() } }
    return ["ok": true, "showing": true, "at": isoNow()]
  }

  private func audioModelsMethod(params: [String: Any]) throws -> [String: Any] {
    let callback = onAudioModels
    if Thread.isMainThread { callback() } else { DispatchQueue.main.async { callback() } }
    return ["ok": true, "showing": true, "at": isoNow()]
  }

  private func react(params: [String: Any]) throws -> [String: Any] {
    let raw = ((params["emoji"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { throw WireFailure("react needs params.emoji") }
    let emoji = String(raw.prefix(8))
    let rawAsk = ((params["askAt"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let at = isoNow()
    let askAt = rawAsk.isEmpty ? at : rawAsk
    let messageId = (params["messageId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let reaction = Reaction(
      emoji: emoji, at: at, askAt: askAt,
      messageId: (messageId?.isEmpty == false) ? messageId : nil
    )
    ReactionStore.append(dir: transcriptDir, reaction: reaction)
    log("wire: react \(emoji) → message \(messageId ?? askAt)")
    let callback = onReact
    if Thread.isMainThread { callback(emoji) } else { DispatchQueue.main.async { callback(emoji) } }
    var result: [String: Any] = ["reacted": emoji, "at": at, "askAt": askAt]
    if let messageId { result["messageId"] = messageId }
    return result
  }

  private func relate(params: [String: Any]) throws -> [String: Any] {
    let rawFrom = ((params["from"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rawTo = ((params["to"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !rawFrom.isEmpty else { throw WireFailure("relate needs params.from (a message id or ISO instant)") }
    guard !rawTo.isEmpty else { throw WireFailure("relate needs params.to (a message id or ISO instant)") }
    let live = (try? TranscriptFeed.read(dir: transcriptDir)) ?? []
    let rows = AgentChatFeed.merged(live: live, agent: AgentChatFeed.read(dir: transcriptDir))
      + TranscriptFeed.history(dir: transcriptDir)
    guard let fromRow = RelationStore.resolve(rawFrom, rows: rows) else {
      throw WireFailure("relate: no row matches from \(rawFrom) — pass a message id (#abc123) or the row's ISO instant")
    }
    guard let toRow = RelationStore.resolve(rawTo, rows: rows) else {
      throw WireFailure("relate: no row matches to \(rawTo) — pass a message id (#abc123) or the row's ISO instant")
    }
    let from = TranscriptFeed.messageId(fromRow)
    let to = TranscriptFeed.messageId(toRow)
    guard from != to else { throw WireFailure("relate: from and to are the same message (#\(from))") }
    let rawNote = (params["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let at = isoNow()
    let relation = Relation(from: from, to: to, at: at, note: (rawNote?.isEmpty == false) ? rawNote : nil)
    RelationStore.append(dir: transcriptDir, relation: relation)
    log("wire: relate #\(from) ↔ #\(to)")
    var result: [String: Any] = ["related": true, "from": from, "to": to, "at": at]
    if let note = relation.note { result["note"] = note }
    return result
  }

  private func stopSpeech(params: [String: Any]) throws -> [String: Any] {
    lock.lock()
    let run = speechRun
    let playing = speechPlaying
    lock.unlock()
    guard playing, let run else { throw WireFailure("stop: nothing is being said") }
    run.stopped = true
    if let speech = alignedSpeech {
      speech.stop()
    } else if let p = speechProcess {
      p.terminate()
    }
    log("wire: stop — \(run.job.text.prefix(60))")
    return ["stopped": true, "at": isoNow(), "id": run.job.id, "text": run.job.text]
  }

  /// The workbar's speaking toggle: the agent's voice was just muted —
  /// stop its line in flight and drop its queued lines. A replay (the wearer's own
  /// click) still plays.
  func muteAgentSpeech() {
    lock.lock()
    speechQueue.removeAll { $0.isAgent && !$0.isReplay }
    let run = speechRun
    let playing = speechPlaying
    lock.unlock()
    guard playing, let run, run.job.isAgent, !run.job.isReplay, !run.stopped else { return }
    run.stopped = true
    run.stopReason = "voice-muted"
    if let speech = alignedSpeech {
      speech.stop()
    } else if let p = speechProcess {
      p.terminate()
    }
    log("wire: agent voice muted — \(run.job.text.prefix(60))")
  }

  private func reconcilePendingSpeech() {
    let cutRows = AgentChatFeed.reconcilePendingOnLaunch(dir: transcriptDir)
    for row in cutRows {
      let outcome = SpeechReceiptMath.unknown(text: row.text)
      SpeechReceipt.append(
        dir: transcriptDir, id: TranscriptFeed.messageId(row), at: row.startedAt,
        endedAt: row.endedAt, state: "cut", text: row.text, outcome: outcome,
        reason: "app-quit", agent: true, speaker: row.speaker
      )
      log("wire: speech cut (app quit) — \(row.text.prefix(60))")
    }
  }

  private func receiptsMethod(params: [String: Any]) throws -> [String: Any] {
    let limit = (params["limit"] as? NSNumber)?.intValue ?? 20
    let id = params["id"] as? String
    let rows = SpeechReceipt.read(dir: transcriptDir, limit: limit, id: id)
    return ["count": rows.count, "receipts": rows]
  }

  private func finishSpeechRun(
    _ run: SpeechRun, endedAt: String
  ) -> (state: String, playedMs: Int?, outcome: SpeechOutcome) {
    let state = run.stopped ? "cut" : "complete"
    let durationMs = run.timing?.durationMs
    var playedMs: Int?
    var outcome: SpeechOutcome
    if state == "cut" {
      if let t = run.timing, let e = t.elapsedMs() {
        let ms = Int(min(max(e, 0), Double(t.durationMs)).rounded())
        playedMs = ms
        outcome = SpeechReceiptMath.outcome(tokens: run.tokens, spans: t.spans, playedMs: ms)
      } else {
        outcome = SpeechReceiptMath.unknown(text: run.job.text)
      }
    } else {
      playedMs = durationMs
      outcome = SpeechReceiptMath.complete(text: run.job.text)
    }
    SpeechReceipt.append(
      dir: transcriptDir, id: run.job.id, at: run.job.startedAt, endedAt: endedAt,
      state: state, text: run.job.text, outcome: outcome, durationMs: durationMs,
      playedMs: playedMs, reason: state == "cut" ? (run.stopReason ?? "stop") : nil,
      agent: run.job.isAgent, speaker: run.job.speaker
    )
    let atWord = outcome.word.map { " at word \($0)" } ?? ""
    log("wire: speech \(state)\(state == "cut" ? atWord : "") — \(run.job.text.prefix(60))")
    lock.lock()
    if speechRun === run { speechRun = nil }
    speechProcess = nil
    lock.unlock()
    return (state, playedMs, outcome)
  }

  static func micSpeaking(
    feed data: Data?, now: Date = Date(), fresh: TimeInterval = 10,
    spoken: [(at: String, text: String)] = []
  ) -> Bool {
    openMicInterimText(feed: data, now: now, fresh: fresh, spoken: spoken) != nil
  }

  static func openMicInterimText(
    feed data: Data?, now: Date = Date(), fresh: TimeInterval = 10,
    spoken: [(at: String, text: String)] = []
  ) -> String? {
    guard let data,
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    if let at = obj["at"] as? String, let written = TranscriptFeed.instant(at),
      now.timeIntervalSince(written) > fresh { return nil }
    let entries = (obj["entries"] as? [[String: Any]]) ?? []
    for e in entries {
      guard (e["interim"] as? Bool) == true, (e["sourceKind"] as? String) == "microphone" else { continue }
      // A row the voiceprint graded as NOT the wearer (a video playing through the
      // speakers, 2026-12-24) is room audio, never a barge-in.
      if let vp = e["voiceprint"] as? [String: Any], (vp["match"] as? Bool) == false { continue }
      let text = (e["text"] as? String) ?? ""
      if interimIsEcho(
        text: text,
        startedAt: (e["startedAt"] as? String) ?? "",
        endedAt: (e["endedAt"] as? String) ?? "",
        spoken: spoken
      ) { continue }
      return text
    }
    return nil
  }

  static let wearerVoiceLevel: Double = 0.45

  static let holdQuiet: TimeInterval = 3.0

  /// IS THE WEARER SPEAKING? Only what the voiceprint says is the wearer counts:
  /// an open interim the listener graded as the wearer (`feedSpeaking`) or a wearer
  /// row that just closed (`lastVoiceAt`). THE MIC LEVEL IS NOT A VOICE: with any
  /// room audio playing (a YouTube video through the speakers, 2026-12-24) the mic
  /// level sits above `wearerVoiceLevel` continuously, and a level-only gate held
  /// every say and cut every line mid-word while the wearer was not speaking at all.
  /// `level` stays in the signature (the skin still paints it); it is not evidence.
  static func wearerSpeaking(
    now: Date, lastVoiceAt: Date?, level: Double, feedSpeaking: Bool,
    voiceLevel: Double = WireServer.wearerVoiceLevel,
    quiet: TimeInterval = WireServer.holdQuiet
  ) -> Bool {
    _ = level
    _ = voiceLevel
    if feedSpeaking { return true }
    if let at = lastVoiceAt, at <= now, now.timeIntervalSince(at) < quiet { return true }
    return false
  }

  static func micFeedVoiceAt(
    feed data: Data?, spoken: [(at: String, text: String)] = []
  ) -> Date? {
    guard let data,
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let entries = obj["entries"] as? [[String: Any]]
    else { return nil }
    var newest: Date?
    for e in entries {
      guard (e["sourceKind"] as? String) == "microphone" else { continue }
      if (e["echo"] as? Bool) == true { continue }
      if let vp = e["voiceprint"] as? [String: Any], (vp["match"] as? Bool) == false { continue }
      if (e["interim"] as? Bool) == true,
        interimIsEcho(
          text: (e["text"] as? String) ?? "",
          startedAt: (e["startedAt"] as? String) ?? "",
          endedAt: (e["endedAt"] as? String) ?? "",
          spoken: spoken
        )
      { continue }
      let stamp = (e["endedAt"] as? String) ?? (e["at"] as? String) ?? ""
      guard let d = TranscriptFeed.instant(stamp) else { continue }
      if newest == nil || d > newest! { newest = d }
    }
    return newest
  }

  static func phoneLiveVoice(
    entries: [TranscriptEntry],
    spoken: [(at: String, text: String)] = [],
    playing: String? = nil
  ) -> (text: String, endedAt: Date)? {
    var newest: (text: String, endedAt: Date)?
    for e in entries {
      guard e.interim == true else { continue }
      let text = e.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty, let end = TranscriptFeed.instant(e.endedAt) else { continue }
      if interimIsEcho(
        text: text,
        startedAt: e.startedAt ?? e.at ?? "",
        endedAt: e.endedAt ?? "",
        spoken: spoken
      ) { continue }
      if let playing, interimRepeatsPlaying(text: text, playing: playing) { continue }
      if newest == nil || end > newest!.endedAt { newest = (text, end) }
    }
    return newest
  }

  static func interimRepeatsPlaying(text: String, playing: String) -> Bool {
    let mic = echoTokens(text).subtracting(echoFunctionWords)
    let line = echoTokens(playing).subtracting(echoFunctionWords)
    guard !mic.isEmpty, !line.isEmpty else { return false }
    let shared = mic.intersection(line).count
    if shared >= 2 { return true }
    if mic.count <= 2, shared >= 1 {
      return Double(shared) / Double(mic.count) >= 0.5
    }
    return false
  }

  static let echoFunctionWords: Set<String> = [
    "a", "an", "the", "and", "or", "but", "to", "of", "in", "on", "at",
    "it", "is", "are", "was", "were", "be", "been", "i", "i'm", "im",
    "you", "your", "me", "my", "we", "that", "this", "for", "with", "as",
    "so", "if", "do", "did", "not", "no", "yes", "ok", "okay", "um", "uh",
    "what", "how", "why", "when", "there", "here", "they", "them",
  ]

  static func echoTokens(_ text: String) -> Set<String> {
    var out = Set<String>()
    var cur = ""
    for ch in text.lowercased() {
      if ch.isLetter || ch.isNumber || ch == "'" {
        cur.append(ch)
      } else if !cur.isEmpty {
        out.insert(cur)
        cur = ""
      }
    }
    if !cur.isEmpty { out.insert(cur) }
    return out
  }

  static func interimIsEcho(
    text: String, startedAt: String, endedAt: String,
    spoken: [(at: String, text: String)],
    minShared: Int = 3, minCoverage: Double = 0.5
  ) -> Bool {
    let micWords = echoTokens(text)
    guard micWords.count >= minShared,
      let micStart = TranscriptFeed.instant(startedAt),
      let micEnd = TranscriptFeed.instant(endedAt)
    else { return false }
    for line in spoken {
      guard let lineStart = TranscriptFeed.instant(line.at) else { continue }
      let lineEnd = lineStart.addingTimeInterval(max(1.2, 0.4 + Double(line.text.count) * 0.08))
      if lineStart > micEnd.addingTimeInterval(2) { continue }
      if lineEnd < micStart.addingTimeInterval(-1.5) { continue }
      let lineWords = echoTokens(line.text)
      var shared = 0
      for w in micWords where lineWords.contains(w) { shared += 1 }
      guard shared >= minShared else { continue }
      if Double(shared) / Double(micWords.count) >= minCoverage { return true }
    }
    return false
  }

  private func recentSpokenLines(max maxLines: Int = 8) -> [(at: String, text: String)] {
    let file = transcriptDir.appendingPathComponent(SpokenLog.fileName)
    guard let raw = try? String(contentsOf: file, encoding: .utf8) else { return [] }
    var out: [(at: String, text: String)] = []
    for line in raw.split(separator: "\n").suffix(maxLines) {
      guard let d = line.data(using: .utf8),
        let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
        let at = obj["at"] as? String, let text = obj["text"] as? String
      else { continue }
      out.append((at, text))
    }
    return out
  }

  private func refreshWearerVoice(now: Date) {
    // the mic level is the room, not a speaker: only the voiceprint's verdict
    // (feedAt / interim below) marks the wearer's voice now.
    lock.lock()
    let due = now.timeIntervalSince(feedCheckedAt) >= 0.25
    let playingLine = speechPlaying ? speechRun?.job.text : nil
    lock.unlock()
    guard due else { return }
    let feed = try? Data(contentsOf: transcriptDir.appendingPathComponent(TranscriptFeed.fileName))
    let spoken = recentSpokenLines()
    let micInterim = WireServer.openMicInterimText(feed: feed, now: now, spoken: spoken)
    let feedAt = WireServer.micFeedVoiceAt(feed: feed, spoken: spoken)
    let phone = WireServer.phoneLiveVoice(
      entries: PhoneLiveFeed.read(dir: transcriptDir, now: now),
      spoken: spoken, playing: playingLine)
    let interim = micInterim ?? phone?.text
    lock.lock()
    feedCheckedAt = now
    feedInterimText = interim
    if let feedAt, wearerVoiceAt == nil || feedAt > wearerVoiceAt! { wearerVoiceAt = feedAt }
    if let phoneAt = phone?.endedAt, wearerVoiceAt == nil || phoneAt > wearerVoiceAt! {
      wearerVoiceAt = phoneAt
    }
    if interim != nil { wearerVoiceAt = now }
    lock.unlock()
  }

  private func wearerVoiceNow(now: Date) -> (speaking: Bool, interim: String?) {
    refreshWearerVoice(now: now)
    lock.lock()
    let last = wearerVoiceAt
    let interim = feedInterimText
    lock.unlock()
    let speaking = WireServer.wearerSpeaking(
      now: now, lastVoiceAt: last, level: micLevel(), feedSpeaking: interim != nil
    )
    return (speaking, interim)
  }

  private func startMicMonitor() {
    guard micMonitorTimer == nil else { return }
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
    timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
    timer.setEventHandler { [weak self] in self?.micMonitorTick() }
    micMonitorTimer = timer
    timer.resume()
  }

  private func stopMicMonitor() {
    micMonitorTimer?.cancel()
    micMonitorTimer = nil
  }

  private func micMonitorTick() {
    let now = Date()
    lock.lock()
    let playing = speechPlaying
    let waiting = speechQueue.count
    let run = speechRun
    let paused = speechPaused
    lock.unlock()
    guard playing || waiting > 0 else { return }
    if playing {
      guard let run, !run.stopped else { return }
      if paused { return }
    }
    let state = wearerVoiceNow(now: now)
    if playing {
      guard let run, !run.stopped else { return }
      // a barge-in is a voiceprint-confirmed wearer interim — never the mic level
      // (a room video would cut every line 0.2 s in), and never our own echo.
      if let interim = state.interim,
        !WireServer.interimRepeatsPlaying(text: interim, playing: run.job.text)
      {
        interruptSpeech(run)
      }
      return
    }
    if waiting > 0 { pumpSpeech() }
  }

  private func interruptSpeech(_ run: SpeechRun) {
    lock.lock()
    guard speechRun === run, speechPlaying, !run.stopped else {
      lock.unlock()
      return
    }
    run.stopped = true
    run.stopReason = "interrupt"
    lock.unlock()
    log("wire: speech interrupted — the wearer is speaking (\(run.job.text.prefix(60)))")
    if let speech = alignedSpeech {
      speech.stop()
    } else if let p = speechProcess {
      p.terminate()
    }
  }

  private func pumpSpeech() {
    lock.lock()
    // the speaking gate: a muted agent's queued lines are dropped
    if !SpeakingGate.shared.enabled {
      speechQueue.removeAll { $0.isAgent && !$0.isReplay }
    }
    if speechPlaying || speechQueue.isEmpty {
      lock.unlock()
      return
    }
    let waiting = speechQueue.count
    let headIsReplay = speechQueue.first?.isReplay ?? false
    lock.unlock()
    // a replay is the wearer's own click on a row — it plays now, never held
    if !headIsReplay, wearerVoiceNow(now: Date()).speaking {
      logOnceHeld(waiting)
      return
    }
    lock.lock()
    guard !speechPlaying, !speechQueue.isEmpty else {
      lock.unlock()
      return
    }
    let job = speechQueue.removeFirst()
    speechPlaying = true
    holdLogged = false
    lock.unlock()
    startSpeech(job)
  }

  private func logOnceHeld(_ waiting: Int) {
    lock.lock()
    let already = holdLogged
    holdLogged = true
    lock.unlock()
    guard !already else { return }
    log("wire: say held — the wearer is speaking (\(waiting) waiting)")
  }

  private func startSpeech(_ job: SpeechJob) {
    let isAgent = job.isAgent
    let startedAt = job.startedAt
    let run = SpeechRun(job: job, tokens: TranscriptInkMath.words(job.text))
    lock.lock()
    speechRun = run
    speechPaused = false
    lock.unlock()
    let once = Once()
    let finished: () -> Void = { [weak self] in
      once.run {
        guard let self else { return }
        let end = self.isoNow()
        if job.isReplay {
          self.lock.lock()
          if self.speechRun === run { self.speechRun = nil }
          self.speechProcess = nil
          self.lock.unlock()
          if self.speaking {
            self.speaking = false
            self.onSpeaking(false)
          }
          self.lock.lock()
          self.speechPlaying = false
          self.speechPaused = false
          self.lock.unlock()
          self.notifySpeechState()
          DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.pumpSpeech()
          }
          return
        }
        let receipt = self.finishSpeechRun(run, endedAt: end)
        if isAgent {
          AgentChatFeed.finish(
            dir: self.transcriptDir, startedAt: startedAt, sourceId: AgentIdentity.skinId,
            endedAt: end, speech: receipt.state, speechMs: receipt.playedMs,
            cutWord: receipt.state == "cut" ? receipt.outcome.word : nil
          )
          if self.speaking {
            self.speaking = false
            self.onSpeaking(false)
          }
        }
        self.lock.lock()
        self.speechPlaying = false
        self.speechPaused = false
        self.lock.unlock()
        self.notifySpeechState()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) { [weak self] in
          self?.pumpSpeech()
        }
      }
    }

    if isAgent, (SuitVoice.isBridge(job.active) || AlignedSpeech.isSayEngine(job.active)) {
      speaking = true
      onSpeaking(true)
      let karaokeKey = job.karaokeKey
      let cached = job.isReplay ? SpeechCache.load(key: job.karaokeKey, dir: speechCacheDir) : nil
      let onTiming: (KaraokeTiming) -> Void = { [weak self] timing in
        self?.log("wire: karaoke — \(timing.spans.count) words, \(timing.durationMs) ms")
        run.timing = timing
        self?.onKaraoke(karaokeKey, timing)
        self?.notifySpeechState()
      }
      let onFailure: () -> Void = { [weak self] in
        guard let self else { finished(); return }
        if let p = SuitVoice.speak(job.text, voice: job.active, timeout: 60) {
          p.terminationHandler = { _ in finished() }
          if !p.isRunning { finished() }
          self.notifySpeechState()
        } else {
          finished()
        }
      }
      let speech: AlignedSpeech
      let captionTokens = TranscriptInkMath.words(job.text)
      let taskCodes = SuitVoice.currentTaskCodes(root: root)
      let karaokeGroups = SuitVoice.spokenWordCounts(captionTokens: captionTokens, taskCodes: taskCodes)
      if let cached {
        self.log("wire: replay from cache — \(job.text.prefix(60))")
        speech = AlignedSpeech.startCached(
          cached, text: job.text, voice: job.active,
          karaokeTokens: captionTokens, karaokeGroups: karaokeGroups,
          onTiming: onTiming, onFinished: { finished() }, onFailure: onFailure
        )
      } else {
        if job.isReplay { self.log("wire: replay — render first (no cached audio) \(job.text.prefix(60))") }
        speech = AlignedSpeech.start(
          text: SuitVoice.spokenForm(job.text, taskCodes: taskCodes), voice: job.active, timeout: 60,
          cacheKey: job.karaokeKey,
          karaokeTokens: captionTokens, karaokeGroups: karaokeGroups,
          onTiming: onTiming,
          onFinished: { finished() },
          onFailure: onFailure
        )
      }
      alignedSpeech = speech
    } else {
      guard let p = SuitVoice.speak(job.text, voice: job.active, timeout: 60) else {
        if isAgent, !job.isReplay {
          AgentChatFeed.finish(dir: transcriptDir, startedAt: startedAt, sourceId: AgentIdentity.skinId, endedAt: isoNow())
        }
        log("wire: say failed to start (voice)")
        finished()
        return
      }
      lock.lock()
      speechProcess = p
      lock.unlock()
      if isAgent {
        speaking = true
        onSpeaking(true)
      }
      p.terminationHandler = { _ in finished() }
      if !p.isRunning { finished() }
      notifySpeechState()
    }
  }

  private func draw(params: [String: Any]) throws -> [String: Any] {
    let kind = (params["kind"] as? String) ?? ""
    guard ["rect", "circle", "path", "arrow", "component", "image"].contains(kind) else {
      throw WireFailure("draw needs params.kind one of rect · circle · path · arrow · component · image")
    }
    let dir = dataDir.appendingPathComponent("drawings", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("annotations.json")
    var feed: [String: Any] = ["at": isoNow(), "annotations": [Any](), "anchors": [String: Any]()]
    if let data = try? Data(contentsOf: file),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
      feed = obj
    }
    var annotations = (feed["annotations"] as? [Any]) ?? []
    let id = (params["id"] as? String) ?? "wire-\(UUID().uuidString.prefix(8))"
    let now = isoNow()
    var annotation: [String: Any] = [
      "id": id,
      "kind": kind,
      "interaction": (params["interaction"] as? String) ?? "pass-through",
      "createdAt": now,
    ]
    for key in [
      "style", "lifetime", "ttlMs", "anchor", "rect", "cornerRadius", "centre", "radius",
      "points", "closed", "from", "to", "component", "props", "src",
    ] {
      if let value = params[key] { annotation[key] = value }
    }
    annotations.append(annotation)
    feed["annotations"] = annotations
    feed["at"] = now
    let tmp = dir.appendingPathComponent(".tmp-wire-\(getpid())")
    guard let out = try? JSONSerialization.data(withJSONObject: feed, options: [.sortedKeys]) else {
      throw WireFailure("draw: could not serialise the feed")
    }
    do {
      try out.write(to: tmp, options: .atomic)
      try? FileManager.default.removeItem(at: file)
      try FileManager.default.moveItem(at: tmp, to: file)
    } catch {
      throw WireFailure("draw: could not write the feed — \(error.localizedDescription)")
    }
    log("wire: draw \(kind) \(id)")
    return ["id": id, "kind": kind, "at": now]
  }

  private func observe(params: [String: Any]) throws -> [String: Any] {
    let kind = (params["kind"] as? String) ?? "displays"
    if kind == "camera" {
      // ONE consent check, the same three files the camera-mac plugin reads:
      // mute.json (the mic mute stops the camera) · camera/enabled.json ·
      // camera/visible.json — fail closed when any of them is missing.
      if let refusal = CameraConsent.refusal(in: dataDir) {
        throw WireFailure("observe camera: \(refusal)")
      }
      let helper = root.appendingPathComponent("plugins/camera-mac/bin/skysuit-camera")
      guard FileManager.default.isExecutableFile(atPath: helper.path) else {
        throw WireFailure(
          "observe camera: the camera-mac helper is not built at \(helper.path) — run `yarn build` in the repo first"
        )
      }
      let dir = dataDir.appendingPathComponent("observations", isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let out = dir.appendingPathComponent("shot-\(Int(Date().timeIntervalSince1970 * 1000)).png")
      let frame = try runHelper(helper: helper, args: ["frame", "--out", out.path, "--max-width", "1280"])
      var result = (frame as? [String: Any]) ?? ["value": frame]
      if result["error"] == nil {
        if let presence = try? runHelper(helper: helper, args: ["presence"]) {
          result["presence"] = presence
        }
      }
      result["kind"] = kind
      result["at"] = isoNow()
      if let err = result["error"] as? String {
        let remedy = (result["remedy"] as? String) ?? (result["message"] as? String) ?? "helper failed"
        throw WireFailure("observe \(kind): \(err) — \(remedy)")
      }
      log("wire: observe \(kind)")
      onObserve(kind)
      return result
    }
    let helper = root.appendingPathComponent("plugins/screen-mac/bin/skysuit-screen")
    guard FileManager.default.isExecutableFile(atPath: helper.path) else {
      throw WireFailure(
        "observe: the screen-mac helper is not built at \(helper.path) — run `yarn build` in the repo first"
      )
    }
    var args: [String]
    switch kind {
    case "displays":
      args = ["displays"]
    case "screenshot":
      let dir = dataDir.appendingPathComponent("observations", isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let out = dir.appendingPathComponent("shot-\(Int(Date().timeIntervalSince1970 * 1000)).png")
      let displayId = params["displayId"]
      args = ["screenshot"] + (displayId != nil ? ["\(displayId!)"] : []) + ["--out", out.path]
    case "request":
      args = ["request"]
    case "ax":
      args = ["ax-tree"]
      if let limit = params["limit"] { args += ["--limit", "\(limit)"] }
      if let depth = params["depth"] { args += ["--depth", "\(depth)"] }
    case "windows":
      args = ["windows"]
    default:
      throw WireFailure("observe: kind must be displays · screenshot · ax · windows · request · camera")
    }
    let parsed = try runHelper(helper: helper, args: args)
    var result: [String: Any]
    if let dict = parsed as? [String: Any] {
      result = dict
    } else {
      result = ["value": parsed]
    }
    if let err = result["error"] as? String {
      let remedy = (result["remedy"] as? String) ?? (result["message"] as? String) ?? "helper failed"
      throw WireFailure("observe \(kind): \(err) — \(remedy)")
    }
    result["kind"] = kind
    result["at"] = isoNow()
    log("wire: observe \(kind)")
    onObserve(kind)
    return result
  }

  /// The agent's feedback door: the Mac app decides what a mode does —
  /// `form` pops a prefilled form for the user to confirm, `send` sends directly without
  /// showing the form, `send-open` sends the open form exactly as the user left it.
  private func feedbackMethod(params: [String: Any]) throws -> [String: Any] {
    let mode = (params["mode"] as? String) ?? "form"
    guard ["form", "send", "send-open"].contains(mode) else {
      throw WireFailure("feedback mode must be form, send or send-open")
    }
    let kind = (params["kind"] as? String) ?? "feedback"
    guard kind == "feedback" || kind == "bug" else {
      throw WireFailure("feedback kind must be feedback or bug")
    }
    var input = params
    input["mode"] = mode
    input["kind"] = kind
    let result = onFeedback(kind, input)
    if let error = result["error"] as? String, !error.isEmpty {
      throw WireFailure(error)
    }
    return result
  }

  /// The over-the-air update door (`app.update` tool): status · check · install.
  /// The Mac app owns the manifest check and the download/verify/swap.
  private func updateMethod(params: [String: Any]) throws -> [String: Any] {
    let result = onUpdate(params)
    if (result["ok"] as? Bool) != true {
      let error = (result["error"] as? String) ?? "update: the request failed"
      throw WireFailure(error)
    }
    return result
  }

  /// The agent's skins door: `skins.list` /
  /// `skins.export` / `skins.submit` — the Mac app answers from the studio's own model.
  private func skinsMethod(params: [String: Any]) throws -> [String: Any] {
    let result = onSkins(params)
    if (result["ok"] as? Bool) != true {
      let error = (result["error"] as? String) ?? "skins: the request failed"
      throw WireFailure(error)
    }
    return result
  }

  private func act(params: [String: Any]) throws -> [String: Any] {
    let kind = (params["kind"] as? String) ?? ""
    // the workbar's computer-use gate: mouse off refuses the pointer,
    // keyboard off refuses the keys — by name, like the camera consent refusals
    if let refusal = ComputerUseRefusal.refusal(
      kind: kind, mouse: ComputerUseGate.shared.mouse, keyboard: ComputerUseGate.shared.keyboard)
    {
      throw WireFailure("act: \(refusal)")
    }
    let helper = root.appendingPathComponent("plugins/screen-mac/bin/skysuit-screen")
    guard FileManager.default.isExecutableFile(atPath: helper.path) else {
      throw WireFailure(
        "act: the screen-mac helper is not built at \(helper.path) — run `yarn build` in the repo first"
      )
    }
    var args: [String]
    switch kind {
    case "click":
      guard let x = (params["x"] as? NSNumber)?.doubleValue,
        let y = (params["y"] as? NSNumber)?.doubleValue
      else { throw WireFailure("act click needs params.x and params.y") }
      args = ["click", "--x", "\(x)", "--y", "\(y)"]
      if let button = params["button"] as? String { args += ["--button", button] }
      if let mods = params["modifiers"] as? String, !mods.isEmpty {
        args += ["--modifiers", mods]
      } else if let mods = params["modifiers"] as? [String], !mods.isEmpty {
        args += ["--modifiers", mods.joined(separator: ",")]
      }
    case "move":
      guard let x = (params["x"] as? NSNumber)?.doubleValue,
        let y = (params["y"] as? NSNumber)?.doubleValue
      else { throw WireFailure("act move needs params.x and params.y") }
      args = ["move", "--x", "\(x)", "--y", "\(y)"]
    case "scroll":
      guard let x = (params["x"] as? NSNumber)?.doubleValue,
        let y = (params["y"] as? NSNumber)?.doubleValue
      else { throw WireFailure("act scroll needs params.x and params.y") }
      let dy = (params["dy"] as? NSNumber)?.intValue ?? 0
      let dx = (params["dx"] as? NSNumber)?.intValue ?? 0
      args = ["scroll", "--x", "\(x)", "--y", "\(y)", "--dy", "\(dy)", "--dx", "\(dx)"]
    case "drag":
      guard let x1 = (params["x1"] as? NSNumber)?.doubleValue,
        let y1 = (params["y1"] as? NSNumber)?.doubleValue,
        let x2 = (params["x2"] as? NSNumber)?.doubleValue,
        let y2 = (params["y2"] as? NSNumber)?.doubleValue
      else { throw WireFailure("act drag needs params.x1, y1, x2, y2") }
      args = ["drag", "--x1", "\(x1)", "--y1", "\(y1)", "--x2", "\(x2)", "--y2", "\(y2)"]
      if let steps = (params["steps"] as? NSNumber)?.intValue { args += ["--steps", "\(steps)"] }
      if let ms = (params["durationMs"] as? NSNumber)?.intValue { args += ["--duration", "\(ms)"] }
      if let button = params["button"] as? String { args += ["--button", button] }
    case "key":
      guard let combo = params["combo"] as? String, !combo.isEmpty else {
        throw WireFailure("act key needs params.combo (e.g. cmd+tab)")
      }
      args = ["key", combo]
    case "type":
      guard let text = params["text"] as? String else {
        throw WireFailure("act type needs params.text")
      }
      args = ["type", text]
    case "place":
      guard let id = params["id"] as? String, !id.isEmpty,
        let x = (params["x"] as? NSNumber)?.doubleValue,
        let y = (params["y"] as? NSNumber)?.doubleValue,
        let w = (params["w"] as? NSNumber)?.doubleValue,
        let h = (params["h"] as? NSNumber)?.doubleValue
      else { throw WireFailure("act place needs params.id, x, y, w, h") }
      args = ["place", "--id", id, "--x", "\(x)", "--y", "\(y)", "--w", "\(w)", "--h", "\(h)"]
    default:
      throw WireFailure("act: kind must be click · move · scroll · drag · key · type · place")
    }
    let parsed = try runHelper(helper: helper, args: args)
    var result: [String: Any] = (parsed as? [String: Any]) ?? ["value": parsed]
    if let err = result["error"] as? String {
      let remedy = (result["remedy"] as? String) ?? (result["message"] as? String) ?? "helper failed"
      throw WireFailure("act \(kind): \(err) — \(remedy)")
    }
    result["kind"] = kind
    result["at"] = isoNow()
    if kind == "click" || kind == "move" || kind == "scroll",
      let x = (params["x"] as? NSNumber)?.doubleValue,
      let y = (params["y"] as? NSNumber)?.doubleValue
    {
      recordFocus(x: x, y: y, source: kind)
    }
    if kind == "drag",
      let x = (params["x2"] as? NSNumber)?.doubleValue,
      let y = (params["y2"] as? NSNumber)?.doubleValue
    {
      recordFocus(x: x, y: y, source: "drag")
    }
    log("wire: act \(kind)")
    onAct(kind, params)
    return result
  }

  private func recordFocus(x: Double, y: Double, w: Double = 1, source: String, note: String? = nil) {
    let bounds = CGDisplayBounds(CGMainDisplayID())
    guard bounds.width > 0, bounds.height > 0 else { return }
    let nx = x / Double(bounds.width)
    let ny = y / Double(bounds.height)
    guard nx >= 0, nx <= 1, ny >= 0, ny <= 1 else { return }
    let point = AgentFocusPoint(
      at: isoNow(), x: nx, y: ny, w: w, source: source, note: note)
    AgentFocusFeed.append(point, dir: dataDir)
  }

  private func focus(params: [String: Any]) throws -> [String: Any] {
    guard let x = (params["x"] as? NSNumber)?.doubleValue,
      let y = (params["y"] as? NSNumber)?.doubleValue
    else { throw WireFailure("focus needs params.x and params.y (normalised 0..1, top-left origin)") }
    guard x >= 0, x <= 1, y >= 0, y <= 1 else {
      throw WireFailure("focus x/y must be normalised 0..1 (got \(x), \(y))")
    }
    let w = max(0.1, min(3.0, (params["w"] as? NSNumber)?.doubleValue ?? 1))
    let note = params["note"] as? String
    let point = AgentFocusPoint(at: isoNow(), x: x, y: y, w: w, source: "focus", note: note)
    let points = AgentFocusFeed.append(point, dir: dataDir)
    log(String(format: "wire: focus %.3f,%.3f — %d point(s)", x, y, points.count))
    return [
      "recorded": [
        "at": point.at, "x": point.x, "y": point.y, "w": w,
        "note": note ?? NSNull(),
      ] as [String: Any],
      "count": points.count,
    ]
  }

  private func runHelper(helper: URL, args: [String], timeout: TimeInterval = 30) throws -> Any {
    let p = Process()
    p.executableURL = helper
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch {
      throw WireFailure("helper failed to start — \(error.localizedDescription)")
    }
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
    timer.schedule(deadline: .now() + timeout)
    timer.setEventHandler { if p.isRunning { p.terminate() } }
    timer.resume()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    timer.cancel()
    let text = String(data: data, encoding: .utf8) ?? ""
    let line = text.split(separator: "\n").map(String.init).last(where: { !$0.isEmpty }) ?? ""
    guard let parsed = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else {
      throw WireFailure("helper \(args.first ?? "") produced no JSON — \((text.trimmingCharacters(in: .whitespacesAndNewlines)).prefix(200))")
    }
    return parsed
  }

  @discardableResult
  func acknowledge(at: String, sourceId: String, acknowledged: Bool, by: String = "wearer") -> Bool {
    let mark: [String: Any] = [
      "act": false,
      "acknowledged": acknowledged,
      "by": by,
      "reason": acknowledged ? "acknowledged" : "acknowledged cleared",
      "at": isoNow(),
    ]
    let wrote = writeRowMark(at: at, sourceId: sourceId, mark: mark)
    if wrote {
      log("wire: \(acknowledged ? "acknowledged" : "cleared acknowledge") \(at)|\(sourceId) by=\(by)")
    }
    return wrote
  }

  private func writeRowMark(at: String, sourceId: String, mark: [String: Any]) -> Bool {
    for file in ["live.json", "agent.json"].map({ transcriptDir.appendingPathComponent($0) }) {
      guard let data = try? Data(contentsOf: file),
        var feed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
        var entries = feed["entries"] as? [Any]
      else { continue }
      var found = false
      for (i, raw) in entries.enumerated() {
        guard var e = raw as? [String: Any] else { continue }
        if (e["at"] as? String) == at && (e["sourceId"] as? String) == sourceId {
          e["mark"] = mark
          entries[i] = e
          found = true
          break
        }
      }
      guard found else { continue }
      feed["entries"] = entries
      feed["at"] = isoNow()
      guard let out = try? JSONSerialization.data(withJSONObject: feed, options: [.sortedKeys])
      else { return false }
      let tmp = transcriptDir.appendingPathComponent(".tmp-wire-\(getpid())")
      do {
        try out.write(to: tmp, options: .atomic)
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.moveItem(at: tmp, to: file)
        return true
      } catch {
        return false
      }
    }
    return false
  }

  @discardableResult
  func skipSpeech(key: String) -> Bool {
    lock.lock()
    let queued = speechQueue.filter { $0.karaokeKey == key }
    speechQueue.removeAll { $0.karaokeKey == key }
    let run = speechRun
    let playing = speechPlaying
    lock.unlock()
    var skipped = false
    for job in queued {
      skipped = true
      if job.isAgent && !job.isReplay {
        AgentChatFeed.finish(
          dir: transcriptDir, startedAt: job.startedAt, sourceId: AgentIdentity.skinId,
          endedAt: isoNow(), speech: "cut", speechMs: 0, cutWord: nil)
      }
    }
    if !queued.isEmpty {
      log("wire: queued line skipped by acknowledge — \(queued.count)")
    }
    if playing, let run, !run.stopped, run.job.karaokeKey == key {
      run.stopped = true
      run.stopReason = "acknowledged"
      if let speech = alignedSpeech {
        speech.stop()
      } else if let p = speechProcess {
        p.terminate()
      }
      log("wire: speech skipped by acknowledge — \(run.job.text.prefix(60))")
      return true
    }
    return skipped
  }

  private func markHandled(params: [String: Any]) throws -> [String: Any] {
    let at = (params["at"] as? String) ?? ""
    let sourceId = (params["sourceId"] as? String) ?? ""
    guard !at.isEmpty, !sourceId.isEmpty else {
      throw WireFailure("mark-handled needs params.at and params.sourceId (the entry's own key)")
    }
    let file = transcriptDir.appendingPathComponent("live.json")
    var feed: [String: Any]
    guard let data = try? Data(contentsOf: file),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw WireFailure("mark-handled: no live transcript feed at \(file.path)") }
    feed = obj
    var entries = (feed["entries"] as? [Any]) ?? []
    var index: Int?
    for (i, entry) in entries.enumerated() {
      guard let e = entry as? [String: Any] else { continue }
      if (e["at"] as? String) == at && (e["sourceId"] as? String) == sourceId {
        index = i
        break
      }
    }
    guard let i = index, var entry = entries[i] as? [String: Any] else {
      throw WireFailure("mark-handled: no entry \(at)|\(sourceId) in the live ring")
    }
    let act = (params["act"] as? Bool) ?? false
    let acknowledged = (params["acknowledged"] as? Bool) ?? false
    let by = (params["by"] as? String) ?? "agent"
    var mark: [String: Any] = ["act": act, "by": by, "at": isoNow()]
    if acknowledged { mark["acknowledged"] = true }
    if let reason = params["reason"] { mark["reason"] = reason }
    entry["mark"] = mark
    entries[i] = entry
    feed["entries"] = entries
    feed["at"] = isoNow()
    guard let out = try? JSONSerialization.data(withJSONObject: feed, options: [.sortedKeys]) else {
      throw WireFailure("mark-handled: could not serialise the feed")
    }
    do {
      try out.write(to: file, options: .atomic)
    } catch {
      throw WireFailure("mark-handled: could not write the feed — \(error.localizedDescription)")
    }
    log("wire: mark-handled \(at)|\(sourceId) act=\(act)\(acknowledged ? " acknowledged" : "") by=\(by)")
    return ["marked": true, "at": at, "sourceId": sourceId, "mark": mark]
  }

  private func watch(fd: Int32) throws -> [String: Any] {
    let entries = readLiveEntries()
    record(entries)
    lock.lock()
    watchers.insert(fd)
    lock.unlock()
    return ["watching": true, "entries": entries, "count": entries.count, "at": isoNow()]
  }

  private func entryKey(_ entry: Any) -> String {
    guard let e = entry as? [String: Any] else { return "" }
    return "\(e["at"] ?? "")|\(e["sourceId"] ?? "")"
  }

  private func signature(_ entry: Any) -> String {
    guard let e = entry as? [String: Any],
      let data = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys])
    else { return "" }
    return String(data: data, encoding: .utf8) ?? ""
  }

  private func record(_ entries: [Any]) {
    lock.lock()
    for entry in entries { seenSig[entryKey(entry)] = signature(entry) }
    lock.unlock()
  }

  private func primeSeen() { record(readLiveEntries()) }

  private func scanTranscript() {
    let entries = readLiveEntries()
    var changed: [Any] = []
    lock.lock()
    for entry in entries {
      let key = entryKey(entry)
      let sig = signature(entry)
      if seenSig[key] != sig {
        seenSig[key] = sig
        changed.append(entry)
      }
    }
    let targets = Array(watchers)
    lock.unlock()
    guard !changed.isEmpty else { return }
    for entry in changed {
      let line: [String: Any] = [
        "event": ["type": "utterance", "at": isoNow(), "entry": entry]
      ]
      for fd in targets { writeLine(fd, line) }
    }
  }

  private func writeLine(_ fd: Int32, _ obj: [String: Any]) {
    guard JSONSerialization.isValidJSONObject(obj), var data = try? JSONSerialization.data(withJSONObject: obj) else {
      return
    }
    data.append(10)
    data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      var written = 0
      while written < raw.count {
        let n = write(fd, base.advanced(by: written), raw.count - written)
        if n <= 0 { break }
        written += n
      }
    }
  }

  private func isoNow() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: Date())
  }
}

private final class Once {
  private let lock = NSLock()
  private var fired = false
  func run(_ body: () -> Void) {
    lock.lock()
    let first = !fired
    fired = true
    lock.unlock()
    if first { body() }
  }
}

enum WireCLI {
  static func run(_ args: [String]) -> Int32? {
    guard let i = args.firstIndex(of: "--wire") else { return nil }
    let rest = Array(args[(i + 1)...])
    guard let method = rest.first, !method.hasPrefix("-") else {
      print("usage: skysuit --wire <method> [json-params]")
      print("  methods: ping · state · hello · bye · ledger · say · agent · clean · depth · timings · draw · observe · mark-handled · watch")
      return 2
    }
    let paramsText = rest.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    let params: Any
    if paramsText.isEmpty {
      params = [String: Any]()
    } else if let parsed = try? JSONSerialization.jsonObject(with: Data(paramsText.utf8)) {
      params = parsed
    } else {
      params = ["text": paramsText]
    }
    let root = SkysuitPaths.root()
    let path = WireServer.socketPathFor(root: root).path
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      print("wire: socket() failed errno \(errno)")
      return 1
    }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let sunPathSize = MemoryLayout.size(ofValue: addr.sun_path)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: sunPathSize) { dst in strcpy(dst, path) }
    }
    let connected = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard connected == 0 else {
      print("wire: no socket at \(path) — is Skysuit.app running? (errno \(errno))")
      close(fd)
      return 3
    }
    let req: [String: Any] = ["id": "cli-\(getpid())", "method": method, "params": params]
    guard let body = try? JSONSerialization.data(withJSONObject: req) else {
      close(fd)
      return 2
    }
    var line = body
    line.append(10)
    line.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      _ = write(fd, base, raw.count)
    }
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let n = read(fd, &chunk, chunk.count)
      if n <= 0 { break }
      buffer.append(contentsOf: chunk[0..<n])
      if let nl = buffer.firstIndex(of: 10) {
        let out = buffer.subdata(in: buffer.startIndex..<nl)
        print(String(data: out, encoding: .utf8) ?? "")
        close(fd)
        return 0
      }
    }
    close(fd)
    print("wire: no response")
    return 1
  }
}
