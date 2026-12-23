import AppKit
import XCTest
@testable import SkysuitApp

final class TranscriptAcknowledgeTests: XCTestCase {
  private func entry(_ text: String, acked: Bool = false) -> TranscriptEntry {
    TranscriptEntry(
      at: "2026-12-18T07:55:46.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-18T07:55:46.000Z", endedAt: "2026-12-18T07:55:46.000Z",
      speaker: "Skysuit", speakers: nil, text: text,
      mark: acked
        ? TranscriptMark(
          act: false, acknowledged: true, by: "Ava", reason: "acknowledged",
          at: "2026-12-18T07:56:10.000Z")
        : nil
    )
  }

  private func row(_ e: TranscriptEntry) -> NSRect {
    let width = TranscriptLayout.width
    let height = TranscriptLayout.rowHeight(e, width: width)
    return NSRect(x: 0, y: 0, width: width, height: height)
  }

  private func litPixels(_ draw: (CGContext) -> Void) -> Int {
    let side = Int(TranscriptLayout.ackSize)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    draw(NSGraphicsContext.current!.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    var lit = 0
    for y in 0..<side {
      for x in 0..<side {
        if let c = rep.colorAt(x: x, y: y), c.redComponent > 0.3 { lit += 1 }
      }
    }
    return lit
  }

  func testTheAcknowledgeButtonSitsBetweenTheTagAndTheLoudspeaker() {
    let e = entry("a reply being spoken")
    let r = row(e)
    let replay = TranscriptLayout.replayHitRect(in: r)
    let ack = TranscriptLayout.ackHitRect(in: r)
    XCTAssertEqual(ack.width, TranscriptLayout.ackHit)
    XCTAssertEqual(ack.height, TranscriptLayout.ackHit)
    XCTAssertTrue(r.contains(ack), "the acknowledge target stays inside its row")
    XCTAssertLessThanOrEqual(ack.maxX, replay.minX, "left of the loudspeaker, no overlap")
    XCTAssertEqual(replay.minX - ack.maxX, TranscriptLayout.ackGap)
    XCTAssertEqual(ack.midY, replay.midY, accuracy: 0.001)
    XCTAssertLessThanOrEqual(TranscriptLayout.tagRightEdge(row: r), ack.minX)
    XCTAssertEqual(
      ack.minX - TranscriptLayout.tagRightEdge(row: r), TranscriptLayout.replayGap)
    let icon = TranscriptLayout.ackIconRect(in: r)
    XCTAssertEqual(icon.width, TranscriptLayout.ackSize)
    XCTAssertEqual(icon.midX, ack.midX, accuracy: 0.001)
    XCTAssertEqual(icon.midY, ack.midY, accuracy: 0.001)
  }

  func testTheClearButtonSitsLeftOfTheAcknowledgeWhileAcknowledged() {
    let e = entry("acknowledged", acked: true)
    let r = row(e)
    let ack = TranscriptLayout.ackHitRect(in: r)
    let clear = TranscriptLayout.clearHitRect(in: r)
    XCTAssertEqual(clear.width, TranscriptLayout.ackHit)
    XCTAssertTrue(r.contains(clear))
    XCTAssertLessThanOrEqual(clear.maxX, ack.minX)
    XCTAssertEqual(ack.minX - clear.maxX, TranscriptLayout.ackGap)
    XCTAssertLessThanOrEqual(TranscriptLayout.tagRightEdge(row: r, acknowledged: true), clear.minX)
    XCTAssertEqual(
      clear.minX - TranscriptLayout.tagRightEdge(row: r, acknowledged: true),
      TranscriptLayout.replayGap)
    XCTAssertGreaterThan(
      TranscriptLayout.tagRightEdge(row: r, acknowledged: false),
      TranscriptLayout.tagRightEdge(row: r, acknowledged: true))
  }

  func testAckableIsTheSameClosedRowSetAsTheLoudspeaker() {
    XCTAssertTrue(TranscriptLayout.ackable(entry("closed")))
    let live = TranscriptEntry(
      at: "2026-12-18T07:55:46.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-18T07:55:46.000Z", endedAt: "2026-12-18T07:55:46.000Z",
      speaker: nil, speakers: nil, text: "still said", mark: nil, interim: true
    )
    XCTAssertFalse(TranscriptLayout.ackable(live))
  }

  func testTheAckGlyphPaintsInkInsideItsBox() {
    let lit = litPixels { ctx in
      TranscriptLayout.drawAckGlyph(
        in: ctx, rect: NSRect(x: 0, y: 0, width: 16, height: 16), color: .white)
    }
    XCTAssertGreaterThan(lit, 16, "the check mark must paint visible ink")
  }

  func testTheClearGlyphPaintsInkInsideItsBox() {
    let lit = litPixels { ctx in
      TranscriptLayout.drawClearGlyph(
        in: ctx, rect: NSRect(x: 0, y: 0, width: 16, height: 16), color: .white)
    }
    XCTAssertGreaterThan(lit, 16, "the clear × must paint visible ink")
  }

  func testAClickOnTheMarkButtonCallsItsTap() {
    let view = MarkButtonView(
      frame: NSRect(x: 0, y: 0, width: TranscriptLayout.ackHit, height: TranscriptLayout.ackHit),
      kind: .acknowledge)
    var taps = 0
    view.onTap = { taps += 1 }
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
