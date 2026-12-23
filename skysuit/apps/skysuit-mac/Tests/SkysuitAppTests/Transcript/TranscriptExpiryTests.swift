import AppKit
import XCTest
@testable import SkysuitApp

final class TranscriptExpiryTests: XCTestCase {
  private func entry(
    _ text: String, startedAt: String, endedAt: String, interim: Bool = false, sourceId: String = "mic"
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: endedAt, sourceId: sourceId, sourceKind: sourceId == "mic" ? "microphone" : "system",
      startedAt: startedAt, endedAt: endedAt,
      speaker: nil, speakers: nil, text: text, mark: nil, interim: interim
    )
  }

  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  private func micRows(_ n: Int) -> [TranscriptEntry] {
    (0..<n).map { i in
      entry(
        "message \(i)",
        startedAt: String(format: "2026-12-15T10:00:%02d.000Z", i * 2),
        endedAt: String(format: "2026-12-15T10:00:%02d.000Z", i * 2 + 1)
      )
    }
  }

  func testEachRowLeavesOnItsOwnClock() {
    let rows = micRows(4)
    XCTAssertEqual(
      TranscriptLayout.shown(rows, now: at("2026-12-15T10:00:10.999Z")).map { TranscriptLayout.caption($0) },
      ["message 0", "message 1", "message 2", "message 3"]
    )
    XCTAssertEqual(
      TranscriptLayout.shown(rows, now: at("2026-12-15T10:00:11.000Z")).map { TranscriptLayout.caption($0) },
      ["message 1", "message 2", "message 3"]
    )
    XCTAssertEqual(
      TranscriptLayout.shown(rows, now: at("2026-12-15T10:00:13.000Z")).map { TranscriptLayout.caption($0) },
      ["message 2", "message 3"]
    )
    XCTAssertEqual(TranscriptLayout.shown(rows, now: at("2026-12-15T10:00:17.000Z")).count, 0)
  }

  func testASingleRowLeavesAtItsOwnTTL() {
    let row = micRows(1)[0]
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T10:00:10.999Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T10:00:11.000Z")).count, 0)
  }

  func testAnExpiredRowNeverComesBackWhenTheNextOneLands() {
    let a = entry("old message", startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:01.000Z")
    let b = entry("new message", startedAt: "2026-12-15T10:00:40.000Z", endedAt: "2026-12-15T10:00:41.000Z")
    let shown = TranscriptLayout.shown([a, b], now: at("2026-12-15T10:00:45.000Z"))
    XCTAssertEqual(shown.map { TranscriptLayout.caption($0) }, ["new message"])
    let c = entry("another", startedAt: "2026-12-15T10:00:42.000Z", endedAt: "2026-12-15T10:00:42.000Z")
    XCTAssertEqual(
      TranscriptLayout.shown([a, b, c], now: at("2026-12-15T10:00:43.000Z")).map { TranscriptLayout.caption($0) },
      ["new message", "another"]
    )
  }

  func testARowStaysItsFullOwnLifetimeEvenWhenANewerRowEndsLater() {
    let a = entry("first", startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:01.000Z")
    let b = entry("second", startedAt: "2026-12-15T10:00:08.000Z", endedAt: "2026-12-15T10:00:09.000Z")
    XCTAssertEqual(
      TranscriptLayout.shown([a, b], now: at("2026-12-15T10:00:10.000Z")).map { TranscriptLayout.caption($0) },
      ["first", "second"]
    )
    XCTAssertEqual(
      TranscriptLayout.shown([a, b], now: at("2026-12-15T10:00:12.000Z")).map { TranscriptLayout.caption($0) },
      ["second"]
    )
  }

  func testEchoRowsAreNotShown() {
    var rows = micRows(2)
    rows.append(
      TranscriptEntry(
        at: "2026-12-15T10:00:05.000Z", sourceId: "mic", sourceKind: "microphone",
        startedAt: "2026-12-15T10:00:04.000Z", endedAt: "2026-12-15T10:00:05.000Z",
        speaker: nil, speakers: nil, text: "echo", mark: nil, interim: nil, echo: true
      )
    )
    let shown = TranscriptLayout.shown(rows, now: at("2026-12-15T10:00:06.000Z"))
    XCTAssertEqual(shown.map { TranscriptLayout.caption($0) }, ["message 0", "message 1"])
  }

  func testALateArrivalGetsItsOwnClockFromWhenItArrived() {
    // whisper on a slow Mac delivers a final 28–103 s after the speech ended
    // (measured in the clean VM): the row's clock starts at its arrival (`at`,
    // the write instant), never at the speech end that pre-dates the arrival.
    let late = TranscriptEntry(
      at: "2026-12-15T10:01:30.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:02.000Z",
      speaker: nil, speakers: nil, text: "late words", mark: nil
    )
    XCTAssertEqual(TranscriptLayout.shown([late], now: at("2026-12-15T10:01:30.000Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.shown([late], now: at("2026-12-15T10:01:39.999Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.shown([late], now: at("2026-12-15T10:01:40.000Z")).count, 0)
    XCTAssertEqual(TranscriptLayout.expiry(late), at("2026-12-15T10:01:40.000Z"))
  }

  func testALiveCaptionNeverExpires() {
    let live = entry("still talking", startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:10.000Z", interim: true)
    let muchLater = at("2026-12-15T11:00:00.000Z")
    XCTAssertEqual(TranscriptLayout.shown([live], now: muchLater).count, 1)
    XCTAssertEqual(TranscriptLayout.rowAlpha(live, now: muchLater), 1)
  }

  func testEachRowFadesBeforeItsOwnExpiry() {
    let rows = micRows(2)
    let a = rows[0], b = rows[1]
    XCTAssertEqual(TranscriptLayout.rowAlpha(a, now: at("2026-12-15T10:00:08.500Z")), 1, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.rowAlpha(a, now: at("2026-12-15T10:00:09.750Z")), 0.5, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.rowAlpha(a, now: at("2026-12-15T10:00:11.000Z")), 0, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.rowAlpha(b, now: at("2026-12-15T10:00:09.750Z")), 1, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.rowAlpha(b, now: at("2026-12-15T10:00:11.750Z")), 0.5, accuracy: 0.0001)
  }

  func testTheNextEventIsTheEarliestOwnFadeStartOrExpiry() {
    let rows = micRows(2)
    XCTAssertEqual(TranscriptLayout.nextEvent(rows, now: at("2026-12-15T10:00:05.000Z")), at("2026-12-15T10:00:08.500Z"))
    XCTAssertEqual(TranscriptLayout.nextEvent(rows, now: at("2026-12-15T10:00:09.000Z")), at("2026-12-15T10:00:10.500Z"))
    XCTAssertEqual(TranscriptLayout.nextEvent(rows, now: at("2026-12-15T10:00:11.000Z")), at("2026-12-15T10:00:13.000Z"))
    XCTAssertNil(TranscriptLayout.nextEvent(rows, now: at("2026-12-15T10:00:14.000Z")))
    let live = entry("still talking", startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:10.000Z", interim: true)
    XCTAssertNil(TranscriptLayout.nextEvent([live], now: at("2026-12-15T10:00:05.000Z")))
  }

  func testThePanelIsFittedToTheScreenByDroppingTheOldestClosedRows() {
    let long = String(repeating: "word ", count: 40)
    let rows = (0..<4).map { i in
      entry(
        "row \(i) \(long)",
        startedAt: String(format: "2026-12-15T10:00:%02d.000Z", i),
        endedAt: String(format: "2026-12-15T10:00:%02d.000Z", i)
      )
    }
    let width = TranscriptLayout.width
    let full = TranscriptLayout.height(for: rows, width: width, contexts: [:])
    let oneRow = TranscriptLayout.height(for: [rows[3]], width: width, contexts: [:])
    let fitted = TranscriptLayout.fitted(rows, width: width, history: [], maxHeight: oneRow + 4)
    XCTAssertLessThan(fitted.count, rows.count)
    XCTAssertEqual(fitted.last?.text, rows.last?.text)
    XCTAssertLessThanOrEqual(
      TranscriptLayout.height(for: fitted, width: width, contexts: [:]), oneRow + 4
    )
    XCTAssertGreaterThan(full, oneRow + 4)
    let live = entry("still talking", startedAt: "2026-12-15T10:00:09.000Z", endedAt: "2026-12-15T10:00:09.000Z", interim: true)
    let withLive = TranscriptLayout.fitted([live] + rows, width: width, history: [], maxHeight: oneRow + 4)
    XCTAssertEqual(withLive.first?.interim, true)
  }
}
