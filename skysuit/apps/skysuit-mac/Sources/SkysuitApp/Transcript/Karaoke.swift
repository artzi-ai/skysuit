import AVFoundation
import Foundation

struct KaraokeWordSpan: Equatable {
  let startMs: Int
  let endMs: Int
}

struct KaraokeTiming {
  let spans: [KaraokeWordSpan]
  let durationMs: Int
  let elapsedMs: () -> Double?

  func wordIndex(at elapsed: Double?) -> Int? {
    KaraokeMath.wordIndex(spans: spans, elapsedMs: elapsed)
  }
}

enum KaraokeMath {
  static func isSpoken(_ token: String) -> Bool {
    token.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
  }

  static func spokenIndices(_ tokens: [String]) -> [Int] {
    tokens.indices.filter { isSpoken(tokens[$0]) }
  }

  static func spans(tokens: [String], words: [KaraokeWordSpan], durationMs: Int) -> [KaraokeWordSpan] {
    guard !tokens.isEmpty else { return [] }
    let spoken = spokenIndices(tokens)
    guard !words.isEmpty, spoken.count == words.count else {
      return estimateSpans(tokens: tokens, durationMs: max(durationMs, 1))
    }
    var out = [KaraokeWordSpan](repeating: KaraokeWordSpan(startMs: 0, endMs: 0), count: tokens.count)
    for (k, i) in spoken.enumerated() { out[i] = words[k] }
    var last: KaraokeWordSpan?
    for i in tokens.indices {
      if isSpoken(tokens[i]) {
        last = out[i]
      } else if let l = last {
        out[i] = l
      } else if let n = spoken.first(where: { $0 > i }) {
        out[i] = out[n]
      }
    }
    return out
  }

  static func spans(
    captionTokens: [String], groups: [Int], words: [KaraokeWordSpan], durationMs: Int
  ) -> [KaraokeWordSpan] {
    guard !captionTokens.isEmpty else { return [] }
    guard groups.count == captionTokens.count, groups.reduce(0, +) == words.count else {
      return spans(tokens: captionTokens, words: words, durationMs: durationMs)
    }
    var out = [KaraokeWordSpan](repeating: KaraokeWordSpan(startMs: 0, endMs: 0), count: captionTokens.count)
    var cursor = 0
    for (i, n) in groups.enumerated() where n > 0 {
      let start = words[cursor].startMs
      let end = words[cursor + n - 1].endMs
      out[i] = KaraokeWordSpan(startMs: start, endMs: max(end, start + 1))
      cursor += n
    }
    var last: KaraokeWordSpan?
    for i in captionTokens.indices {
      if groups[i] > 0 {
        last = out[i]
      } else if let l = last {
        out[i] = l
      } else if let n = captionTokens.indices.first(where: { $0 > i && groups[$0] > 0 }) {
        out[i] = out[n]
      }
    }
    return out
  }

  static func weight(_ token: String) -> Double {
    let letters = Double(token.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count)
    let base = max(1, letters)
    if let tail = token.unicodeScalars.last, ".!?…".unicodeScalars.contains(tail) { return base + 1.5 }
    if let tail = token.unicodeScalars.last, ",;:—–".unicodeScalars.contains(tail) { return base + 0.75 }
    return base
  }

  static func estimateSpans(tokens: [String], durationMs: Int) -> [KaraokeWordSpan] {
    guard !tokens.isEmpty else { return [] }
    let weights = tokens.map { weight($0) }
    let total = weights.reduce(0, +)
    guard total > 0 else { return [] }
    var out: [KaraokeWordSpan] = []
    var at = 0.0
    for w in weights {
      let len = Double(durationMs) * w / total
      let start = Int(at.rounded())
      let end = Int((at + len).rounded())
      out.append(KaraokeWordSpan(startMs: start, endMs: max(end, start + 1)))
      at += len
    }
    return out
  }

  static func wordIndex(spans: [KaraokeWordSpan], elapsedMs: Double?) -> Int? {
    guard let elapsed = elapsedMs else { return nil }
    var found: Int?
    for (i, s) in spans.enumerated() where Double(s.startMs) <= elapsed { found = i }
    return found
  }

  static func litState(index: Int, spans: [KaraokeWordSpan], elapsedMs: Double?) -> Int {
    guard let idx = wordIndex(spans: spans, elapsedMs: elapsedMs) else { return 0 }
    if index > idx { return 0 }
    if index < idx { return 1 }
    let s = spans[index]
    let elapsed = elapsedMs ?? 0
    return elapsed < Double(s.endMs) ? 2 : 1
  }
}

final class AlignedSpeech: NSObject, AVAudioPlayerDelegate {
  let text: String
  private let karaokeTokens: [String]?
  private let karaokeGroups: [Int]?
  private let voice: SkinVoice?
  private let timeout: TimeInterval
  private let onTiming: (KaraokeTiming) -> Void
  private let onFinished: () -> Void
  private let onFailure: () -> Void
  private var player: AVAudioPlayer?
  private var started = false
  private var ended = false
  private var durationMs = 0
  private var task: URLSessionDataTask?
  private var failed = false
  private var cutMs: Double?
  private var engineHandle: MicCapture.VoiceHandle?
  private var pausedAtMs: Double?
  private var engineClockOffsetMs: Double = 0
  private var tempFile: URL?
  private let cacheKey: String?

  static func start(
    text: String,
    voice: SkinVoice?,
    timeout: TimeInterval = 60,
    cacheKey: String? = nil,
    karaokeTokens: [String]? = nil,
    karaokeGroups: [Int]? = nil,
    onTiming: @escaping (KaraokeTiming) -> Void,
    onFinished: @escaping () -> Void,
    onFailure: @escaping () -> Void
  ) -> AlignedSpeech {
    let speech = AlignedSpeech(
      text: text, voice: voice, timeout: timeout, cacheKey: cacheKey,
      karaokeTokens: karaokeTokens, karaokeGroups: karaokeGroups,
      onTiming: onTiming, onFinished: onFinished, onFailure: onFailure
    )
    speech.send()
    return speech
  }

  static func startCached(
    _ cached: SpeechCache.Cached,
    text: String,
    voice: SkinVoice?,
    timeout: TimeInterval = 60,
    karaokeTokens: [String]? = nil,
    karaokeGroups: [Int]? = nil,
    onTiming: @escaping (KaraokeTiming) -> Void,
    onFinished: @escaping () -> Void,
    onFailure: @escaping () -> Void
  ) -> AlignedSpeech {
    let speech = AlignedSpeech(
      text: text, voice: voice, timeout: timeout, cacheKey: nil,
      karaokeTokens: karaokeTokens, karaokeGroups: karaokeGroups,
      onTiming: onTiming, onFinished: onFinished, onFailure: onFailure
    )
    speech.begin(wav: cached.wav, words: cached.words, durationMs: max(1, cached.durationMs))
    return speech
  }

  private init(
    text: String, voice: SkinVoice?, timeout: TimeInterval, cacheKey: String? = nil,
    karaokeTokens: [String]? = nil, karaokeGroups: [Int]? = nil,
    onTiming: @escaping (KaraokeTiming) -> Void,
    onFinished: @escaping () -> Void,
    onFailure: @escaping () -> Void
  ) {
    self.text = text
    self.voice = voice
    self.timeout = timeout
    self.cacheKey = cacheKey
    self.karaokeTokens = karaokeTokens
    self.karaokeGroups = karaokeGroups
    self.onTiming = onTiming
    self.onFinished = onFinished
    self.onFailure = onFailure
  }

  private func displaySpans(words: [KaraokeWordSpan], durationMs: Int) -> [KaraokeWordSpan] {
    let tokens = karaokeTokens ?? TranscriptInkMath.words(text)
    if let groups = karaokeGroups {
      return KaraokeMath.spans(captionTokens: tokens, groups: groups, words: words, durationMs: durationMs)
    }
    return KaraokeMath.spans(tokens: tokens, words: words, durationMs: durationMs)
  }

  static func isSayEngine(_ voice: SkinVoice?) -> Bool {
    let e = (voice?.engine ?? "say").lowercased()
    // a local Piper voice (`engine: "piper"`) is spoken by the app's own Piper
    // path (`SuitVoice.speak`), not the bridge's `say` align 
    return e != "bridge" && e != "chatterbox" && e != "piper"
  }

  static func alignBody(text: String, voice: SkinVoice?) -> [String: Any] {
    if isSayEngine(voice) {
      if let piper = SuitVoice.scriptPiperVoice(text) {
        return ["text": text, "voice": piper, "audio": "base64", "asr": "off"]
      }
      var body: [String: Any] = ["text": text, "engine": "say", "audio": "base64", "asr": "off"]
      if let scriptSay = SuitVoice.scriptVoice(text) {
        body["say"] = scriptSay
        return body
      }
      if let say = voice?.say, !say.isEmpty { body["say"] = say }
      if let rate = voice?.rate, rate.isFinite, rate > 0 { body["rate"] = rate }
      if let pitch = voice?.pitch, pitch.isFinite { body["pitch"] = pitch }
      return body
    }
    return [
      "text": text,
      "voice": SuitVoice.bridgeVoice(voice),
      "audio": "base64",
      "asr": "off",
    ]
  }

  static func parseAlignResponse(_ data: Data) -> (wav: Data, words: [KaraokeWordSpan], durationMs: Int)? {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    guard let b64 = obj["audioB64"] as? String, let wav = Data(base64Encoded: b64) else { return nil }
    let raw = (obj["words"] as? [[String: Any]]) ?? []
    let words = raw.compactMap { w -> KaraokeWordSpan? in
      guard let s = w["startMs"] as? NSNumber, let e = w["endMs"] as? NSNumber else { return nil }
      return KaraokeWordSpan(startMs: s.intValue, endMs: e.intValue)
    }
    let durationMs = (obj["durationMs"] as? NSNumber)?.intValue ?? 0
    return (wav, words, durationMs)
  }

  private func send() {
    guard let url = URL(string: SuitVoice.bridgeEndpoint(voice) + "/align") else {
      fail()
      return
    }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.timeoutInterval = timeout
    guard let body = try? JSONSerialization.data(withJSONObject: AlignedSpeech.alignBody(text: text, voice: voice)) else {
      fail()
      return
    }
    req.httpBody = body
    let t = URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
      guard let self else { return }
      guard let data, let parsed = AlignedSpeech.parseAlignResponse(data) else {
        self.fail()
        return
      }
      self.begin(wav: parsed.wav, words: parsed.words, durationMs: parsed.durationMs)
    }
    task = t
    t.resume()
  }

  private func begin(wav: Data, words: [KaraokeWordSpan], durationMs: Int) {
    if let cacheKey {
      SpeechCache.save(key: cacheKey, wav: wav, words: words, durationMs: durationMs)
    }
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.failed, !self.ended else { return }
      if let host = VoiceRoute.host, host.isRunning {
        let tmp = FileManager.default.temporaryDirectory
          .appendingPathComponent("skysuit-aligned-\(UUID().uuidString.prefix(8)).wav")
        if (try? wav.write(to: tmp)) != nil {
          let ms = durationMs > 0 ? durationMs : 1
          if let handle = host.playVoiceClock(file: tmp, onEnd: { [weak self] in
            try? FileManager.default.removeItem(at: tmp)
            guard let self, !self.ended else { return }
            self.ended = true
            self.onFinished()
          }, handOff: { [weak self] atMs in
            self?.handOffFromEngine(atMs: atMs)
          }) {
            self.tempFile = tmp
            self.engineHandle = handle
            self.durationMs = ms
            let spans = self.displaySpans(words: words, durationMs: self.durationMs)
            let timing = KaraokeTiming(spans: spans, durationMs: self.durationMs) { [weak self] in
              self?.playedMs()
            }
            self.onTiming(timing)
            self.started = true
            SpokenLog.append(text: self.text, voice: self.voice?.voice ?? self.voice?.say, durationMs: self.durationMs)
            return
          }
          try? FileManager.default.removeItem(at: tmp)
        }
      }
      do {
        let player = try AVAudioPlayer(data: wav)
        player.delegate = self
        player.prepareToPlay()
        self.player = player
        self.durationMs = durationMs > 0 ? durationMs : max(1, Int(player.duration * 1000))
        let spans = self.displaySpans(words: words, durationMs: self.durationMs)
        let timing = KaraokeTiming(spans: spans, durationMs: self.durationMs) { [weak self] in
          self?.playedMs()
        }
        self.onTiming(timing)
        if player.play() {
          self.started = true
          SpokenLog.append(text: self.text, voice: self.voice?.voice ?? self.voice?.say, durationMs: self.durationMs)
        } else {
          self.fail()
        }
      } catch {
        self.fail()
      }
    }
  }

  private func fail() {
    DispatchQueue.main.async { [weak self] in
      guard let self, !self.failed, !self.ended else { return }
      self.failed = true
      self.task?.cancel()
      self.task = nil
      self.onFailure()
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    guard !ended else { return }
    ended = true
    onFinished()
  }

  private func playedMs() -> Double? {
    if let cut = cutMs { return cut }
    if ended { return Double(durationMs) }
    if let paused = pausedAtMs { return paused }
    guard started else { return nil }
    if let p = player {
      return min(max(p.currentTime * 1000, 0), Double(durationMs))
    }
    if let e = engineHandle?.elapsedMs() {
      return min(max(e - engineClockOffsetMs, 0), Double(durationMs))
    }
    return nil
  }

  @discardableResult
  func pause() -> Bool {
    guard started, !ended, pausedAtMs == nil else { return false }
    let at = min(max(playedMs() ?? 0, 0), Double(durationMs))
    if let p = player {
      p.pause()
    } else if let e = engineHandle {
      e.pause()
    } else {
      return false
    }
    pausedAtMs = at
    return true
  }

  @discardableResult
  func resume() -> Bool {
    guard let at = pausedAtMs, !ended else { return false }
    pausedAtMs = nil
    if let p = player {
      guard p.play() else { pausedAtMs = at; return false }
      return true
    }
    if let e = engineHandle {
      if let now = e.elapsedMs() { engineClockOffsetMs = now - at }
      e.resume()
      return true
    }
    return false
  }

  func handOffFromEngine(atMs: Double?) {
    guard !ended, player == nil, let tmp = tempFile else { return }
    guard let p = try? AVAudioPlayer(contentsOf: tmp) else {
      fail()
      return
    }
    p.delegate = self
    p.prepareToPlay()
    let at = min(max(pausedAtMs ?? atMs ?? 0, 0), Double(durationMs))
    p.currentTime = at / 1000
    engineHandle = nil
    engineClockOffsetMs = 0
    player = p
    started = true
    if pausedAtMs == nil {
      if !p.play() {
        player = nil
        fail()
      }
    }
  }

  var isPaused: Bool { pausedAtMs != nil }

  func stop() {
    guard !ended else { return }
    if started {
      if let p = player {
        cutMs = pausedAtMs ?? min(max(p.currentTime * 1000, 0), Double(durationMs))
      } else if let e = engineHandle?.elapsedMs() {
        cutMs = pausedAtMs ?? min(max(e - engineClockOffsetMs, 0), Double(durationMs))
      } else if let paused = pausedAtMs {
        cutMs = paused
      }
    }
    ended = true
    pausedAtMs = nil
    task?.cancel()
    task = nil
    player?.stop()
    engineHandle?.stop()
    engineHandle = nil
    if let tmp = tempFile {
      try? FileManager.default.removeItem(at: tmp)
      tempFile = nil
    }
    onFinished()
  }
}
