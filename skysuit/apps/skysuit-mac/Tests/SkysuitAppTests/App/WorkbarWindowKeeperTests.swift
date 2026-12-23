import AppKit
import XCTest
@testable import SkysuitApp

/// the workbar's window clamp: the geometry that pushes a window's top
/// edge back down to the bar's bottom (a maximized window shrinks from the top), plus
/// the spec flag that turns it off.
final class WorkbarWindowKeeperTests: XCTestCase {
  // A 1800×1169 screen: 38 pt menubar, a 38 pt workbar under it (barBottom = 76 in AX
  // coordinates, y down), the dock leaving the usable bottom at 1100.
  private let barBottom: CGFloat = 76
  private let visibleBottom: CGFloat = 1100

  private func clamp(_ frame: CGRect) -> CGRect? {
    WorkbarWindowClamp.clamped(
      window: frame, barBottom: barBottom, visibleBottom: visibleBottom)
  }

  func testAWindowClearOfTheBarIsLeftAlone() {
    XCTAssertNil(clamp(CGRect(x: 100, y: 200, width: 800, height: 600)))
    XCTAssertNil(
      clamp(CGRect(x: 100, y: 76, width: 800, height: 600)),
      "top edge exactly at the bar's bottom is clear")
  }

  func testADraggedWindowIsTranslatedDownToTheBar() {
    let frame = CGRect(x: 100, y: 20, width: 800, height: 600)
    let next = clamp(frame)
    XCTAssertEqual(next, CGRect(x: 100, y: 76, width: 800, height: 600), "same size, pushed down")
    XCTAssertEqual(next?.height, frame.height)
  }

  func testAMaximizedWindowShrinksFromTheTop() {
    // zoomed to the system visible frame: menu bar bottom (38) to the dock top (1100)
    let frame = CGRect(x: 0, y: 38, width: 1800, height: 1062)
    let next = clamp(frame)
    XCTAssertEqual(next, CGRect(x: 0, y: 76, width: 1800, height: 1024))
    XCTAssertEqual(next?.maxY, frame.maxY, "its bottom edge stays where it was")
  }

  func testATinyWindowAtTheTopIsTranslatedNotShrunk() {
    // an 80 pt window with its top above the bar, bottom nowhere near the dock
    let frame = CGRect(x: 10, y: 70, width: 400, height: 80)
    XCTAssertEqual(clamp(frame), CGRect(x: 10, y: 76, width: 400, height: 80))
  }

  func testGeometryMapsAppKitRectsIntoAXSpace() {
    // AppKit: bar top edge at 1169-76 = 1093 … bottom edge at 1169-38 = 1131;
    // visible frame bottom at 1100 ⇒ AX visibleBottom = 1169 - 1100 = 69? no:
    // screen frame 1800×1169 at origin 0 ⇒ visible frame is (0, 69, 1800, 1062) in
    // AppKit bottom-up (dock 69 pt): its minY 69 ⇒ AX visibleBottom = 1169 - 69 = 1100.
    let bar = NSRect(x: 0, y: 1169 - 76, width: 1800, height: 38)
    let visible = NSRect(x: 0, y: 69, width: 1800, height: 1062)
    let geo = WorkbarWindowClamp.geometry(
      barFrame: bar, visibleFrame: visible, primaryHeight: 1169)
    XCTAssertEqual(geo.barBottom, 76)
    XCTAssertEqual(geo.visibleBottom, 1100)
  }

  func testTheSpecCarriesTheClampFlag() throws {
    XCTAssertTrue(WorkbarSpec.default.clampWindows, "the clamp is on by default")

    let dir = URL(
      fileURLWithPath: "/tmp/sw-workbar-clamp-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // a spec written without the key keeps the clamp on
    let old = """
      {"id":"main","items":[{"id":"mic","kind":"toggle","action":"mic"}]}
      """
    try old.write(to: WorkbarSpec.path(in: dir), atomically: true, encoding: .utf8)
    XCTAssertTrue(WorkbarSpec.read(in: dir).clampWindows)

    // and an explicit false is read back, and written back
    let off = WorkbarSpec(id: "main", items: WorkbarSpec.defaultItems, clampWindows: false)
    WorkbarSpec.write(off, in: dir)
    XCTAssertFalse(WorkbarSpec.read(in: dir).clampWindows)
  }
}
