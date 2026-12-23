import Foundation

/// THE COMPUTER-USE GATE: the agent's pointer and
/// keyboard are two switches the workbar (and the wire) can turn off.
///
/// The state lives beside the other consent files: `<data>/computer-use.json`
///   { "mouse": true, "keyboard": true, "at": "…" }
///
///   mouse     the pointer: `act` click · move · drag (screen-mac pointer input)
///   keyboard  the keys:    `act` key · type (screen-mac keyboard input)
///
/// The wire's `act` refuses by name when the needed half is off. Window placement
/// (`act place` — the accessibility API) is neither pointer nor keyboard and is
/// not gated here.
struct ComputerUseState: Codable, Equatable {
  let mouse: Bool
  let keyboard: Bool
  let at: String?

  static let fileName = "computer-use.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func read(in dir: URL) -> ComputerUseState? {
    guard let data = try? Data(contentsOf: path(in: dir)) else { return nil }
    return try? JSONDecoder().decode(ComputerUseState.self, from: data)
  }

  @discardableResult
  static func write(in dir: URL, mouse: Bool, keyboard: Bool, now: Date = Date())
    -> ComputerUseState
  {
    let state = ComputerUseState(
      mouse: mouse, keyboard: keyboard, at: ISO8601DateFormatter().string(from: now))
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = try? JSONEncoder().encode(state) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
    return state
  }
}

/// The live computer-use switches, loaded from `ComputerUseState` at launch and
/// flipped from the workbar (or the wire).
final class ComputerUseGate {
  static let shared = ComputerUseGate()

  private(set) var mouse = true
  private(set) var keyboard = true

  private var listeners: [() -> Void] = []

  var all: Bool { mouse && keyboard }
  var any: Bool { mouse || keyboard }

  func set(mouse: Bool, keyboard: Bool) {
    guard mouse != self.mouse || keyboard != self.keyboard else { return }
    self.mouse = mouse
    self.keyboard = keyboard
    for listener in listeners { listener() }
  }

  func onChange(_ listener: @escaping () -> Void) { listeners.append(listener) }
}

/// The named refusal a gated `act` kind gets when its half of computer use is off
/// (nil = allowed). Pure, so the gate's policy is testable without the wire.
enum ComputerUseRefusal {
  static func refusal(kind: String, mouse: Bool, keyboard: Bool) -> String? {
    switch kind {
    case "click", "move", "scroll", "drag":
      if mouse { return nil }
      return "computer use is off — the mouse is disabled (workbar → computer use → Mouse)"
    case "key", "type":
      if keyboard { return nil }
      return "computer use is off — the keyboard is disabled (workbar → computer use → Keyboard)"
    default:
      return nil
    }
  }
}
