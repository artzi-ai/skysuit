import Foundation

/// THE MIC PREFERENCE: the mic's own
/// preferred on/off, held beside the webcam and vision preferences. It is NOT
/// the master: the active-listening master is `MuteState` / `mute.json`; the
/// mic captures only while the master is ON and this preference is ON.
/// Persisted beside the other switches: `<data>/mic.json`
///   { "enabled": true, "at": "…" }
struct MicToggleState: Codable, Equatable {
  let enabled: Bool
  let at: String?

  static let fileName = "mic.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> MicToggleState? {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return nil }
    return try? JSONDecoder().decode(MicToggleState.self, from: data)
  }

  @discardableResult
  static func write(in dir: URL, enabled: Bool, now: Date = Date()) -> MicToggleState {
    let state = MicToggleState(enabled: enabled, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
    return state
  }
}

/// THE MIC GATE: the preference (`enabled`) AND the active-listening master
/// (`listening`) — capture runs only when BOTH are on. Mirrors WebcamGate /
/// VisionGate so the three senses share one shape: `active` is the truth.
final class MicGate {
  static let shared = MicGate()

  private(set) var enabled = true
  private(set) var listening = true

  var active: Bool { listening && enabled }

  private var listeners: [() -> Void] = []

  func setEnabled(_ enabled: Bool) {
    guard enabled != self.enabled else { return }
    self.enabled = enabled
    fire()
  }

  func setListening(_ listening: Bool) {
    guard listening != self.listening else { return }
    self.listening = listening
    fire()
  }

  func onChange(_ listener: @escaping () -> Void) {
    listeners.append(listener)
    listener()
  }

  private func fire() {
    for listener in listeners { listener() }
  }
}
