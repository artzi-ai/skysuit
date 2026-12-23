import Foundation

enum SkinMenuBarIcon: String, CaseIterable, Equatable {
  case skin
  case wings

  var id: String { rawValue }

  var title: String {
    switch self {
    case .skin: return "Skin icon"
    case .wings: return "App wings icon"
    }
  }

  var detail: String {
    switch self {
    case .skin: return "The active skin's own glyph (HAL's red eye, the notch wings…)."
    case .wings: return "The Skysuit app's wings mark."
    }
  }
}

enum SkinMenuBarIconStore {
  static let fileName = "menubar-icon.json"
  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func load(in dir: URL) -> SkinMenuBarIcon {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let raw = obj["icon"] as? String,
      let value = SkinMenuBarIcon(rawValue: raw)
    else { return .skin }
    return value
  }

  @discardableResult
  static func save(_ value: SkinMenuBarIcon, in dir: URL) -> Bool {
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let data = try JSONSerialization.data(
        withJSONObject: ["icon": value.rawValue], options: [.prettyPrinted, .sortedKeys])
      try data.write(to: path(in: dir), options: .atomic)
      return true
    } catch {
      return false
    }
  }
}
