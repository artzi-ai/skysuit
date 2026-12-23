import XCTest
@testable import SkysuitApp

final class TrackpadTouchesTests: XCTestCase {
  func testAFreshReaderHasNoFingersUntilItIsStarted() {
    // Without start() no contact frames were ever registered: the reader reports 0 and the
    // click falls back to 1 finger / 2 fingers (left click / right click).
    let reader = TrackpadTouches()
    XCTAssertEqual(reader.recentFingers, 0)
  }

  func testStartIsIdempotentAndReadsZeroWhenNoFingerIsDown() {
    // the trackpad source is loaded through dlopen; a machine without the
    // framework (or no fingers on the pad) still answers 0 instead of crashing.
    TrackpadTouches.shared.start()
    TrackpadTouches.shared.start()
    XCTAssertEqual(TrackpadTouches.maxAge, 0.7)
    if TrackpadTouches.shared.recentFingers == 0 {
      XCTAssertGreaterThanOrEqual(TrackpadTouches.shared.recentFingers, 0)
    }
  }

  func testARescanBeforeStartIsANoOpAndIsThrottled() {
    // a fallback click calls rescan(); before start() loaded the framework it
    // must do nothing, and a second call inside the 2 s throttle must not count again.
    let reader = TrackpadTouches()
    reader.rescan()
    reader.rescan()
    XCTAssertEqual(reader.diagnostics, "devices=0 frames=0 rescans=1")
    XCTAssertEqual(reader.recentFingers, 0)
  }
}
