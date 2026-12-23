import Foundation

enum BuildInfo {
  static var version: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.1-dev"
  }

  static var build: String {
    (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "dev"
  }

  static func display(version: String = BuildInfo.version, build: String = BuildInfo.build) -> String {
    "\(version) (build \(build))"
  }

  static func short(version: String = BuildInfo.version, build: String = BuildInfo.build) -> String {
    "v\(version) · \(build)"
  }
}
