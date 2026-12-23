import Foundation
import XCTest
@testable import SkysuitApp

final class AudioModelsTests: XCTestCase {
  private let statusLine = """
    {"modelsDir":"/Users/example/skysuit/data/models/audio","configPath":"/Users/example/skysuit/config/skysuit.config.json","models":[{"id":"whisper-small","kind":"asr","label":"Whisper small — multilingual (whisper.cpp ggml)","engine":"whisper-cli","state":"missing","bytes":0,"totalBytes":487601967,"missing":["whisper/ggml-small.bin"],"default":true},{"id":"piper-en-amy","kind":"tts","label":"Piper English — amy (medium)","engine":"piper","state":"partial","bytes":6322827,"totalBytes":63228273,"missing":["piper/en_US-amy-medium.onnx"],"default":true},{"id":"piper-he-noa","kind":"tts","label":"Piper Hebrew — noa (medium)","engine":"piper","state":"installed","bytes":77061149,"totalBytes":77061149,"missing":[],"default":true}],"engines":{"whisperCli":"/opt/homebrew/bin/whisper-cli","piper":"/Users/example/Library/Python/3.9/bin/piper"}}
    """

  func testStatusLineParsesIntoModelsAndEngines() throws {
    let status = try XCTUnwrap(AudioModelsStatus.parse(statusLine))
    XCTAssertEqual(status.models.map(\.id), ["whisper-small", "piper-en-amy", "piper-he-noa"])
    XCTAssertEqual(status.models.map(\.stateLabel), ["Not installed", "Partial", "Installed"])
    XCTAssertEqual(status.models.map(\.symbolName), ["circle", "circle.lefthalf.filled", "checkmark.circle.fill"])
    XCTAssertTrue(status.models[0].isDefault)
    XCTAssertFalse(status.models[0].isInstalled)
    XCTAssertTrue(status.models[1].isPartial)
    XCTAssertTrue(status.models[2].isInstalled)
    XCTAssertEqual(status.models[2].totalBytes, 77061149)
    XCTAssertEqual(status.engines?.whisperCli, "/opt/homebrew/bin/whisper-cli")
    XCTAssertEqual(status.engines?.piper, "/Users/example/Library/Python/3.9/bin/piper")
    let list = statusLine.replacingOccurrences(of: ",\"engines\":{\"whisperCli\":\"/opt/homebrew/bin/whisper-cli\",\"piper\":\"/Users/example/Library/Python/3.9/bin/piper\"}", with: "")
    XCTAssertNil(AudioModelsStatus.parse(list)?.engines)
  }

  func testInstallProgressEventsParse() {
    let start = AudioInstallEvent.parse(
      #"{"event":"model-start","model":"piper-en-amy","kind":"tts","bytes":63228273}"#)
    XCTAssertEqual(start?.kind, .modelStart)
    XCTAssertEqual(start?.model, "piper-en-amy")
    XCTAssertEqual(start?.bytes, 63228273)

    let progress = AudioInstallEvent.parse(
      #"{"event":"file-progress","model":"piper-en-amy","file":"piper/en_US-amy-medium.onnx","bytes":31614136,"totalBytes":63228273,"percent":50}"#)
    XCTAssertEqual(progress?.kind, .fileProgress)
    XCTAssertEqual(progress?.percent, 50)
    XCTAssertEqual(progress?.file, "piper/en_US-amy-medium.onnx")

    let done = AudioInstallEvent.parse(#"{"event":"model-done","model":"piper-en-amy","kind":"tts"}"#)
    XCTAssertEqual(done?.kind, .modelDone)

    let error = AudioInstallEvent.parse(
      #"{"event":"model-error","model":"whisper-small","error":"download failed: HTTP 503"}"#)
    XCTAssertEqual(error?.kind, .modelError)
    XCTAssertEqual(error?.error, "download failed: HTTP 503")

    let final = AudioInstallEvent.parse(
      #"{"event":"done","installed":["piper-en-amy"],"configPath":"/r/config/skysuit.config.json","configChanged":true,"asr":null,"tts":{"engine":"piper","voices":[]}}"#)
    XCTAssertEqual(final?.kind, .done)
    XCTAssertEqual(final?.installed, ["piper-en-amy"])
    XCTAssertEqual(final?.configChanged, true)

    XCTAssertNil(AudioInstallEvent.parse("audio models (installable locally — listen + speak)"))
  }

  func testCLIArgumentsMatchTheInstallerInterface() {
    let root = URL(fileURLWithPath: "/tmp/skysuit-test", isDirectory: true)
    XCTAssertEqual(
      AudioModelsCLI.arguments("status", root: root),
      ["/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/cli.js", "audio", "status", "--json", "--root", "/tmp/skysuit-test"])
    XCTAssertEqual(
      AudioModelsCLI.arguments("install", ids: ["piper-en-amy"], force: true, root: root),
      [
        "/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/cli.js", "audio", "install", "piper-en-amy", "--force",
        "--json", "--root", "/tmp/skysuit-test",
      ])
    XCTAssertEqual(
      AudioModelsCLI.arguments("install", ids: [], root: root),
      ["/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/cli.js", "audio", "install", "--json", "--root", "/tmp/skysuit-test"])
  }

  func testBundledNodeIsPreferredOverPath() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-node-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let binDir = root.appendingPathComponent("bin", isDirectory: true)
    try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    XCTAssertNil(AudioModelsCLI.bundledNode(root: root))
    let bundled = binDir.appendingPathComponent("node")
    try "#!/bin/sh\nexit 0\n".write(to: bundled, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bundled.path)
    XCTAssertEqual(AudioModelsCLI.bundledNode(root: root), bundled.path)
    // a bundled app runs its own Node even when PATH has none (the DMG on a fresh Mac)
    XCTAssertEqual(AudioModelsCLI.nodeExecutable(env: ["PATH": "/nowhere"], root: root), bundled.path)
    // an explicit SKYSUIT_NODE still wins over the bundle
    XCTAssertEqual(
      AudioModelsCLI.nodeExecutable(env: ["SKYSUIT_NODE": "/bin/sh", "PATH": "/nowhere"], root: root), "/bin/sh")
  }

  func testBundledBinLeadsThePath() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-bin-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    XCTAssertNil(AudioModelsCLI.bundledBin(root: root))
    let binDir = root.appendingPathComponent("bin", isDirectory: true)
    try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
    XCTAssertEqual(AudioModelsCLI.bundledBin(root: root), binDir.path)
    // the bundle's engines come before Homebrew on the PATH the CLI sees
    let env = AudioModelsCLI.environment(base: ["PATH": "/usr/bin:/bin"], root: root)
    XCTAssertEqual((env["PATH"] ?? "").split(separator: ":").map(String.init).first, binDir.path)
    // and LocalPiper finds a bundled piper before anything on PATH
    let piper = binDir.appendingPathComponent("piper")
    try "#!/bin/sh\nexit 0\n".write(to: piper, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: piper.path)
    XCTAssertEqual(LocalPiper.binary(env: ["PATH": "/nowhere", "HOME": "/nowhere"], root: root), piper.path)
  }

  func testBytesFormatMatchesTheCLI() {
    XCTAssertEqual(AudioModelsCLI.formatBytes(487601967), "487.6 MB")
    XCTAssertEqual(AudioModelsCLI.formatBytes(63228273), "63.2 MB")
    XCTAssertEqual(AudioModelsCLI.formatBytes(77061149), "77.1 MB")
    XCTAssertEqual(AudioModelsCLI.formatBytes(0), "0 B")
  }

  func testEnvironmentPutsHomebrewAndLocalBinOnPath() {
    let env = AudioModelsCLI.environment(base: ["PATH": "/usr/bin:/bin"])
    let parts = (env["PATH"] ?? "").split(separator: ":").map(String.init)
    XCTAssertEqual(parts.first, "/opt/homebrew/bin")
    XCTAssertTrue(parts.contains("/usr/local/bin"))
    XCTAssertTrue(parts.contains("/usr/bin"))
    XCTAssertTrue(parts.contains("/bin"))
    let already = AudioModelsCLI.environment(base: ["PATH": "/opt/homebrew/bin:/usr/bin"])
    XCTAssertEqual(already["PATH"]?.split(separator: ":").filter { $0 == "/opt/homebrew/bin" }.count, 1)
  }

  private func makeRoot(config: String?) -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-piper-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    let modelsDir = root.appendingPathComponent("data/models/audio/piper", isDirectory: true)
    try? FileManager.default.createDirectory(at: modelsDir, withIntermediateDirectories: true)
    if let config {
      try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
      try? config.write(
        to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    }
    return root
  }

  private func installVoice(named id: String, in root: URL) {
    let dir = root.appendingPathComponent("data/models/audio/piper", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? Data([0]).write(to: dir.appendingPathComponent("\(id).onnx"))
    try? Data([0]).write(to: dir.appendingPathComponent("\(id).onnx.json"))
  }

  private let amyConfig = """
    {
      "audio": {
        "inputs": ["mic"],
        "diarization": false,
        "tts": {
          "engine": "piper",
          "voices": [
            { "id": "en_US-amy-medium", "path": "./data/models/audio/piper/en_US-amy-medium.onnx", "config": "./data/models/audio/piper/en_US-amy-medium.onnx.json" },
            { "id": "he_IL-noa-medium", "path": "./data/models/audio/piper/he_IL-noa-medium.onnx", "config": "./data/models/audio/piper/he_IL-noa-medium.onnx.json" }
          ]
        }
      }
    }
    """

  func testPiperVoicesReadFromAudioTtsWithPathsResolvedAgainstRoot() throws {
    let root = makeRoot(config: amyConfig)
    defer { try? FileManager.default.removeItem(at: root) }
    let voices = LocalPiper.voices(root: root)
    XCTAssertEqual(voices.map(\.id), ["en_US-amy-medium", "he_IL-noa-medium"])
    XCTAssertEqual(
      voices[0].modelPath, root.appendingPathComponent("data/models/audio/piper/en_US-amy-medium.onnx").path)
    XCTAssertEqual(
      voices[0].configPath, root.appendingPathComponent("data/models/audio/piper/en_US-amy-medium.onnx.json").path)
    XCTAssertTrue(voices[1].isHebrew)
    XCTAssertFalse(voices[0].isHebrew)
  }

  func testPiperVoicesAbsentWhenNoConfigOrNoTts() {
    let noConfig = makeRoot(config: nil)
    let noTts = makeRoot(config: #"{"audio":{"inputs":["mic"],"diarization":false}}"#)
    let otherEngine = makeRoot(
      config: #"{"audio":{"inputs":["mic"],"diarization":false,"tts":{"engine":"say","voices":[{"id":"x","path":"./x.onnx"}]}}}"#)
    defer {
      for r in [noConfig, noTts, otherEngine] { try? FileManager.default.removeItem(at: r) }
    }
    XCTAssertEqual(LocalPiper.voices(root: noConfig), [])
    XCTAssertEqual(LocalPiper.voices(root: noTts), [])
    XCTAssertEqual(LocalPiper.voices(root: otherEngine), [])
  }

  func testPiperPickHonoursNamedVoiceAndScript() throws {
    let root = makeRoot(config: amyConfig)
    defer { try? FileManager.default.removeItem(at: root) }
    installVoice(named: "en_US-amy-medium", in: root)
    installVoice(named: "he_IL-noa-medium", in: root)
    let piper = SkinVoice(engine: "piper", voice: "en_US-amy-medium")
    XCTAssertEqual(LocalPiper.pick(for: "hello there", voice: piper, root: root)?.id, "en_US-amy-medium")
    XCTAssertEqual(LocalPiper.pick(for: "hello there", voice: SkinVoice(engine: "piper"), root: root)?.id, "en_US-amy-medium")
    XCTAssertEqual(LocalPiper.pick(for: "שלום לכולם", voice: piper, root: root)?.id, "he_IL-noa-medium")
    XCTAssertEqual(
      LocalPiper.pick(for: "hi", voice: SkinVoice(engine: "piper", voice: "nope"), root: root)?.id, "en_US-amy-medium")
  }

  func testPiperPickReturnsNilForHebrewWithoutAHebrewVoice() throws {
    let root = makeRoot(config: amyConfig)
    defer { try? FileManager.default.removeItem(at: root) }
    installVoice(named: "en_US-amy-medium", in: root)
    XCTAssertNil(LocalPiper.pick(for: "שלום", voice: SkinVoice(engine: "piper"), root: root))
    let empty = makeRoot(config: amyConfig)
    defer { try? FileManager.default.removeItem(at: empty) }
    XCTAssertNil(LocalPiper.pick(for: "hello", voice: SkinVoice(engine: "piper"), root: empty))
  }

  func testPiperEngineIsRecognisedAndDescribed() throws {
    let root = makeRoot(config: amyConfig)
    defer { try? FileManager.default.removeItem(at: root) }
    installVoice(named: "en_US-amy-medium", in: root)
    let piper = SkinVoice(engine: "piper", voice: "en_US-amy-medium")
    XCTAssertTrue(SuitVoice.isPiper(piper))
    XCTAssertFalse(SuitVoice.isPiper(SkinVoice(engine: "say")))
    XCTAssertFalse(SuitVoice.isPiper(nil))
    let described = SuitVoice.describeVoice(
      "hello", voice: piper, root: root, piperBinary: "/opt/homebrew/bin/piper")
    XCTAssertEqual(
      described,
      "piper --model \(root.appendingPathComponent("data/models/audio/piper/en_US-amy-medium.onnx").path) (en_US-amy-medium)")
    let fallback = SuitVoice.describeVoice("hello", voice: piper, root: root, piperBinary: nil)
    XCTAssertTrue(fallback.hasPrefix("say "))
  }

  func testPiperScriptPipesTheTextIntoPiperThenPlaysTheWav() {
    let local = LocalPiperVoice(
      id: "en_US-amy-medium", modelPath: "/r/en_US-amy-medium.onnx",
      configPath: "/r/en_US-amy-medium.onnx.json")
    let wav = URL(fileURLWithPath: "/tmp/skysuit-piper-abc.wav")
    let script = SuitVoice.piperScript(
      text: "it's ready", local: local, binary: "/opt/homebrew/bin/piper", wav: wav)
    XCTAssertTrue(script.hasPrefix("printf '%s\\n' 'it'\\''s ready' | "))
    XCTAssertTrue(script.contains("'/opt/homebrew/bin/piper' --model '/r/en_US-amy-medium.onnx' --config '/r/en_US-amy-medium.onnx.json' --output_file '/tmp/skysuit-piper-abc.wav'"))
    XCTAssertTrue(script.contains("&& '/usr/bin/afplay' '/tmp/skysuit-piper-abc.wav'"))
    XCTAssertTrue(script.contains("rm -f '/tmp/skysuit-piper-abc.wav'"))
    let plain = LocalPiperVoice(id: "v", modelPath: "/r/v.onnx", configPath: nil)
    let script2 = SuitVoice.piperScript(text: "hi", local: plain, binary: "/usr/bin/piper", wav: wav)
    XCTAssertFalse(script2.contains("--config"))
  }
}
