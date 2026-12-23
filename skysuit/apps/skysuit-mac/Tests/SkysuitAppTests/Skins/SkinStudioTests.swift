import XCTest
@testable import SkysuitApp

private let repoRoot = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

/// A 1x1 transparent PNG (the magic bytes the package gate checks, and a real png to boot).
private let tinyPNG = Data(base64Encoded:
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

final class SkinPackageTests: XCTestCase {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skin-studio-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  /// A small skin folder: skin.json (+ a face.png asset when `face`).
  @discardableResult
  private func writeSkin(
    _ dir: URL, id: String = "demo-skin1", name: String = "Demo skin", version: String = "1.0.0",
    face: Bool = true, extra: [String: Any] = [:]
  ) throws -> URL {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var skin: [String: Any] = [
      "id": id,
      "name": name,
      "version": version,
      "description": "a demo skin",
      "palette": ["ink": "#f5f7fa", "accent": "#4da3ff", "surface": "#12151acc"],
      "states": [
        "idle": ["look": ["ink": "var:ink"]],
        "listening": ["look": ["ink": "var:accent"]],
      ],
    ]
    if face {
      skin["face"] = ["image": "face.png", "states": ["listening": "face.png"]]
      try tinyPNG.write(to: dir.appendingPathComponent("face.png"))
    }
    for (k, v) in extra { skin[k] = v }
    let data = try JSONSerialization.data(withJSONObject: skin, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: dir.appendingPathComponent("skin.json"))
    return dir
  }

  func testNextPatchVersionAndVersionRules() throws {
    XCTAssertEqual(try SkinPackage.nextPatchVersion("1.0.0"), "1.0.1")
    XCTAssertEqual(try SkinPackage.nextPatchVersion("0.2.9"), "0.2.10")
    XCTAssertThrowsError(try SkinPackage.nextPatchVersion("v1.0.0")) { error in
      XCTAssertTrue("\(error)".contains("version must be X.Y.Z"), "\(error)")
    }
    XCTAssertTrue(SkinPackage.isSkinId("b13-crt-01"))
    XCTAssertFalse(SkinPackage.isSkinId("b13"))
    XCTAssertFalse(SkinPackage.isSkinId("Upper-case-1"))
    XCTAssertTrue(SkinPackage.isVersion("0.2.2"))
    XCTAssertFalse(SkinPackage.isVersion("0.2"))
  }

  func testSuggestSkinIdIsAlwaysAValidId() {
    for name in ["Hal 9000 Reborn", "b13", "Te LCD", "Wheatley!", "x", "a very long skin name here"] {
      let id = SkinPackage.suggestSkinId(name)
      XCTAssertTrue(SkinPackage.isSkinId(id), "\(name) → \(id) must be 8-10 chars")
      XCTAssertEqual(SkinPackage.suggestSkinId(name), id, "deterministic")
    }
  }

  func testValidateEntryNameRefusesEscapes() throws {
    XCTAssertEqual(try SkinPackage.validateEntryName("face.png"), "face.png")
    XCTAssertEqual(try SkinPackage.validateEntryName("assets/face-1.png"), "assets/face-1.png")
    for bad in ["", "/abs.png", "../up.png", "a/../b.png", "a\\b.png", "a/./b.png", "a//b.png", "-dash.png"] {
      XCTAssertThrowsError(try SkinPackage.validateEntryName(bad), "\(bad) must be refused")
    }
  }

  func testPackRoundTripCarriesManifestSkinAndFace() throws {
    let dir = try makeTempDir()
    try writeSkin(dir.appendingPathComponent("demo"))
    let bytes = try SkinPackage.pack(
      dir: dir.appendingPathComponent("demo"),
      options: .init(engineVersion: "0.2.2", id: "demo-skin1", version: "1.0.0", author: "Skysuit"))
    let pkg = try SkinPackage.read(bytes)
    XCTAssertEqual(pkg.manifest.kind, "skin")
    XCTAssertEqual(pkg.manifest.formatVersion, 1)
    XCTAssertEqual(pkg.manifest.id, "demo-skin1")
    XCTAssertEqual(pkg.manifest.name, "Demo skin")
    XCTAssertEqual(pkg.manifest.version, "1.0.0")
    XCTAssertEqual(pkg.manifest.engineVersion, "0.2.2")
    XCTAssertEqual(pkg.manifest.author, "Skysuit")
    XCTAssertEqual(pkg.manifest.description, "a demo skin")
    XCTAssertEqual(pkg.manifest.contents, ["face.png", "skin.json"])
    XCTAssertEqual(Set(pkg.files.keys), ["face.png", "manifest.json", "skin.json"])
    XCTAssertEqual(pkg.files["face.png"], tinyPNG)
    let skin = try JSONDecoder().decode(SkinManifest.self, from: pkg.skinJSON)
    XCTAssertEqual(skin.id, "demo-skin1")
    XCTAssertEqual(skin.version, "1.0.0")
    // the dump a cross-language check reads (node's readSkysuitPackage on the Swift-written zip)
    try bytes.write(
      to: FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-package-selftest.skysuit"))
  }

  func testPackRefusesShortIdBadVersionAndMissingAsset() throws {
    let dir = try makeTempDir()
    try writeSkin(dir.appendingPathComponent("short"), id: "b13")
    XCTAssertThrowsError(try SkinPackage.pack(dir: dir.appendingPathComponent("short"), options: .init(engineVersion: "0.2.2"))) { error in
      XCTAssertTrue("\(error)".contains("id must be 8-10"), "\(error)")
    }
    try writeSkin(dir.appendingPathComponent("ok"))
    XCTAssertThrowsError(
      try SkinPackage.pack(dir: dir.appendingPathComponent("ok"), options: .init(engineVersion: "0.2.2", version: "1.0"))
    ) { error in
      XCTAssertTrue("\(error)".contains("version must be X.Y.Z"), "\(error)")
    }
    let broken = dir.appendingPathComponent("broken")
    try writeSkin(broken)
    try FileManager.default.removeItem(at: broken.appendingPathComponent("face.png"))
    XCTAssertThrowsError(try SkinPackage.pack(dir: broken, options: .init(engineVersion: "0.2.2"))) { error in
      XCTAssertTrue("\(error)".contains("face asset missing: face.png"), "\(error)")
    }
  }

  func testReadRefusesUndeclaredFileWrongMagicAndIdMismatch() throws {
    let dir = try makeTempDir()
    try writeSkin(dir.appendingPathComponent("s"))
    let good = try SkinPackage.pack(dir: dir.appendingPathComponent("s"), options: .init(engineVersion: "0.2.2"))
    let files = try SkinPackageZip.read(good)
    XCTAssertEqual(Set(files.keys), ["face.png", "manifest.json", "skin.json"])

    // an undeclared extra file
    var extra = files
    extra["notes.txt"] = Data("hi".utf8)
    let withExtra = SkinPackageZip.write(extra.sorted { $0.key < $1.key }.map { (name: $0.key, data: $0.value) })
    XCTAssertThrowsError(try SkinPackage.read(withExtra)) { error in
      XCTAssertTrue("\(error)".contains("undeclared file"), "\(error)")
    }

    // a face that is not an image
    var badMagic = files
    badMagic["face.png"] = Data("not a png".utf8)
    let badZip = SkinPackageZip.write(badMagic.sorted { $0.key < $1.key }.map { (name: $0.key, data: $0.value) })
    XCTAssertThrowsError(try SkinPackage.read(badZip)) { error in
      XCTAssertTrue("\(error)".contains("not a valid png"), "\(error)")
    }

    // manifest id that disagrees with skin.json
    var mismatch = files
    var manifest = try XCTUnwrap(
      JSONSerialization.jsonObject(with: XCTUnwrap(mismatch["manifest.json"])) as? [String: Any])
    manifest["id"] = "other-sk-9"
    mismatch["manifest.json"] = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
    let mismatchZip = SkinPackageZip.write(mismatch.sorted { $0.key < $1.key }.map { (name: $0.key, data: $0.value) })
    XCTAssertThrowsError(try SkinPackage.read(mismatchZip)) { error in
      XCTAssertTrue("\(error)".contains("does not match manifest id"), "\(error)")
    }
  }

  func testSizeAndEntryCaps() throws {
    let dir = try makeTempDir()
    try writeSkin(dir.appendingPathComponent("s"), face: false)
    // pad a fake "face.png" past the 4 MiB per-file cap and point skin.face at it
    let big = Data([0x89, 0x50, 0x4e, 0x47]) + Data(repeating: 0, count: SkinPackage.maxFileBytes)
    try big.write(to: dir.appendingPathComponent("s").appendingPathComponent("face.png"))
    let skinURL = dir.appendingPathComponent("s").appendingPathComponent("skin.json")
    try JSONSerialization.data(withJSONObject: [
      "id": "demo-skin1", "name": "Demo", "version": "1.0.0", "palette": ["ink": "#fff"],
      "face": ["image": "face.png"],
    ]).write(to: skinURL)
    XCTAssertThrowsError(try SkinPackage.pack(dir: dir.appendingPathComponent("s"), options: .init(engineVersion: "0.2.2"))) { error in
      XCTAssertTrue("\(error)".contains("exceeds"), "\(error)")
    }
  }
}

final class SkinStudioTests: XCTestCase {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skin-studio-ui-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func writeSkin(_ dir: URL, id: String = "demo-skin1", version: String = "1.0.0") throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let skin: [String: Any] = [
      "id": id, "name": "Demo skin", "version": version, "description": "a demo skin",
      "palette": ["ink": "#f5f7fa", "accent": "#4da3ff"],
      "states": ["idle": ["look": ["ink": "var:ink"]], "acting": ["look": ["ink": "var:accent"]]],
      "face": ["image": "face.png"],
      "actions": [["id": "reset", "label": "Reset"]],
    ]
    try JSONSerialization.data(withJSONObject: skin, options: [.prettyPrinted, .sortedKeys])
      .write(to: dir.appendingPathComponent("skin.json"))
    try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!
      .write(to: dir.appendingPathComponent("face.png"))
  }

  func testDraftReadsStatesOrderedCanonicalFirst() throws {
    let dir = try makeTempDir().appendingPathComponent("s")
    try writeSkin(dir)
    let draft = try SkinStudio.draft(from: dir)
    XCTAssertEqual(draft.id, "demo-skin1")
    XCTAssertEqual(draft.name, "Demo skin")
    XCTAssertEqual(draft.version, "1.0.0")
    XCTAssertEqual(draft.description, "a demo skin")
    XCTAssertEqual(draft.author, "")
    XCTAssertEqual(draft.states, ["idle", "acting"], "canonical order first")
    XCTAssertEqual(draft.faceImage, "face.png")
    XCTAssertEqual(draft.palette["accent"], "#4da3ff")
  }

  func testSaveWritesFieldsAndPreservesEverythingElse() throws {
    let dir = try makeTempDir().appendingPathComponent("s")
    try writeSkin(dir)
    var draft = try SkinStudio.draft(from: dir)
    draft.name = "Renamed skin"
    draft.description = "new words"
    draft.author = "Skysuit"
    draft.version = "1.2.3"
    let saved = try SkinStudio.save(draft)
    XCTAssertEqual(saved.name, "Renamed skin")
    XCTAssertEqual(saved.author, "Skysuit")
    XCTAssertEqual(saved.version, "1.2.3")
    // actions + palette survived the rewrite
    let raw = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("skin.json"))) as? [String: Any])
    XCTAssertNotNil(raw["actions"])
    XCTAssertEqual((raw["palette"] as? [String: String])?["accent"], "#4da3ff")
    XCTAssertEqual(raw["author"] as? String, "Skysuit")
    // still a skin the app loads+validates
    let loaded = Skins.loadDir(dir.deletingLastPathComponent())
    XCTAssertEqual(loaded["demo-skin1"]?.name, "Renamed skin")
  }

  func testExportBumpsPatchWritesBackAndPacks() throws {
    let dir = try makeTempDir()
    let skinDir = dir.appendingPathComponent("s")
    try writeSkin(skinDir, id: "demo-skin1", version: "1.0.0")
    var draft = try SkinStudio.draft(from: skinDir)
    draft.author = "Skysuit"
    let first = try SkinStudio.export(draft, engineVersion: "0.2.2")
    XCTAssertEqual(first.manifest.version, "1.0.1")
    XCTAssertEqual(first.manifest.id, "demo-skin1")
    XCTAssertEqual(first.manifest.author, "Skysuit")
    XCTAssertEqual(first.url.lastPathComponent, "demo-skin1-1.0.1.skysuit")
    XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
    // skin.json now carries the bumped version
    let after = try SkinStudio.draft(from: skinDir)
    XCTAssertEqual(after.version, "1.0.1")
    // a second export advances again
    let second = try SkinStudio.export(after, engineVersion: "0.2.2")
    XCTAssertEqual(second.manifest.version, "1.0.2")
    XCTAssertNotEqual(first.url, second.url)
    // the file on disk passes the package gate
    let pkg = try SkinPackage.read(try Data(contentsOf: second.url))
    XCTAssertEqual(pkg.manifest.version, "1.0.2")
  }

  func testExportWithoutBumpAndExplicitOutURL() throws {
    let dir = try makeTempDir()
    let skinDir = dir.appendingPathComponent("s")
    try writeSkin(skinDir, id: "demo-skin1", version: "2.0.0")
    let draft = try SkinStudio.draft(from: skinDir)
    let out = dir.appendingPathComponent("custom.skysuit")
    let res = try SkinStudio.export(draft, engineVersion: "0.2.2", bumpPatch: false, outURL: out)
    XCTAssertEqual(res.manifest.version, "2.0.0")
    XCTAssertEqual(res.url, out)
    XCTAssertEqual(try SkinStudio.draft(from: skinDir).version, "2.0.0")
  }

  func testExportRefusesShortIdAndBadVersion() throws {
    let dir = try makeTempDir()
    let skinDir = dir.appendingPathComponent("s")
    try writeSkin(skinDir, id: "b13")
    let draft = try SkinStudio.draft(from: skinDir)
    XCTAssertThrowsError(try SkinStudio.export(draft, engineVersion: "0.2.2")) { error in
      XCTAssertTrue("\(error)".contains("8-10"), "\(error)")
    }
    var ok = draft
    ok.id = "b13-crt-01"
    ok.version = "v1"
    XCTAssertThrowsError(try SkinStudio.export(ok, engineVersion: "0.2.2")) { error in
      XCTAssertTrue("\(error)".contains("X.Y.Z"), "\(error)")
    }
  }

  func testSubmitPromptNamesTheAgentToolAndPackage() {
    let manifest = SkysuitPackageManifest(
      kind: "skin", formatVersion: 1, id: "demo-skin1", name: "Demo", version: "1.0.1",
      engineVersion: "0.2.2", contents: ["skin.json"], author: nil, description: nil)
    let text = SkinStudio.submitPrompt(url: URL(fileURLWithPath: "/tmp/demo-skin1-1.0.1.skysuit"), manifest: manifest)
    XCTAssertTrue(text.contains("skins.submit"))
    XCTAssertTrue(text.contains("/tmp/demo-skin1-1.0.1.skysuit"))
    XCTAssertTrue(text.contains("demo-skin1 v1.0.1"))
  }

  func testEngineVersionReadsTheAppVersionFile() throws {
    let raw = try String(
      contentsOf: repoRoot.appendingPathComponent("skysuit/apps/skysuit-mac/version.txt"),
      encoding: .utf8)
    let expected = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    XCTAssertTrue(SkinPackage.isVersion(expected), "version.txt holds X.Y.Z: \(expected)")
    XCTAssertEqual(SkinStudio.engineVersion(root: repoRoot), expected)
  }

  func testFoldersListsTheRepoAndExampleSkins() {
    let folders = SkinStudio.folders(root: repoRoot, config: AppConfig())
    let ids = Set(folders.map(\.id))
    XCTAssertTrue(ids.contains("b13"), "repo skins included: \(ids)")
    XCTAssertTrue(ids.contains("default"), "shipped examples included: \(ids)")
    XCTAssertTrue(folders.allSatisfy { FileManager.default.fileExists(atPath: $0.dir.appendingPathComponent("skin.json").path) })
  }
}
