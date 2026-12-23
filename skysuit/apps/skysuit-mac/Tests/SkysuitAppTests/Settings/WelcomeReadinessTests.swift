import Darwin
import XCTest
@testable import SkysuitApp

final class WelcomeReadinessTests: XCTestCase {
  // MARK: - host:port

  func testHostPortReadsTheBaseUrlAndKeepsTheDefaultPort() {
    let local = WelcomeReadiness.hostPort("http://127.0.0.1:11434/v1")
    XCTAssertEqual(local?.host, "127.0.0.1")
    XCTAssertEqual(local?.port, 11434)
    XCTAssertEqual(WelcomeReadiness.address("http://127.0.0.1:11434/v1"), "127.0.0.1:11434")

    let https = WelcomeReadiness.hostPort("https://openrouter.ai/api/v1")
    XCTAssertEqual(https?.port, 443)
    XCTAssertNil(WelcomeReadiness.hostPort(""))
    XCTAssertNil(WelcomeReadiness.hostPort("not a url"))
  }

  // MARK: - API keys (the "Local needs none" fix)

  func testLocalPresetIsNotGreenWhenNoLocalModelServerAnswers() {
    let card = WelcomeReadiness.keys(
      preset: .local, keyState: nil, savedNames: [], localEndpointAnswers: false,
      baseUrl: "http://127.0.0.1:11434/v1")
    XCTAssertFalse(card.ok, "no endpoint answering is NOT a green local preset")
    XCTAssertTrue(card.status.contains("No model server at 127.0.0.1:11434"), card.status)
    XCTAssertFalse(card.status.contains("Local needs none"), "the misleading phrase is gone: \(card.status)")
  }

  func testLocalPresetIsGreenOnlyWhenItsEndpointAnswers() {
    let card = WelcomeReadiness.keys(
      preset: .local, keyState: nil, savedNames: [], localEndpointAnswers: true,
      baseUrl: "http://127.0.0.1:11434/v1")
    XCTAssertTrue(card.ok)
    XCTAssertTrue(card.status.contains("Local model server answers"), card.status)
  }

  func testLocalPresetNamesASavedCloudKeyItIsNotUsing() {
    let card = WelcomeReadiness.keys(
      preset: .local, keyState: nil, savedNames: ["OpenRouter"], localEndpointAnswers: false,
      baseUrl: "http://127.0.0.1:11434/v1")
    XCTAssertTrue(card.status.contains("saved: OpenRouter"), card.status)
  }

  func testCloudPresetIsGreenOnlyWithItsOwnKey() {
    let missing = WelcomeReadiness.keys(
      preset: .openrouter, keyState: .missing, savedNames: [], localEndpointAnswers: false, baseUrl: "")
    XCTAssertFalse(missing.ok)
    XCTAssertEqual(missing.status, "No OpenRouter key yet")

    let set = WelcomeReadiness.keys(
      preset: .openrouter, keyState: .set(masked: "sk-o…1234"), savedNames: [], localEndpointAnswers: false,
      baseUrl: "")
    XCTAssertTrue(set.ok)
    XCTAssertEqual(set.status, "OpenRouter API key: saved")
  }

  // MARK: - Model card

  func testModelCardIsRedWhenTheLocalEndpointDoesNotAnswer() {
    let local = ModelSettings(provider: "local", model: "qwen2.5:7b-instruct", baseUrl: "http://127.0.0.1:11434/v1")
    let red = WelcomeReadiness.model(settings: local, keySet: false, localEndpointAnswers: false)
    XCTAssertFalse(red.ok)
    XCTAssertEqual(red.status, "Local · qwen2.5:7b-instruct")
    XCTAssertTrue(red.detail.contains("127.0.0.1:11434"), red.detail)

    let green = WelcomeReadiness.model(settings: local, keySet: false, localEndpointAnswers: true)
    XCTAssertTrue(green.ok)
  }

  func testModelCardForACloudPresetFollowsItsKey() {
    let or = ModelSettings(provider: "openrouter", model: "openrouter/auto", baseUrl: "")
    XCTAssertFalse(WelcomeReadiness.model(settings: or, keySet: false, localEndpointAnswers: false).ok)
    XCTAssertTrue(WelcomeReadiness.model(settings: or, keySet: true, localEndpointAnswers: false).ok)
  }

  // MARK: - Audio (ASR) card

  func testAudioCardIsRedWithoutAnASRProblemNamed() {
    var asr = EchoAsrSettings()
    asr.engine = "whisper-cli"
    let card = WelcomeReadiness.audio(
      asr: asr, asrProblem: "whisper-cli needs audio.asr.modelPath — install the model in Audio models…",
      endpointAnswers: false)
    XCTAssertFalse(card.ok)
    XCTAssertEqual(card.status, "No ASR configured — captions will not appear")
    XCTAssertTrue(card.detail.contains("audio.asr.modelPath"), card.detail)
  }

  func testAudioEndpointCardNeedsAnAnsweringEndpoint() {
    var asr = EchoAsrSettings()
    asr.engine = "endpoint"
    asr.url = "http://127.0.0.1:8001/v1/audio/transcriptions"

    let red = WelcomeReadiness.audio(asr: asr, asrProblem: nil, endpointAnswers: false)
    XCTAssertFalse(red.ok)
    XCTAssertTrue(red.status.contains("No ASR endpoint at 127.0.0.1:8001"), red.status)

    let green = WelcomeReadiness.audio(asr: asr, asrProblem: nil, endpointAnswers: true)
    XCTAssertTrue(green.ok)
    XCTAssertTrue(green.status.contains("ASR endpoint answers"), green.status)
  }

  func testWhisperCliWithItsModelIsReady() {
    var asr = EchoAsrSettings()
    asr.engine = "whisper-cli"
    let card = WelcomeReadiness.audio(asr: asr, asrProblem: nil, endpointAnswers: false)
    XCTAssertTrue(card.ok)
    XCTAssertTrue(card.status.contains("whisper-cli"), card.status)
  }

  // MARK: - Agent card

  func testAgentCardSaysPlainlyWhenNoAgentHostRan() {
    let card = WelcomeReadiness.agent(feed: nil)
    XCTAssertFalse(card.ok)
    XCTAssertEqual(card.status, "No agent host — the suit is running alone")
    XCTAssertTrue(card.detail.contains("yarn turn"), card.detail)
  }

  func testAgentCardIsGreenWhenAHostWroteATurn() {
    let feed = AgentStatusFeed(at: "2026-12-23T13:00:00Z", state: "idle", since: nil, turn: 1, utterance: nil, tool: nil, note: nil)
    let card = WelcomeReadiness.agent(feed: feed)
    XCTAssertTrue(card.ok)
    XCTAssertEqual(card.status, "Agent host ran a turn — idle")
  }

  // MARK: - The probe itself

  func testLocalPortProbeSeesBoundButNotListeningAsClosedAndListeningAsOpen() {
    let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    XCTAssertGreaterThanOrEqual(fd, 0, "socket() failed")
    defer { Darwin.close(fd) }

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    XCTAssertEqual(bound, 0, "bind() failed")

    var name = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let named = withUnsafeMutablePointer(to: &name) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &len) }
    }
    XCTAssertEqual(named, 0, "getsockname() failed")
    let port = Int(UInt16(bigEndian: name.sin_port))
    XCTAssertGreaterThan(port, 0)

    XCTAssertFalse(
      LocalPortProbe.isListening(host: "127.0.0.1", port: port, timeoutMs: 100),
      "bound but not listening = refused")
    XCTAssertEqual(Darwin.listen(fd, 1), 0, "listen() failed")
    XCTAssertTrue(
      LocalPortProbe.isListening(host: "127.0.0.1", port: port, timeoutMs: 500),
      "a listener on the port answers")
  }
}
