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

/// The Skins registry section inside Settings → Skins:
/// reviewed skins listed, an unreviewed one shown only when its id was typed.
final class SkinRegistryPaneTests: XCTestCase {
  private func skin(id: String, name: String, unreviewed: Bool, likes: Int = 0) -> SkinRegistry.Skin {
    SkinRegistry.Skin(
      id: id, name: name, description: "demo", author: "Skysuit", unreviewed: unreviewed,
      version: "1.0.0", engineVersion: "0.2.2", likes: likes, starCount: 0, starAvg: nil,
      createdAt: nil, updatedAt: nil)
  }

  func testRegistrySectionBuildsWithItsControlsAndReviewedRows() {
    let controller = SettingsWindowController(root: repoRoot)
    controller.registryAutoLoad = false
    controller.setRegistryItems([
      skin(id: "b13-crt-01", name: "B13 CRT", unreviewed: false, likes: 3),
      skin(id: "smoketest", name: "Smoke", unreviewed: true),
    ])
    controller.openSkinsStudio()
    controller.select(.skins)
    let ids = Set(controller.visibleIdentifiers())
    for expected in [
      "settings.registry.search", "settings.registry.typed", "settings.registry.drop",
      "settings.registry.status", "settings.registry.row.b13-crt-01",
      "settings.registry.install.b13-crt-01", "settings.registry.like.b13-crt-01",
      "settings.registry.star.b13-crt-01",
    ] {
      XCTAssertTrue(ids.contains(expected), "missing \(expected): \(ids)")
    }
    XCTAssertFalse(ids.contains("settings.registry.row.smoketest"), "unreviewed hidden: \(ids)")
  }

  func testTypedIdRevealsTheUnreviewedRow() {
    let controller = SettingsWindowController(root: repoRoot)
    controller.registryAutoLoad = false
    controller.setRegistryItems([
      skin(id: "b13-crt-01", name: "B13 CRT", unreviewed: false),
      skin(id: "smoketest", name: "Smoke", unreviewed: true),
    ], typedId: "smoketest")
    controller.openSkinsStudio()
    controller.select(.skins)
    let ids = Set(controller.visibleIdentifiers())
    XCTAssertTrue(ids.contains("settings.registry.row.smoketest"), "typed id row: \(ids)")
    XCTAssertTrue(ids.contains("settings.registry.install.smoketest"))
    XCTAssertTrue(ids.contains("settings.registry.row.b13-crt-01"))
  }

  func testNoRegistryItemsShowsTheHintAndNoRows() {
    let controller = SettingsWindowController(root: repoRoot)
    controller.registryAutoLoad = false
    controller.openSkinsStudio()
    controller.select(.skins)
    let ids = Set(controller.visibleIdentifiers())
    XCTAssertTrue(ids.contains("settings.registry.search"))
    XCTAssertFalse(ids.contains("settings.registry.row.b13-crt-01"))
  }
}
