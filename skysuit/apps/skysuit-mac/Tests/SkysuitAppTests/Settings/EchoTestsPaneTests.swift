import AppKit
import XCTest
@testable import SkysuitApp

final class EchoTestsPaneTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("echo-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func writeConfig(_ root: URL, _ json: String) {
    let dir = root.appendingPathComponent("config")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? json.write(to: dir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
  }

  func testEchoTestsPaneIsInTheSettingsSidebar() {
    XCTAssertTrue(SettingsPane.allCases.contains(.echoTests))
    XCTAssertEqual(SettingsPane.echoTests.title, "Echo tests")
    XCTAssertFalse(SettingsPane.echoTests.symbolName.isEmpty)
  }

  func testThePaneViewBuildsAsAScrollableStack() {
    let root = tempDir()
    writeConfig(root, #"{"preset":"local"}"#)
    let controller = EchoTestsPaneController(root: root)
    let view = controller.makeView()
    XCTAssertTrue(view is NSScrollView)
    controller.stopAll()
  }

  /// in a window TALLER than the content, an unflipped document view pins
  /// the content to the BOTTOM of the clip view — the Echo tests page floated under a huge
  /// top gap. The document view is flipped, so the heading stays ~22 pt from the pane top
  /// at any window height.
  func testTheHeadingSitsAtTheTopInATallWindow() throws {
    let root = tempDir()
    writeConfig(root, #"{"preset":"local"}"#)
    let controller = EchoTestsPaneController(root: root)
    let view = controller.makeView()
    let height: CGFloat = 900
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 780, height: height),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: height))
    window.contentView = content
    view.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
      view.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -26),
      view.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
      view.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
    ])
    window.orderFrontRegardless()
    content.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    content.layoutSubtreeIfNeeded()

    let scroll = try XCTUnwrap(view as? NSScrollView)
    let doc = try XCTUnwrap(scroll.documentView)
    XCTAssertTrue(doc.isFlipped, "a non-flipped document view pins to the bottom of the clip view")
    func find(_ v: NSView, _ text: String) -> NSTextField? {
      if let tf = v as? NSTextField, tf.stringValue == text { return tf }
      for s in v.subviews { if let f = find(s, text) { return f } }
      return nil
    }
    let heading = try XCTUnwrap(find(doc, "Echo tests"))
    let inContent = heading.convert(heading.bounds, to: content)
    XCTAssertEqual(inContent.maxY, content.bounds.height - 22, accuracy: 12,
                   "the heading must sit at the top of the pane, not 300 pt below it")
    window.orderOut(nil)
    controller.stopAll()
  }

  // MARK: 1 — message the model

  func testLocalModelCallIsAPlainChatCompletionWithNoTools() throws {
    let settings = ModelSettings(
      provider: "local", model: "qwen2.5:7b-instruct", baseUrl: "http://127.0.0.1:11434/v1/")
    let call = try EchoModelPing.call(settings: settings, key: nil, message: "  hello  ").get()
    XCTAssertEqual(call.url.absoluteString, "http://127.0.0.1:11434/v1/chat/completions")
    XCTAssertEqual(call.headers["Content-Type"], "application/json")
    XCTAssertNil(call.headers["Authorization"])
    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: call.body) as? [String: Any])
    XCTAssertEqual(body["model"] as? String, "qwen2.5:7b-instruct")
    let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
    XCTAssertEqual(messages.count, 1)
    XCTAssertEqual(messages.first?["role"] as? String, "user")
    XCTAssertEqual(messages.first?["content"] as? String, "hello")
    XCTAssertNil(body["tools"], "minimal tooling: the model test sends no tools")
    XCTAssertNil(body["functions"])
  }

  func testCloudProvidersNeedTheirKeyAndCarryItInTheirOwnHeader() throws {
    let orSettings = ModelSettings(provider: "openrouter", model: "openrouter/auto", baseUrl: "")
    if case .failure(let error) = EchoModelPing.call(settings: orSettings, key: nil, message: "hi") {
      XCTAssertTrue(error.description.contains("API key"))
      XCTAssertTrue(error.description.contains("OPENROUTER_API_KEY") || error.description.contains("OpenRouter API key"))
    } else {
      XCTFail("openrouter without a key must refuse")
    }
    let orCall = try EchoModelPing.call(settings: orSettings, key: "sk-or-x", message: "hi").get()
    XCTAssertEqual(orCall.url.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
    XCTAssertEqual(orCall.headers["Authorization"], "Bearer sk-or-x")

    let gemini = ModelSettings(provider: "gemini", model: "gemini-2.5-flash", baseUrl: "")
    let geminiCall = try EchoModelPing.call(settings: gemini, key: "g-key", message: "hi").get()
    XCTAssertEqual(
      geminiCall.url.absoluteString,
      "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent")
    XCTAssertEqual(geminiCall.headers["x-goog-api-key"], "g-key")
    XCTAssertNil(geminiCall.headers["Authorization"])
    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: geminiCall.body) as? [String: Any])
    XCTAssertTrue(body["tools"] == nil)
  }

  func testModelRepliesParseFromBothProviderShapes() throws {
    let openai = Data(#"{"choices":[{"message":{"content":"the suit is alive"}}]}"#.utf8)
    XCTAssertEqual(try EchoModelPing.parse(preset: .local, data: openai).get(), "the suit is alive")
    XCTAssertEqual(try EchoModelPing.parse(preset: .openrouter, data: openai).get(), "the suit is alive")
    let gemini = Data(#"{"candidates":[{"content":{"parts":[{"text":"alive"},{"text":"!"}]}}]}"#.utf8)
    XCTAssertEqual(try EchoModelPing.parse(preset: .gemini, data: gemini).get(), "alive!")
    if case .failure(let error) = EchoModelPing.parse(preset: .local, data: Data("{}".utf8)) {
      XCTAssertTrue(error.description.contains("No message"))
    } else {
      XCTFail("an empty reply envelope must fail by name")
    }
    if case .failure(let error) = EchoModelPing.parse(
      preset: .openrouter, data: Data(#"{"error":{"message":"rate limited"}}"#.utf8))
    {
      XCTAssertEqual(error.description, "rate limited")
    } else {
      XCTFail("a provider error message must surface")
    }
  }

  func testApiKeyPrefersTheEnvironmentOverTheSavedFile() {
    let dir = tempDir()
    XCTAssertTrue(ApiKeyStore.set(.openRouter, value: "sk-or-file-123456", in: dir))
    XCTAssertEqual(
      EchoModelPing.apiKey(for: .openrouter, dataDir: dir, env: [:]), "sk-or-file-123456")
    XCTAssertEqual(
      EchoModelPing.apiKey(for: .openrouter, dataDir: dir, env: ["OPENROUTER_API_KEY": " sk-or-env-999999 "]),
      "sk-or-env-999999")
    XCTAssertNil(EchoModelPing.apiKey(for: .local, dataDir: dir, env: ["OPENROUTER_API_KEY": "x"]))
  }

  func testOpenAIKeyPingIsOpenAIsOwnChatCompletionsEndpoint() throws {
    let settings = ModelSettings(provider: "openai", model: "gpt-5.4", baseUrl: "")
    if case .failure(let error) = EchoModelPing.call(settings: settings, key: nil, message: "hi") {
      XCTAssertTrue(error.description.contains("API key"))
      XCTAssertTrue(error.description.contains("OPENAI_API_KEY") || error.description.contains("OpenAI API key"))
    } else {
      XCTFail("openai without a key must refuse")
    }
    let call = try EchoModelPing.call(settings: settings, key: "sk-oai", message: "hi").get()
    XCTAssertEqual(call.url.absoluteString, "https://api.openai.com/v1/chat/completions")
    XCTAssertEqual(call.headers["Authorization"], "Bearer sk-oai")
    let live = Data(#"{"choices":[{"message":{"content":"openai alive"}}]}"#.utf8)
    XCTAssertEqual(try EchoModelPing.parse(preset: .openai, data: live).get(), "openai alive")
  }

  func testAnthropicKeyPingIsTheMessagesApiWithItsVersionHeader() throws {
    let settings = ModelSettings(provider: "anthropic", model: "claude-sonnet-5-5", baseUrl: "")
    if case .failure(let error) = EchoModelPing.call(settings: settings, key: nil, message: "hi") {
      XCTAssertTrue(error.description.contains("API key"))
      XCTAssertTrue(error.description.contains("ANTHROPIC_API_KEY") || error.description.contains("Anthropic API key"))
    } else {
      XCTFail("anthropic without a key must refuse")
    }
    let call = try EchoModelPing.call(settings: settings, key: "sk-ant", message: "hi").get()
    XCTAssertEqual(call.url.absoluteString, "https://api.anthropic.com/v1/messages")
    XCTAssertEqual(call.headers["x-api-key"], "sk-ant")
    XCTAssertEqual(call.headers["anthropic-version"], "2023-06-01")
    XCTAssertNil(call.headers["Authorization"])
    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: call.body) as? [String: Any])
    XCTAssertEqual(body["model"] as? String, "claude-sonnet-5-5")
    XCTAssertNotNil(body["max_tokens"])
    let live = Data(#"{"content":[{"type":"text","text":"claude "},{"type":"text","text":"alive"}]}"#.utf8)
    XCTAssertEqual(try EchoModelPing.parse(preset: .anthropic, data: live).get(), "claude alive")
    if case .failure(let error) = EchoModelPing.parse(
      preset: .anthropic, data: Data(#"{"error":{"message":"overloaded"}}"#.utf8))
    {
      XCTAssertEqual(error.description, "overloaded")
    } else {
      XCTFail("a provider error message must surface")
    }
  }

  // MARK: 2/3 — audio capture helpers

  func testWavIsA44ByteHeaderPlus16kMonoLittleEndianSamples() {
    let pcm: [Int16] = [0, 1, -1, 32767, -32768]
    let data = EchoWav.encode(pcm: pcm)
    XCTAssertEqual(data.count, 44 + pcm.count * 2)
    XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
    XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")
    XCTAssertEqual(String(data: data.subdata(in: 12..<16), encoding: .ascii), "fmt ")
    XCTAssertEqual(String(data: data.subdata(in: 36..<40), encoding: .ascii), "data")
    func le32(_ offset: Int) -> UInt32 {
      data.subdata(in: offset..<(offset + 4)).enumerated().reduce(UInt32(0)) { acc, pair in
        acc | (UInt32(pair.element) << UInt32(8 * pair.offset))
      }
    }
    func le16(_ offset: Int) -> UInt16 {
      UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }
    XCTAssertEqual(le32(4), UInt32(36 + pcm.count * 2))
    XCTAssertEqual(le16(20), 1, "PCM")
    XCTAssertEqual(le16(22), 1, "mono")
    XCTAssertEqual(le32(24), 16_000)
    XCTAssertEqual(le32(28), 32_000, "byte rate")
    XCTAssertEqual(le16(32), 2, "block align")
    XCTAssertEqual(le16(34), 16, "bits per sample")
    XCTAssertEqual(le32(40), UInt32(pcm.count * 2))
    XCTAssertEqual([data[44], data[45]], [0, 0])
    XCTAssertEqual([data[46], data[47]], [1, 0])
    XCTAssertEqual([data[48], data[49]], [0xff, 0xff], "-1 little-endian")
    XCTAssertEqual([data[52], data[53]], [0x00, 0x80], "-32768 little-endian")
  }

  func testAsrConfigReadsWhisperCliAndResolvesTheModelPathAgainstTheRoot() {
    let root = tempDir()
    writeConfig(
      root,
      #"{"audio":{"asr":{"engine":"whisper-cli","modelPath":"./data/models/audio/whisper/ggml-small.bin","language":"auto"}}}"#)
    let asr = EchoAsrConfig.read(root: root)
    XCTAssertEqual(asr.engine, "whisper-cli")
    XCTAssertEqual(
      asr.modelPath, root.appendingPathComponent("data/models/audio/whisper/ggml-small.bin").standardizedFileURL.path)
    XCTAssertEqual(asr.language, "auto")
    XCTAssertEqual(
      EchoTranscriber.whisperArguments(settings: asr, wavPath: "/tmp/x.wav"),
      ["-m", asr.modelPath ?? "", "-f", "/tmp/x.wav", "-nt", "-np", "-l", "auto"])
  }

  func testAsrConfigReadsTheSpokenLanguageConstraintAndWhisperArgumentsHonourIt() {
    let root = tempDir()
    writeConfig(
      root,
      #"{"audio":{"asr":{"engine":"whisper-cli","modelPath":"./m.bin","language":"auto","languages":["en","he"]}}}"#)
    let asr = EchoAsrConfig.read(root: root)
    XCTAssertEqual(asr.languages, ["en", "he"])
    XCTAssertTrue(asr.usesLanguageConstraint)
    XCTAssertNil(asr.fixedLanguage)
    XCTAssertEqual(
      EchoTranscriber.whisperArguments(settings: asr, wavPath: "/tmp/x.wav"),
      ["-m", asr.modelPath ?? "", "-f", "/tmp/x.wav", "-nt", "-np", "-l", "auto"])
    let constrained = EchoTranscriber.whisperArguments(settings: asr, wavPath: "/tmp/x.wav", jsonBase: "/tmp/detect")
    XCTAssertTrue(constrained.contains("-oj"), "the constrained auto-detect run writes its JSON")
    XCTAssertEqual(constrained[constrained.firstIndex(of: "-of")! + 1], "/tmp/detect")

    var single = asr
    single.languages = ["he"]
    XCTAssertEqual(single.fixedLanguage, "he")
    XCTAssertFalse(single.usesLanguageConstraint)
    XCTAssertEqual(
      EchoTranscriber.whisperArguments(settings: single, wavPath: "/tmp/x.wav"),
      ["-m", single.modelPath ?? "", "-f", "/tmp/x.wav", "-nt", "-np", "-l", "he"])
  }

  func testWhisperJsonLanguageAndPickAllowedLanguage() {
    let json = #"{"result":{"language":"iw"}}"#.data(using: .utf8)
    XCTAssertEqual(EchoTranscriber.parseWhisperJsonLanguage(json), "he", "Whisper's old Hebrew code normalises")
    XCTAssertNil(EchoTranscriber.parseWhisperJsonLanguage(Data("{}".utf8)))
    XCTAssertNil(EchoTranscriber.parseWhisperJsonLanguage(Data(#"{"result":{"language":"auto"}}"#.utf8)))
    XCTAssertEqual(EchoTranscriber.allowedLanguage(for: "שלום עולם", allowed: ["en", "he"]), "he")
    XCTAssertEqual(EchoTranscriber.allowedLanguage(for: "Скайсьют который час", allowed: ["he", "en"]), "en")
    XCTAssertEqual(EchoTranscriber.allowedLanguage(for: "ok", allowed: ["ar", "he"]), "ar")
    XCTAssertEqual(EchoAsrSettings.normalizeLanguageCodes(["EN", "iw", "auto", "he"]), ["en", "he"])
  }

  func testWriteLanguagesSavesTheConstraintAndRemovesItWhenEmpty() {
    let root = tempDir()
    writeConfig(
      root,
      #"{"preset":"local","audio":{"asr":{"engine":"whisper-cli","modelPath":"./m.bin","language":"auto"}}}"#)
    XCTAssertTrue(EchoAsrConfig.writeLanguages(["en", "he"], root: root))
    var asr = EchoAsrConfig.read(root: root)
    XCTAssertEqual(asr.languages, ["en", "he"])
    XCTAssertEqual(asr.engine, "whisper-cli", "the rest of audio.asr survives the write")
    XCTAssertEqual(asr.language, "auto")
    XCTAssertTrue(EchoAsrConfig.writeLanguages([], root: root))
    asr = EchoAsrConfig.read(root: root)
    XCTAssertEqual(asr.languages, [], "an empty list clears the constraint (auto-detect)")
  }

  func testAsrConfigFallsBackToTheLocalEndpointAndNamesTheProblemWhenMisconfigured() {
    let root = tempDir()
    writeConfig(root, #"{"preset":"local"}"#)
    let fallback = EchoAsrConfig.read(root: root)
    XCTAssertEqual(fallback.engine, "endpoint")
    XCTAssertEqual(fallback.url, EchoAsrSettings.defaultEndpoint)
    XCTAssertEqual(fallback.model, EchoAsrSettings.defaultEndpointModel)
    XCTAssertNil(fallback.setupProblem())

    var missing = EchoAsrSettings()
    missing.engine = "whisper-cli"
    XCTAssertTrue(missing.setupProblem()?.contains("modelPath") ?? false, "a missing model path names the remedy")

    var unknown = EchoAsrSettings()
    unknown.engine = "nope"
    XCTAssertTrue(unknown.setupProblem()?.contains("Unknown audio.asr.engine") ?? false)
  }

  // MARK: 2 — push-to-talk audio bars + replay 

  func testAudioBarsKeepTheNewestLevelsAndReset() {
    let bars = AudioBarsView()
    XCTAssertTrue(bars.levels.isEmpty)
    for i in 0..<(AudioBarsView.barCount + 5) { bars.push(Double(i) / 60.0) }
    XCTAssertEqual(bars.levels.count, AudioBarsView.barCount)
    XCTAssertEqual(bars.levels.first!, 5.0 / 60.0, accuracy: 1e-9, "the oldest bars fall off the left")
    XCTAssertEqual(bars.levels.last!, 52.0 / 60.0, accuracy: 1e-9)
    bars.push(2.0)
    XCTAssertEqual(bars.levels.last!, 1.0, "a level is clamped to 0…1")
    bars.reset()
    XCTAssertTrue(bars.levels.isEmpty)
  }

  func testPushToTalkCardShowsAudioBarsAndAReplayButton() throws {
    let root = tempDir()
    writeConfig(root, #"{"preset":"local"}"#)
    let controller = EchoTestsPaneController(root: root)
    controller.portProbe = { _, _ in true }
    let view = controller.makeView()
    let bars = try XCTUnwrap(allViews(view).compactMap { $0 as? AudioBarsView }.first)
    XCTAssertEqual(bars.intrinsicContentSize.height, AudioBarsView.barHeight)
    let buttons = allViews(view).compactMap { $0 as? NSButton }
    let replay = try XCTUnwrap(buttons.first { $0.title == "Replay recording" })
    XCTAssertFalse(replay.isEnabled, "nothing to replay until a recording exists")
    controller.setLastRecording([Int16](repeating: 1000, count: 16_000))
    XCTAssertTrue(replay.isEnabled, "a finished capture enables the replay button")
    controller.stopAll()
  }

  // MARK: the Echo tests gate on the ASR being up + Set up ASR 

  func testReadinessProblemWaitsForTheEndpointServerBeforeTranscribing() {
    var endpoint = EchoAsrSettings()
    endpoint.url = EchoAsrSettings.defaultEndpoint
    var asked: (String, Int)?
    let down = endpoint.readinessProblem(probe: { host, port in
      asked = (host, port)
      return false
    })
    XCTAssertEqual(asked?.0, "127.0.0.1")
    XCTAssertEqual(asked?.1, 8001)
    XCTAssertTrue(down?.contains("not up") ?? false, "a down server is a named refusal, not a test error")
    XCTAssertNil(endpoint.readinessProblem(probe: { _, _ in true }), "a listening server opens the tests")

    var whisper = EchoAsrSettings()
    whisper.engine = "whisper-cli"
    whisper.modelPath = "/nonexistent/ggml-small.bin"
    let missing = whisper.readinessProblem(probe: { _, _ in true })
    XCTAssertTrue(missing?.contains("not found") ?? false, "a missing model is not ready either")
  }

  private func allViews(_ v: NSView) -> [NSView] {
    [v] + v.subviews.flatMap { allViews($0) }
  }

  func testEchoTestsAreDisabledUntilTheAsrIsUpAndOfferSetUpAsr() throws {
    let root = tempDir()
    writeConfig(root, #"{"preset":"local"}"#)
    let controller = EchoTestsPaneController(root: root)
    controller.portProbe = { _, _ in false }
    let view = controller.makeView()

    let buttons = allViews(view).compactMap { $0 as? NSButton }
    let hold = try XCTUnwrap(buttons.first { $0.title == "Hold to talk" })
    let mic = try XCTUnwrap(buttons.first { $0.title == "Open mic" })
    let setups = buttons.filter { $0.title == "Set up ASR…" }
    XCTAssertFalse(hold.isEnabled, "push-to-talk must not run before the ASR is up")
    XCTAssertFalse(mic.isEnabled, "open mic must not run before the ASR is up")
    XCTAssertEqual(setups.count, 2, "both audio cards offer Set up ASR")
    XCTAssertTrue(setups.allSatisfy { !$0.isHidden }, "the setup button is offered while the ASR is not ready")
    let texts = allViews(view).compactMap { $0 as? NSTextField }.map(\.stringValue)
    XCTAssertTrue(
      texts.contains { $0.contains("ASR not ready") && $0.contains("127.0.0.1:8001") },
      "the status names the server that is not up")
    controller.stopAll()
  }

  func testEchoTestsUnlockOnceTheAsrAnswersAndHideSetUpAsr() throws {
    let root = tempDir()
    writeConfig(root, #"{"preset":"local"}"#)
    let controller = EchoTestsPaneController(root: root)
    controller.portProbe = { _, _ in true }
    let view = controller.makeView()

    let buttons = allViews(view).compactMap { $0 as? NSButton }
    let hold = try XCTUnwrap(buttons.first { $0.title == "Hold to talk" })
    let mic = try XCTUnwrap(buttons.first { $0.title == "Open mic" })
    let setups = buttons.filter { $0.title == "Set up ASR…" }
    XCTAssertTrue(hold.isEnabled)
    XCTAssertTrue(mic.isEnabled)
    XCTAssertTrue(setups.allSatisfy { $0.isHidden }, "no Set up ASR when the ASR is ready")
    controller.stopAll()
  }

  func testWhisperOutputIsJoinedIntoOneLine() {
    XCTAssertEqual(
      EchoTranscriber.parseWhisperOutput("  hello there \n\n  world \r\n"), "hello there world")
    XCTAssertEqual(EchoTranscriber.parseWhisperOutput(" \n "), "")
  }

  func testMultipartAsrBodyCarriesTheWavAndItsFields() {
    let wav = EchoWav.encode(pcm: [1, 2, 3])
    let body = EchoMultipart.body(
      boundary: "BOUND", fields: [("model", "mlx-whisper"), ("language", "auto")], data: wav)
    XCTAssertNotNil(body.range(of: Data("--BOUND\r\nContent-Disposition: form-data; name=\"model\"\r\n\r\nmlx-whisper\r\n".utf8)))
    XCTAssertNotNil(body.range(of: Data("Content-Disposition: form-data; name=\"file\"; filename=\"utterance.wav\"\r\n".utf8)))
    XCTAssertNotNil(body.range(of: Data("Content-Type: audio/wav\r\n\r\n".utf8)))
    XCTAssertEqual(body.suffix(13), Data("\r\n--BOUND--\r\n".utf8))
    XCTAssertNotNil(body.range(of: wav), "the WAV bytes ride the body whole")
  }

  func testEndpointResponseParsesTheTextField() throws {
    let ok = try EchoTranscriber.parseEndpointResponse(Data(#"{"text":" hello there "}"#.utf8)).get()
    XCTAssertEqual(ok, "hello there")
    if case .failure = EchoTranscriber.parseEndpointResponse(Data("nope".utf8)) {
      // named failure, not a crash
    } else {
      XCTFail("non-JSON must fail")
    }
  }

  // MARK: the open-mic utterance gate

  func testOpenMicGateClosesAnUtteranceOnSilenceAndDiscardsABlip() {
    var gate = EchoOpenMicGate()
    XCTAssertEqual(gate.feed(level: 0.05, ms: 150), .none, "leading silence is not speech")
    XCTAssertEqual(gate.feed(level: 0.8, ms: 150), .started)
    XCTAssertEqual(gate.feed(level: 0.8, ms: 150), .continued)
    XCTAssertEqual(gate.feed(level: 0.05, ms: 300), .continued, "a short pause does not close it")
    XCTAssertEqual(gate.feed(level: 0.05, ms: 300), .continued)
    XCTAssertEqual(gate.feed(level: 0.05, ms: 150), .ended(keep: true), "700 ms of silence closes the phrase")

    XCTAssertEqual(gate.feed(level: 0.9, ms: 150), .started)
    XCTAssertEqual(gate.feed(level: 0.05, ms: 750), .ended(keep: false), "a blip shorter than 250 ms is dropped")
    XCTAssertEqual(gate.feed(level: 0.05, ms: 150), .none, "the gate is idle again")
  }

  func testOpenMicGateSpeaksAgainAfterAReset() {
    var gate = EchoOpenMicGate()
    XCTAssertEqual(gate.feed(level: 0.9, ms: 300), .started)
    XCTAssertEqual(gate.feed(level: 0.9, ms: 300), .continued)
    gate.reset()
    XCTAssertEqual(gate.feed(level: 0.9, ms: 150), .started, "a reset returns the gate to idle")
  }
}
