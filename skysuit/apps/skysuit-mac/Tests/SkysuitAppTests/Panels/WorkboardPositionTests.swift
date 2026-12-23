import XCTest
@testable import SkysuitApp

final class WorkboardPositionTests: XCTestCase {
  private let screen = NSRect(x: 0, y: 0, width: 1800, height: 1169)
  private let visible = NSRect(x: 0, y: 0, width: 1800, height: 1130)
  private let bar = NSRect(x: 0, y: 1137, width: 1800, height: 32)
  private let size = NSSize(width: 560, height: 300)

  private var tmpDir: URL {
    URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("workboard-position-tests-\(UUID().uuidString)", isDirectory: true)
  }

  func testNoSavedPositionIsTheDefaultCentredUnderTheBar() {
    let o = WorkboardPlacement.resolve(
      saved: nil, size: size, screenFrame: screen, visibleFrame: visible, barFrame: bar)
    XCTAssertEqual(o.x, 1800 / 2 - 560 / 2)
    XCTAssertEqual(o.y, bar.minY - size.height - WorkboardPlacement.gapBelowBar)
  }

  func testRememberedPositionWinsOverTheDefault() {
    let saved = WorkboardPosition(x: 200, top: 800)
    let o = WorkboardPlacement.resolve(
      saved: saved, size: size, screenFrame: screen, visibleFrame: visible, barFrame: bar)
    XCTAssertEqual(o.x, 200)
    XCTAssertEqual(o.y, 800 - size.height)
  }

  func testRememberedPositionIsClampedOnScreenAndBelowTheBar() {
    let offRight = WorkboardPosition(x: 5000, top: 4000)
    let o = WorkboardPlacement.resolve(
      saved: offRight, size: size, screenFrame: screen, visibleFrame: visible, barFrame: bar)
    XCTAssertEqual(o.x, visible.maxX - size.width)
    XCTAssertEqual(o.y + size.height, min(visible.maxY, bar.minY - WorkboardPlacement.gapBelowBar))

    let offLeft = WorkboardPosition(x: -900, top: -500)
    let p = WorkboardPlacement.resolve(
      saved: offLeft, size: size, screenFrame: screen, visibleFrame: visible, barFrame: bar)
    XCTAssertEqual(p.x, visible.minX)
    XCTAssertEqual(p.y, visible.minY)
  }

  func testTopEdgeIsTheAnchorWhenTheCardGrows() {
    let saved = WorkboardPosition(x: 300, top: 900)
    let short = WorkboardPlacement.resolve(
      saved: saved, size: NSSize(width: 560, height: 200), screenFrame: screen,
      visibleFrame: visible, barFrame: bar)
    let tall = WorkboardPlacement.resolve(
      saved: saved, size: NSSize(width: 560, height: 420), screenFrame: screen,
      visibleFrame: visible, barFrame: bar)
    XCTAssertEqual(short.y + 200, tall.y + 420)
  }

  // a card opened up past the room under the bar (an expanded
  // section) keeps its BOTTOM on screen — the rows he expanded to see stay visible.
  func testCardTallerThanTheRoomBelowTheBarKeepsItsBottomOnScreen() {
    let saved = WorkboardPosition(x: 300, top: 900)
    let tall = WorkboardPlacement.resolve(
      saved: saved, size: NSSize(width: 560, height: 1400), screenFrame: screen,
      visibleFrame: visible, barFrame: bar)
    XCTAssertEqual(tall.y, visible.minY)
    XCTAssertEqual(tall.y + 1400, visible.minY + 1400)
  }

  func testPositionFileRoundTripsAndSurvivesGarbage() throws {
    let dir = tmpDir
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertNil(WorkboardPosition.read(in: dir))

    WorkboardPosition.write(origin: NSPoint(x: 120, y: 480), height: 300, in: dir)
    let back = WorkboardPosition.read(in: dir)
    XCTAssertEqual(back, WorkboardPosition(x: 120, top: 780))

    try Data("not json".utf8).write(to: WorkboardPosition.path(in: dir))
    XCTAssertNil(WorkboardPosition.read(in: dir))
  }
}
