import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

struct SpoolSource: Codable, Equatable {
  let id: String
  let kind: String
  let label: String
}

struct SpoolManifest: Codable {
  let at: String
  let sampleRate: Int
  let sources: [SpoolSource]
}

enum AudioSpoolContract {
  static let manifestFile = "sources.json"
  static let sampleRate = 16_000
  static let chunkSamples = 4_000
  static let micSource = SpoolSource(id: "mic", kind: "microphone", label: "Microphone")
  static let systemSource = SpoolSource(id: "system", kind: "system", label: "System audio")
  static let sources: [SpoolSource] = [micSource, systemSource]

  static func chunkFilename(seq: Int, atMs: Int) -> String {
    String(format: "%09d@%lld.pcm", seq, Int64(atMs))
  }
}

final class AudioSpool {
  let dir: URL

  init(directory: URL) {
    self.dir = directory
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }

  @discardableResult
  func writeManifest(_ sources: [SpoolSource] = AudioSpoolContract.sources, at: Date = Date()) -> URL {
    let manifest = SpoolManifest(at: ISODate.string(at), sampleRate: AudioSpoolContract.sampleRate, sources: sources)
    let file = dir.appendingPathComponent(AudioSpoolContract.manifestFile)
    let data = (try? JSONEncoder().encode(manifest)) ?? Data()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
    return file
  }

  func readManifest() -> SpoolManifest? {
    let file = dir.appendingPathComponent(AudioSpoolContract.manifestFile)
    guard let data = try? Data(contentsOf: file) else { return nil }
    return try? JSONDecoder().decode(SpoolManifest.self, from: data)
  }

  @discardableResult
  func writeChunk(sourceId: String, seq: Int, atMs: Int, pcm: [Int16]) -> URL? {
    guard !pcm.isEmpty else { return nil }
    let sourceDir = dir.appendingPathComponent(sourceId, isDirectory: true)
    try? FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    var data = Data(capacity: pcm.count * 2)
    for sample in pcm {
      var value = sample.littleEndian
      withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }
    let file = sourceDir.appendingPathComponent(AudioSpoolContract.chunkFilename(seq: seq, atMs: atMs))
    guard (try? data.write(to: file, options: .atomic)) != nil else { return nil }
    return file
  }

  func chunkCount(sourceId: String) -> Int {
    let sourceDir = dir.appendingPathComponent(sourceId, isDirectory: true)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: sourceDir.path)) ?? []
    return names.filter { $0.hasSuffix(".pcm") }.count
  }
}

struct Pcm16Converter {
  let inputRate: Double
  let outputRate: Double
  private var previous: Float = 0
  private var cursor: Double = 0
  private var primed = false

  init(inputRate: Double, outputRate: Double = Double(AudioSpoolContract.sampleRate)) {
    self.inputRate = max(1, inputRate)
    self.outputRate = max(1, outputRate)
  }

  static func toInt16(_ value: Float) -> Int16 {
    let clipped = max(-1, min(1, value))
    return Int16((clipped * 32767).rounded())
  }

  mutating func convert(_ mono: [Float]) -> [Int16] {
    guard !mono.isEmpty else { return [] }
    let samples: [Float]
    if primed {
      var joined = [Float](repeating: 0, count: mono.count + 1)
      joined[0] = previous
      joined.replaceSubrange(1..., with: mono)
      samples = joined
    } else {
      samples = mono
      primed = true
      cursor = 0
    }
    let last = samples.count - 1
    guard last > 0 else {
      previous = samples[0]
      return []
    }
    let step = inputRate / outputRate
    var out: [Int16] = []
    out.reserveCapacity(Int(Double(mono.count) * outputRate / inputRate) + 2)
    while cursor < Double(last) {
      let i = Int(cursor)
      let frac = Float(cursor - Double(i))
      let a = samples[i]
      let b = samples[min(i + 1, last)]
      out.append(Pcm16Converter.toInt16(a + (b - a) * frac))
      cursor += step
    }
    previous = samples[last]
    cursor -= Double(last)
    return out
  }
}

enum AudioBufferMath {
  static func monoFloats(from buffer: AVAudioPCMBuffer) -> [Float] {
    let n = Int(buffer.frameLength)
    guard n > 0 else { return [] }
    let channels = max(1, Int(buffer.format.channelCount))
    let scale = 1 / Float(channels)
    var out = [Float](repeating: 0, count: n)
    if let data = buffer.floatChannelData {
      for c in 0..<channels {
        let ch = data[c]
        for i in 0..<n { out[i] += ch[i] * scale }
      }
      return out
    }
    if let data = buffer.int16ChannelData {
      for c in 0..<channels {
        let ch = data[c]
        for i in 0..<n { out[i] += Float(ch[i]) / 32768 * scale }
      }
      return out
    }
    return []
  }
}

enum VoiceDucking {
  @available(macOS 14.0, *)
  static func configuration() -> AVAudioVoiceProcessingOtherAudioDuckingConfiguration {
    var config = AVAudioVoiceProcessingOtherAudioDuckingConfiguration()
    config.enableAdvancedDucking = false
    config.duckingLevel = .min
    return config
  }
}

final class SpoolChunker {
  let sourceId: String
  private let spool: AudioSpool
  private let chunkSamples: Int
  private let rate: Int
  private var pending: [Int16] = []
  private var seq = 0
  private var baseAtMs: Int?
  private var emittedSamples = 0
  private(set) var chunksWritten = 0

  init(spool: AudioSpool, sourceId: String, at: Date? = nil, chunkSamples: Int = AudioSpoolContract.chunkSamples, rate: Int = AudioSpoolContract.sampleRate) {
    self.spool = spool
    self.sourceId = sourceId
    self.chunkSamples = max(1, chunkSamples)
    self.rate = max(1, rate)
    if let at { self.baseAtMs = Int(at.timeIntervalSince1970 * 1000) }
  }

  private var nextAtMs: Int {
    if baseAtMs == nil { baseAtMs = Int(Date().timeIntervalSince1970 * 1000) }
    return (baseAtMs ?? 0) + Int((Double(emittedSamples) * 1000 / Double(rate)).rounded())
  }

  func append(_ pcm: [Int16]) {
    guard !pcm.isEmpty else { return }
    pending.append(contentsOf: pcm)
    while pending.count >= chunkSamples {
      let chunk = Array(pending.prefix(chunkSamples))
      pending.removeFirst(chunkSamples)
      write(chunk)
    }
  }

  func flush() {
    guard !pending.isEmpty else { return }
    write(pending)
    pending.removeAll()
  }

  private func write(_ chunk: [Int16]) {
    seq += 1
    spool.writeChunk(sourceId: sourceId, seq: seq, atMs: nextAtMs, pcm: chunk)
    emittedSamples += chunk.count
    chunksWritten += 1
  }
}

final class VoiceRoute {
  static weak var host: MicCapture?
}

final class MicCapture {
  private let engine = AVAudioEngine()
  private let chunker: SpoolChunker
  private let log: (String) -> Void
  private var converter: Pcm16Converter?
  private let mixer = AVAudioMixerNode()
  private var mixerAttached = false
  private let voiceMixer = AVAudioMixerNode()
  private var voiceMixerAttached = false
  private final class VoiceJob {
    let player: AVAudioPlayerNode
    let audio: AVAudioFile
    let onEnd: () -> Void
    let handOff: ((Double?) -> Void)?
    init(
      player: AVAudioPlayerNode, audio: AVAudioFile, onEnd: @escaping () -> Void,
      handOff: ((Double?) -> Void)? = nil
    ) {
      self.player = player
      self.audio = audio
      self.onEnd = onEnd
      self.handOff = handOff
    }
  }
  private var voiceJobs: [ObjectIdentifier: VoiceJob] = [:]
  private(set) var isRunning = false
  var onLevel: ((Double) -> Void)?
  private var smoothedLevel: Double = 0

  init(spool: AudioSpool, log: @escaping (String) -> Void = { _ in }, chunkSamples: Int = AudioSpoolContract.chunkSamples) {
    self.log = log
    self.chunker = SpoolChunker(spool: spool, sourceId: AudioSpoolContract.micSource.id, chunkSamples: chunkSamples)
  }

  var chunksWritten: Int { chunker.chunksWritten }

  func start() {
    guard !isRunning else { return }
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      startEngine()
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
        DispatchQueue.main.async {
          if granted {
            self?.startEngine()
          } else {
            self?.log("audio capture: microphone permission denied — nothing captured")
          }
        }
      }
    default:
      log("audio capture: microphone permission denied — nothing captured")
    }
  }

  private func startEngine() {
    guard !isRunning else { return }
    let input = engine.inputNode
    var voiceProcessing = false
    do {
      try input.setVoiceProcessingEnabled(true)
      voiceProcessing = true
      if #available(macOS 14.0, *) {
        input.voiceProcessingOtherAudioDuckingConfiguration = VoiceDucking.configuration()
      }
      let vpFormat = input.outputFormat(forBus: 0)
      if !mixerAttached {
        engine.attach(mixer)
        engine.attach(voiceMixer)
        mixerAttached = true
      }
      engine.connect(input, to: mixer, format: vpFormat)
      engine.connect(mixer, to: engine.outputNode, format: vpFormat)
      engine.connect(voiceMixer, to: engine.outputNode, format: vpFormat)
      voiceMixerAttached = true
      mixer.outputVolume = 0
    } catch {
      voiceProcessing = false
      log("audio capture: voice processing unavailable — \(error.localizedDescription)")
    }
    if startTap(voiceProcessing: voiceProcessing) { return }
    if voiceProcessing {
      input.removeTap(onBus: 0)
      try? input.setVoiceProcessingEnabled(false)
      _ = startTap(voiceProcessing: false)
    }
  }

  private func startTap(voiceProcessing: Bool) -> Bool {
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      log("audio capture: no microphone input device")
      return false
    }
    converter = Pcm16Converter(inputRate: format.sampleRate)
    input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
      self?.consume(buffer)
    }
    do {
      engine.prepare()
      try engine.start()
      isRunning = true
      if voiceProcessing { VoiceRoute.host = self }
      log(String(format: "audio capture: microphone up (%.0f Hz → 16 kHz%@)",
                 format.sampleRate, voiceProcessing ? " · voice processing on" : ""))
      return true
    } catch {
      input.removeTap(onBus: 0)
      log("audio capture: microphone failed — \(error.localizedDescription)")
      return false
    }
  }

  private func consume(_ buffer: AVAudioPCMBuffer) {
    let mono = AudioBufferMath.monoFloats(from: buffer)
    guard !mono.isEmpty, var conv = converter else { return }
    let level = MicLevelMath.smoothed(current: smoothedLevel, next: MicLevelMath.level(fromMono: mono))
    smoothedLevel = level
    if let onLevel {
      DispatchQueue.main.async { onLevel(level) }
    }
    let pcm = conv.convert(mono)
    converter = conv
    chunker.append(pcm)
  }

  func playVoice(file url: URL, onEnd: @escaping () -> Void) -> (() -> Void)? {
    playVoiceClock(file: url, onEnd: onEnd)?.stop
  }

  struct VoiceHandle {
    let stop: () -> Void
    let elapsedMs: () -> Double?
    let pause: () -> Void
    let resume: () -> Void
  }

  func playVoiceClock(
    file url: URL, onEnd: @escaping () -> Void, handOff: ((Double?) -> Void)? = nil
  ) -> VoiceHandle? {
    let play: () -> VoiceHandle? = { [weak self] in
      guard let self, self.isRunning, self.voiceMixerAttached else { return nil }
      guard let audio = try? AVAudioFile(forReading: url) else { return nil }
      let player = AVAudioPlayerNode()
      self.engine.attach(player)
      self.engine.connect(player, to: self.voiceMixer, format: audio.processingFormat)
      let id = ObjectIdentifier(player)
      self.voiceJobs[id] = VoiceJob(player: player, audio: audio, onEnd: onEnd, handOff: handOff)
      player.scheduleFile(audio, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
        DispatchQueue.main.async { self?.voiceJobEnded(id) }
      }
      player.play()
      return VoiceHandle(
        stop: { [weak self] in DispatchQueue.main.async { self?.voiceJobEnded(id) } },
        elapsedMs: { [weak player] in
          guard let player, let nodeTime = player.lastRenderTime,
            let playerTime = player.playerTime(forNodeTime: nodeTime),
            playerTime.sampleRate > 0
          else { return nil }
          return Double(playerTime.sampleTime) / playerTime.sampleRate * 1000.0
        },
        pause: { [weak player] in DispatchQueue.main.async { player?.pause() } },
        resume: { [weak player] in DispatchQueue.main.async { player?.play() } })
    }
    if Thread.isMainThread { return play() }
    return DispatchQueue.main.sync(execute: play)
  }

  private func voiceJobEnded(_ id: ObjectIdentifier) {
    guard let job = voiceJobs.removeValue(forKey: id) else { return }
    job.player.stop()
    engine.detach(job.player)
    job.onEnd()
  }

  func stop() {
    guard isRunning else { return }
    if VoiceRoute.host === self { VoiceRoute.host = nil }
    let jobs = voiceJobs
    voiceJobs.removeAll()
    for (_, job) in jobs {
      let atMs: Double? = {
        guard let nt = job.player.lastRenderTime,
          let pt = job.player.playerTime(forNodeTime: nt), pt.sampleRate > 0
        else { return nil }
        return Double(pt.sampleTime) / pt.sampleRate * 1000
      }()
      job.player.stop()
      engine.detach(job.player)
      if let handOff = job.handOff {
        handOff(atMs)
      } else {
        job.onEnd()
      }
    }
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    isRunning = false
    smoothedLevel = 0
    onLevel?(0)
    chunker.flush()
    log("audio capture: microphone stopped (\(chunker.chunksWritten) chunk(s) written)")
  }
}

final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
  private let spool: AudioSpool
  private let log: (String) -> Void
  private let chunker: SpoolChunker
  private let queue = DispatchQueue(label: "app.skysuit.mac.system-audio")
  private var stream: SCStream?
  private var converter: Pcm16Converter?
  private(set) var isRunning = false
  private(set) var framesSeen = 0

  init(spool: AudioSpool, log: @escaping (String) -> Void = { _ in }) {
    self.spool = spool
    self.log = log
    self.chunker = SpoolChunker(spool: spool, sourceId: AudioSpoolContract.systemSource.id)
    super.init()
  }

  var chunksWritten: Int { chunker.chunksWritten }

  func start() {
    guard !isRunning, stream == nil else { return }
    isRunning = true
    Task { [weak self] in
      guard let self else { return }
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
          self.log("audio capture: system audio unavailable — no display")
          self.isRunning = false
          return
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16_000
        config.channelCount = 1
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.showsCursor = false
        config.queueDepth = 8
        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.queue)
        try await newStream.startCapture()
        self.stream = newStream
        self.log("audio capture: system audio up (ScreenCaptureKit capturesAudio)")
      } catch {
        self.isRunning = false
        self.log("audio capture: system audio unavailable — \(error.localizedDescription)")
      }
    }
  }

  func stop() {
    guard isRunning || stream != nil else { return }
    isRunning = false
    if let stream {
      self.stream = nil
      Task { try? await stream.stopCapture() }
    }
    queue.sync { self.chunker.flush() }
    log("audio capture: system audio stopped (\(chunker.chunksWritten) chunk(s) written)")
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .audio else { return }
    framesSeen += 1
    guard let decoded = SystemAudioCapture.decode(sampleBuffer) else { return }
    if converter == nil || abs((converter?.inputRate ?? 0) - decoded.sampleRate) > 1 {
      converter = Pcm16Converter(inputRate: decoded.sampleRate)
    }
    guard var conv = converter else { return }
    let pcm = conv.convert(decoded.samples)
    converter = conv
    chunker.append(pcm)
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    log("audio capture: system audio stopped — \(error.localizedDescription)")
    isRunning = false
  }

  struct DecodedAudio {
    let samples: [Float]
    let sampleRate: Double
  }

  static func decode(_ sampleBuffer: CMSampleBuffer) -> DecodedAudio? {
    guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
          let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(format) else { return nil }
    let asbd = asbdPtr.pointee
    let sampleRate = asbd.mSampleRate
    let channels = max(1, Int(asbd.mChannelsPerFrame))
    guard sampleRate > 0, channels > 0 else { return nil }
    let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
    guard frameCount > 0 else { return nil }

    let abl = AudioBufferList.allocate(maximumBuffers: channels)
    defer { free(abl.unsafeMutablePointer) }
    var blockBuffer: CMBlockBuffer?
    let ablSize = MemoryLayout<AudioBufferList>.size + (channels - 1) * MemoryLayout<AudioBuffer>.size
    let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sampleBuffer,
      bufferListSizeNeededOut: nil,
      bufferListOut: abl.unsafeMutablePointer,
      bufferListSize: ablSize,
      blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil,
      flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
      blockBufferOut: &blockBuffer
    )
    guard status == noErr else { return nil }

    let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
    let bytesPerSample = max(1, Int(asbd.mBitsPerChannel) / 8)

    func read(_ raw: UnsafeRawPointer, _ index: Int) -> Float {
      if isFloat {
        return raw.assumingMemoryBound(to: Float32.self)[index]
      }
      if bytesPerSample == 2 {
        return Float(raw.assumingMemoryBound(to: Int16.self)[index]) / 32768
      }
      if bytesPerSample == 4 {
        return Float(raw.assumingMemoryBound(to: Int32.self)[index]) / 2_147_483_648
      }
      return 0
    }

    var out = [Float](repeating: 0, count: frameCount)
    let buffers = abl
    if isNonInterleaved {
      for (channel, buffer) in buffers.enumerated() where channel < channels {
        guard let raw = buffer.mData else { continue }
        let available = Int(buffer.mDataByteSize) / bytesPerSample
        let count = min(frameCount, available)
        for i in 0..<count { out[i] += read(raw, i) / Float(channels) }
      }
    } else if let first = buffers.first, let raw = first.mData {
      let stride = max(1, Int(first.mNumberChannels))
      let available = Int(first.mDataByteSize) / (bytesPerSample * stride)
      let count = min(frameCount, available)
      for i in 0..<count {
        var sum: Float = 0
        for c in 0..<min(channels, stride) { sum += read(raw, i * stride + c) }
        out[i] = sum / Float(min(channels, stride))
      }
    }
    return DecodedAudio(samples: out, sampleRate: sampleRate)
  }
}

final class AudioCaptureController {
  let root: URL
  private let log: (String) -> Void
  let spool: AudioSpool
  private var mic: MicCapture?
  private var system: SystemAudioCapture?
  private(set) var isRunning = false
  var onLevel: ((Double) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    self.spool = AudioSpool(directory: LevelController.audioDir(root: root).appendingPathComponent("spool", isDirectory: true))
  }

  var spoolDir: URL { spool.dir }

  func announce() {
    spool.writeManifest(AudioSpoolContract.sources)
  }

  func start() {
    guard !isRunning else { return }
    isRunning = true
    spool.writeManifest(AudioSpoolContract.sources)
    let m = MicCapture(spool: spool, log: log)
    mic = m
    m.onLevel = onLevel
    m.start()
    let s = SystemAudioCapture(spool: spool, log: log)
    system = s
    s.start()
    log("audio capture: listening on mic + system → \(spool.dir.path)")
  }

  func stop() {
    guard isRunning else { return }
    isRunning = false
    mic?.stop()
    mic = nil
    system?.stop()
    system = nil
    log("audio capture: idle (muted)")
  }

  func statusLine() -> String {
    let manifest = spool.readManifest()
    let sources = manifest?.sources.map { "\($0.id) (\($0.kind))" }.joined(separator: " · ") ?? "(no manifest)"
    let counts = AudioSpoolContract.sources.map { "\($0.id)=\(spool.chunkCount(sourceId: $0.id))" }.joined(separator: " · ")
    return "capture: \(sources) — chunks \(counts) under \(spool.dir.path)"
  }
}

enum AudioCaptureCLI {
  static func run(_ args: [String]) -> Int32? {
    if args.contains("--capture") {
      let root = SkysuitPaths.root()
      let controller = AudioCaptureController(root: root)
      print(controller.statusLine())
      return 0
    }
    if let index = args.firstIndex(of: "--capture-selftest") {
      let seconds = (index + 1 < args.count ? Double(args[index + 1]) : nil) ?? 3
      let root = SkysuitPaths.root()
      let controller = AudioCaptureController(root: root)
      controller.announce()
      let mic = MicCapture(spool: controller.spool) { line in
        print(line)
        fflush(stdout)
      }
      mic.start()
      RunLoop.main.run(until: Date().addingTimeInterval(max(0.5, seconds)))
      mic.stop()
      print("capture-selftest: \(mic.chunksWritten) chunk(s) in \(seconds)s → \(controller.spool.dir.path)")
      return mic.chunksWritten > 0 ? 0 : 1
    }
    if let index = args.firstIndex(of: "--capture-replay") {
      let file = index + 1 < args.count ? args[index + 1] : ""
      guard !file.isEmpty else {
        print("capture-replay: needs an audio file")
        return 2
      }
      let root = SkysuitPaths.root()
      let controller = AudioCaptureController(root: root)
      controller.announce()
      do {
        let count = try replay(file: file, spool: controller.spool)
        print("capture-replay: \(count) chunk(s) from \(file) → \(controller.spool.dir.path)")
        return count > 0 ? 0 : 1
      } catch {
        print("capture-replay: \(error.localizedDescription)")
        return 1
      }
    }
    return nil
  }

  static func replay(file: String, spool: AudioSpool, chunkSamples: Int = AudioSpoolContract.chunkSamples) throws -> Int {
    let url = URL(fileURLWithPath: file)
    let audioFile = try AVAudioFile(forReading: url)
    let format = audioFile.processingFormat
    let length = AVAudioFrameCount(audioFile.length)
    guard length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else { return 0 }
    try audioFile.read(into: buffer)
    let mono = AudioBufferMath.monoFloats(from: buffer)
    guard !mono.isEmpty else { return 0 }
    var converter = Pcm16Converter(inputRate: format.sampleRate)
    let pcm = converter.convert(mono)
    let chunker = SpoolChunker(spool: spool, sourceId: AudioSpoolContract.micSource.id, chunkSamples: chunkSamples)
    chunker.append(pcm)
    chunker.flush()
    return chunker.chunksWritten
  }
}
