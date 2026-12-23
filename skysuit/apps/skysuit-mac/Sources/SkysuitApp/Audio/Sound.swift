import AppKit
import Foundation

enum SuitCue: CaseIterable {
  case startup
  case listening
  case muted
  case agentBusy
  case agentDone
}

enum SuitSound {
  struct Tone: Equatable {
    let hz: Double
    let ms: Int
  }

  static let sampleRate = 44_100

  static func tones(for cue: SuitCue) -> [Tone] {
    switch cue {
    case .startup:
      return [Tone(hz: 523.25, ms: 110), Tone(hz: 659.25, ms: 110), Tone(hz: 783.99, ms: 170)]
    case .listening:
      return [Tone(hz: 659.25, ms: 55), Tone(hz: 987.77, ms: 85)]
    case .muted:
      return [Tone(hz: 659.25, ms: 55), Tone(hz: 440.0, ms: 85)]
    case .agentBusy:
      return [Tone(hz: 880.0, ms: 70)]
    case .agentDone:
      return [Tone(hz: 587.33, ms: 80)]
    }
  }

  static func duration(_ cue: SuitCue) -> TimeInterval {
    Double(tones(for: cue).reduce(0) { $0 + $1.ms }) / 1000.0
  }

  static func wavData(for cue: SuitCue) -> Data {
    var samples: [Int16] = []
    for tone in tones(for: cue) {
      let count = max(1, Int(Double(sampleRate) * Double(tone.ms) / 1000.0))
      let seconds = Double(tone.ms) / 1000.0
      let attack = min(0.006, seconds / 4)
      let release = min(0.018, seconds / 3)
      for i in 0..<count {
        let t = Double(i) / Double(sampleRate)
        let x = 2.0 * Double.pi * tone.hz * t
        let wave = sin(x) + 0.25 * sin(2 * x) + 0.08 * sin(3 * x)
        let env: Double =
          t < attack ? t / attack : t > seconds - release ? max(0, (seconds - t) / release) : 1
        let v = wave * env * 0.22
        samples.append(Int16(max(-1, min(1, v)) * 32_767))
      }
    }
    let dataSize = samples.count * 2
    var data = Data()
    func append(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
    func u32(_ value: UInt32) {
      data.append(UInt8(value & 0xff))
      data.append(UInt8((value >> 8) & 0xff))
      data.append(UInt8((value >> 16) & 0xff))
      data.append(UInt8((value >> 24) & 0xff))
    }
    func u16(_ value: UInt16) {
      data.append(UInt8(value & 0xff))
      data.append(UInt8((value >> 8) & 0xff))
    }
    append("RIFF")
    u32(UInt32(36 + dataSize))
    append("WAVE")
    append("fmt ")
    u32(16)
    u16(1)
    u16(1)
    u32(UInt32(sampleRate))
    u32(UInt32(sampleRate * 2))
    u16(2)
    u16(16)
    append("data")
    u32(UInt32(dataSize))
    for sample in samples {
      let bits = UInt16(bitPattern: sample)
      data.append(UInt8(bits & 0xff))
      data.append(UInt8((bits >> 8) & 0xff))
    }
    return data
  }

  private static var live: [NSSound] = []

  @discardableResult
  static func play(_ cue: SuitCue) -> Bool {
    guard let sound = NSSound(data: wavData(for: cue)) else { return false }
    live.append(sound)
    let played = sound.play()
    DispatchQueue.main.asyncAfter(deadline: .now() + duration(cue) + 0.5) {
      live.removeAll { !$0.isPlaying }
    }
    return played
  }
}

enum AgentCue {
  static func isBusy(_ state: String?) -> Bool {
    state == "thinking" || state == "acting"
  }

  static func cue(previous: String?, next: String?) -> SuitCue? {
    let was = isBusy(previous)
    let now = isBusy(next)
    if now && !was { return .agentBusy }
    if was && !now { return .agentDone }
    return nil
  }
}
