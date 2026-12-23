import AppKit

/// A gesture on the avatar face — a click with a number of fingers on the trackpad
/// (1…16, counted from the touch events of the click itself), or a click with a modifier
/// held (⌃ / ⌘ / ⇧). the finger-count binding is the user's to configure.
enum AvatarClickGesture: Hashable {
  case fingers(Int)
  case control
  case command
  case shift

  /// The most fingers a binding can name (the config file takes any count up to this).
  static let maxFingers = 16

  /// The rows Settings → Avatar lists: finger counts 1–5, then the modifier clicks.
  static let listed: [AvatarClickGesture] =
    (1...5).map { AvatarClickGesture.fingers($0) } + [.control, .command, .shift]

  /// The key in avatar-clicks.json: "finger1" … "fingerN", "control", "command", "shift".
  var rawValue: String {
    switch self {
    case .fingers(let n): return "finger\(n)"
    case .control: return "control"
    case .command: return "command"
    case .shift: return "shift"
    }
  }

  var title: String {
    switch self {
    case .fingers(let n): return "\(n)-finger click"
    case .control: return "⌃ Click"
    case .command: return "⌘ Click"
    case .shift: return "⇧ Click"
    }
  }

  var fingerCount: Int? {
    if case .fingers(let n) = self { return n }
    return nil
  }

  /// A stored key → gesture. Older files named the 1-finger click "click" and the 2-finger
  /// (secondary) click "rightClick" — they still load, as finger 1 and finger 2.
  static func key(_ raw: String) -> AvatarClickGesture? {
    switch raw {
    case "control": return .control
    case "command": return .command
    case "shift": return .shift
    case "click": return .fingers(1)
    case "rightClick": return .fingers(2)
    default:
      guard raw.hasPrefix("finger"), let n = Int(raw.dropFirst("finger".count)),
        n >= 1, n <= maxFingers
      else { return nil }
      return .fingers(n)
    }
  }

  /// A held modifier wins over the finger count (⌃ > ⌘ > ⇧), as it always has.
  static func modifierGesture(for flags: NSEvent.ModifierFlags) -> AvatarClickGesture? {
    if flags.contains(.control) { return .control }
    if flags.contains(.command) { return .command }
    if flags.contains(.shift) { return .shift }
    return nil
  }

  /// The gesture a click resolves to: a held modifier first, else the finger count.
  static func gesture(
    fingers: Int, flags: NSEvent.ModifierFlags = []
  ) -> AvatarClickGesture {
    if let modifier = modifierGesture(for: flags) { return modifier }
    return .fingers(max(1, min(maxFingers, fingers)))
  }

  /// For callers that only carry the event's flags: a plain click is 1 finger.
  static func gesture(for flags: NSEvent.ModifierFlags) -> AvatarClickGesture {
    gesture(fingers: 1, flags: flags)
  }
}

enum AvatarClickAction: String, CaseIterable {
  case toggleHearing
  case toggleMute
  case toggleHud
  case typeMessage
  case openChat
  case openSettings
  case stopAgent
  case none

  var title: String {
    switch self {
    case .toggleHearing: return "Turn hearing / webcam on / off"
    case .toggleMute: return "Mute / unmute (listen on/off)"
    case .toggleHud: return "Show / hide HUD (clean view)"
    case .typeMessage: return "Type a message to the agent…"
    case .openChat: return "Open Chat"
    case .openSettings: return "Open Settings"
    case .stopAgent: return "Stop the agent"
    case .none: return "Nothing"
    }
  }
}

enum AvatarClickBindings {
  static let fileName = "avatar-clicks.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func defaults() -> [AvatarClickGesture: AvatarClickAction] {
    var map: [AvatarClickGesture: AvatarClickAction] = [:]
    map[.fingers(1)] = .toggleMute
    map[.fingers(2)] = .toggleHud
    map[.fingers(3)] = .none
    map[.fingers(4)] = .none
    map[.fingers(5)] = .none
    map[.control] = .typeMessage
    map[.command] = .openChat
    map[.shift] = .none
    return map
  }

  static func load(in dir: URL) -> [AvatarClickGesture: AvatarClickAction] {
    var map = defaults()
    guard let data = try? Data(contentsOf: path(in: dir)),
      let saved = try? JSONDecoder().decode([String: String].self, from: data)
    else { return map }
    // The legacy keys first — a file carrying both "click" and "finger1" keeps "finger1".
    let ordered = saved.keys.sorted { a, b in
      let aLegacy = a == "click" || a == "rightClick"
      let bLegacy = b == "click" || b == "rightClick"
      if aLegacy != bLegacy { return aLegacy }
      return a < b
    }
    for raw in ordered {
      guard let gesture = AvatarClickGesture.key(raw),
        let action = action(rawValue: saved[raw] ?? "")
      else { continue }
      map[gesture] = action
    }
    return map
  }

  /// Older builds saved the one-way "Turn hearing / webcam on" action as `hearingOn`;
  /// it is the same gesture now — a toggle — so a saved config keeps choosing it.
  private static let legacyRawValues: [String: AvatarClickAction] = ["hearingOn": .toggleHearing]

  static func action(rawValue raw: String) -> AvatarClickAction? {
    AvatarClickAction(rawValue: raw) ?? legacyRawValues[raw]
  }

  static func action(for gesture: AvatarClickGesture, in dir: URL) -> AvatarClickAction {
    load(in: dir)[gesture] ?? defaults()[gesture] ?? .none
  }

  /// Every key the file carries: the listed rows plus any higher finger count (up to 16)
  /// the map already holds — 16 fingers xD.
  static func keys(for map: [AvatarClickGesture: AvatarClickAction]) -> [AvatarClickGesture] {
    var out = AvatarClickGesture.listed
    for gesture in map.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
      if let n = gesture.fingerCount, n > 5, n <= AvatarClickGesture.maxFingers,
        !out.contains(gesture)
      {
        out.append(gesture)
      }
    }
    return out
  }

  @discardableResult
  static func save(_ map: [AvatarClickGesture: AvatarClickAction], in dir: URL) -> Bool {
    var out: [String: String] = [:]
    for gesture in keys(for: map) {
      let action = map[gesture] ?? defaults()[gesture] ?? .none
      out[gesture.rawValue] = action.rawValue
    }
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let data = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
      try data.write(to: path(in: dir), options: .atomic)
      return true
    } catch {
      return false
    }
  }
}
