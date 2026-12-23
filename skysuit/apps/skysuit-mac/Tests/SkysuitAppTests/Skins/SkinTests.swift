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

final class SkinTests: XCTestCase {
  func testLoadsShippedExamplesAndRepoExamples() throws {
    let examples = Skins.loadDir(repoRoot.appendingPathComponent("skysuit/packages/skins/examples"))
    XCTAssertEqual(Array(examples.keys).sorted(), ["default", "skysuit-demo"])
    let repo = Skins.loadDir(repoRoot.appendingPathComponent("skins"))
    XCTAssertEqual(Array(repo.keys).sorted(), ["b13", "cylon", "hal-9000", "notch-drop", "notch-drop-compact", "notch-pod", "notch-wings", "te-lcd", "te-paper", "wheatley"])
    XCTAssertEqual(repo["notch-pod"]?.behaviours?.first?.id, "notch-pod")
    XCTAssertEqual(repo["notch-pod"]?.palette["accent"], "#00d2f8")
    XCTAssertEqual(repo["notch-drop"]?.behaviours?.first?.id, "notch-face")
    XCTAssertEqual(repo["notch-drop"]?.palette["accent"], "#54a5ff")
    XCTAssertEqual(repo["notch-wings"]?.behaviours?.first?.id, "notch-wings")
    XCTAssertEqual(repo["notch-wings"]?.palette["accent"], "#56e1ff")
    XCTAssertEqual(repo["te-lcd"]?.behaviours?.first?.id, "te-lcd")
    XCTAssertEqual(repo["te-lcd"]?.palette["accent"], "#ff9f2e")
    XCTAssertEqual(repo["te-paper"]?.behaviours?.first?.id, "te-paper")
    XCTAssertEqual(repo["te-paper"]?.palette["accent"], "#f05824")
    XCTAssertEqual(repo["wheatley"]?.behaviours?.first?.id, "wheatley-orb")
    XCTAssertEqual(repo["wheatley"]?.palette["accent"], "#3fa9ff")
    XCTAssertEqual(repo["wheatley"]?.voice?.say, "Daniel")
    XCTAssertEqual(repo["cylon"]?.behaviours?.first?.id, "cylon-eye")
    XCTAssertEqual(repo["cylon"]?.palette["accent"], "#ff2b2b")
    XCTAssertEqual(repo["hal-9000"]?.palette["accent"], "#ff2b2b")
    XCTAssertEqual(repo["b13"]?.voice?.say, "Samantha")
    XCTAssertEqual(repo["b13"]?.voice?.rate, 205)
    XCTAssertEqual(repo["b13"]?.voice?.pitch, 50)
    for id in ["notch-pod", "notch-drop", "notch-wings", "te-lcd", "te-paper"] {
      XCTAssertEqual(repo[id]?.slot?.width, .notch, "\(id) slot width = notch")
    }
  }

  func testSkinSlotWidthDecodesAndMixes() throws {
    let json = #"{"id":"x","name":"X","version":"1","palette":{},"slot":{"width":"notch"}}"#
    let notch = try JSONDecoder().decode(SkinManifest.self, from: Data(json.utf8))
    XCTAssertEqual(notch.slot?.width, .notch)
    let ptsJson = #"{"id":"y","name":"Y","version":"1","palette":{},"slot":{"width":220}}"#
    let pts = try JSONDecoder().decode(SkinManifest.self, from: Data(ptsJson.utf8))
    XCTAssertEqual(pts.slot?.width, .points(220))
    let bad = #"{"id":"z","name":"Z","version":"1","palette":{},"slot":{"width":"wide"}}"#
    XCTAssertThrowsError(try JSONDecoder().decode(SkinManifest.self, from: Data(bad.utf8)))
    let zero = #"{"id":"w","name":"W","version":"1","palette":{},"slot":{"width":0}}"#
    XCTAssertThrowsError(try JSONDecoder().decode(SkinManifest.self, from: Data(zero.utf8)))
    let base = try JSONDecoder().decode(SkinManifest.self, from: Data(json.utf8))
    let plain = try JSONDecoder().decode(SkinManifest.self, from: Data(#"{"id":"p","name":"P","version":"1","palette":{}}"#.utf8))
    XCTAssertEqual(Skins.mix(base, [pts]).slot?.width, .points(220))
    XCTAssertEqual(Skins.mix(base, [plain]).slot?.width, .notch)
    XCTAssertEqual(SkinLook(skin: base).slot?.width, .notch)
    XCTAssertNil(SkinLook(skin: plain).slot)
  }

  func testMixOverridesPaletteAndMergesStates() throws {
    let repo = Skins.loadDir(repoRoot.appendingPathComponent("skins"))
    let mixed = Skins.mix(try XCTUnwrap(repo["cylon"]), [try XCTUnwrap(repo["hal-9000"])])
    XCTAssertEqual(mixed.id, "cylon+hal-9000")
    XCTAssertEqual(mixed.name, "Cylon (mixed)")
    XCTAssertEqual(mixed.palette["accent"], "#ff2b2b")
    XCTAssertEqual(mixed.states?["listening"]?.look["bar"], "pulse")
    XCTAssertEqual(mixed.actions?.map { $0.id }, ["wake", "stop"])
    XCTAssertEqual(mixed.behaviours?.map { $0.id }, ["cylon-eye", "transcript-ink", "lens-glow"])
  }

  func testParseMixSplitsOnPlus() {
    XCTAssertEqual(Skins.parseMix("cylon+hal-9000"), ["cylon", "hal-9000"])
    XCTAssertEqual(Skins.parseMix(" default "), ["default"])
    XCTAssertEqual(Skins.parseMix(""), [])
  }

  func testResolveUnknownIdRefusesByNameAndFallsBack() throws {
    let repo = Skins.loadDir(repoRoot.appendingPathComponent("skins"))
    let examples = Skins.loadDir(repoRoot.appendingPathComponent("skysuit/packages/skins/examples"))
    var pool = examples
    for (k, v) in repo { pool[k] = v }
    var lines: [String] = []
    let skin = Skins.resolve(["nope"], pool: pool, log: { lines.append($0) })
    XCTAssertEqual(skin?.id, "default")
    XCTAssertEqual(lines.count, 1)
    XCTAssertTrue(lines[0].contains("skin 'nope' is not available"))
    XCTAssertEqual(Skins.resolve(["cylon", "hal-9000"], pool: pool)?.id, "cylon+hal-9000")
  }

  func testSkinLookResolvesPaletteAndVarTokens() throws {
    let repo = Skins.loadDir(repoRoot.appendingPathComponent("skins"))
    let look = SkinLook(skin: try XCTUnwrap(repo["hal-9000"]))
    XCTAssertEqual(look.id, "hal-9000")
    let accent = look.accent.usingColorSpace(.sRGB)!
    XCTAssertEqual(accent.redComponent, 1.0, accuracy: 0.01)
    XCTAssertEqual(accent.greenComponent, 43.0 / 255, accuracy: 0.01)
    let listeningInk = look.ink(for: "listening").usingColorSpace(.sRGB)!
    XCTAssertEqual(listeningInk.redComponent, 1.0, accuracy: 0.01)
    let defaultLook = SkinLook(skin: Skins.loadDir(repoRoot.appendingPathComponent("skysuit/packages/skins/examples"))["default"])
    let idleInk = defaultLook.ink(for: "idle").usingColorSpace(.sRGB)!
    XCTAssertEqual(idleInk.blueComponent, 0xb2 / 255.0, accuracy: 0.01)
  }

  func testConfigReadFallsBackToTheExampleAndParsesIdentitySkin() throws {
    // isolate from the user's own ~/.skysuit/config (a local config overrides the repo config)
    let prior = ProcessInfo.processInfo.environment["SKYSUIT_HOME"]
    setenv("SKYSUIT_HOME", "/tmp/skysuit-test-nohome-\(UUID().uuidString)", 1)
    defer {
      if let prior { setenv("SKYSUIT_HOME", prior, 1) } else { unsetenv("SKYSUIT_HOME") }
    }
    let cfg = SkinController.readConfig(root: repoRoot)
    XCTAssertEqual(cfg.skin, "default")
    XCTAssertEqual(cfg.skinsDir, "./skins")
  }
}
