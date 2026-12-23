import AppKit
import XCTest
@testable import SkysuitApp

final class SkinOptionsTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-skinoptions-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func skin(id: String, slot: SkinSlot?) -> SkinManifest {
    SkinManifest(
      id: id, name: id, version: "1", description: nil, palette: [:],
      states: nil, actions: nil, behaviours: nil, voice: nil, slot: slot)
  }

  func testNotchedSkinsOfferResetAvatarPositionAndOthersOfferNone() throws {
    let repo = Skins.loadDir(repoRootForSkinOptions.appendingPathComponent("skins"))
    for id in ["notch-drop", "notch-drop-compact", "notch-pod", "notch-wings", "te-lcd", "te-paper"] {
      let s = try XCTUnwrap(repo[id])
      XCTAssertTrue(SkinOptions.isNotched(s), "\(id) is a notched skin")
      XCTAssertEqual(SkinOptions.actions(for: s), [.resetAvatarPosition])
    }
    for id in ["hal-9000", "cylon", "b13"] {
      let s = try XCTUnwrap(repo[id])
      XCTAssertFalse(SkinOptions.isNotched(s), "\(id) is not a notched skin")
      XCTAssertEqual(SkinOptions.actions(for: s), [])
    }
    XCTAssertEqual(SkinOptions.actions(for: nil), [])
    XCTAssertEqual(SkinOptions.actions(for: skin(id: "points", slot: SkinSlot(width: .points(120)))), [])
    XCTAssertEqual(
      SkinOptions.actions(for: [skin(id: "a", slot: nil), skin(id: "b", slot: SkinSlot(width: .notch))]),
      [.resetAvatarPosition])
    XCTAssertEqual(
      SkinOptions.actions(for: [
        skin(id: "a", slot: SkinSlot(width: .notch)), skin(id: "b", slot: SkinSlot(width: .notch)),
      ]),
      [.resetAvatarPosition])
    XCTAssertEqual(SkinOptionAction.resetAvatarPosition.title, "Reset avatar position")
    XCTAssertFalse(SkinOptionAction.resetAvatarPosition.detail.isEmpty)
  }

  func testSavedAnchorAtTheNotchDefaultKeepsTheNotchSkinCentred() throws {
    let root = tempRoot()
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let look = SkinLook(skin: skin(id: "notch-test", slot: SkinSlot(width: .notch)))
    let w = MuteBubblePanel.slotWidth(for: look, screen: screen)
    let h = MuteBubblePanel.slotHeight(for: look, screen: screen)
    let size = MuteBubblePanel.size(for: screen, slotWidth: w, slotHeight: h)
    let defOrigin = MuteBubblePanel.origin(for: screen, slotWidth: w, slotHeight: h, hangsFromNotch: true)
    let saved = PanelAnchor(x: Double(defOrigin.x), top: Double(defOrigin.y + size.height) - 2)
    PanelAnchor.write(saved, dir: AgentStatusFile.dataDir(root: root), fileName: MuteBubblePanel.anchorFileName)
    let panel = MuteBubblePanel(root: root)
    panel.apply(look: look)
    defer { panel.hide() }
    XCTAssertEqual(panel.lensFrame.midX, screen.frame.midX, accuracy: 1.5, "centred under the notch")
    XCTAssertEqual(
      panel.lensFrame.maxY, MuteBubblePanel.notchBottom(for: screen), accuracy: 1.5,
      "hangs from the notch underside")
  }

  func testResetAvatarPositionClearsTheAnchorAndRecentres() throws {
    let root = tempRoot()
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let look = SkinLook(skin: skin(id: "notch-test", slot: SkinSlot(width: .notch)))
    let w = MuteBubblePanel.slotWidth(for: look, screen: screen)
    let h = MuteBubblePanel.slotHeight(for: look, screen: screen)
    let size = MuteBubblePanel.size(for: screen, slotWidth: w, slotHeight: h)
    let defOrigin = MuteBubblePanel.origin(for: screen, slotWidth: w, slotHeight: h, hangsFromNotch: true)
    let dragged = PanelAnchor(x: Double(defOrigin.x) - 120, top: Double(defOrigin.y + size.height) - 40)
    PanelAnchor.write(dragged, dir: AgentStatusFile.dataDir(root: root), fileName: MuteBubblePanel.anchorFileName)
    let panel = MuteBubblePanel(root: root)
    panel.apply(look: look)
    defer { panel.hide() }
    XCTAssertEqual(
      panel.frame.minX, CGFloat(dragged.x), accuracy: 1.5, "a dragged notch tab stays where it was dropped")
    XCTAssertEqual(panel.frame.maxY, CGFloat(dragged.top), accuracy: 1.5)
    var moved = 0
    panel.onMoved = { moved += 1 }
    let f = try XCTUnwrap(panel.resetAnchor())
    XCTAssertEqual(f.origin.x, defOrigin.x, accuracy: 1.5)
    XCTAssertEqual(f.origin.y, defOrigin.y, accuracy: 1.5)
    XCTAssertNil(
      PanelAnchor.read(dir: AgentStatusFile.dataDir(root: root), fileName: MuteBubblePanel.anchorFileName),
      "the anchor file is gone")
    XCTAssertGreaterThan(moved, 0, "followers re-place through onMoved")
    XCTAssertNotNil(panel.resetAnchor())
  }
}

private let repoRootForSkinOptions = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
