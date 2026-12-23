import Foundation

/// THE HUD ELEMENT A WORKBAR TOGGLE CONTROLS.
///
/// A workbar toggle has TWO gestures:
///   - a SINGLE CLICK flips its switch (mic / webcam / vision on or off);
///   - a TWO-FINGER TAP (a trackpad secondary click — AppKit's `rightMouseDown`)
///     shows/hides the on-screen HUD element the toggle reports on, WITHOUT touching
///     the switch: vision → "What the agent sees", webcam → the webcam PiP.
///
/// An item with no HUD element of its own (mic, speaking, computer use, the buttons)
/// answers nil — a right-click on computer use keeps its Mouse/Keyboard dropdown.
enum WorkbarHud: String, Equatable, CaseIterable {
  case agentView
  case webcam

  static func target(for action: String) -> WorkbarHud? {
    switch action {
    case "vision": return .agentView
    case "webcam": return .webcam
    default: return nil
    }
  }
}
