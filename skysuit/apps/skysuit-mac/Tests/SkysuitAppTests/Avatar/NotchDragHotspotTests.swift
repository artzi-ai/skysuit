import AppKit
import XCTest
@testable import SkysuitApp

/// the avatar's magnetic drag hotspots, the notch cover only
/// while attached, and the detached notch drop's rounded (elastic) top corners.
final class NotchDragHotspotTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-notchdrag-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func screen() throws -> NSScreen {
    try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
  }

  private func skin(slot: SkinSlot?) -> SkinManifest {
    SkinManifest(
      id: "slot-test", name: "Slot test", version: "1", description: nil, palette: [:],
      states: nil, actions: nil, behaviours: nil, voice: nil, slot: slot)
  }

  func testANotchDropIsAttachedOnlyAtItsNotchHome() throws {
    let s = try screen()
    let w: CGFloat = 220
    let h: CGFloat = 268
    let home = MuteBubblePanel.origin(for: s, slotWidth: w, slotHeight: h, hangsFromNotch: true)
    let size = MuteBubblePanel.size(for: s, slotWidth: w, slotHeight: h)
    XCTAssertTrue(
      MuteBubblePanel.attachedToNotch(
        frame: NSRect(origin: home, size: size), screen: s, slotWidth: w, slotHeight: h),
      "at its hangs-from-notch home the slot is attached")
    var jitter = home
    jitter.y -= 3
    XCTAssertTrue(
      MuteBubblePanel.attachedToNotch(
        frame: NSRect(origin: jitter, size: size), screen: s, slotWidth: w, slotHeight: h),
      "a few pt of jitter still counts as attached")
    var down = home
    down.y -= 40
    XCTAssertFalse(
      MuteBubblePanel.attachedToNotch(
        frame: NSRect(origin: down, size: size), screen: s, slotWidth: w, slotHeight: h),
      "dragged off the notch the drop is detached (no notch cover, rounded corners)")
    var sideways = home
    sideways.x += 20
    XCTAssertFalse(
      MuteBubblePanel.attachedToNotch(
        frame: NSRect(origin: sideways, size: size), screen: s, slotWidth: w, slotHeight: h),
      "dragged sideways it is detached too")
  }

  func testTheAvatarSnapsToItsHomeHotspotInsideThePullRadius() throws {
    let panel = MuteBubblePanel(root: tempRoot())
    defer { panel.hide() }
    let s = try screen()
    panel.apply(look: SkinLook(skin: skin(slot: SkinSlot(width: .notch))))
    let w = MuteBubblePanel.activeSlotWidth ?? 0
    let h = MuteBubblePanel.activeSlotHeight ?? 0
    let homes = MuteBubblePanel.hotspotOrigins(
      for: s, slotWidth: w, slotHeight: h, hangsFromNotch: MuteBubblePanel.activeHangsFromNotch)
    let home = try XCTUnwrap(homes.first)
    XCTAssertEqual(
      panel.magnetizedOrigin(NSPoint(x: home.x + 10, y: home.y - 12)), home,
      "inside the pull radius the drag snaps onto the home hotspot")
    let far = NSPoint(x: home.x + MuteBubblePanel.magnetRadius + 20, y: home.y)
    XCTAssertEqual(panel.magnetizedOrigin(far), far, "outside the pull radius the drag is free")
  }

  func testTheDefaultLensHasItsHomeAsAHotspot() throws {
    let s = try screen()
    let d = MuteBubblePanel.lensDiameter(for: s)
    let homes = MuteBubblePanel.hotspotOrigins(
      for: s, slotWidth: d, slotHeight: d, hangsFromNotch: false)
    let home = try XCTUnwrap(homes.first)
    let origin = MuteBubblePanel.origin(for: s)
    XCTAssertEqual(home.x, origin.x, accuracy: 0.01)
    XCTAssertEqual(home.y, origin.y, accuracy: 0.01)
  }

  func testTheDetachSpringOvershootsAndSettlesElastic() {
    let view = MuteBubbleView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
    var t = Date(timeIntervalSinceReferenceDate: 1000)
    XCTAssertEqual(view.stepDetach(attached: true, now: t), 0, accuracy: 0.001)
    t = t.addingTimeInterval(1.0 / 24.0)
    var peak = 0.0
    for _ in 0..<60 {
      peak = max(peak, view.stepDetach(attached: false, now: t))
      t = t.addingTimeInterval(1.0 / 24.0)
    }
    XCTAssertGreaterThan(peak, 1.05, "detaching overshoots past the rounded corner — elastic")
    XCTAssertEqual(view.stepDetach(attached: false, now: t), 1, accuracy: 0.02)
    var low = 1.0
    for _ in 0..<90 {
      low = min(low, view.stepDetach(attached: true, now: t))
      t = t.addingTimeInterval(1.0 / 24.0)
    }
    XCTAssertLessThan(low, -0.001, "re-attaching overshoots past straight")
    XCTAssertEqual(view.stepDetach(attached: true, now: t), 0, accuracy: 0.02)
  }

  func testRoundedTopPathRoundsOnlyTheTopCorners() {
    let r = CGRect(x: 10, y: 20, width: 120, height: 40)
    let path = SkinGlyph.roundedTopPath(r, radius: 12)
    XCTAssertTrue(path.contains(CGPoint(x: r.midX, y: r.maxY - 1)), "the top edge's middle holds")
    XCTAssertFalse(
      path.contains(CGPoint(x: r.minX + 1, y: r.maxY - 1)), "the top-left corner is cut away")
    XCTAssertFalse(
      path.contains(CGPoint(x: r.maxX - 1, y: r.maxY - 1)), "the top-right corner is cut away")
    XCTAssertTrue(
      path.contains(CGPoint(x: r.minX + 1, y: r.minY + 1)),
      "the bottom stays square — the resting artwork's own matte rounds it")
  }
}
