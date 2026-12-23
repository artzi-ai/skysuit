import AVFoundation
import Foundation

// Echo tests: the three self-checks on Settings → Echo tests —
//   1. a direct message to the configured model (no tools, no agent loop),
//   2. push-to-talk: hold to record, the transcript appears live while held,
//   3. open-mic echo: the mic stays open, words appear live, and a pause
//      plays the phrase back (the recorded audio through the speakers).
// Everything here is plain values + pure helpers so the tests can drive the
// request shapes, the WAV, the ASR config and the utterance gate without a mic.

enum EchoTestError: Error, Equatable, CustomStringConvertible {
  case message(String)

  var description: String {
    switch self {
    case .message(let m): return m
    }
  }
}

enum EchoWav {
  static let sampleRate = 16_000

  /// A canonical 44-byte RIFF/WAVE header + the little-endian Int16 samples
  /// (mono, 16 kHz — the same format the capture backend spools).
  static func encode(pcm: [Int16], sampleRate: Int = EchoWav.sampleRate) -> Data {
    var data = Data(capacity: 44 + pcm.count * 2)
    data.append(contentsOf: [UInt8]("RIFF".utf8))
    data.appendUInt32(UInt32(36 + pcm.count * 2))
    data.append(contentsOf: [UInt8]("WAVE".utf8))
    data.append(contentsOf: [UInt8]("fmt ".utf8))
    data.appendUInt32(16) // PCM fmt chunk size
    data.appendUInt16(1) // format: PCM
    data.appendUInt16(1) // channels: mono
    data.appendUInt32(UInt32(sampleRate))
    data.appendUInt32(UInt32(sampleRate * 2)) // byte rate
    data.appendUInt16(2) // block align
    data.appendUInt16(16) // bits per sample
    data.append(contentsOf: [UInt8]("data".utf8))
    data.appendUInt32(UInt32(pcm.count * 2))
    for s in pcm {
      let v = UInt16(bitPattern: s)
      data.append(UInt8(v & 0xff))
      data.append(UInt8(v >> 8))
    }
    return data
  }
}

private extension Data {
  mutating func appendUInt16(_ v: UInt16) {
    append(UInt8(v & 0xff))
    append(UInt8(v >> 8))
  }

  mutating func appendUInt32(_ v: UInt32) {
    append(UInt8(v & 0xff))
    append(UInt8((v >> 8) & 0xff))
    append(UInt8((v >> 16) & 0xff))
    append(UInt8((v >> 24) & 0xff))
  }
}

// MARK: - 1. Message the model

struct EchoModelCall: Equatable {
  let url: URL
  let headers: [String: String]
  let body: Data
  let preset: ModelProviderPreset
}

enum EchoModelPing {
  static let openRouterBase = "https://openrouter.ai/api/v1"
  static let geminiBase = "https://generativelanguage.googleapis.com/v1beta"
  static let openAIBase = "https://api.openai.com/v1"
  static let anthropicBase = "https://api.anthropic.com/v1"
  /// The Anthropic Messages API version header (the API requires it on every call).
  static let anthropicVersion = "2023-06-01"

  /// The key the app calls the provider with: an AGENT's own custom key first, then the environment, then
  /// `<data>/api-keys.json` (the same order `skysuit/packages/config` `withAgentKey` +
  /// `withApiKeys` uses).
  static func apiKey(
    for preset: ModelProviderPreset, dataDir: URL, agentId: String? = nil,
    env: [String: String] = ProcessInfo.processInfo.environment
  ) -> String? {
    guard let kind = preset.apiKey else { return nil }
    if let agentId, let entry = AgentKeyStore.entry(for: agentId, in: dataDir), entry.kind == kind.rawValue {
      return entry.key
    }
    if let v = env[kind.rawValue], !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return v.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if let v = ApiKeyStore.load(in: dataDir)[kind.rawValue], !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return v.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return nil
  }

  /// The request for one user message — no tools field, no agent loop: the
  /// model answers the text as a plain completion.
  static func call(settings: ModelSettings, key: String?, message: String) -> Result<EchoModelCall, EchoTestError> {
    let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return .failure(.message("Type a message to send.")) }
    let preset = settings.preset
    let trimmedKey = (key ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if let kind = preset.apiKey, trimmedKey.isEmpty {
      return .failure(.message("\(preset.title) needs an API key — add the \(kind.title) in the API Keys pane."))
    }

    switch preset {
    case .local, .openrouter, .openai:
      let configured = settings.baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
      let baseRaw: String
      if preset == .local {
        baseRaw = configured.isEmpty ? preset.defaultBaseURL : configured
      } else if preset == .openai {
        baseRaw = openAIBase
      } else {
        baseRaw = openRouterBase
      }
      var base = baseRaw
      while base.hasSuffix("/") { base.removeLast() }
      guard let url = URL(string: base + "/chat/completions") else {
        return .failure(.message("Bad base URL — \(baseRaw)"))
      }
      var headers = ["Content-Type": "application/json"]
      if !trimmedKey.isEmpty { headers["Authorization"] = "Bearer \(trimmedKey)" }
      let payload: [String: Any] = [
        "model": settings.model,
        "messages": [["role": "user", "content": text]],
      ]
      guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return .failure(.message("Could not encode the request."))
      }
      return .success(EchoModelCall(url: url, headers: headers, body: body, preset: preset))

    case .anthropic:
      // The Anthropic Messages API: x-api-key + the version header, `max_tokens` required,
      // the reply text sits in content blocks of type "text".
      guard let url = URL(string: anthropicBase + "/messages") else {
        return .failure(.message("Bad base URL — \(anthropicBase)"))
      }
      var headers = ["Content-Type": "application/json", "anthropic-version": anthropicVersion]
      if !trimmedKey.isEmpty { headers["x-api-key"] = trimmedKey }
      let payload: [String: Any] = [
        "model": settings.model,
        "max_tokens": 1024,
        "messages": [["role": "user", "content": text]],
      ]
      guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return .failure(.message("Could not encode the request."))
      }
      return .success(EchoModelCall(url: url, headers: headers, body: body, preset: preset))

    case .gemini:
      let encoded = settings.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? settings.model
      guard let url = URL(string: "\(geminiBase)/models/\(encoded):generateContent") else {
        return .failure(.message("Bad model id — \(settings.model)"))
      }
      var headers = ["Content-Type": "application/json"]
      if !trimmedKey.isEmpty { headers["x-goog-api-key"] = trimmedKey }
      let payload: [String: Any] = [
        "contents": [["role": "user", "parts": [["text": text]]]]
      ]
      guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
        return .failure(.message("Could not encode the request."))
      }
      return .success(EchoModelCall(url: url, headers: headers, body: body, preset: preset))
    }
  }

  /// Pull the reply text out of the provider's own response shape.
  static func parse(preset: ModelProviderPreset, data: Data) -> Result<String, EchoTestError> {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      let raw = String(data: data, encoding: .utf8)?.prefix(200) ?? ""
      return .failure(.message("The reply was not JSON — \(raw)"))
    }
    switch preset {
    case .local, .openrouter, .openai:
      guard let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
        let message = first["message"] as? [String: Any]
      else {
        if let err = (obj["error"] as? [String: Any])?["message"] as? String {
          return .failure(.message(err))
        }
        return .failure(.message("No message in the reply."))
      }
      let text = (message["content"] as? String) ?? ""
      return .success(text.isEmpty ? "(empty reply)" : text)
    case .anthropic:
      guard let blocks = obj["content"] as? [[String: Any]] else {
        if let err = (obj["error"] as? [String: Any])?["message"] as? String {
          return .failure(.message(err))
        }
        return .failure(.message("No content in the reply."))
      }
      let text = blocks.compactMap { block -> String? in
        (block["type"] as? String) == "text" ? block["text"] as? String : nil
      }.joined()
      return .success(text.isEmpty ? "(empty reply)" : text)
    case .gemini:
      guard let candidates = obj["candidates"] as? [[String: Any]], let first = candidates.first,
        let content = first["content"] as? [String: Any], let parts = content["parts"] as? [[String: Any]]
      else {
        if let err = (obj["error"] as? [String: Any])?["message"] as? String {
          return .failure(.message(err))
        }
        return .failure(.message("No candidates in the reply."))
      }
      let text = parts.compactMap { $0["text"] as? String }.joined()
      return .success(text.isEmpty ? "(empty reply)" : text)
    }
  }

  /// Send the message and hand the reply (or the named failure) back on main.
  static func send(
    message: String, settings: ModelSettings, key: String?,
    completion: @escaping (Result<String, EchoTestError>) -> Void
  ) {
    switch call(settings: settings, key: key, message: message) {
    case .failure(let error):
      DispatchQueue.main.async { completion(.failure(error)) }
    case .success(let call):
      var request = URLRequest(url: call.url)
      request.httpMethod = "POST"
      request.timeoutInterval = 60
      for (name, value) in call.headers { request.setValue(value, forHTTPHeaderField: name) }
      request.httpBody = call.body
      URLSession.shared.dataTask(with: request) { data, response, error in
        let result: Result<String, EchoTestError>
        if let error {
          result = .failure(.message("Network error — \(error.localizedDescription)"))
        } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
          let snippet = String(data: data ?? Data(), encoding: .utf8)?.prefix(300) ?? ""
          result = .failure(.message("HTTP \(http.statusCode) — \(snippet)"))
        } else {
          result = parse(preset: call.preset, data: data ?? Data())
        }
        DispatchQueue.main.async { completion(result) }
      }.resume()
    }
  }
}

// MARK: - 2/3. Audio capture — the ASR the config names

struct EchoAsrSettings: Equatable {
  var engine: String = "endpoint"
  var modelPath: String?
  var binary: String?
  var language: String?
  /// the spoken languages the listener accepts (ISO 639-1, e.g. ["en", "he"];
  /// empty = no constraint — whisper auto-detects).
  var languages: [String] = []
  var url: String?
  var model: String?
  var threads: Int?

  static let defaultEndpoint = "http://127.0.0.1:8001/v1/audio/transcriptions"
  static let defaultEndpointModel = "mlx-whisper"
  static let defaultLanguage = "auto"

  /// The allowed language list normalised: lowercase ISO codes, no duplicates,
  /// "auto"/empty dropped (a list is a constraint, never "auto"), whisper's old
  /// Hebrew code `iw` → `he`.
  static func normalizeLanguageCodes(_ raw: [String]) -> [String] {
    var out: [String] = []
    for value in raw {
      let code = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if code.isEmpty || code == "auto" || code == "unknown" || code == "none" { continue }
      let normalized = code == "iw" ? "he" : code
      if !out.contains(normalized) { out.append(normalized) }
    }
    return out
  }

  /// The ONE fixed language the settings name: an explicit `language` that is not
  /// "auto", else a one-entry `languages` list; nil when unconstrained or several.
  var fixedLanguage: String? {
    let named = (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if !named.isEmpty, named != "auto" { return named }
    if languages.count == 1 { return languages[0] }
    return nil
  }

  /// Several allowed languages: whisper auto-detects (`-l auto -oj`) and a detected
  /// language outside the set is re-transcribed in an allowed one.
  var usesLanguageConstraint: Bool { fixedLanguage == nil && languages.count > 1 }

  /// A named remedy when the config cannot transcribe, else nil.
  func setupProblem(env: [String: String] = ProcessInfo.processInfo.environment) -> String? {
    switch engine {
    case "whisper-cli":
      let path = (modelPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if path.isEmpty {
        return "whisper-cli needs audio.asr.modelPath — Set up ASR installs the local model"
      }
      if !FileManager.default.fileExists(atPath: path) {
        return "Whisper model not found at \(path) — Set up ASR installs the local model"
      }
      if EchoAsrConfig.resolveBinary(binary, env: env) == nil {
        return "whisper-cli was not found — install it (brew install whisper-cpp) or set audio.asr.binary"
      }
      return nil
    case "endpoint":
      if (url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Endpoint ASR needs audio.asr.url"
      }
      return nil
    default:
      return "Unknown audio.asr.engine \"\(engine)\" — use whisper-cli or endpoint"
    }
  }

  /// The Echo tests' gate: nil when the ASR can transcribe *right now*.
  /// whisper-cli needs its model + binary; an endpoint needs the server actually listening —
  /// the tests must not run, nor show an error, before the ASR is up.
  func readinessProblem(
    env: [String: String] = ProcessInfo.processInfo.environment,
    probe: (String, Int) -> Bool = { LocalPortProbe.isListening(host: $0, port: $1) }
  ) -> String? {
    if let problem = setupProblem(env: env) { return problem }
    guard engine == "endpoint" else { return nil }
    guard let hp = WelcomeReadiness.hostPort(url ?? "") else {
      return "audio.asr.url is not a valid address — \(url ?? "(none)")"
    }
    if !probe(hp.host, hp.port) {
      return "the ASR server at \(hp.host):\(hp.port) is not up"
    }
    return nil
  }
}

enum EchoAsrConfig {
  static let searchDirs = AudioModelsCLI.searchDirs

  /// The `audio.asr` block the config names — the first existing config file
  /// (the same precedence `SkinController.readConfig` and `loadConfig` use),
  /// else the local preset's endpoint (:8001/mlx-whisper).
  static func read(root: URL) -> EchoAsrSettings {
    for url in SkysuitPaths.configCandidates(root: root) {
      guard let data = try? Data(contentsOf: url),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }
      if let audio = obj["audio"] as? [String: Any], let asr = audio["asr"] as? [String: Any] {
        return parse(asr, root: baseDir(forConfig: url, root: root))
      }
      break
    }
    var fallback = EchoAsrSettings()
    fallback.url = EchoAsrSettings.defaultEndpoint
    fallback.model = EchoAsrSettings.defaultEndpointModel
    return fallback
  }

  /// The directory a config file's relative paths resolve against: the user's Skysuit home
  /// for `~/.skysuit/config/skysuit.config.json` (where a bundled app keeps its models),
  /// else the app root — the same base `SkysuitPaths.dataDir` uses.
  static func baseDir(forConfig url: URL, root: URL) -> URL {
    if url.standardizedFileURL.path == SkysuitPaths.userConfigURL().standardizedFileURL.path {
      return SkysuitPaths.userHome()
    }
    return root
  }

  static func parse(_ asr: [String: Any], root: URL) -> EchoAsrSettings {
    var settings = EchoAsrSettings()
    if let engine = asr["engine"] as? String, !engine.isEmpty { settings.engine = engine }
    if let modelPath = asr["modelPath"] as? String, !modelPath.isEmpty {
      if modelPath.hasPrefix("/") {
        settings.modelPath = URL(fileURLWithPath: modelPath).standardizedFileURL.path
      } else {
        settings.modelPath = root.appendingPathComponent(modelPath).standardizedFileURL.path
      }
    }
    if let binary = asr["binary"] as? String, !binary.isEmpty { settings.binary = binary }
    if let language = asr["language"] as? String, !language.isEmpty { settings.language = language }
    if let langs = asr["languages"] as? [String] {
      settings.languages = EchoAsrSettings.normalizeLanguageCodes(langs)
    }
    if let url = asr["url"] as? String, !url.isEmpty { settings.url = url }
    if let model = asr["model"] as? String, !model.isEmpty { settings.model = model }
    if let threads = (asr["threads"] as? NSNumber)?.intValue { settings.threads = threads }
    return settings
  }

  /// Write the spoken-language constraint into `audio.asr.languages` (the
  /// writable config — the user's ~/.skysuit config for a bundled app), keeping
  /// the rest of the file; an empty list removes the key (auto-detect).
  @discardableResult
  static func writeLanguages(_ languages: [String], root: URL) -> Bool {
    let url = SettingsConfigStore.writableConfigURL(root: root)
    var obj: [String: Any] = [:]
    for candidate in [url] + SkysuitPaths.configCandidates(root: root) {
      if let data = try? Data(contentsOf: candidate),
        let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        obj = existing
        break
      }
    }
    var audio = (obj["audio"] as? [String: Any]) ?? [:]
    var asr = (audio["asr"] as? [String: Any]) ?? [:]
    let codes = EchoAsrSettings.normalizeLanguageCodes(languages)
    if codes.isEmpty { asr.removeValue(forKey: "languages") } else { asr["languages"] = codes }
    audio["asr"] = asr
    obj["audio"] = audio
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try JSONSerialization.data(
        withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }

  /// Resolve the whisper-cli binary: an explicit path, else `whisper-cli` on the
  /// inherited PATH or the usual Homebrew / user-local bins (a GUI-launched app
  /// does not inherit a shell PATH).
  static func resolveBinary(
    _ name: String?, env: [String: String] = ProcessInfo.processInfo.environment,
    root: URL? = SkysuitPaths.root()
  ) -> String? {
    let raw = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let binary = raw.isEmpty ? "whisper-cli" : raw
    let fm = FileManager.default
    if binary.contains("/") {
      return fm.isExecutableFile(atPath: binary) ? binary : nil
    }
    var dirs: [String] = []
    // the app bundle's own engines (build-app.sh copies whisper-cli into Contents/Resources/bin)
    if let root, let bundled = AudioModelsCLI.bundledBin(root: root) { dirs.append(bundled) }
    if let path = env["PATH"] { dirs += path.split(separator: ":").map(String.init) }
    dirs += searchDirs
    for dir in dirs {
      let candidate = (dir as NSString).appendingPathComponent(binary)
      if fm.isExecutableFile(atPath: candidate) { return candidate }
    }
    return nil
  }
}

enum EchoMultipart {
  /// One multipart/form-data body for the OpenAI-compatible
  /// `/v1/audio/transcriptions` door (the same fields `OpenAiCompatibleAsr` sends).
  static func body(
    boundary: String, fields: [(String, String)], fileField: String = "file",
    filename: String = "utterance.wav", mime: String = "audio/wav", data: Data
  ) -> Data {
    var out = Data()
    func line(_ s: String) {
      out.append(contentsOf: [UInt8](s.utf8))
      out.append(contentsOf: [13, 10])
    }
    for (name, value) in fields {
      line("--\(boundary)")
      line("Content-Disposition: form-data; name=\"\(name)\"")
      line("")
      line(value)
    }
    line("--\(boundary)")
    line("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(filename)\"")
    line("Content-Type: \(mime)")
    line("")
    out.append(data)
    out.append(contentsOf: [13, 10])
    line("--\(boundary)--")
    return out
  }
}

final class EchoTranscriber {
  let settings: EchoAsrSettings
  private let root: URL
  private let log: (String) -> Void
  private let queue = DispatchQueue(label: "skysuit.echo.asr", qos: .userInitiated)

  init(settings: EchoAsrSettings, root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.settings = settings
    self.root = root
    self.log = log
  }

  var setupProblem: String? { settings.setupProblem() }

  static func whisperArguments(
    settings: EchoAsrSettings, wavPath: String, language: String? = nil, jsonBase: String? = nil
  ) -> [String] {
    var args = [
      "-m", settings.modelPath ?? "",
      "-f", wavPath,
      "-nt", "-np",
      "-l", language ?? settings.fixedLanguage ?? settings.language ?? EchoAsrSettings.defaultLanguage,
    ]
    if let jsonBase { args += ["-oj", "-of", jsonBase] }
    if let threads = settings.threads { args += ["-t", String(threads)] }
    return args
  }

  /// The language whisper auto-detected — the `result.language` of its `-oj` JSON.
  static func parseWhisperJsonLanguage(_ data: Data?) -> String? {
    guard let data,
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let result = obj["result"] as? [String: Any],
      let raw = result["language"] as? String
    else { return nil }
    let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if code.isEmpty || code == "auto" || code == "unknown" || code == "none" { return nil }
    return code == "iw" ? "he" : code
  }

  /// Which allowed language to re-transcribe in when auto-detect landed outside
  /// the set: the allowed language matching the transcript's own script (Hebrew
  /// letters → he), else a Latin-script allowed language (an English clip
  /// mis-detected as Russian), else the first allowed one. Mirrors the TS
  /// `pickAllowedLanguage` (packages/audio/src/asr.ts).
  static func allowedLanguage(for text: String, allowed: [String]) -> String {
    if let script = scriptLanguage(text), allowed.contains(script) { return script }
    let latin: Set<String> = [
      "en", "es", "fr", "de", "it", "pt", "nl", "sv", "no", "nb", "nn", "da", "fi", "is",
      "pl", "cs", "sk", "hu", "ro", "hr", "sl", "ca", "eu", "gl", "af", "sw", "tl", "vi",
      "id", "ms", "tr", "et", "lv", "lt", "cy", "ga", "sq", "bs",
    ]
    if let l = allowed.first(where: { latin.contains($0) }) { return l }
    return allowed.first ?? "en"
  }

  /// The non-Latin script most of the text's letters are written in (≥2 letters),
  /// nil for Latin script or too short (mirrors language.ts `scriptLanguage`).
  static func scriptLanguage(_ text: String) -> String? {
    var counts: [String: Int] = [:]
    for scalar in text.unicodeScalars {
      let v = scalar.value
      let lang: String?
      switch v {
      case 0x0590...0x05FF, 0xFB1D...0xFB4F: lang = "he"
      case 0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: lang = "ar"
      case 0x0400...0x04FF: lang = "ru"
      case 0x0370...0x03FF, 0x1F00...0x1FFF: lang = "el"
      case 0x3040...0x30FF: lang = "ja"
      case 0xAC00...0xD7AF, 0x1100...0x11FF: lang = "ko"
      case 0x3400...0x4DBF, 0x4E00...0x9FFF: lang = "zh"
      case 0x0900...0x097F: lang = "hi"
      case 0x0E00...0x0E7F: lang = "th"
      default: lang = nil
      }
      if let lang { counts[lang, default: 0] += 1 }
    }
    let best = counts.max { $0.value < $1.value }
    return (best?.value ?? 0) >= 2 ? best?.key : nil
  }

  static func parseWhisperOutput(_ stdout: String) -> String {
    stdout.replacingOccurrences(of: "\r", with: "")
      .split(separator: "\n")
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
      .split(whereSeparator: { $0 == " " || $0 == "\t" })
      .joined(separator: " ")
  }

  static func parseEndpointResponse(_ data: Data) -> Result<String, EchoTestError> {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return .failure(.message("The ASR endpoint returned no JSON."))
    }
    let text = (obj["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return .success(text)
  }

  /// Transcribe one PCM buffer (16 kHz mono Int16). Blocks a private queue, never
  /// the caller; `completion` lands on main.
  func transcribe(pcm: [Int16], completion: @escaping (Result<String, EchoTestError>) -> Void) {
    if let problem = setupProblem {
      DispatchQueue.main.async { completion(.failure(.message(problem))) }
      return
    }
    guard !pcm.isEmpty else {
      DispatchQueue.main.async { completion(.success("")) }
      return
    }
    switch settings.engine {
    case "whisper-cli": transcribeWhisperCli(pcm: pcm, completion: completion)
    default: transcribeEndpoint(pcm: pcm, completion: completion)
    }
  }

  private func transcribeWhisperCli(
    pcm: [Int16], completion: @escaping (Result<String, EchoTestError>) -> Void
  ) {
    guard let model = settings.modelPath, !model.isEmpty else {
      DispatchQueue.main.async {
        completion(.failure(.message("whisper-cli needs audio.asr.modelPath — Set up ASR installs the local model")))
      }
      return
    }
    guard let binary = EchoAsrConfig.resolveBinary(settings.binary) else {
      DispatchQueue.main.async {
        completion(.failure(.message("whisper-cli was not found — install it (brew install whisper-cpp) or set audio.asr.binary")))
      }
      return
    }
    let wav = EchoWav.encode(pcm: pcm)
    queue.async { [settings] in
      let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("skysuit-echo-\(UUID().uuidString.prefix(8)).wav")
      do {
        try wav.write(to: tmp)
      } catch {
        DispatchQueue.main.async { completion(.failure(.message("Could not write the audio temp file — \(error.localizedDescription)"))) }
        return
      }
      defer { try? FileManager.default.removeItem(at: tmp) }
      let jsonBase = tmp.deletingPathExtension().appendingPathExtension("detect").path
      defer { try? FileManager.default.removeItem(atPath: jsonBase + ".json") }

      // several allowed languages: auto-detect with -oj, and a detected language
      // outside the set is re-transcribed in an allowed one 
      let firstArgs = EchoTranscriber.whisperArguments(
        settings: settings, wavPath: tmp.path, jsonBase: settings.usesLanguageConstraint ? jsonBase : nil)
      switch self.runWhisper(binary: binary, arguments: firstArgs) {
      case .failure(let error):
        DispatchQueue.main.async { completion(.failure(error)) }
      case .success(let text):
        let constrained = settings.usesLanguageConstraint
        let detected = constrained
          ? EchoTranscriber.parseWhisperJsonLanguage(
            try? Data(contentsOf: URL(fileURLWithPath: jsonBase + ".json")))
          : nil
        if let detected, settings.languages.contains(detected) {
          DispatchQueue.main.async { completion(.success(text)) }
          return
        }
        guard constrained else {
          DispatchQueue.main.async { completion(.success(text)) }
          return
        }
        let pick = EchoTranscriber.allowedLanguage(for: text, allowed: settings.languages)
        let retryArgs = EchoTranscriber.whisperArguments(settings: settings, wavPath: tmp.path, language: pick)
        switch self.runWhisper(binary: binary, arguments: retryArgs) {
        case .success(let retried): DispatchQueue.main.async { completion(.success(retried)) }
        case .failure(let error): DispatchQueue.main.async { completion(.failure(error)) }
        }
      }
    }
  }

  /// Run whisper-cli once (bounded at 60 s) and return its normalised stdout.
  private func runWhisper(binary: String, arguments: [String]) -> Result<String, EchoTestError> {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = arguments
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    process.standardInput = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      return .failure(.message("Could not run whisper-cli — \(error.localizedDescription)"))
    }
    // a wedged whisper must not outlive the test: bounded at 60 s
    let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    let errData = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    watchdog.cancel()
    if process.terminationStatus != 0 {
      let tail = String(data: errData, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines).suffix(300) ?? ""
      return .failure(.message("whisper-cli exited \(process.terminationStatus): \(tail)"))
    }
    return .success(EchoTranscriber.parseWhisperOutput(String(data: outData, encoding: .utf8) ?? ""))
  }

  private func transcribeEndpoint(
    pcm: [Int16], completion: @escaping (Result<String, EchoTestError>) -> Void
  ) {
    guard let raw = settings.url, let url = URL(string: raw) else {
      let named = settings.url ?? "(none)"
      DispatchQueue.main.async { completion(.failure(.message("Bad ASR endpoint URL — \(named)"))) }
      return
    }
    let boundary = "skysuit-echo-\(UUID().uuidString)"
    var fields: [(String, String)] = []
    if let model = settings.model, !model.isEmpty { fields.append(("model", model)) }
    let language = settings.fixedLanguage ?? settings.language ?? EchoAsrSettings.defaultLanguage
    if !language.isEmpty { fields.append(("language", language)) }
    let body = EchoMultipart.body(
      boundary: boundary, fields: fields, data: EchoWav.encode(pcm: pcm))
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 60
    request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    URLSession.shared.dataTask(with: request) { data, response, error in
      let result: Result<String, EchoTestError>
      if let error {
        result = .failure(.message("ASR endpoint error — \(error.localizedDescription)"))
      } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        let snippet = String(data: data ?? Data(), encoding: .utf8)?.prefix(200) ?? ""
        result = .failure(.message("ASR HTTP \(http.statusCode) — \(snippet)"))
      } else {
        result = EchoTranscriber.parseEndpointResponse(data ?? Data())
      }
      DispatchQueue.main.async { completion(result) }
    }.resume()
  }
}

// MARK: - The open-mic utterance gate

/// The open-mic echo's utterance boundary: speech opens on a frame above
/// `speechLevel` (the MicLevelMath 0…1 scale), a run of `silenceMs` below it
/// closes the utterance, and a blip shorter than `minSpeechMs` is discarded.
struct EchoOpenMicGate: Equatable {
  enum Event: Equatable {
    case none
    case started
    case continued
    case ended(keep: Bool)
  }

  var speechLevel: Double = 0.30
  var silenceMs: Int = 700
  var minSpeechMs: Int = 250

  private(set) var inSpeech = false
  private var speechMs = 0
  private var tailMs = 0

  mutating func feed(level: Double, ms: Int) -> Event {
    let span = max(0, ms)
    if level >= speechLevel {
      speechMs += span
      tailMs = 0
      if !inSpeech {
        inSpeech = true
        return .started
      }
      return .continued
    }
    guard inSpeech else { return .none }
    tailMs += span
    if tailMs >= silenceMs {
      let keep = speechMs >= minSpeechMs
      inSpeech = false
      speechMs = 0
      tailMs = 0
      return .ended(keep: keep)
    }
    return .continued
  }

  mutating func reset() {
    inSpeech = false
    speechMs = 0
    tailMs = 0
  }
}

// MARK: - The test capture + playback

/// Its own microphone tap for the Echo tests (not the capture spool, not
/// gated on MuteState): drain() takes the PCM captured since the last call,
/// play() sends a recorded phrase back out through the speakers.
final class EchoTestAudio: NSObject, AVAudioPlayerDelegate {
  private let engine = AVAudioEngine()
  private let lock = NSLock()
  private var buffered: [Int16] = []
  private var converter: Pcm16Converter?
  private var player: AVAudioPlayer?
  private(set) var isRunning = false

  var onPlaybackEnded: (() -> Void)?
  var isPlaying: Bool { player?.isPlaying ?? false }

  func start(completion: @escaping (Bool, String?) -> Void) {
    if isRunning {
      completion(true, nil)
      return
    }
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      startEngine(completion)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
        DispatchQueue.main.async {
          if granted {
            self?.startEngine(completion)
          } else {
            completion(false, "Microphone permission denied — grant it in System Settings → Privacy & Security → Microphone")
          }
        }
      }
    default:
      completion(false, "Microphone permission denied — grant it in System Settings → Privacy & Security → Microphone")
    }
  }

  private func startEngine(_ completion: @escaping (Bool, String?) -> Void) {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      completion(false, "No microphone input device.")
      return
    }
    converter = Pcm16Converter(inputRate: format.sampleRate)
    lock.lock()
    buffered.removeAll()
    lock.unlock()
    input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
      self?.consume(buffer)
    }
    engine.prepare()
    do {
      try engine.start()
      isRunning = true
      completion(true, nil)
    } catch {
      input.removeTap(onBus: 0)
      completion(false, "Microphone failed — \(error.localizedDescription)")
    }
  }

  private func consume(_ buffer: AVAudioPCMBuffer) {
    let mono = AudioBufferMath.monoFloats(from: buffer)
    guard !mono.isEmpty else { return }
    lock.lock()
    let pcm = converter?.convert(mono) ?? []
    buffered.append(contentsOf: pcm)
    lock.unlock()
  }

  /// The samples captured since the last drain (and clears them).
  func drain() -> [Int16] {
    lock.lock()
    let out = buffered
    buffered.removeAll(keepingCapacity: true)
    lock.unlock()
    return out
  }

  func stop() {
    guard isRunning else { return }
    isRunning = false
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    _ = drain()
    stopPlayback()
  }

  /// Play the recorded phrase back (16 kHz mono WAV) — the echo.
  @discardableResult
  func play(pcm: [Int16]) -> Bool {
    guard !pcm.isEmpty else { return false }
    stopPlayback()
    do {
      let p = try AVAudioPlayer(data: EchoWav.encode(pcm: pcm))
      p.delegate = self
      p.prepareToPlay()
      player = p
      return p.play()
    } catch {
      return false
    }
  }

  func stopPlayback() {
    player?.stop()
    player = nil
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    DispatchQueue.main.async { [weak self] in
      if self?.player === player { self?.player = nil }
      self?.onPlaybackEnded?()
    }
  }
}
