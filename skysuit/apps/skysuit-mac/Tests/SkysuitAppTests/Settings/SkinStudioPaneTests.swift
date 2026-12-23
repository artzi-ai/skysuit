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

/// The Skins studio pane builds inside Settings → Skins.
final class SkinStudioPaneTests: XCTestCase {
  func testSkinsStudioPaneBuildsWithItsFieldsAndPicker() {
    let controller = SettingsWindowController(root: repoRoot)
    controller.openSkinsStudio()
    XCTAssertEqual(controller.currentPane, .skins)
    let ids = Set(controller.visibleIdentifiers())
    XCTAssertTrue(ids.contains("settings.studio.skinPicker"), "picker: \(ids)")
    XCTAssertTrue(ids.contains("settings.studio.folder"))
    for key in ["id", "name", "description", "author", "version"] {
      XCTAssertTrue(ids.contains("settings.studio.\(key)"), "field \(key) missing: \(ids)")
    }
  }

  func testOverviewPaneOffersTheStudioButton() {
    let controller = SettingsWindowController(root: repoRoot)
    controller.openSkinsStudio()
    controller.select(.skins)
    // the overview has no studio fields once the sidebar row selects Skins again
    let ids = Set(controller.visibleIdentifiers())
    XCTAssertFalse(ids.contains("settings.studio.id"))
    XCTAssertTrue(ids.contains("settings.skinPicker"))
  }
}
