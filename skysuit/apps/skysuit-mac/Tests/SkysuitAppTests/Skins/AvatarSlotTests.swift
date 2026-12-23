import XCTest
@testable import SkysuitApp

final class AvatarSlotTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-avatarslot-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func skin(slot: SkinSlot?) -> SkinManifest {
    SkinManifest(
      id: "slot-test", name: "Slot test", version: "1", description: nil, palette: [:],
      states: nil, actions: nil, behaviours: nil, voice: nil, slot: slot)
  }

  func testSlotWidthResolvesPointsNotchAndTheDefaultLens() {
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: nil, notchWidth: 220), 110)
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: SkinSlot(width: nil), notchWidth: 220), 110)
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: nil, notchWidth: nil), 88)
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: SkinSlot(width: .points(220)), notchWidth: 220), 220)
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: SkinSlot(width: .points(160)), notchWidth: 220), 160)
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: SkinSlot(width: .notch), notchWidth: 220), 220)
    XCTAssertEqual(MuteBubblePanel.slotWidth(slot: SkinSlot(width: .notch), notchWidth: nil), 88)
    XCTAssertFalse(MuteBubblePanel.declaresSlot(nil))
    XCTAssertFalse(MuteBubblePanel.declaresSlot(SkinSlot(width: nil)))
    XCTAssertTrue(MuteBubblePanel.declaresSlot(SkinSlot(width: .notch)))
    XCTAssertTrue(MuteBubblePanel.declaresSlot(SkinSlot(width: .points(200))))
  }

  func testTheNotchSkinsAskForTheFullNotchSlot() throws {
    let repo = Skins.loadDir(repoRootForTests.appendingPathComponent("skins"))
    for id in ["notch-pod", "notch-drop", "notch-wings"] {
      let look = SkinLook(skin: try XCTUnwrap(repo[id]))
      XCTAssertEqual(look.slot?.width, .notch, "\(id) declares slot.width = notch")
    }
    let hal = SkinLook(skin: try XCTUnwrap(repo["hal-9000"]))
    XCTAssertNil(hal.slot)
  }

  func testASkinSlotHangsFromTheNotchUnderside() throws {
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let slot: CGFloat = 220
    let size = MuteBubblePanel.size(for: screen, slotWidth: slot)
    XCTAssertEqual(size.width, slot + 2 * MuteBubblePanel.lensPadding, accuracy: 0.01)
    XCTAssertEqual(size.height, size.width, accuracy: 0.01)
    let origin = MuteBubblePanel.origin(for: screen, slotWidth: slot, hangsFromNotch: true)
    let slotFrame = NSRect(origin: origin, size: size)
      .insetBy(dx: MuteBubblePanel.lensPadding, dy: MuteBubblePanel.lensPadding)
    XCTAssertEqual(slotFrame.width, slot, accuracy: 0.01)
    XCTAssertEqual(slotFrame.maxY, MuteBubblePanel.notchBottom(for: screen), accuracy: 0.01,
                   "the slot's top edge is the notch underside")
    XCTAssertEqual(slotFrame.midX, screen.frame.midX, accuracy: 0.01, "centred under the notch")
    if screen.safeAreaInsets.top > 0 {
      XCTAssertEqual(slotFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top, accuracy: 0.01)
    }
    let defOrigin = MuteBubblePanel.origin(for: screen)
    let defSize = MuteBubblePanel.size(for: screen)
    XCTAssertLessThanOrEqual(defOrigin.y + defSize.height, screen.frame.maxY + 0.001)
  }

  func testApplyingANotchSkinResizesTheAvatarSlotAndTheDefaultPutItBack() throws {
    let panel = MuteBubblePanel(root: tempRoot())
    defer { panel.hide() }
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let notch = MuteBubblePanel.notchWidth(for: screen) ?? 176
    var moved = 0
    panel.onMoved = { moved += 1 }
    panel.apply(look: SkinLook(skin: skin(slot: SkinSlot(width: .notch))))
    XCTAssertEqual(panel.lensFrame.width, notch, accuracy: 0.5, "the avatar slot is the notch width")
    XCTAssertEqual(panel.lensFrame.maxY, MuteBubblePanel.notchBottom(for: screen), accuracy: 0.5,
                   "the slot hangs from the notch underside")
    XCTAssertEqual(panel.frame.width, notch + 2 * MuteBubblePanel.lensPadding, accuracy: 0.5,
                   "the panel is the slot plus its padding")
    XCTAssertGreaterThan(moved, 0, "followers re-place through onMoved")
    XCTAssertEqual(TranscriptLayout.bubbleHeight, notch, accuracy: 0.5,
                   "the transcript's bubble height is the live slot")
    panel.apply(look: SkinLook(skin: skin(slot: SkinSlot(width: .points(160)))))
    XCTAssertEqual(panel.lensFrame.width, 160, accuracy: 0.5)
    XCTAssertEqual(panel.lensFrame.maxY, MuteBubblePanel.notchBottom(for: screen), accuracy: 0.5)
    panel.apply(look: SkinLook(skin: nil))
    XCTAssertEqual(panel.lensFrame.width, MuteBubblePanel.lensDiameter(for: screen), accuracy: 0.5)
    XCTAssertEqual(TranscriptLayout.bubbleHeight, MuteBubblePanel.lensDiameter(for: screen), accuracy: 0.5)
  }
}

private let repoRootForTests = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
