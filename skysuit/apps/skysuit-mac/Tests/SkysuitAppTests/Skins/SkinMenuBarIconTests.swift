import AppKit
import XCTest
@testable import SkysuitApp

final class SkinMenuBarIconTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-menubaricon-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  func testMenuBarIconStoreDefaultsToSkinAndRoundTripsWings() throws {
    let dir = tempRoot()
    XCTAssertEqual(SkinMenuBarIconStore.load(in: dir), .skin, "no file = the skin's own glyph")
    XCTAssertEqual(SkinMenuBarIconStore.path(in: dir).lastPathComponent, "menubar-icon.json")

    XCTAssertTrue(SkinMenuBarIconStore.save(.wings, in: dir))
    XCTAssertEqual(SkinMenuBarIconStore.load(in: dir), .wings)
    let obj = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(contentsOf: SkinMenuBarIconStore.path(in: dir)))
        as? [String: Any])
    XCTAssertEqual(obj["icon"] as? String, "wings")

    XCTAssertTrue(SkinMenuBarIconStore.save(.skin, in: dir))
    XCTAssertEqual(SkinMenuBarIconStore.load(in: dir), .skin)

    try Data("{\"icon\":\"unknown\"}".utf8).write(to: SkinMenuBarIconStore.path(in: dir))
    XCTAssertEqual(SkinMenuBarIconStore.load(in: dir), .skin)
    try Data("not json".utf8).write(to: SkinMenuBarIconStore.path(in: dir))
    XCTAssertEqual(SkinMenuBarIconStore.load(in: dir), .skin)
  }

  func testMenuBarIconChoicesAreNamedAndOfferedForEverySkin() {
    XCTAssertEqual(SkinMenuBarIcon.allCases, [.skin, .wings])
    XCTAssertEqual(SkinMenuBarIcon.skin.title, "Skin icon")
    XCTAssertEqual(SkinMenuBarIcon.wings.title, "App wings icon")
    for choice in SkinMenuBarIcon.allCases {
      XCTAssertFalse(choice.title.isEmpty)
      XCTAssertFalse(choice.detail.isEmpty)
      XCTAssertEqual(choice.id, choice.rawValue)
    }
    XCTAssertEqual(SkinOptions.choices, [.menuBarIcon])
    XCTAssertEqual(SkinOptionChoice.menuBarIcon.title, "Menu bar icon")
    XCTAssertFalse(SkinOptionChoice.menuBarIcon.detail.isEmpty)
  }

  func testWingsImageLoadsTheTemplateMarkAndFallsBack() throws {
    let img = MenuBarIcon.wingsImage(root: repoRootForSkinMenuBarIcon)
    XCTAssertEqual(img.size, NSSize(width: 18, height: 18))
    XCTAssertTrue(img.isTemplate, "a template image so the menu bar tints it")
    let blank = MenuBarIcon.wingsImage(root: tempRoot())
    XCTAssertEqual(blank.size, NSSize(width: 18, height: 18), "a missing file falls back to the ring-and-dot")
    XCTAssertTrue(blank.isTemplate)
    let file = repoRootForSkinMenuBarIcon.appendingPathComponent("assets/brand/menubar-wings.png")
    let png = try XCTUnwrap(NSImage(contentsOf: file))
    XCTAssertGreaterThan(png.size.width, 0)
  }
}

private let repoRootForSkinMenuBarIcon = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
