import Foundation

/// THE SPEAKING GATE: the agent's
/// VOICE on/off. Off = the agent's spoken lines are muted — the text still lands in
/// the transcript, nothing is read aloud (a replay the wearer clicks still plays).
/// Separate from the mic mute (`mute.json`): the mic mute is the agent LISTENING.
///
/// Persisted beside the other switches: `<data>/speaking.json`
///   { "enabled": true, "at": "…" }
struct SpeakingState: Codable, Equatable {
  let enabled: Bool
  let at: String?

  static let fileName = "speaking.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> SpeakingState? {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return nil }
    return try? JSONDecoder().decode(SpeakingState.self, from: data)
  }

  @discardableResult
  static func write(in dir: URL, enabled: Bool, now: Date = Date()) -> SpeakingState {
    let state = SpeakingState(enabled: enabled, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
    return state
  }
}

/// The live agent-voice switch (default ON).
final class SpeakingGate {
  static let shared = SpeakingGate()

  private(set) var enabled = true

  private var listeners: [() -> Void] = []

  func setEnabled(_ on: Bool) {
    guard on != enabled else { return }
    enabled = on
    for listener in listeners { listener() }
  }

  func onChange(_ listener: @escaping () -> Void) { listeners.append(listener) }
}
