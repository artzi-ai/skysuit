import Foundation

final class MuteState {
  static let shared = MuteState()

  private(set) var isMuted: Bool = true
  private var listeners: [() -> Void] = []

  var isListening: Bool { !isMuted }

  func set(_ muted: Bool) {
    guard muted != isMuted else { return }
    isMuted = muted
    for listener in listeners { listener() }
  }

  func restore(_ muted: Bool) {
    isMuted = muted
  }

  func toggle() { set(!isMuted) }

  func onChange(_ listener: @escaping () -> Void) {
    listeners.append(listener)
    listener()
  }
}
