import XCTest
@testable import SkysuitApp

/// hovering a WORKING (run) or QUEUE (waiting thought) row in the
/// timings window highlights the workboard items it belongs to — the reverse of
/// the workboard → timings mark.
final class TimingsHighlightTests: XCTestCase {
  private func workingItem(id: String?, code: String? = "TABC") -> TimingsItemDetail {
    TimingsItemDetail(
      kind: "WORKING", code: code, priority: "P1", text: "t", detail: nil, at: nil, count: nil,
      id: id)
  }

  private func queueItem(_ text: String, id: String? = "m1", code: String? = "QM00")
    -> TimingsItemDetail
  {
    TimingsItemDetail(
      kind: "QUEUE", code: code, priority: "P2", text: text, detail: nil, at: "2026-12-26T18:04:00Z",
      count: 1, id: id)
  }

  private func row(
    _ kind: String, key: String, ref: String = "", title: String, detail: String? = nil,
    runs: [WorkboardRun] = []
  ) -> WorkboardRow {
    WorkboardRow(
      key: key, kind: kind, title: title, ref: ref, detail: detail, area: "workspace", since: nil,
      runs: runs)
  }

  // MARK: the WORKING (run) join

  func testAWorkingRowPointsAtItsRunAndTheItemsThatNameIt() {
    let h = TimingsHighlight(item: workingItem(id: "abc123"))
    XCTAssertEqual(h?.kind, "WORKING")
    XCTAssertEqual(h?.label, "WORKING TABC")
    // the WORKING ON row of that run
    XCTAssertTrue(h!.matches(row("working", key: "run:abc123", ref: "TABC", title: "w")))
    // an OPEN / NEEDS YOUR WORD item whose runs history names the run
    XCTAssertTrue(
      h!.matches(
        row(
          "open", key: "book:2026-12-26:R149", ref: "R149", title: "open thing",
          runs: [WorkboardRun(id: "abc123", at: nil, state: "running")])))
    XCTAssertTrue(
      h!.matches(
        row(
          "question", key: "item:4", ref: "ITEM-4", title: "question",
          runs: [WorkboardRun(id: "old000", at: nil, state: "completed"),
                 WorkboardRun(id: "abc123", at: nil, state: "completed")])))
    // another run's row is not marked
    XCTAssertFalse(
      h!.matches(
        row(
          "working", key: "run:zzz999", ref: "TZZZ", title: "w2",
          runs: [WorkboardRun(id: "zzz999", at: nil, state: "running")])))
    XCTAssertFalse(h!.matches(row("question", key: "item:5", ref: "ITEM-5", title: "q")))
  }

  func testTheFourCharCodeIsTheFallbackForAWorkingRow() {
    let h = TimingsHighlight(item: workingItem(id: "abc123", code: "TABC"))
    XCTAssertTrue(h!.matches(row("working", key: "", ref: "tabc", title: "no key")))
    XCTAssertFalse(h!.matches(row("working", key: "", ref: "TZZZ", title: "other")))
    // the code never matches a non-working row
    XCTAssertFalse(h!.matches(row("open", key: "item:4", ref: "TABC", title: "open")))
  }

  // MARK: the QUEUE (waiting thought) join

  func testAQueueRowJoinsOnTheAsksWords() {
    let h = TimingsHighlight(
      item: queueItem("allow me to collapse the workboard lists so i see the count"))
    XCTAssertEqual(h?.kind, "QUEUE")
    XCTAssertTrue(
      h!.matches(
        row("open", key: "book:2026-12-26:R143", ref: "R143",
            title: "Workboard lists collapse on title click")))
    XCTAssertTrue(
      h!.matches(
        row("question", key: "item:130", ref: "ITEM-130",
            title: "workboard card collapse lists to their title and count")))
    // an unrelated item does not match
    XCTAssertFalse(
      h!.matches(row("question", key: "item:20", ref: "ITEM-20", title: "clean macOS VM setup")))
  }

  func testAQueueRowDoesNotMatchASingleVagueWord() {
    let h = TimingsHighlight(item: queueItem("the workboard thing please"))
    // "workboard" alone is not a match — two shared significant words are needed
    XCTAssertFalse(h!.matches(row("open", key: "o1", title: "workboard card position")))
    let one = TimingsHighlight(item: queueItem("calculator please"))
    XCTAssertFalse(
      one!.matches(row("open", key: "o1", title: "open the calculator app")),
      "one shared word is never enough")
  }

  func testWordsDropStopWordsAndShortWordsAndTrimAPlural() {
    let w = TimingsHighlight.words(in: "The LISTS are ON the workboard, 12 items — lists!")
    XCTAssertTrue(w.contains("list"))
    XCTAssertTrue(w.contains("workboard"))
    XCTAssertTrue(w.contains("item"))
    XCTAssertFalse(w.contains("the"))
    XCTAssertFalse(w.contains("on"))
    XCTAssertFalse(w.contains("are"))
    XCTAssertTrue(TimingsHighlight.words(in: "lists").contains("list"))
    XCTAssertTrue(TimingsHighlight.words(in: "files").contains("file"))
  }

  func testANonItemRowKindCarriesNoHighlight() {
    let other = TimingsItemDetail(
      kind: "OTHER", code: "X", priority: nil, text: "t", detail: nil, at: nil, count: nil, id: "x")
    XCTAssertNil(TimingsHighlight(item: other))
    XCTAssertNil(TimingsHighlight(item: nil))
  }

  // MARK: the workboard view draws the band

  private func bluePixels(_ rep: NSBitmapImageRep) -> Int {
    var n = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
      for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        if c.blueComponent > c.redComponent + 0.04 { n += 1 }
      }
    }
    return n
  }

  func testTheViewBandsEveryMatchedRowAndClearsOnNil() throws {
    let feed = WorkboardFeed(
      at: nil,
      items: [
        WorkboardItem(
          key: "run:abc123", kind: "working", area: "workspace", ref: "TABC", title: "working on it",
          detail: nil, since: nil,
          runs: [WorkboardRun(id: "abc123", at: nil, state: "running")]),
        WorkboardItem(
          key: "book:2026-12-26:R149", kind: "open", area: "workspace", ref: "R149",
          title: "open thing", detail: nil, since: nil,
          runs: [WorkboardRun(id: "abc123", at: nil, state: "running")]),
        WorkboardItem(
          key: "run:zzz999", kind: "working", area: "workspace", ref: "TZZZ", title: "other run",
          detail: nil, since: nil, runs: nil),
      ])
    let sections = WorkboardLayout.build(feed)
    let size = WorkboardLayout.size(sections: sections)
    let view = WorkboardView(frame: NSRect(origin: .zero, size: size))
    view.sections = sections
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let plain = bluePixels(rep)
    // the run's WORKING ON row AND its OPEN row are banded (two bands)
    view.timingsHighlight = TimingsHighlight(item: workingItem(id: "abc123"))
    view.cacheDisplay(in: view.bounds, to: rep)
    let banded = bluePixels(rep)
    XCTAssertGreaterThan(banded, plain + 100)
    // the other run's highlight bands nothing (no workboard row names it)
    view.timingsHighlight = TimingsHighlight(item: workingItem(id: "qqq777", code: "TQQQ"))
    view.cacheDisplay(in: view.bounds, to: rep)
    XCTAssertEqual(bluePixels(rep), plain)
    // a queue ask bands the item whose title shares its words
    view.timingsHighlight = TimingsHighlight(item: queueItem("open thing please"))
    view.cacheDisplay(in: view.bounds, to: rep)
    XCTAssertGreaterThan(bluePixels(rep), plain + 40)
    // clearing draws the plain card again
    view.timingsHighlight = nil
    view.cacheDisplay(in: view.bounds, to: rep)
    XCTAssertEqual(bluePixels(rep), plain)
  }

  // MARK: the timings feed's own rows carry a joinable item

  func testTheHoveredWorkingRowJoinsTheWorkboardFeedOnTheRunId() throws {
    let timings = try JSONDecoder().decode(
      TimingsFeed.self,
      from: Data(
        """
        {"at":"2026-12-26T18:00:00Z","turns":[],
         "working":{"at":"2026-12-26T18:00:00Z","count":1,"allowed":6,"items":[
           {"id":"abc123","code":"TABC","at":"2026-12-26T17:55:00Z","text":"mine","priority":"P1"}
         ]}}
        """.utf8))
    let rows = TimingsText.rows(
      timings, now: Date(timeIntervalSince1970: 1_800_000_000), window: .hour)
    let item = try XCTUnwrap(rows.first(where: { $0.item?.id == "abc123" })?.item)
    let h = try XCTUnwrap(TimingsHighlight(item: item))
    let board = WorkboardLayout.build(
      WorkboardFeed(
        at: nil,
        items: [
          WorkboardItem(
            key: "run:abc123", kind: "working", area: "workspace", ref: "TABC", title: "mine",
            detail: nil, since: nil,
            runs: [WorkboardRun(id: "abc123", at: nil, state: "running")])
        ])
    ).flatMap(\.rows)
    XCTAssertEqual(board.filter { h.matches($0) }.count, 1)
  }
}
