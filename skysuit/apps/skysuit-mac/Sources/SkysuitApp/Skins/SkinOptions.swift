import Foundation

enum SkinOptionAction: String, CaseIterable, Equatable {
  case resetAvatarPosition

  var id: String { rawValue }

  var title: String {
    switch self {
    case .resetAvatarPosition: return "Reset avatar position"
    }
  }

  var detail: String {
    switch self {
    case .resetAvatarPosition:
      return "Move the avatar back to its default place under the notch."
    }
  }
}

enum SkinOptionChoice: String, CaseIterable, Equatable {
  case menuBarIcon

  var id: String { rawValue }

  var title: String {
    switch self {
    case .menuBarIcon: return "Menu bar icon"
    }
  }

  var detail: String {
    switch self {
    case .menuBarIcon:
      return "Use the active skin's own icon in the menu bar, or the Skysuit app wings icon."
    }
  }
}

enum SkinOptions {
  static let choices: [SkinOptionChoice] = SkinOptionChoice.allCases

  static func isNotched(_ skin: SkinManifest?) -> Bool {
    guard let width = skin?.slot?.width else { return false }
    if case .notch = width { return true }
    return false
  }

  static func actions(for skin: SkinManifest?) -> [SkinOptionAction] {
    isNotched(skin) ? [.resetAvatarPosition] : []
  }

  static func actions(for skins: [SkinManifest]) -> [SkinOptionAction] {
    var out: [SkinOptionAction] = []
    for skin in skins {
      for action in actions(for: skin) where !out.contains(action) {
        out.append(action)
      }
    }
    return out
  }
}
