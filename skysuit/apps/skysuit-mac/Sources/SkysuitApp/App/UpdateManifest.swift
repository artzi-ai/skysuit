import Foundation

/// The over-the-air update manifest served beside the DMG at
/// `https://skysuit.artzi.ai/media/app/latest.json` (written by the publish step —
/// skysuit-web `content/media/app/latest.json`):
///
///   { "version": "0.2.33", "build": 288, "dmg": "/media/app/Skysuit-0.2.33.dmg",
///     "sha256": "<64 hex>", "size": 102400000, "publishedAt": "2026-12-26T…Z",
///     "notes": "one line" }
///
/// The comparison is on `build` (the monotonic CFBundleVersion integer), never on
/// the version string — 0.2.31 (286) → 0.2.32 (287) is the only order that holds.
struct UpdateManifest: Codable, Equatable {
  let version: String
  let build: Int
  /// A path on skysuit.artzi.ai (`/media/app/Skysuit-0.2.33.dmg`) or an absolute URL.
  let dmg: String
  /// Lowercase hex sha256 of the DMG file.
  let sha256: String
  let size: Int?
  let publishedAt: String?
  let notes: String?

  static let defaultBase = "https://skysuit.artzi.ai"

  /// "0.2.33 (288)" — the same shape BuildInfo.display() prints.
  var display: String { "\(version) (\(build))" }

  func dmgURL(base: String = UpdateManifest.defaultBase) -> URL? {
    if dmg.hasPrefix("https://") || dmg.hasPrefix("http://") { return URL(string: dmg) }
    let path = dmg.hasPrefix("/") ? dmg : "/" + dmg
    return URL(string: base + path)
  }
}

enum UpdateManifestError: Error, CustomStringConvertible, Equatable {
  case badJSON(String)
  case invalid(String)

  var description: String {
    switch self {
    case .badJSON(let detail): return "the update manifest is not valid JSON (\(detail))"
    case .invalid(let why): return "the update manifest is invalid — \(why)"
    }
  }
}

enum UpdateCheck {
  static let defaultManifestURL = URL(string: "https://skysuit.artzi.ai/media/app/latest.json")!

  /// The manifest URL: `SKYSUIT_UPDATE_URL` overrides (tests / a staging check),
  /// else the prod URL.
  static func manifestURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    if let raw = environment["SKYSUIT_UPDATE_URL"], !raw.isEmpty, let url = URL(string: raw) { return url }
    return defaultManifestURL
  }

  /// Parse and validate a manifest body. Throws `UpdateManifestError` naming the
  /// field that is wrong — a malformed manifest never looks like "up to date".
  static func parse(_ data: Data) throws -> UpdateManifest {
    let manifest: UpdateManifest
    do {
      manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
    } catch {
      throw UpdateManifestError.badJSON("\(error)")
    }
    guard !manifest.version.trimmingCharacters(in: .whitespaces).isEmpty else {
      throw UpdateManifestError.invalid("version is empty")
    }
    guard manifest.build > 0 else {
      throw UpdateManifestError.invalid("build must be a positive integer")
    }
    let sha = manifest.sha256.lowercased()
    guard sha.count == 64, sha.allSatisfy({ $0.isHexDigit }) else {
      throw UpdateManifestError.invalid("sha256 must be 64 hex characters")
    }
    guard manifest.dmgURL() != nil else {
      throw UpdateManifestError.invalid("dmg is not a usable path or URL")
    }
    return manifest
  }

  /// Newer when the manifest's build is a higher number than ours.
  static func isNewer(_ manifest: UpdateManifest, thanBuild current: String) -> Bool {
    guard let mine = Int(current.trimmingCharacters(in: .whitespaces)) else { return false }
    return manifest.build > mine
  }
}
