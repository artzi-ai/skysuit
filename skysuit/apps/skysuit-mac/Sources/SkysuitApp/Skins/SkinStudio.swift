import Foundation

/// The Skins studio's model: edit a skin folder's
/// name/description/author/version, per-state preview inputs, export it as a `.skysuit`
/// package (auto patch bump) and hand a Submit request to the in-app agent.
///
/// The UI (Settings → Skins → Skins studio…) reads a `SkinStudioDraft`, saves it back into
/// the folder's `skin.json`, and calls `export` — the Swift twin of the TS `packSkinDir`.
enum SkinStudio {
  /// The four states a skin draws; extras declared by a skin follow in file order.
  static let canonicalStates = ["idle", "listening", "thinking", "acting"]

  struct Draft: Equatable {
    var dir: URL
    var id: String
    var name: String
    var description: String
    /// lives in skin.json's `author` key (the app ignores it; the package manifest carries it)
    var author: String
    var version: String
    /// the states this skin declares, canonical four first
    var states: [String]
    var palette: [String: String]
    /// face artwork (relative file names inside the folder), if the skin has a face block
    var faceImage: String?
    var faceStates: [String: String]
  }

  struct ExportResult: Equatable {
    var url: URL
    var manifest: SkysuitPackageManifest
    var bytes: Int
  }

  enum StudioError: Error, LocalizedError, Equatable {
    case invalid(String)
    var errorDescription: String? {
      switch self {
      case .invalid(let message): return message
      }
    }
  }

  // MARK: - read / save

  /// Read a skin folder into an editable draft. Throws when the folder has no valid skin.json.
  static func draft(from dir: URL) throws -> Draft {
    let file = dir.appendingPathComponent("skin.json")
    guard FileManager.default.fileExists(atPath: file.path) else {
      throw StudioError.invalid("\(dir.path): no skin.json")
    }
    let data = try Data(contentsOf: file)
    guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw StudioError.invalid("\(file.path): not a JSON object")
    }
    let skin: SkinManifest
    do {
      skin = try JSONDecoder().decode(SkinManifest.self, from: data)
    } catch {
      throw StudioError.invalid("\(file.path): \(error.localizedDescription)")
    }
    let declared = (raw["states"] as? [String: Any]).map { Array($0.keys) } ?? []
    var states = canonicalStates.filter { declared.contains($0) }
    for s in declared.sorted() where !states.contains(s) { states.append(s) }
    var faceImage: String? = nil
    var faceStates: [String: String] = [:]
    if let face = raw["face"] as? [String: Any] {
      faceImage = face["image"] as? String
      if let map = face["states"] as? [String: Any] {
        for (k, v) in map { if let p = v as? String { faceStates[k] = p } }
      }
    }
    return Draft(
      dir: dir,
      id: skin.id,
      name: skin.name,
      description: skin.description ?? "",
      author: (raw["author"] as? String) ?? "",
      version: skin.version,
      states: states,
      palette: skin.palette,
      faceImage: faceImage,
      faceStates: faceStates)
  }

  /// Write the draft's id, name, description, author and version back into the folder's
  /// skin.json, leaving every other key as it was. Returns the freshly-read draft.
  @discardableResult
  static func save(_ draft: Draft) throws -> Draft {
    let file = draft.dir.appendingPathComponent("skin.json")
    guard FileManager.default.fileExists(atPath: file.path) else {
      throw StudioError.invalid("\(file.path): no skin.json")
    }
    let data = try Data(contentsOf: file)
    guard var raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw StudioError.invalid("\(file.path): not a JSON object")
    }
    let id = draft.id.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
    let version = draft.version.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty else { throw StudioError.invalid("skin id cannot be empty") }
    guard !name.isEmpty else { throw StudioError.invalid("skin name cannot be empty") }
    guard !version.isEmpty else { throw StudioError.invalid("skin version cannot be empty") }
    raw["id"] = id
    raw["name"] = name
    raw["version"] = version
    let description = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
    if description.isEmpty { raw.removeValue(forKey: "description") } else { raw["description"] = description }
    let author = draft.author.trimmingCharacters(in: .whitespacesAndNewlines)
    if author.isEmpty { raw.removeValue(forKey: "author") } else { raw["author"] = author }
    let out = try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
    try out.write(to: file, options: .atomic)
    return try self.draft(from: draft.dir)
  }

  // MARK: - export

  /// Engine version a package is built for: the app's own version (`version.txt` → X.Y.Z).
  static func engineVersion(root: URL) -> String {
    let candidates = [
      root.appendingPathComponent("skysuit/apps/skysuit-mac/version.txt"),
      root.appendingPathComponent("apps/skysuit-mac/version.txt"),
    ]
    for url in candidates {
      guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
      let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if SkinPackage.isVersion(v) { return v }
    }
    return SkinPackage.isVersion(BuildInfo.version) ? BuildInfo.version : "0.0.1"
  }

  /// Export the draft as a `.skysuit` package at `outURL` (default: `<dir>/<id>-<version>.skysuit`).
  ///
  /// With `bumpPatch` (the studio's default) the patch version advances first (1.0.0 → 1.0.1)
  /// and is written back into skin.json, so every export is a new version for the registry.
  /// The packed bytes are read back through the package gate before the file is written.
  static func export(
    _ draft: Draft,
    engineVersion: String,
    bumpPatch: Bool = true,
    outURL: URL? = nil
  ) throws -> ExportResult {
    var current = draft
    let id = current.id.trimmingCharacters(in: .whitespacesAndNewlines)
    guard SkinPackage.isSkinId(id) else {
      throw StudioError.invalid("skin id must be 8-10 lowercase letters, digits or hyphens (got \"\(id)\")")
    }
    var version = current.version.trimmingCharacters(in: .whitespacesAndNewlines)
    guard SkinPackage.isVersion(version) else {
      throw StudioError.invalid("skin version must be X.Y.Z (got \"\(version)\")")
    }
    if bumpPatch {
      version = try SkinPackage.nextPatchVersion(version)
      current.version = version
    }
    current = try save(current)
    version = current.version
    let bytes = try SkinPackage.pack(
      dir: current.dir,
      options: .init(
        engineVersion: engineVersion,
        author: current.author.isEmpty ? nil : current.author,
        description: current.description.isEmpty ? nil : current.description))
    // read it back through the same gate the server runs — an export that cannot be read is refused
    let pkg = try SkinPackage.read(bytes)
    guard pkg.manifest.id == id, pkg.manifest.version == version else {
      throw StudioError.invalid("package read-back disagrees with the export (id/version)")
    }
    let target = outURL ?? current.dir.appendingPathComponent(
      SkinPackage.packageFileName(id: id, version: version))
    try bytes.write(to: target, options: .atomic)
    return ExportResult(url: target, manifest: pkg.manifest, bytes: bytes.count)
  }

  // MARK: - submit (through the in-app agent only)

  /// The message the studio hands the in-app agent — Submit is never a silent upload from the
  /// UI: the agent runs `skins.submit` on the exported package and reports the outcome.
  static func submitPrompt(url: URL, manifest: SkysuitPackageManifest) -> String {
    "Submit the Skysuit skin package \(url.path) (\(manifest.id) v\(manifest.version), "
      + "engine \(manifest.engineVersion)) to the Skysuit skins registry with skins.submit. "
      + "Tell me the result and the skin's page address."
  }

  // MARK: - folders

  /// The skin folders the studio offers in its picker: the user's own skins, the repo skins
  /// and the shipped examples — each with a readable skin.json, deduped by path.
  static func folders(root: URL, config: AppConfig) -> [(id: String, name: String, dir: URL)] {
    let dirs = [
      SkysuitPaths.userSkinsDir(),
      root.appendingPathComponent(config.skinsDir),
      root.appendingPathComponent("skins"),
      root.appendingPathComponent("skysuit/packages/skins/examples"),
    ]
    var seen = Set<String>()
    var out: [(id: String, name: String, dir: URL)] = []
    for base in dirs {
      guard let entries = try? FileManager.default.contentsOfDirectory(
        at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      else { continue }
      for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue else { continue }
        guard FileManager.default.fileExists(atPath: entry.appendingPathComponent("skin.json").path) else { continue }
        let key = entry.standardizedFileURL.path
        if seen.contains(key) { continue }
        seen.insert(key)
        guard let draft = try? draft(from: entry) else { continue }
        out.append((id: draft.id, name: draft.name, dir: entry))
      }
    }
    return out
  }
}
