import XCTest
@testable import SkysuitApp

/// hovering a workboard WORKING ON row marks that run's WORKING
/// row in the timings window.
final class RunHighlightTests: XCTestCase {
  private func workingItem(_ id: String, _ code: String?) -> TimingsItemDetail {
    TimingsItemDetail(
      kind: "WORKING", code: code, priority: "P1", text: "t", detail: nil, at: nil, count: nil,
      id: id)
  }

  func testAWorkingRowPointsAtItsRunFromItsKey() {
    let h = RunHighlight.forWorkboardRow(kind: "working", key: "run:abc123", ref: "TABC", runs: [])
    XCTAssertEqual(h, RunHighlight(runId: "abc123", code: "TABC"))
  }

  func testNonWorkingRowsCarryNoRun() {
    XCTAssertNil(
      RunHighlight.forWorkboardRow(kind: "open", key: "item:4", ref: "ITEM-4", runs: []))
    XCTAssertNil(
      RunHighlight.forWorkboardRow(
        kind: "question", key: "book:2026-12-26:R001", ref: "R001", runs: []))
  }

  func testAWorkingRowWithoutAKeyFallsBackToItsRunningRunEntry() {
    let runs = [
      WorkboardRun(id: "old", at: nil, state: "failed"),
      WorkboardRun(id: "now", at: nil, state: "running"),
    ]
    let h = RunHighlight.forWorkboardRow(kind: "working", key: "", ref: "", runs: runs)
    XCTAssertEqual(h?.runId, "now")
  }

  func testTheMarkMatchesTheWorkingRowOfTheRun() {
    let h = RunHighlight(runId: "abc123", code: "TABC")
    XCTAssertTrue(h.matches(workingItem("abc123", "TABC")))
    XCTAssertFalse(h.matches(workingItem("zzz999", "TZZZ")))
    // the QUEUE row of the same request is not the working run
    let queued = TimingsItemDetail(
      kind: "QUEUE", code: "TABC", priority: nil, text: "q", detail: nil, at: nil, count: nil,
      id: "abc123")
    XCTAssertFalse(h.matches(queued))
    XCTAssertFalse(h.matches(nil))
  }

  func testARowWithoutAnIdMatchesOnTheFourCharCode() {
    let h = RunHighlight(runId: "abc123", code: "TABC")
    XCTAssertTrue(h.matches(workingItem("", "TABC")))
    XCTAssertFalse(h.matches(workingItem("", "TZZZ")))
  }

  func testTheBandIsTheWholeRowInsetFromTheWindowEdges() {
    let bounds = NSRect(x: 0, y: 0, width: 384, height: 200)
    let row = NSRect(x: 12, y: 40, width: 360, height: 34)
    let band = RunHighlight.band(rowRect: row, bounds: bounds)
    XCTAssertEqual(band.minX, 4)
    XCTAssertEqual(band.width, 376)
    XCTAssertEqual(band.minY, 41)
    XCTAssertEqual(band.height, 32)
  }

  func testTheWorkboardRowAndTheTimingsRowJoinOnTheRunId() throws {
    let feed = WorkboardFeed(
      at: nil,
      items: [
        WorkboardItem(
          key: "run:abc123", kind: "working", area: "workspace", ref: "TABC", title: "w",
          detail: nil, since: nil,
          runs: [WorkboardRun(id: "abc123", at: nil, state: "running")]),
        WorkboardItem(
          key: "run:zzz999", kind: "working", area: "workspace", ref: "TZZZ", title: "w2",
          detail: nil, since: nil, runs: nil),
      ])
    let rows = WorkboardLayout.build(feed).flatMap(\.rows)
    let mark = rows.first?.runHighlight
    XCTAssertEqual(mark?.runId, "abc123")
    let timings = try JSONDecoder().decode(
      TimingsFeed.self,
      from: Data(
        """
        {"at":"2026-12-26T17:45:00Z","turns":[],
         "working":{"at":"2026-12-26T17:45:00Z","count":2,"allowed":6,"items":[
           {"id":"zzz999","code":"TZZZ","at":"2026-12-26T17:44:00Z","text":"other","priority":"P1"},
           {"id":"abc123","code":"TABC","at":"2026-12-26T17:45:00Z","text":"mine","priority":"P1"}
         ]}}
        """.utf8))
    let trows = TimingsText.rows(
      timings, now: Date(timeIntervalSince1970: 1_800_000_000), window: .hour)
    let marked = trows.filter { mark?.matches($0.item) == true }
    XCTAssertEqual(marked.count, 1)
    XCTAssertEqual(marked.first?.item?.id, "abc123")
  }
}
