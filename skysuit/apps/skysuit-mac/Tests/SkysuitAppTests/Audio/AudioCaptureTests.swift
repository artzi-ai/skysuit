import XCTest
import AVFoundation
@testable import SkysuitApp

final class AudioCaptureTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-capture-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func sine(count: Int, rate: Double, freq: Double = 440, amplitude: Float = 0.5) -> [Float] {
    (0..<count).map { i in amplitude * Float(sin(2 * Double.pi * freq * Double(i) / rate)) }
  }

  func testConverterDownsamplesTo16kAndKeepsTheWaveShape() {
    var conv = Pcm16Converter(inputRate: 48_000)
    let out = conv.convert(sine(count: 4800, rate: 48_000))
    XCTAssertEqual(Double(out.count), 1600, accuracy: 3, "4800 samples at 48 kHz → ~1600 at 16 kHz")
    let peak = out.map { abs(Int($0)) }.max() ?? 0
    XCTAssertGreaterThan(peak, Int(0.45 * 32767), "amplitude survives")
    XCTAssertLessThanOrEqual(peak, 32767)
  }

  func testConverterCarriesPhaseAcrossBuffersWithoutDrift() {
    var whole = Pcm16Converter(inputRate: 48_000)
    let all = whole.convert(sine(count: 9600, rate: 48_000))
    var split = Pcm16Converter(inputRate: 48_000)
    var pieces: [Int16] = []
    let tone = sine(count: 9600, rate: 48_000)
    for start in stride(from: 0, to: tone.count, by: 1024) {
      let end = min(tone.count, start + 1024)
      pieces.append(contentsOf: split.convert(Array(tone[start..<end])))
    }
    XCTAssertEqual(Double(pieces.count), Double(all.count), accuracy: 2)
    let n = min(pieces.count, all.count)
    var diff = 0
    for i in 0..<n { diff += abs(Int(pieces[i]) - Int(all[i])) }
    XCTAssertLessThan(Double(diff) / Double(n), 800, "same waveform, not a drifted copy")
  }

  func testConverterIdentityAt16kPreservesSamples() {
    var conv = Pcm16Converter(inputRate: 16_000)
    let input: [Float] = [0.5, -0.5, 0.25, -0.25]
    let first = conv.convert(input)
    let second = conv.convert([0.1, 0.1])
    XCTAssertEqual(first, [16384, -16384, 8192])
    XCTAssertEqual(second.first!, Pcm16Converter.toInt16(-0.25), "the carried sample is emitted once, not dropped")
  }

  func testToInt16ClipsAtTheRails() {
    XCTAssertEqual(Pcm16Converter.toInt16(2.0), 32767)
    XCTAssertEqual(Pcm16Converter.toInt16(-2.0), -32767)
    XCTAssertEqual(Pcm16Converter.toInt16(0), 0)
  }

  func testMonoFloatsAveragesChannelsFromAnAVAudioPCMBuffer() throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 2)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
    buffer.frameLength = 4
    let ch = buffer.floatChannelData!
    ch[0][0] = 1; ch[1][0] = 0
    ch[0][1] = 0; ch[1][1] = 0.5
    ch[0][2] = -1; ch[1][2] = -1
    ch[0][3] = 0.25; ch[1][3] = 0.25
    let mono = AudioBufferMath.monoFloats(from: buffer)
    XCTAssertEqual(mono.count, 4)
    XCTAssertEqual(mono[0], 0.5, accuracy: 1e-6)
    XCTAssertEqual(mono[1], 0.25, accuracy: 1e-6)
    XCTAssertEqual(mono[2], -1.0, accuracy: 1e-6)
    XCTAssertEqual(mono[3], 0.25, accuracy: 1e-6)
  }

  func testSpoolManifestIsTheContractShapeAndRoundTrips() throws {
    let dir = tempDir()
    let spool = AudioSpool(directory: dir)
    spool.writeManifest()
    let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("sources.json"))) as! [String: Any]
    XCTAssertEqual(raw["sampleRate"] as? Int, 16_000)
    let sources = raw["sources"] as! [[String: Any]]
    XCTAssertEqual(sources.map { $0["id"] as? String }, ["mic", "system"])
    XCTAssertEqual(sources.map { $0["kind"] as? String }, ["microphone", "system"])
    XCTAssertNotNil(raw["at"] as? String)
    let manifest = spool.readManifest()
    XCTAssertEqual(manifest?.sources.count, 2)
    XCTAssertEqual(manifest?.sampleRate, 16_000)
  }

  func testSpoolChunkFilenamesAndLittleEndianBytes() throws {
    let dir = tempDir()
    let spool = AudioSpool(directory: dir)
    let at = Date(timeIntervalSince1970: 1_765_800_000)
    let chunkSamples = AudioSpoolContract.chunkSamples
    let chunkMs = chunkSamples * 1000 / AudioSpoolContract.sampleRate
    XCTAssertEqual(chunkSamples, 4_000, "250 ms chunks — the listener's first quantum of speech")
    let chunker = SpoolChunker(spool: spool, sourceId: "mic", at: at)
    chunker.append(Array(repeating: 1000, count: chunkSamples))
    chunker.append([-2, 3])
    XCTAssertEqual(chunker.chunksWritten, 1, "only the full chunk is written until flush")
    chunker.flush()
    XCTAssertEqual(chunker.chunksWritten, 2)

    let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("mic").path).sorted()
    XCTAssertEqual(files.count, 2)
    let baseMs = Int(at.timeIntervalSince1970 * 1000)
    XCTAssertEqual(files[0], AudioSpoolContract.chunkFilename(seq: 1, atMs: baseMs))
    XCTAssertEqual(files[1], AudioSpoolContract.chunkFilename(seq: 2, atMs: baseMs + chunkMs))
    let first = try Data(contentsOf: dir.appendingPathComponent("mic").appendingPathComponent(files[0]))
    XCTAssertEqual(first.count, chunkSamples * 2, "\(chunkSamples) Int16 samples = \(chunkSamples * 2) bytes")
    let second = try Data(contentsOf: dir.appendingPathComponent("mic").appendingPathComponent(files[1]))
    XCTAssertEqual(second.count, 4)
    XCTAssertEqual(second.withUnsafeBytes { $0.load(fromByteOffset: 0, as: Int16.self) }, -2)
    XCTAssertEqual(spool.chunkCount(sourceId: "mic"), 2)
  }

  func testControllerAnnouncesTheManifestAndTheProbeNamesTheSpool() throws {
    let root = tempDir()
    let controller = AudioCaptureController(root: root)
    controller.announce()
    XCTAssertTrue(FileManager.default.fileExists(atPath: controller.spoolDir.appendingPathComponent("sources.json").path))
    XCTAssertTrue(controller.statusLine().contains("mic (microphone)"))
    XCTAssertTrue(controller.statusLine().contains("chunks mic=0"))
    XCTAssertEqual(controller.spoolDir.path, LevelController.audioDir(root: root).appendingPathComponent("spool").path)
  }

  private func writeWav(_ wav: URL, frames: Int = 44_100) throws {
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: 44_100.0,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    for i in 0..<frames {
      buffer.floatChannelData![0][i] = 0.4 * Float(sin(2 * Double.pi * 440 * Double(i) / 44_100))
    }
    let file = try AVAudioFile(forWriting: wav, settings: settings)
    try file.write(from: buffer)
  }

  func testReplayRunsAnAudioFileThroughTheRealConverterIntoTheSpool() throws {
    let root = tempDir()
    let wav = root.appendingPathComponent("hello.wav")
    try writeWav(wav)

    let spool = AudioSpool(directory: AudioCaptureController(root: root).spoolDir)
    spool.writeManifest()
    let chunks = try AudioCaptureCLI.replay(file: wav.path, spool: spool)
    let perSecond = 16_000 / AudioSpoolContract.chunkSamples
    XCTAssertGreaterThanOrEqual(chunks, perSecond, "a 1 s clip at 16 kHz → \(perSecond) chunks of 250 ms")
    XCTAssertEqual(spool.chunkCount(sourceId: "mic"), chunks)
    let names = try FileManager.default.contentsOfDirectory(atPath: spool.dir.appendingPathComponent("mic").path).sorted()
    let first = try Data(contentsOf: spool.dir.appendingPathComponent("mic").appendingPathComponent(names[0]))
    XCTAssertEqual(first.count, AudioSpoolContract.chunkSamples * 2)
  }

  func testVoiceDuckingAsksForMinimumOtherAudioDucking() {
    if #available(macOS 14.0, *) {
      let config = VoiceDucking.configuration()
      XCTAssertFalse(config.enableAdvancedDucking.boolValue, "advanced ducking stays off")
      XCTAssertEqual(config.duckingLevel, .min, "ask for the minimum ducking level")
    }
  }

  func testMicLevelMathMapsRmsToTheSkinScaleAndSmoothsTheDecay() {
    XCTAssertEqual(MicLevelMath.level(fromMono: [0, 0, 0, 0]), 0, accuracy: 0.001)
    let loud = (0..<1024).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / 48_000)) }
    XCTAssertGreaterThan(MicLevelMath.level(fromMono: loud), 0.6)
    let quiet = (0..<1024).map { Float(0.002 * sin(2 * Double.pi * 440 * Double($0) / 48_000)) }
    XCTAssertLessThan(MicLevelMath.level(fromMono: quiet), 0.3)
    let held = MicLevelMath.smoothed(current: 0.8, next: 0.2)
    XCTAssertLessThan(held, 0.8)
    XCTAssertGreaterThan(held, 0.5, "decay eases down, never a one-buffer drop")
    XCTAssertEqual(MicLevelMath.smoothed(current: 0.1, next: 0.7), 0.7, accuracy: 0.0001, "attack is instant")
  }
}
