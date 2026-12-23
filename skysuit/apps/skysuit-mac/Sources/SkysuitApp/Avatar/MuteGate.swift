import Foundation

/// THE ACTIVE-LISTENING MASTER GATE. `muted: true` =
/// active listening is OFF: mic, webcam and computer vision all stop, whatever
/// their own preferences say (the preferences are kept). `muted: false` = active
/// listening ON: each sense streams iff its own preference is on (mic.json ·
/// camera/enabled.json · vision.json) and its window is shown. The camera helper,
/// the camera-mac plugin and the link read this same file.
struct MuteGate: Equatable, Codable {
  let muted: Bool
  let at: String

  static let fileName = "mute.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> MuteGate? {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return nil }
    return try? JSONDecoder().decode(MuteGate.self, from: data)
  }

  static func restoredMuted(in dir: URL) -> Bool {
    read(in: dir)?.muted ?? true
  }

  @discardableResult
  static func write(dir: URL, muted: Bool, now: Date = Date()) -> MuteGate {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let gate = MuteGate(muted: muted, at: f.string(from: now))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    if let data = try? enc.encode(gate) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
    return gate
  }
}
