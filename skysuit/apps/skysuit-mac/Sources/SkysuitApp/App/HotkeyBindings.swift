import AppKit
import Carbon.HIToolbox

struct HotkeyBinding: Codable, Equatable {
  let action: String
  var keyCode: UInt32
  var modifiers: UInt32
  var label: String
}

enum HotkeyAction {
  static let mute = "mute"
  static let clean = "clean"
  static let avatar = "avatar"
  static let disable = "disable"
  static let all = [mute, clean, avatar, disable]

  static func title(_ action: String) -> String {
    switch action {
    case mute: return "mute / unmute"
    case clean: return "clean view — hide all but the avatar"
    case avatar: return "show / hide avatar"
    case disable: return "disable skysuit — everything off"
    default: return action
    }
  }

  static func statusVerb(_ action: String) -> String {
    switch action {
    case mute: return "toggles mute"
    case clean: return "hides all but the avatar"
    case avatar: return "shows/hides the avatar"
    case disable: return "disables all of skysuit"
    default: return action
    }
  }

  static func chordId(_ action: String) -> UInt32? {
    switch action {
    case mute: return 1
    case clean: return 2
    case avatar: return 3
    case disable: return 4
    default: return nil
    }
  }

  static func action(forChordId id: UInt32) -> String? {
    all.first { chordId($0) == id }
  }
}

enum HotkeyChordParser {
  static func keyName(for keyCode: UInt32) -> String? { keyNames[Int(keyCode)] }

  static func modifierGlyphs(_ modifiers: UInt32) -> String {
    var s = ""
    if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
    if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
    if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
    if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
    return s
  }

  static func label(modifiers: UInt32, keyCode: UInt32) -> String? {
    guard let key = keyName(for: keyCode) else { return nil }
    return modifierGlyphs(modifiers) + key
  }

  static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
    var m: UInt32 = 0
    if flags.contains(.command) { m |= UInt32(cmdKey) }
    if flags.contains(.option) { m |= UInt32(optionKey) }
    if flags.contains(.control) { m |= UInt32(controlKey) }
    if flags.contains(.shift) { m |= UInt32(shiftKey) }
    return m
  }

  static func binding(action: String, keyCode: UInt32, modifiers: UInt32) -> HotkeyBinding? {
    let strong = UInt32(cmdKey) | UInt32(optionKey) | UInt32(controlKey)
    guard modifiers & strong != 0 else { return nil }
    guard let label = label(modifiers: modifiers, keyCode: keyCode) else { return nil }
    return HotkeyBinding(action: action, keyCode: keyCode, modifiers: modifiers, label: label)
  }

  static func keyCode(forCharacter ch: String) -> UInt32? {
    let up = ch.uppercased()
    for (code, name) in keyNames where name == up || name == ch {
      return UInt32(code)
    }
    return nil
  }

  private static let keyNames: [Int: String] = [
    Int(kVK_ANSI_A): "A", Int(kVK_ANSI_B): "B", Int(kVK_ANSI_C): "C", Int(kVK_ANSI_D): "D",
    Int(kVK_ANSI_E): "E", Int(kVK_ANSI_F): "F", Int(kVK_ANSI_G): "G", Int(kVK_ANSI_H): "H",
    Int(kVK_ANSI_I): "I", Int(kVK_ANSI_J): "J", Int(kVK_ANSI_K): "K", Int(kVK_ANSI_L): "L",
    Int(kVK_ANSI_M): "M", Int(kVK_ANSI_N): "N", Int(kVK_ANSI_O): "O", Int(kVK_ANSI_P): "P",
    Int(kVK_ANSI_Q): "Q", Int(kVK_ANSI_R): "R", Int(kVK_ANSI_S): "S", Int(kVK_ANSI_T): "T",
    Int(kVK_ANSI_U): "U", Int(kVK_ANSI_V): "V", Int(kVK_ANSI_W): "W", Int(kVK_ANSI_X): "X",
    Int(kVK_ANSI_Y): "Y", Int(kVK_ANSI_Z): "Z",
    Int(kVK_ANSI_0): "0", Int(kVK_ANSI_1): "1", Int(kVK_ANSI_2): "2", Int(kVK_ANSI_3): "3",
    Int(kVK_ANSI_4): "4", Int(kVK_ANSI_5): "5", Int(kVK_ANSI_6): "6", Int(kVK_ANSI_7): "7",
    Int(kVK_ANSI_8): "8", Int(kVK_ANSI_9): "9",
    Int(kVK_ANSI_Minus): "-", Int(kVK_ANSI_Equal): "=", Int(kVK_ANSI_LeftBracket): "[",
    Int(kVK_ANSI_RightBracket): "]", Int(kVK_ANSI_Backslash): "\\", Int(kVK_ANSI_Semicolon): ";",
    Int(kVK_ANSI_Quote): "'", Int(kVK_ANSI_Comma): ",", Int(kVK_ANSI_Period): ".",
    Int(kVK_ANSI_Slash): "/", Int(kVK_ANSI_Grave): "`",
    Int(kVK_Space): "SPACE", Int(kVK_Tab): "⇥", Int(kVK_Return): "↩", Int(kVK_Delete): "⌫",
    Int(kVK_ForwardDelete): "⌦", Int(kVK_Home): "↖", Int(kVK_End): "↘", Int(kVK_PageUp): "⇞",
    Int(kVK_PageDown): "⇟", Int(kVK_LeftArrow): "←", Int(kVK_RightArrow): "→",
    Int(kVK_DownArrow): "↓", Int(kVK_UpArrow): "↑",
    Int(kVK_F1): "F1", Int(kVK_F2): "F2", Int(kVK_F3): "F3", Int(kVK_F4): "F4",
    Int(kVK_F5): "F5", Int(kVK_F6): "F6", Int(kVK_F7): "F7", Int(kVK_F8): "F8",
    Int(kVK_F9): "F9", Int(kVK_F10): "F10", Int(kVK_F11): "F11", Int(kVK_F12): "F12",
  ]
}

enum HotkeyBindings {
  static let fileName = "hotkeys.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func defaults() -> [String: HotkeyBinding] {
    var map: [String: HotkeyBinding] = [:]
    map[HotkeyAction.mute] = HotkeyBinding(
      action: HotkeyAction.mute, keyCode: GlobalHotKey.Chord.muteToggle.keyCode,
      modifiers: GlobalHotKey.Chord.muteToggle.modifiers, label: GlobalHotKey.Chord.muteToggle.label)
    map[HotkeyAction.clean] = HotkeyBinding(
      action: HotkeyAction.clean, keyCode: GlobalHotKey.Chord.cleanToggle.keyCode,
      modifiers: GlobalHotKey.Chord.cleanToggle.modifiers, label: GlobalHotKey.Chord.cleanToggle.label)
    map[HotkeyAction.avatar] = HotkeyBinding(
      action: HotkeyAction.avatar, keyCode: GlobalHotKey.Chord.avatarToggle.keyCode,
      modifiers: GlobalHotKey.Chord.avatarToggle.modifiers, label: GlobalHotKey.Chord.avatarToggle.label)
    map[HotkeyAction.disable] = HotkeyBinding(
      action: HotkeyAction.disable, keyCode: GlobalHotKey.Chord.disableToggle.keyCode,
      modifiers: GlobalHotKey.Chord.disableToggle.modifiers, label: GlobalHotKey.Chord.disableToggle.label)
    return map
  }

  static func load(in dir: URL) -> [String: HotkeyBinding] {
    var map = defaults()
    guard let data = try? Data(contentsOf: path(in: dir)),
      let saved = try? JSONDecoder().decode([String: HotkeyBinding].self, from: data)
    else { return map }
    for action in HotkeyAction.all {
      if let b = saved[action],
        let valid = HotkeyChordParser.binding(action: action, keyCode: b.keyCode, modifiers: b.modifiers)
      {
        map[action] = HotkeyBinding(
          action: action, keyCode: valid.keyCode, modifiers: valid.modifiers, label: valid.label)
      }
    }
    return map
  }

  static func save(_ map: [String: HotkeyBinding], in dir: URL) {
    var out: [String: HotkeyBinding] = [:]
    for action in HotkeyAction.all {
      if let b = map[action],
        let valid = HotkeyChordParser.binding(action: action, keyCode: b.keyCode, modifiers: b.modifiers)
      {
        out[action] = HotkeyBinding(
          action: action, keyCode: valid.keyCode, modifiers: valid.modifiers, label: valid.label)
      }
    }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys, .prettyPrinted]
    if let data = try? enc.encode(out) {
      try? data.write(to: path(in: dir), options: .atomic)
    }
  }

  static func conflictingAction(
    in map: [String: HotkeyBinding], keyCode: UInt32, modifiers: UInt32, excluding action: String
  ) -> String? {
    for a in HotkeyAction.all where a != action {
      if let b = map[a], b.keyCode == keyCode, b.modifiers == modifiers { return a }
    }
    return nil
  }
}
