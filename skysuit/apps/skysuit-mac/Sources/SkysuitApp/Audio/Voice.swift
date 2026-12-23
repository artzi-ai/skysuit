import AVFoundation
import Darwin
import Foundation

class VoicePlayback {
  private let lock = NSLock()
  private var handler: ((Int32) -> Void)?
  private var finished = false
  private var stopped = false
  private var paused = false
  private var stopImpl: (() -> Void)?
  private var pauseImpl: (() -> Bool)?
  private var resumeImpl: (() -> Bool)?

  init(stop: (() -> Void)? = nil) { stopImpl = stop }

  var isRunning: Bool {
    lock.lock()
    defer { lock.unlock() }
    return !finished
  }

  var terminationHandler: ((Int32) -> Void)? {
    get { lock.lock(); defer { lock.unlock() }; return handler }
    set { lock.lock(); handler = newValue; lock.unlock() }
  }

  var wasStopped: Bool {
    lock.lock()
    defer { lock.unlock() }
    return stopped
  }

  func setStop(_ stop: (() -> Void)?) {
    lock.lock()
    stopImpl = stop
    lock.unlock()
  }

  func setPause(_ pause: (() -> Bool)?, resume: (() -> Bool)? = nil) {
    lock.lock()
    pauseImpl = pause
    resumeImpl = resume
    lock.unlock()
  }

  var isPaused: Bool {
    lock.lock()
    defer { lock.unlock() }
    return paused
  }

  @discardableResult
  func pause() -> Bool {
    lock.lock()
    guard !finished, !paused, let impl = pauseImpl else {
      lock.unlock()
      return false
    }
    lock.unlock()
    guard impl() else { return false }
    lock.lock()
    paused = true
    lock.unlock()
    return true
  }

  @discardableResult
  func resume() -> Bool {
    lock.lock()
    guard !finished, paused, let impl = resumeImpl else {
      lock.unlock()
      return false
    }
    lock.unlock()
    guard impl() else { return false }
    lock.lock()
    paused = false
    lock.unlock()
    return true
  }

  func finish(_ code: Int32 = 0) {
    lock.lock()
    if finished { lock.unlock(); return }
    finished = true
    paused = false
    stopImpl = nil
    pauseImpl = nil
    resumeImpl = nil
    let h = handler
    lock.unlock()
    h?(code)
  }

  func terminate() {
    lock.lock()
    stopped = true
    let s = stopImpl
    let r = paused ? resumeImpl : nil
    paused = false
    stopImpl = nil
    pauseImpl = nil
    resumeImpl = nil
    let already = finished
    lock.unlock()
    r?()
    s?()
    if !already { finish(0) }
  }
}

enum SuitVoice {
  static let startupLine = "System starting..."

  static func processPlayback(_ p: Process, pausable: Bool = false) -> VoicePlayback {
    let playback = VoicePlayback(stop: { if p.isRunning { p.terminate() } })
    if pausable {
      playback.setPause(
        { p.isRunning && kill(p.processIdentifier, SIGSTOP) == 0 },
        resume: { p.isRunning && kill(p.processIdentifier, SIGCONT) == 0 })
    }
    p.terminationHandler = { _ in playback.finish(0) }
    return playback
  }

  final class SayEnginePlayback: VoicePlayback {
    private let tmp: URL
    private weak var host: MicCapture?
    private var render: Process?

    init(spoken: String, voice: SkinVoice?, host: MicCapture, timeout: TimeInterval) {
      let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("skysuit-say-\(UUID().uuidString.prefix(8)).wav")
      self.tmp = tmp
      self.host = host
      super.init()
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
      p.arguments = ["-o", tmp.path, "--file-format=WAVE", "--data-format=LEI16@22050"]
        + SuitVoice.sayArguments(spoken, voice: voice)
      p.standardOutput = FileHandle.nullDevice
      p.standardError = FileHandle.nullDevice
      render = p
      setStop { [weak self] in self?.render?.terminate() }
      p.terminationHandler = { [weak self] proc in self?.rendered(proc) }
      do { try p.run() } catch {
        cleanup()
        finish(0)
        return
      }
      DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
        guard let self, self.isRunning else { return }
        self.terminate()
      }
    }

    private func cleanup() {
      try? FileManager.default.removeItem(at: tmp)
    }

    private final class PlayerEnd: NSObject, AVAudioPlayerDelegate {
      let onEnd: () -> Void
      init(_ onEnd: @escaping () -> Void) { self.onEnd = onEnd }
      func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { onEnd() }
    }
    private var handOffDelegate: PlayerEnd?
    private weak var handOffPlayer: AVAudioPlayer?

    private func handOff(atMs: Double?) {
      guard isRunning, !wasStopped, let audio = try? AVAudioPlayer(contentsOf: tmp) else {
        cleanup()
        finish(0)
        return
      }
      let at = min(max(atMs ?? 0, 0), audio.duration * 1000)
      audio.currentTime = at / 1000
      audio.prepareToPlay()
      let end = PlayerEnd { [weak self] in
        self?.handOffDelegate = nil
        self?.cleanup()
        self?.finish(0)
      }
      handOffDelegate = end
      handOffPlayer = audio
      audio.delegate = end
      setStop { [weak self] in
        audio.stop()
        self?.cleanup()
      }
      setPause(
        { audio.pause(); return true },
        resume: { audio.play() })
      if !audio.play() {
        cleanup()
        finish(0)
      }
    }

    private func rendered(_ proc: Process) {
      if wasStopped || proc.terminationStatus != 0 {
        cleanup()
        finish(0)
        return
      }
      if let host, let handle = host.playVoiceClock(file: tmp, onEnd: { [weak self] in
        self?.cleanup()
        self?.finish(0)
      }, handOff: { [weak self] atMs in
        self?.handOff(atMs: atMs)
      }) {
        setStop { [weak self] in
          handle.stop()
          self?.cleanup()
        }
        setPause(
          { handle.pause(); return true },
          resume: { handle.resume(); return true })
        if wasStopped {
          handle.stop()
          cleanup()
          finish(0)
        }
        return
      }
      let af = Process()
      af.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
      af.arguments = [tmp.path]
      af.standardOutput = FileHandle.nullDevice
      af.standardError = FileHandle.nullDevice
      setStop { [weak self] in
        if af.isRunning { af.terminate() }
        self?.cleanup()
      }
      setPause(
        { af.isRunning && kill(af.processIdentifier, SIGSTOP) == 0 },
        resume: { af.isRunning && kill(af.processIdentifier, SIGCONT) == 0 })
      af.terminationHandler = { [weak self] _ in
        self?.cleanup()
        self?.finish(0)
      }
      do { try af.run() } catch {
        cleanup()
        finish(0)
      }
    }
  }

  static let chatterboxDefaultURL = "http://127.0.0.1:10301"

  static let bridgeDefaultURL = "http://127.0.0.1:8991"
  static let bridgeDefaultVoice = "en_US-ryan-high"

  static func isChatterbox(_ voice: SkinVoice?) -> Bool {
    (voice?.engine ?? "say").lowercased() == "chatterbox"
  }

  static func isBridge(_ voice: SkinVoice?) -> Bool {
    (voice?.engine ?? "say").lowercased() == "bridge"
  }

  static func isPiper(_ voice: SkinVoice?) -> Bool {
    (voice?.engine ?? "").lowercased() == "piper"
  }

  /// THE DEFAULT VOICE — a skin that names no `say` voice (no voice block at all,
  /// or an engine-only `"say"` block) speaks through the installed local Piper
  /// voice: `en_US-amy-medium`, or `he_IL-noa-medium` for Hebrew text
  /// (`LocalPiper.pick`). A skin that names an explicit `say` character voice
  /// (B13 = Samantha, Wheatley = Daniel) still wins.
  static let defaultPiperVoice = SkinVoice(engine: "piper", voice: "en_US-amy-medium")

  /// What the suit actually speaks with: a bridge/chatterbox/piper engine or an
  /// explicit `say` character voice is honoured as given; anything else falls to
  /// the installed local Piper voice (and to plain `say` when none is installed).
  static func effectiveVoice(_ voice: SkinVoice?) -> SkinVoice? {
    if isBridge(voice) || isChatterbox(voice) || isPiper(voice) { return voice }
    let say = (voice?.say ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !say.isEmpty { return voice }
    return defaultPiperVoice
  }

  /// The name a `say` result reports: the bridge voice id, the explicit `say`
  /// character name, or the local Piper voice the effective voice resolves to.
  static func voiceName(_ voice: SkinVoice?, root: URL = SkysuitPaths.root()) -> String {
    let v = effectiveVoice(voice)
    if isBridge(v) { return bridgeVoice(v) }
    if let say = v?.say, !say.isEmpty { return say }
    if isPiper(v), let local = LocalPiper.pick(for: "hello", voice: v, root: root) { return local.id }
    return "default"
  }

  static func chatterboxEndpoint(_ voice: SkinVoice?) -> String {
    let u = (voice?.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return u.isEmpty ? chatterboxDefaultURL : u
  }

  static func bridgeEndpoint(_ voice: SkinVoice?) -> String {
    let u = (voice?.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return u.isEmpty ? bridgeDefaultURL : u
  }

  static func bridgeVoice(_ voice: SkinVoice?) -> String {
    let v = (voice?.voice ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return v.isEmpty ? bridgeDefaultVoice : v
  }

  static func describeVoice(
    _ text: String, voice: SkinVoice?, root: URL = SkysuitPaths.root(),
    piperBinary: String? = LocalPiper.binary()
  ) -> String {
    let effective = effectiveVoice(voice)
    if isBridge(effective) { return "bridge POST \(bridgeEndpoint(effective))/say voice \(bridgeVoice(effective))" }
    if isChatterbox(effective) { return "chatterbox POST \(chatterboxEndpoint(effective))/tts" }
    if isPiper(effective), piperBinary != nil,
      let local = LocalPiper.pick(for: text, voice: effective, root: root)
    {
      return "piper --model \(local.modelPath) (\(local.id))"
    }
    if let piper = scriptPiperVoice(text) {
      return "bridge POST \(bridgeEndpoint(effective))/say voice \(piper)"
    }
    return "say \(describe(sayArguments(text, voice: effective)))"
  }

  static let hebrewVoice = "Carmit"

  static let scriptVoices: [(ranges: [ClosedRange<UInt32>], say: String)] = [
    ([0x0590...0x05FF, 0xFB1D...0xFB4F], "Carmit"),
    ([
      0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF,
      0xFB50...0xFDFF, 0xFE70...0xFEFF,
    ], "Majed"),
    ([0x0400...0x04FF], "Milena"),
    ([0x0370...0x03FF, 0x1F00...0x1FFF], "Melina"),
    ([0x3040...0x30FF], "Kyoko"),
    ([0xAC00...0xD7AF, 0x1100...0x11FF], "Yuna"),
    ([0x3400...0x4DBF, 0x4E00...0x9FFF], "Tingting"),
    ([0x0900...0x097F], "Lekha"),
    ([0x0E00...0x0E7F], "Kanya"),
  ]

  static func isHebrewText(_ text: String) -> Bool {
    text.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) }
  }

  static let piperScriptVoices: [(ranges: [ClosedRange<UInt32>], voice: String)] = [
    ([0x0590...0x05FF, 0xFB1D...0xFB4F], "he_IL-noa-medium"),
  ]

  static func scriptPiperVoice(_ text: String) -> String? {
    var counts: [Int: Int] = [:]
    for scalar in text.unicodeScalars {
      if let index = piperScriptVoices.firstIndex(where: { $0.ranges.contains { $0.contains(scalar.value) } }) {
        counts[index, default: 0] += 1
      }
    }
    guard let best = counts.max(by: { $0.value < $1.value }), best.value >= 2 else { return nil }
    return piperScriptVoices[best.key].voice
  }

  static func scriptVoice(_ text: String) -> String? {
    var counts: [Int: Int] = [:]
    for scalar in text.unicodeScalars {
      if let index = scriptVoices.firstIndex(where: { $0.ranges.contains { $0.contains(scalar.value) } }) {
        counts[index, default: 0] += 1
      }
    }
    guard let best = counts.max(by: { $0.value < $1.value }), best.value >= 2 else { return nil }
    return scriptVoices[best.key].say
  }

  static func sayArguments(_ text: String, voice: SkinVoice?) -> [String] {
    if let scriptSay = scriptVoice(text) { return ["-v", scriptSay, text] }
    var args: [String] = []
    if let say = voice?.say, !say.isEmpty { args += ["-v", say] }
    if let rate = voice?.rate, rate.isFinite, rate > 0 { args += ["-r", String(Int(rate.rounded()))] }
    if let pitch = voice?.pitch, pitch.isFinite {
      args.append("[[pbas \(Int(pitch.rounded()))]] \(text)")
    } else {
      args.append(text)
    }
    return args
  }

  static func describe(_ args: [String]) -> String {
    args.map { arg in
      if arg.hasPrefix("[[pbas") || arg.contains(" ") { return "\"\(arg)\"" }
      return arg
    }.joined(separator: " ")
  }

  /// TTS pronunciation aliases — config identity.pronunciations (default: none).
  static var pronunciationAliases: [PronunciationAlias] {
    SkinController.readConfig(root: SkysuitPaths.root()).pronunciations
  }

  static func spellTaskCodes(_ text: String, taskCodes: Set<String>) -> String {
    guard let regex = try? NSRegularExpression(pattern: "\\b[A-Za-z0-9]{4}\\b") else { return text }
    let ns = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return text }
    var out = ""
    var cursor = 0
    for m in matches {
      let range = m.range
      let token = ns.substring(with: range)
      out += ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
      let chars = Array(token)
      let upper = token == token.uppercased()
      let hasDigit = chars.contains { $0.isNumber }
      let hasLetter = chars.contains { $0.isLetter }
      let codeByShape = upper && chars.first?.isLetter == true && hasDigit && hasLetter
      let allLetters = chars.allSatisfy { $0.isLetter && $0.isASCII }
      let codeAlphabet = upper && allLetters && chars.first.map { "KDSATMQ".contains($0) } == true
      let codeInFeed = upper && taskCodes.contains(token)
      if codeByShape || codeInFeed || (codeAlphabet && !fourLetterWords.contains(token.lowercased())) {
        out += chars.map(String.init).joined(separator: " ")
      } else {
        out += token
      }
      cursor = range.location + range.length
    }
    out += ns.substring(from: cursor)
    return out
  }

  static let fourLetterWords: Set<String> = {
    guard let text = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return [] }
    var words = Set<String>()
    for line in text.split(separator: "\n") where line.count == 4 {
      words.insert(line.lowercased())
    }
    return words
  }()

  static func feedCodes(_ feed: TimingsFeed?) -> Set<String> {
    var codes = Set<String>()
    for item in feed?.working?.items ?? [] {
      if let c = item.code?.uppercased(), c.count == 4 { codes.insert(c) }
    }
    for item in feed?.queue?.items ?? [] {
      if let c = item.code?.uppercased(), c.count == 4 { codes.insert(c) }
    }
    return codes
  }

  static func currentTaskCodes(root: URL = SkysuitPaths.root()) -> Set<String> {
    let file = AgentStatusFile.dataDir(root: root).appendingPathComponent(TimingsFeed.fileName)
    guard let feed = try? TimingsFeed.read(file: file) else { return [] }
    return feedCodes(feed)
  }

  static func spokenForm(
    _ text: String, taskCodes: Set<String> = [], aliases: [PronunciationAlias]? = nil
  ) -> String {
    var out = text
    for alias in aliases ?? pronunciationAliases {
      out = out.replacingOccurrences(
        of: "\\b" + NSRegularExpression.escapedPattern(for: alias.written) + "\\b",
        with: alias.spoken,
        options: [.regularExpression, .caseInsensitive])
    }
    return spellTaskCodes(out, taskCodes: taskCodes)
  }

  static func spokenWordCounts(captionTokens: [String], taskCodes: Set<String> = []) -> [Int] {
    let aliases = pronunciationAliases
    return captionTokens.map { token in
      guard KaraokeMath.isSpoken(token) else { return 0 }
      let spoken = spokenForm(token, taskCodes: taskCodes, aliases: aliases)
      return spoken.split(whereSeparator: { $0.isWhitespace }).count
    }
  }

  @discardableResult
  static func speak(
    _ text: String, voice: SkinVoice?, timeout: TimeInterval = 30,
    root: URL = SkysuitPaths.root()
  ) -> VoicePlayback? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let spoken = spokenForm(trimmed, taskCodes: currentTaskCodes())
    let effective = effectiveVoice(voice)
    SpokenLog.append(text: spoken, voice: effective?.voice ?? effective?.say)
    if isBridge(effective) {
      return speakBridge(spoken, voice: effective, timeout: max(timeout, 60)).map { processPlayback($0) }
    }
    if isChatterbox(effective) {
      return speakChatterbox(spoken, voice: effective, timeout: max(timeout, 180)).map { processPlayback($0) }
    }
    if isPiper(effective), let local = LocalPiper.pick(for: trimmed, voice: effective, root: root),
      let binary = LocalPiper.binary(),
      let p = speakPiper(spoken, local: local, binary: binary, timeout: timeout)
    {
      return processPlayback(p)
    }
    if let piper = scriptPiperVoice(trimmed) {
      return speakBridge(spoken, voice: effective, voiceOverride: piper, timeout: max(timeout, 60))
        .map { processPlayback($0) }
    }
    if let host = VoiceRoute.host, host.isRunning {
      let enginePlayback = SayEnginePlayback(spoken: spoken, voice: effective, host: host, timeout: timeout)
      if enginePlayback.isRunning { return enginePlayback }
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    p.arguments = sayArguments(spoken, voice: effective)
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
      if p.isRunning { p.terminate() }
    }
    return processPlayback(p, pausable: true)
  }

  static func speakChatterbox(_ text: String, voice: SkinVoice?, timeout: TimeInterval = 180) -> Process? {
    let tmp = FileManager.default.temporaryDirectory
    let tag = UUID().uuidString.prefix(8)
    let body = tmp.appendingPathComponent("skysuit-say-\(tag).json")
    let wav = tmp.appendingPathComponent("skysuit-say-\(tag).wav")
    guard let payload = try? JSONSerialization.data(withJSONObject: ["text": text]) else { return nil }
    do { try payload.write(to: body) } catch { return nil }
    let url = chatterboxEndpoint(voice) + "/tts"
    let script = [
      shq("/usr/bin/curl"), "-fsS", "--max-time", String(Int(timeout)), "-X", "POST",
      "-H", shq("Content-Type: application/json"),
      "--data-binary", "@" + shq(body.path), shq(url), "-o", shq(wav.path),
      "&&", shq("/usr/bin/afplay"), shq(wav.path),
    ].joined(separator: " ")
      + "; rc=$?; rm -f \(shq(body.path)) \(shq(wav.path)); exit $rc"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", script]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout + 15) {
      if p.isRunning { p.terminate() }
    }
    return p
  }

  static func piperScript(
    text: String, local: LocalPiperVoice, binary: String, wav: URL
  ) -> String {
    var args = [shq(binary), "--model", shq(local.modelPath)]
    if let cfg = local.configPath { args += ["--config", shq(cfg)] }
    args += ["--output_file", shq(wav.path)]
    return "printf '%s\\n' \(shq(text)) | " + args.joined(separator: " ")
      + " && " + shq("/usr/bin/afplay") + " " + shq(wav.path)
      + "; rc=$?; rm -f \(shq(wav.path)); exit $rc"
  }

  static func speakPiper(
    _ text: String, local: LocalPiperVoice, binary: String, timeout: TimeInterval = 60
  ) -> Process? {
    let tmp = FileManager.default.temporaryDirectory
    let tag = UUID().uuidString.prefix(8)
    let wav = tmp.appendingPathComponent("skysuit-piper-\(tag).wav")
    let script = piperScript(text: text, local: local, binary: binary, wav: wav)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", script]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout + 15) {
      if p.isRunning { p.terminate() }
    }
    return p
  }

  static func speakBridge(
    _ text: String, voice: SkinVoice?, voiceOverride: String? = nil, timeout: TimeInterval = 60
  ) -> Process? {
    let tmp = FileManager.default.temporaryDirectory
    let tag = UUID().uuidString.prefix(8)
    let body = tmp.appendingPathComponent("skysuit-say-\(tag).json")
    let wav = tmp.appendingPathComponent("skysuit-say-\(tag).wav")
    let voiceId = voiceOverride ?? bridgeVoice(voice)
    guard let payload = try? JSONSerialization.data(withJSONObject: ["text": text, "voice": voiceId]) else { return nil }
    do { try payload.write(to: body) } catch { return nil }
    let url = bridgeEndpoint(voice) + "/say"
    let script = [
      shq("/usr/bin/curl"), "-fsS", "--max-time", String(Int(timeout)), "-X", "POST",
      "-H", shq("Content-Type: application/json"),
      "--data-binary", "@" + shq(body.path), shq(url), "-o", shq(wav.path),
      "&&", shq("/usr/bin/afplay"), shq(wav.path),
    ].joined(separator: " ")
      + "; rc=$?; rm -f \(shq(body.path)) \(shq(wav.path)); exit $rc"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", script]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout + 15) {
      if p.isRunning { p.terminate() }
    }
    return p
  }

  private static func shq(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}

struct LocalPiperVoice: Equatable {
  let id: String
  let modelPath: String
  let configPath: String?

  var isHebrew: Bool {
    let l = id.lowercased()
    return l.contains("he_il") || l.contains("he-il") || l.hasPrefix("he_")
  }
}

enum LocalPiper {
  static func voices(root: URL) -> [LocalPiperVoice] {
    let url = root.appendingPathComponent("config/skysuit.config.json")
    guard let data = try? Data(contentsOf: url),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let audio = obj["audio"] as? [String: Any],
      let tts = audio["tts"] as? [String: Any],
      (tts["engine"] as? String)?.lowercased() == "piper",
      let raw = tts["voices"] as? [[String: Any]]
    else { return [] }
    var out: [LocalPiperVoice] = []
    for v in raw {
      guard let id = v["id"] as? String, !id.isEmpty,
        let p = v["path"] as? String, !p.isEmpty
      else { continue }
      let cfg = (v["config"] as? String).flatMap { $0.isEmpty ? nil : resolve($0, root: root).path }
      out.append(
        LocalPiperVoice(id: id, modelPath: resolve(p, root: root).path, configPath: cfg))
    }
    return out
  }

  static func resolve(_ path: String, root: URL) -> URL {
    if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
    return URL(fileURLWithPath: path, relativeTo: root).standardizedFileURL
  }

  static func binary(
    env: [String: String] = ProcessInfo.processInfo.environment,
    root: URL? = SkysuitPaths.root()
  ) -> String? {
    if let v = env["SKYSUIT_PIPER"], !v.isEmpty, FileManager.default.isExecutableFile(atPath: v) {
      return v
    }
    // the app bundle's own copy (build-app.sh copies the engines into Contents/Resources/bin)
    if let root {
      let bundled = root.appendingPathComponent("bin/piper").path
      if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }
    }
    var dirs: [String] = []
    if let path = env["PATH"] { dirs += path.split(separator: ":").map(String.init) }
    dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
    if let home = env["HOME"], !home.isEmpty { dirs.append(home + "/Library/Python/3.9/bin") }
    for d in dirs where !d.isEmpty {
      let candidate = d + "/piper"
      if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
    }
    return nil
  }

  static func pick(for text: String, voice: SkinVoice?, root: URL) -> LocalPiperVoice? {
    let installed = voices(root: root).filter {
      FileManager.default.fileExists(atPath: $0.modelPath)
    }
    guard !installed.isEmpty else { return nil }
    let named = (voice?.voice ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if SuitVoice.isHebrewText(text) {
      if !named.isEmpty, let exact = installed.first(where: { $0.id == named && $0.isHebrew }) {
        return exact
      }
      return installed.first(where: \.isHebrew)
    }
    if !named.isEmpty, let exact = installed.first(where: { $0.id == named }) { return exact }
    return installed.first
  }
}
