import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

final class VoiceTests: XCTestCase {
  func testSayArgumentsMirrorsTheHostSkinVoiceShape() {
    let b13 = SkinVoice(say: "Samantha", rate: 205, pitch: 50)
    XCTAssertEqual(
      SuitVoice.sayArguments("System starting...", voice: b13),
      ["-v", "Samantha", "-r", "205", "[[pbas 50]] System starting..."]
    )
    XCTAssertEqual(SuitVoice.sayArguments("hello", voice: nil), ["hello"])
    XCTAssertEqual(
      SuitVoice.sayArguments("hello", voice: SkinVoice(say: "Bubbles", rate: 180.4, pitch: nil)),
      ["-v", "Bubbles", "-r", "180", "hello"]
    )
  }

  func testHebrewLinesAreSpokenInHebrew() {
    let b13 = SkinVoice(say: "Samantha", rate: 205, pitch: 50)
    XCTAssertEqual(
      SuitVoice.sayArguments("שלום, Ava", voice: b13), ["-v", "Carmit", "שלום, Ava"])
    XCTAssertEqual(
      SuitVoice.sayArguments("אני מבין אותך", voice: SkinVoice(engine: "say")),
      ["-v", "Carmit", "אני מבין אותך"])
    XCTAssertTrue(SuitVoice.isHebrewText("עברית"))
    XCTAssertFalse(SuitVoice.isHebrewText("English only — Ava"))
    XCTAssertEqual(
      SuitVoice.sayArguments("hello", voice: b13),
      ["-v", "Samantha", "-r", "205", "[[pbas 50]] hello"])
  }

  func testHebrewPrefersTheBridgePiperVoiceOverTheBuiltInMacVoice() {
    XCTAssertEqual(SuitVoice.scriptPiperVoice("שלום, מה שלומך?"), "he_IL-noa-medium")
    XCTAssertEqual(SuitVoice.scriptPiperVoice("Ava, אני מבין אותך"), "he_IL-noa-medium")
    XCTAssertNil(SuitVoice.scriptPiperVoice("Привет, Ava"))
    XCTAssertNil(SuitVoice.scriptPiperVoice("hello Ava"))
    XCTAssertNil(SuitVoice.scriptPiperVoice("hello א"))
    let d = SuitVoice.describeVoice("שלום", voice: SkinVoice(engine: "say"))
    XCTAssertTrue(d.contains("voice he_IL-noa-medium"), d)
  }

  func testForeignScriptsAreSpokenByAVoiceThatSpeaksThem() {
    XCTAssertEqual(SuitVoice.scriptVoice("שלום"), "Carmit")
    XCTAssertEqual(SuitVoice.scriptVoice("Привет, Ava"), "Milena")
    XCTAssertEqual(SuitVoice.scriptVoice("こんにちは、Ava"), "Kyoko")
    XCTAssertEqual(SuitVoice.scriptVoice("안녕하세요"), "Yuna")
    XCTAssertEqual(SuitVoice.scriptVoice("你好，Ava"), "Tingting")
    XCTAssertNil(SuitVoice.scriptVoice("hello Ava"))
    XCTAssertEqual(
      SuitVoice.sayArguments("Привет", voice: SkinVoice(engine: "say", say: "Samantha", rate: 205)),
      ["-v", "Milena", "Привет"])
  }

  func testDefaultSpeechPrefersTheInstalledPiperVoiceOverPlainSay() {
    // a skin that names no say voice — no voice block
    // (the default skin) or an engine-only "say" block — takes the installed
    // local Piper voice; an explicit say character voice still wins.
    XCTAssertEqual(SuitVoice.defaultPiperVoice.engine, "piper")
    XCTAssertEqual(SuitVoice.defaultPiperVoice.voice, "en_US-amy-medium")
    XCTAssertEqual(SuitVoice.effectiveVoice(nil), SuitVoice.defaultPiperVoice)
    XCTAssertEqual(SuitVoice.effectiveVoice(SkinVoice(engine: "say")), SuitVoice.defaultPiperVoice)
    let b13 = SkinVoice(say: "Samantha", rate: 205, pitch: 50)
    XCTAssertEqual(SuitVoice.effectiveVoice(b13), b13)
    let wheatley = SkinVoice(say: "Daniel", rate: 190, pitch: 58)
    XCTAssertEqual(SuitVoice.effectiveVoice(wheatley), wheatley)
    let bridge = SkinVoice(engine: "bridge")
    XCTAssertEqual(SuitVoice.effectiveVoice(bridge), bridge)
    let cbox = SkinVoice(engine: "chatterbox")
    XCTAssertEqual(SuitVoice.effectiveVoice(cbox), cbox)
    let piper = SkinVoice(engine: "piper", voice: "he_IL-noa-medium")
    XCTAssertEqual(SuitVoice.effectiveVoice(piper), piper)
    XCTAssertFalse(AlignedSpeech.isSayEngine(SuitVoice.defaultPiperVoice), "piper speaks locally, not via the bridge say align")
    XCTAssertTrue(AlignedSpeech.isSayEngine(nil), "no voice block = the plain say engine")
  }

  private func piperRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-voice-piper-\(UUID().uuidString)", isDirectory: true)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    let voicesDir = root.appendingPathComponent("data/models/audio/piper", isDirectory: true)
    try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: voicesDir, withIntermediateDirectories: true)
    let json = """
      {"audio":{"inputs":["mic"],"diarization":false,"tts":{"engine":"piper","voices":[
        {"id":"en_US-amy-medium","path":"./data/models/audio/piper/en_US-amy-medium.onnx","config":"./data/models/audio/piper/en_US-amy-medium.onnx.json"},
        {"id":"he_IL-noa-medium","path":"./data/models/audio/piper/he_IL-noa-medium.onnx","config":"./data/models/audio/piper/he_IL-noa-medium.onnx.json"}]}}}
      """
    try? json.write(
      to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    for id in ["en_US-amy-medium", "he_IL-noa-medium"] {
      try? Data([0]).write(to: voicesDir.appendingPathComponent("\(id).onnx"))
      try? Data([0]).write(to: voicesDir.appendingPathComponent("\(id).onnx.json"))
    }
    return root
  }

  func testTheDefaultVoiceIsDescribedAsPiperAndHebrewAutoPicksTheHebrewVoice() {
    let root = piperRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let amy = root.appendingPathComponent("data/models/audio/piper/en_US-amy-medium.onnx").path
    let english = SuitVoice.describeVoice(
      "hello", voice: nil, root: root, piperBinary: "/opt/homebrew/bin/piper")
    XCTAssertEqual(english, "piper --model \(amy) (en_US-amy-medium)")
    let hebrew = SuitVoice.describeVoice(
      "שלום", voice: nil, root: root, piperBinary: "/opt/homebrew/bin/piper")
    XCTAssertTrue(hebrew.contains("(he_IL-noa-medium)"), hebrew)
    // an explicit say character voice still wins over the installed Piper voice
    let b13 = SkinVoice(say: "Samantha", rate: 205, pitch: 50)
    XCTAssertEqual(
      SuitVoice.describeVoice("hello", voice: b13, root: root, piperBinary: "/opt/homebrew/bin/piper"),
      "say -v Samantha -r 205 \"[[pbas 50]] hello\"")
    XCTAssertEqual(SuitVoice.voiceName(nil, root: root), "en_US-amy-medium")
    XCTAssertEqual(SuitVoice.voiceName(b13, root: root), "Samantha")
  }

  func testSayTestLineSpeaksWithAPiperVoice() {
    XCTAssertEqual(AudioSetupWindowController.sayTestVoice.engine, "piper")
    XCTAssertEqual(AudioSetupWindowController.sayTestVoice.voice, "en_US-amy-medium")
  }

  func testStartupLineIsThePleasantSystemStartingLine() {
    XCTAssertEqual(SuitVoice.startupLine, "System starting...")
  }

  func testPronunciationAliasesAreAppliedOnWordBoundaries() {
    let aliases = [PronunciationAlias(written: "Sara", spoken: "Sarah")]
    XCTAssertEqual(SuitVoice.spokenForm("I'm here Sara — let's fix that", aliases: aliases), "I'm here Sarah — let's fix that")
    XCTAssertEqual(SuitVoice.spokenForm("Sara's webcam is on", aliases: aliases), "Sarah's webcam is on")
    XCTAssertEqual(SuitVoice.spokenForm("Done, Sara.", aliases: aliases), "Done, Sarah.")
    XCTAssertEqual(SuitVoice.spokenForm("SARA", aliases: aliases), "Sarah")
    XCTAssertEqual(SuitVoice.spokenForm("Sarasota and Sarafina and believe", aliases: aliases), "Sarasota and Sarafina and believe")
    XCTAssertEqual(SuitVoice.spokenForm("no name here", aliases: aliases), "no name here")
    XCTAssertEqual(
      SuitVoice.sayArguments(SuitVoice.spokenForm("Sara", aliases: aliases), voice: nil), ["Sarah"])
  }

  func testTaskCodesAreSpelledNotPronouncedAsWords() {
    XCTAssertEqual(SuitVoice.spokenForm("SNE6 is the run"), "S N E 6 is the run")
    XCTAssertEqual(SuitVoice.spokenForm("Run SJ7W and SW9T"), "Run S J 7 W and S W 9 T")
    XCTAssertEqual(SuitVoice.spokenForm("SBAC and SEPB"), "S B A C and S E P B")
    XCTAssertEqual(SuitVoice.spokenForm("SAME TEXT STEP TIME"), "SAME TEXT STEP TIME")
    XCTAssertEqual(SuitVoice.spokenForm("SAME thing", taskCodes: ["SAME"]), "S A M E thing")
    XCTAssertEqual(SuitVoice.spokenForm("the QUEUE and WORKING rows"), "the QUEUE and WORKING rows")
    XCTAssertEqual(SuitVoice.spokenForm("Build 118 in 2026"), "Build 118 in 2026")
    XCTAssertEqual(SuitVoice.spokenForm("sne6 10AM P1"), "sne6 10AM P1")
    let aliases = [PronunciationAlias(written: "Sara", spoken: "Sarah")]
    XCTAssertEqual(SuitVoice.spokenForm("Sara, SNE6 is live", aliases: aliases), "Sarah, S N E 6 is live")
    let json = """
    {"turns":[],"working":{"items":[{"code":"sbac"}]},"queue":{"items":[{"code":"Q20A"}]}}
    """
    let feed = try? JSONDecoder().decode(TimingsFeed.self, from: Data(json.utf8))
    XCTAssertEqual(SuitVoice.feedCodes(feed), ["SBAC", "Q20A"])
    XCTAssertEqual(SuitVoice.feedCodes(nil), [])
  }

  func testDescribeQuotesTheArgumentsWithSpaces() {
    let args = SuitVoice.sayArguments("System starting...", voice: SkinVoice(say: "Samantha", rate: 205, pitch: 50))
    XCTAssertEqual(SuitVoice.describe(args), "-v Samantha -r 205 \"[[pbas 50]] System starting...\"")
  }

  func testChatterboxEngineIsNamedAndEndpointsDefaultToTheLocalContainer() {
    let cbox = SkinVoice(engine: "chatterbox")
    XCTAssertTrue(SuitVoice.isChatterbox(cbox))
    XCTAssertEqual(SuitVoice.chatterboxEndpoint(cbox), "http://127.0.0.1:10301")
    XCTAssertEqual(
      SuitVoice.describeVoice("hey", voice: cbox), "chatterbox POST http://127.0.0.1:10301/tts")
    let custom = SkinVoice(engine: "chatterbox", url: "http://127.0.0.1:9999")
    XCTAssertEqual(SuitVoice.chatterboxEndpoint(custom), "http://127.0.0.1:9999")
    XCTAssertFalse(SuitVoice.isChatterbox(SkinVoice(say: "Samantha", rate: 205, pitch: 50)))
    XCTAssertFalse(SuitVoice.isChatterbox(nil))
    XCTAssertEqual(
      SuitVoice.describeVoice("System starting...", voice: SkinVoice(say: "Samantha", rate: 205, pitch: 50)),
      "say -v Samantha -r 205 \"[[pbas 50]] System starting...\"")
    XCTAssertEqual(SuitVoice.describeVoice("hello", voice: nil), "say hello")
    let cb = SkinVoice(engine: "chatterbox", say: nil, rate: nil, pitch: nil, voice: nil, url: "http://127.0.0.1:10301")
    XCTAssertTrue(SuitVoice.isChatterbox(cb))
  }

  func testBridgeEngineDefaultsToTheVoiceBridgeAndNamesItsVoice() {
    let b = SkinVoice(engine: "bridge")
    XCTAssertTrue(SuitVoice.isBridge(b))
    XCTAssertFalse(SuitVoice.isChatterbox(b))
    XCTAssertEqual(SuitVoice.bridgeEndpoint(b), "http://127.0.0.1:8991")
    XCTAssertEqual(SuitVoice.bridgeVoice(b), "en_US-ryan-high")
    XCTAssertEqual(
      SuitVoice.describeVoice("hey", voice: b),
      "bridge POST http://127.0.0.1:8991/say voice en_US-ryan-high")
    let custom = SkinVoice(engine: "bridge", voice: "en_US-joe-medium", url: "http://127.0.0.1:9999")
    XCTAssertEqual(SuitVoice.bridgeEndpoint(custom), "http://127.0.0.1:9999")
    XCTAssertEqual(SuitVoice.bridgeVoice(custom), "en_US-joe-medium")
    XCTAssertEqual(
      SuitVoice.describeVoice("hey", voice: custom),
      "bridge POST http://127.0.0.1:9999/say voice en_US-joe-medium")
    let br = SkinVoice(engine: "bridge", say: nil, rate: nil, pitch: nil, voice: "en_US-ryan-high", url: "http://127.0.0.1:8991")
    XCTAssertTrue(SuitVoice.isBridge(br))
    XCTAssertFalse(SuitVoice.isBridge(SkinVoice(say: "Samantha", rate: 205, pitch: 50)))
    XCTAssertFalse(SuitVoice.isBridge(nil))
  }

  func testCueTonesAreShapedAsOldSchoolBlips() {
    XCTAssertEqual(SuitSound.tones(for: .startup).map(\.ms), [110, 110, 170])
    let startup = SuitSound.tones(for: .startup)
    XCTAssertEqual(startup.map(\.hz), [523.25, 659.25, 783.99], "an ascending boot chime")
    let on = SuitSound.tones(for: .listening)
    XCTAssertLessThan(on.first!.hz, on.last!.hz, "unmute rises")
    let off = SuitSound.tones(for: .muted)
    XCTAssertGreaterThan(off.first!.hz, off.last!.hz, "mute falls")
    XCTAssertEqual(SuitSound.tones(for: .agentBusy).count, 1)
    XCTAssertEqual(SuitSound.tones(for: .agentDone).count, 1)
    XCTAssertEqual(SuitSound.duration(.startup), 0.39, accuracy: 0.0001)
  }

  func testCueWavHasAValidRiffHeaderAndTheRightSampleCount() {
    for cue in SuitCue.allCases {
      let data = SuitSound.wavData(for: cue)
      let bytes = [UInt8](data)
      XCTAssertEqual(String(bytes: bytes[0..<4], encoding: .ascii), "RIFF")
      XCTAssertEqual(String(bytes: bytes[8..<12], encoding: .ascii), "WAVE")
      XCTAssertEqual(String(bytes: bytes[12..<16], encoding: .ascii), "fmt ")
      let channels = UInt16(bytes[22]) | (UInt16(bytes[23]) << 8)
      let rate = UInt32(bytes[24]) | (UInt32(bytes[25]) << 8) | (UInt32(bytes[26]) << 16) | (UInt32(bytes[27]) << 24)
      XCTAssertEqual(channels, 1)
      XCTAssertEqual(rate, 44_100)
      let dataSize =
        UInt32(bytes[40]) | (UInt32(bytes[41]) << 8) | (UInt32(bytes[42]) << 16) | (UInt32(bytes[43]) << 24)
      let expected =
        SuitSound.tones(for: cue).reduce(0) { sum, tone in
          sum + max(1, Int(Double(SuitSound.sampleRate) * Double(tone.ms) / 1000.0)) * 2
        }
      XCTAssertEqual(Int(dataSize), expected, "\(cue) sample count")
      XCTAssertEqual(bytes.count, 44 + Int(dataSize))
      XCTAssertGreaterThan(dataSize, 0)
      XCTAssertNotNil(NSSound(data: data), "NSSound accepts the cue's WAV — \(cue)")
    }
  }

  func testVoicePlaybackEndsOnceAndTerminateStopsOnce() {
    var stops = 0
    let p = VoicePlayback(stop: { stops += 1 })
    var ends = 0
    p.terminationHandler = { _ in ends += 1 }
    XCTAssertTrue(p.isRunning)
    p.terminate()
    p.terminate()
    p.finish(0)
    XCTAssertEqual(stops, 1, "terminate stops the playback once")
    XCTAssertEqual(ends, 1, "the handler fires once")
    XCTAssertFalse(p.isRunning)

    let q = VoicePlayback(stop: { stops += 1 })
    var qEnds = 0
    q.terminationHandler = { _ in qEnds += 1 }
    q.finish(0)
    q.terminate()
    XCTAssertEqual(qEnds, 1)
    XCTAssertEqual(stops, 1, "a finished playback is not stopped again")
  }

  func testAgentCueFiresOnEnteringAndLeavingBusyOnly() {
    XCTAssertEqual(AgentCue.cue(previous: nil, next: "thinking"), .agentBusy)
    XCTAssertEqual(AgentCue.cue(previous: "thinking", next: "acting"), nil, "no cue between the two busy states")
    XCTAssertEqual(AgentCue.cue(previous: "acting", next: "thinking"), nil)
    XCTAssertEqual(AgentCue.cue(previous: "acting", next: "idle"), .agentDone)
    XCTAssertEqual(AgentCue.cue(previous: "idle", next: "idle"), nil)
    XCTAssertEqual(AgentCue.cue(previous: "thinking", next: "stopped"), .agentDone)
    XCTAssertEqual(AgentCue.cue(previous: nil, next: "paused"), nil, "paused is not a turn starting")
  }
}
