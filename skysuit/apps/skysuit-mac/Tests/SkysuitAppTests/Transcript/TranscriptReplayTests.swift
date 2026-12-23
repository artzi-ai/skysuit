import AppKit
import XCTest
@testable import SkysuitApp

final class TranscriptReplayTests: XCTestCase {
  private func entry(
    _ text: String, startedAt: String = "2026-12-15T21:06:53.998Z",
    interim: Bool = false, sourceKind: String = "microphone", sourceId: String = "mic"
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: startedAt, sourceId: sourceId, sourceKind: sourceKind,
      startedAt: startedAt, endedAt: startedAt,
      speaker: sourceKind == "agent" ? "Skysuit" : nil, speakers: nil,
      text: text, mark: nil, interim: interim
    )
  }

  func testEveryClosedRowIsReplayableAndALiveCaptionIsNot() {
    XCTAssertTrue(TranscriptLayout.replayable(entry("what's being said")))
    XCTAssertFalse(TranscriptLayout.replayable(entry("still being said", interim: true)))
    XCTAssertTrue(TranscriptLayout.replayable(entry("hello", sourceKind: "agent", sourceId: "skysuit")))
  }

  func testTheSpeakerSitsAtTheRowsTopRightInsideItsPadding() {
    let e = entry("what's being said")
    let width = TranscriptLayout.width
    let height = TranscriptLayout.rowHeight(e, width: width)
    let row = NSRect(x: 0, y: 0, width: width, height: height)
    let icon = TranscriptLayout.replayIconRect(in: row)
    XCTAssertEqual(icon.width, TranscriptLayout.replaySize)
    XCTAssertEqual(icon.height, TranscriptLayout.replaySize)
    XCTAssertEqual(icon.maxX, row.maxX - TranscriptLayout.padding)
    XCTAssertEqual(icon.maxY, row.maxY - TranscriptLayout.padding)
    XCTAssertTrue(row.contains(icon))
    let ack = TranscriptLayout.ackHitRect(in: row)
    XCTAssertLessThanOrEqual(TranscriptLayout.tagRightEdge(row: row), ack.minX)
    XCTAssertEqual(ack.minX - TranscriptLayout.tagRightEdge(row: row), TranscriptLayout.replayGap)
  }

  func testTheClickTargetSurroundsTheSpeakerAndStaysInsideTheRow() {
    let e = entry("what's being said")
    let width = TranscriptLayout.width
    let height = TranscriptLayout.rowHeight(e, width: width)
    let row = NSRect(x: 0, y: 0, width: width, height: height)
    let icon = TranscriptLayout.replayIconRect(in: row)
    let hit = TranscriptLayout.replayHitRect(in: row)
    XCTAssertEqual(hit.width, TranscriptLayout.replayHit)
    XCTAssertEqual(hit.height, TranscriptLayout.replayHit)
    XCTAssertEqual(hit.midX, icon.midX, accuracy: 0.001)
    XCTAssertEqual(hit.midY, icon.midY, accuracy: 0.001)
    XCTAssertTrue(hit.contains(icon))
    XCTAssertTrue(row.contains(hit))
  }

  func testTheSpeakerGlyphPaintsInkInsideItsBox() {
    let side = Int(TranscriptLayout.replaySize)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    TranscriptLayout.drawReplayGlyph(
      in: NSGraphicsContext.current!.cgContext,
      rect: NSRect(x: 0, y: 0, width: side, height: side),
      color: .white
    )
    NSGraphicsContext.restoreGraphicsState()
    var lit = 0
    for y in 0..<side {
      for x in 0..<side {
        if let c = rep.colorAt(x: x, y: y), c.redComponent > 0.3 { lit += 1 }
      }
    }
    XCTAssertGreaterThan(lit, side, "the loudspeaker must paint visible ink")
  }

  func testAClickOnTheReplayButtonCallsOnReplay() {
    let view = ReplayButtonView(
      frame: NSRect(x: 0, y: 0, width: TranscriptLayout.replayHit, height: TranscriptLayout.replayHit)
    )
    var taps = 0
    view.onReplay = { taps += 1 }
    let event = NSEvent.mouseEvent(
      with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
    )!
    view.mouseDown(with: event)
    XCTAssertEqual(taps, 1)
    XCTAssertNotNil(view.hitTest(NSPoint(x: 2, y: 2)))
    XCTAssertNil(view.hitTest(NSPoint(x: -1, y: 2)))
  }
}
