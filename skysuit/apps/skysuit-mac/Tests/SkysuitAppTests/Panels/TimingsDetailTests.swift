import XCTest
@testable import SkysuitApp

final class TimingsDetailTests: XCTestCase {
  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  private func feed(_ json: String) throws -> TimingsFeed {
    try JSONDecoder().decode(TimingsFeed.self, from: Data(json.utf8))
  }

  private func workingItem(
    kind: String = "WORKING", code: String? = "SABC", priority: String? = "P2",
    text: String = "the whole ask text", detail: String? = "replying", at: String? = "2026-12-26T17:01:40.000Z",
    count: Int? = nil, id: String? = "whgy6pzvy"
  ) -> TimingsItemDetail {
    TimingsItemDetail(
      kind: kind, code: code, priority: priority, text: text, detail: detail, at: at, count: count,
      id: id)
  }

  private let itemsFeed = """
  {
    "at": "2026-12-26T17:10:00.000Z",
    "turns": [],
    "avg": null,
    "cost": null,
    "queue": {
      "at": "2026-12-26T17:10:00.000Z",
      "waiting": 2, "running": 1,
      "oldestAt": "2026-12-26T17:04:00.000Z",
      "oldestMs": 360000,
      "items": [
        {"id": "m1", "code": "QM00", "at": "2026-12-26T17:04:00.000Z", "count": 3,
         "priority": "P1",
         "text": "We can't have that long of a queue. We need to understand the whole thing"}
      ]
    },
    "working": {
      "at": "2026-12-26T17:10:00.000Z",
      "count": 1, "allowed": 3,
      "items": [
        {"id": "whgy6pzvy", "code": "SW60", "at": "2026-12-26T17:06:00.000Z",
         "priority": "P2", "short": "adding hover",
         "text": "adding hover details to the timings rows next",
         "detail": "skysuit TimingsPanel.swift + new TimingsDetailPanel.swift, tests, build"}
      ]
    }
  }
  """

  // MARK: the rows carry their item (the hover floaty resolves a row back to it)

  func testQueueAndWorkingItemRowsCarryTheirItemDetail() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let rows = TimingsText.rows(try feed(itemsFeed), now: now)
    let q = try XCTUnwrap(rows.first(where: { $0.item?.kind == "QUEUE" }))
    XCTAssertEqual(q.item?.code, "QM00")
    XCTAssertEqual(q.item?.priority, "P1")
    XCTAssertEqual(q.item?.count, 3)
    XCTAssertEqual(q.item?.id, "m1")
    XCTAssertEqual(
      q.item?.text,
      "We can't have that long of a queue. We need to understand the whole thing")

    let w = try XCTUnwrap(rows.first(where: { $0.item?.kind == "WORKING" }))
    XCTAssertEqual(w.item?.code, "SW60")
    XCTAssertEqual(w.item?.priority, "P2")
    XCTAssertEqual(w.item?.id, "whgy6pzvy")
    XCTAssertEqual(
      w.item?.detail, "skysuit TimingsPanel.swift + new TimingsDetailPanel.swift, tests, build")
    XCTAssertNil(w.item?.count)
  }

  func testHeaderRowsCarryNoItem() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let rows = TimingsText.rows(try feed(itemsFeed), now: now)
    for row in rows where row.label == "QUEUE" || row.label == "WORKING" || row.label == "oldest" {
      XCTAssertNil(row.item)
    }
  }

  func testItemHitFindsOnlyTheItemRows() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let f = try feed(itemsFeed)
    let rows = TimingsText.rows(f, now: now)
    let view = TimingsView(
      frame: NSRect(origin: .zero, size: TimingsLayout.size(rows: rows)))
    view.feed = f
    view.now = now
    for (i, row) in rows.enumerated() {
      let rect = TimingsLayout.rowRect(index: i, rows: rows)
      let hit = view.itemHit(at: NSPoint(x: rect.midX, y: rect.midY))
      if row.item == nil {
        // an item row can sit under a header's rect only if layouts overlap —
        // they do not (rowRect bands are disjoint); headers and `oldest` never hit
        XCTAssertNil(hit, "row \(i) \(row.label) should not be hoverable")
      } else {
        XCTAssertEqual(hit?.item, row.item, "row \(i) \(row.label) should be hoverable")
      }
    }
  }

  // MARK: the hover survives a re-render 

  /// The hover callbacks a view fired — a CLASS, because the view's closure
  /// mutates it: returning a plain Array snapshots it and the test would read
  /// the empty copy forever.
  final class HoverCalls {
    var all: [(TimingsItemDetail?, NSRect)] = []
    var last: (TimingsItemDetail?, NSRect)? { all.last }
  }

  private func timedView(_ f: TimingsFeed, now: Date) -> (TimingsView, HoverCalls) {
    let rows = TimingsText.rows(f, now: now)
    let view = TimingsView(frame: NSRect(origin: .zero, size: TimingsLayout.size(rows: rows)))
    view.feed = f
    view.now = now
    let calls = HoverCalls()
    view.onHover = { item, rect in calls.all.append((item, rect)) }
    return (view, calls)
  }

  func testHoverKeyIsTheItemIdentity() {
    XCTAssertEqual(
      TimingsView.hoverKey(workingItem(id: "abc")), TimingsView.hoverKey(workingItem(id: "abc")))
    XCTAssertNotEqual(
      TimingsView.hoverKey(workingItem(id: "abc")), TimingsView.hoverKey(workingItem(id: "xyz")))
    // the kind is part of the key: the same id under QUEUE and WORKING differs
    XCTAssertNotEqual(
      TimingsView.hoverKey(workingItem(kind: "QUEUE", id: "abc")),
      TimingsView.hoverKey(workingItem(kind: "WORKING", id: "abc")))
  }

  private let grownFeed = """
  {
    "at": "2026-12-26T17:10:00.000Z",
    "turns": [],
    "queue": {
      "at": "2026-12-26T17:10:00.000Z", "waiting": 2, "running": 1,
      "items": [
        {"id": "m1", "code": "QM00", "at": "2026-12-26T17:04:00.000Z", "count": 3,
         "priority": "P1", "text": "We can't have that long of a queue."}
      ]
    },
    "working": {
      "at": "2026-12-26T17:10:00.000Z", "count": 2, "allowed": 6,
      "items": [
        {"id": "whgy6pzvy", "code": "SW60", "at": "2026-12-26T17:06:00.000Z",
         "priority": "P2", "text": "adding hover details to the timings rows next",
         "detail": "skysuit TimingsPanel.swift"},
        {"id": "newrun", "code": "SNEW", "at": "2026-12-26T17:09:00.000Z",
         "priority": "P2", "text": "a new working run"}
      ]
    }
  }
  """

  private let endedFeed = """
  {
    "at": "2026-12-26T17:10:00.000Z",
    "turns": [],
    "queue": {
      "at": "2026-12-26T17:10:00.000Z", "waiting": 2, "running": 1,
      "items": [
        {"id": "m1", "code": "QM00", "at": "2026-12-26T17:04:00.000Z", "count": 3,
         "priority": "P1", "text": "We can't have that long of a queue."}
      ]
    },
    "working": {"at": "2026-12-26T17:10:00.000Z", "count": 0, "allowed": 6, "items": []}
  }
  """

  func testRefreshHoverFollowsTheRowWhenTheFeedShifts() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let (view, calls) = timedView(try feed(itemsFeed), now: now)
    let rows = TimingsText.rows(view.feed, now: now)
    let qi = try XCTUnwrap(rows.firstIndex(where: { $0.item?.kind == "QUEUE" }))
    let rect = TimingsLayout.rowRect(index: qi, rows: rows)
    view.hover(at: NSPoint(x: rect.midX, y: rect.midY))
    XCTAssertEqual(calls.last?.0?.code, "QM00")

    // the feed grows: a second WORKING item is added → the window grows, the
    // hovered row moves down
    let grown = try feed(grownFeed)
    view.feed = grown
    view.now = now
    view.refreshHover()
    let after = TimingsText.rows(grown, now: now)
    let qi2 = try XCTUnwrap(after.firstIndex(where: { $0.item?.kind == "QUEUE" }))
    XCTAssertEqual(calls.last?.0?.code, "QM00", "the floaty still shows the hovered item")
    XCTAssertEqual(
      calls.last?.1, TimingsLayout.rowRect(index: qi2, rows: after),
      "the floaty's row rect follows the shifted row")
  }

  func testRefreshHoverHidesWhenTheItemIsGone() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let (view, calls) = timedView(try feed(itemsFeed), now: now)
    let rows = TimingsText.rows(view.feed, now: now)
    let wi = try XCTUnwrap(rows.firstIndex(where: { $0.item?.kind == "WORKING" }))
    let rect = TimingsLayout.rowRect(index: wi, rows: rows)
    view.hover(at: NSPoint(x: rect.midX, y: rect.midY))
    XCTAssertNotNil(calls.last?.0)

    // the run ended: the working list is empty now
    view.feed = try feed(endedFeed)
    view.refreshHover()
    XCTAssertNil(calls.last?.0, "the floaty hides when the hovered item went away")
    XCTAssertFalse(view.hasHover)
  }

  func testRefreshHoverIsQuietWithNoHover() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let (view, calls) = timedView(try feed(itemsFeed), now: now)
    view.refreshHover()
    XCTAssertTrue(calls.all.isEmpty)
  }

  // MARK: the hover target is the WHOLE row and survives a re-render 

  func testItemHitCoversTheWholeRowWidth() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let f = try feed(itemsFeed)
    let rows = TimingsText.rows(f, now: now)
    let view = TimingsView(frame: NSRect(origin: .zero, size: TimingsLayout.size(rows: rows)))
    view.feed = f
    view.now = now
    let wi = try XCTUnwrap(rows.firstIndex(where: { $0.item != nil }))
    let rect = TimingsLayout.rowRect(index: wi, rows: rows)
    for x in [CGFloat(2), rect.minX + 4, rect.maxX - 4, view.bounds.width - 2] {
      let hit = view.itemHit(at: NSPoint(x: x, y: rect.midY))
      XCTAssertEqual(hit?.item, rows[wi].item, "x=\(x) is on the row and must hover it")
    }
    XCTAssertNil(
      view.itemHit(at: NSPoint(x: rect.midX, y: view.bounds.height - 2)),
      "the top padding is off the rows")
  }

  func testMouseExitedWithThePointerStillInsideKeepsTheHover() throws {
    let now = at("2026-12-26T17:10:00.000Z")
    let (view, calls) = timedView(try feed(itemsFeed), now: now)
    let rows = TimingsText.rows(view.feed, now: now)
    let wi = try XCTUnwrap(rows.firstIndex(where: { $0.item?.kind == "WORKING" }))
    let rect = TimingsLayout.rowRect(index: wi, rows: rows)
    view.hover(at: NSPoint(x: rect.midX, y: rect.midY))
    XCTAssertNotNil(calls.last?.0)
    view.exited(at: NSPoint(x: rect.midX, y: rect.midY))
    XCTAssertTrue(view.hasHover, "a synthetic exit with the pointer inside must not clear the hover")
    XCTAssertNotNil(calls.last?.0)
    view.exited(at: NSPoint(x: -20, y: -20))
    XCTAssertFalse(view.hasHover, "a real exit clears the hover")
    XCTAssertNil(calls.last?.0)
  }

  func testTrackingAreaIsBuiltOnce() {
    let view = TimingsView(frame: NSRect(x: 0, y: 0, width: 384, height: 300))
    view.updateTrackingAreas()
    view.updateTrackingAreas()
    view.updateTrackingAreas()
    XCTAssertEqual(
      view.trackingAreas.count, 1,
      "the hover tracking area is not rebuilt on every geometry change")
  }

  // MARK: the floaty's own words

  func testHeadJoinsKindCodeAndPriorityAndSkipsMissingParts() {
    XCTAssertEqual(TimingsDetailLayout.head(for: workingItem()), "WORKING · SABC · P2")
    XCTAssertEqual(
      TimingsDetailLayout.head(for: workingItem(kind: "QUEUE", code: "QM00", priority: nil)),
      "QUEUE · QM00")
    XCTAssertEqual(
      TimingsDetailLayout.head(for: workingItem(code: nil, priority: nil)), "WORKING")
  }

  func testFooterJoinsSinceAgeAndCount() {
    let now = at("2026-12-26T17:06:40.000Z")
    XCTAssertEqual(
      TimingsDetailLayout.footer(for: workingItem(), now: now), "since 17:01Z · 5 m 0 s")
    XCTAssertEqual(
      TimingsDetailLayout.footer(for: workingItem(count: 3), now: now),
      "since 17:01Z · 5 m 0 s · ×3 said")
    XCTAssertEqual(
      TimingsDetailLayout.footer(for: workingItem(count: 1), now: now), "since 17:01Z · 5 m 0 s")
    XCTAssertEqual(TimingsDetailLayout.footer(for: workingItem(at: nil), now: now), "")
  }

  func testBlocksCarryTheWholeTextAndTheStepDetail() {
    let now = at("2026-12-26T17:06:40.000Z")
    let long = "a long text that the timings row wraps into several lines and never shows whole"
    let blocks = TimingsDetailLayout.blocks(for: workingItem(text: long), now: now)
    XCTAssertEqual(blocks.map(\.role), [.head, .title, .detail, .footer])
    XCTAssertEqual(blocks[1].text, long)
    XCTAssertEqual(blocks[2].text, "replying")
  }

  func testADetailThatRepeatsTheTitleIsNotDrawnTwice() {
    let now = at("2026-12-26T17:06:40.000Z")
    let blocks = TimingsDetailLayout.blocks(
      for: workingItem(text: "say it once", detail: "say it once"), now: now)
    XCTAssertEqual(blocks.map(\.role), [.head, .title, .footer])
  }

  func testSizeGrowsWithLongerText() {
    let now = at("2026-12-26T17:06:40.000Z")
    let short = TimingsDetailLayout.size(for: workingItem(text: "short"), now: now)
    let long = TimingsDetailLayout.size(
      for: workingItem(
        text: String(repeating: "word ", count: 30)), now: now)
    XCTAssertGreaterThan(long.height, short.height)
    XCTAssertEqual(short.width, TimingsDetailLayout.width)
  }

  // MARK: placement beside the timings window

  func testPlacementSitsRightOfTheWindowAlignedToTheRow() {
    let card = NSRect(x: 100, y: 400, width: 384, height: 300)
    let row = NSRect(x: 112, y: 600, width: 360, height: 17)
    let size = NSSize(width: 360, height: 90)
    let screen = NSRect(x: 0, y: 0, width: 1800, height: 1100)
    let f = TimingsDetailLayout.placement(cardFrame: card, rowScreen: row, size: size, screen: screen)
    XCTAssertEqual(f.minX, card.maxX + TimingsDetailLayout.gap)
    XCTAssertEqual(f.maxY, row.maxY)
  }

  func testPlacementFlipsLeftWhenTheRightSideHasNoRoom() {
    let card = NSRect(x: 1300, y: 400, width: 384, height: 300)
    let row = NSRect(x: 1312, y: 600, width: 360, height: 17)
    let size = NSSize(width: 360, height: 90)
    let screen = NSRect(x: 0, y: 0, width: 1800, height: 1100)
    let f = TimingsDetailLayout.placement(cardFrame: card, rowScreen: row, size: size, screen: screen)
    XCTAssertEqual(f.maxX, card.minX - TimingsDetailLayout.gap)
  }

  func testPlacementClampsInsideTheScreen() {
    let card = NSRect(x: 100, y: 0, width: 384, height: 300)
    let row = NSRect(x: 112, y: 0, width: 360, height: 17)
    let size = NSSize(width: 360, height: 300)
    let screen = NSRect(x: 0, y: 0, width: 1800, height: 1100)
    let f = TimingsDetailLayout.placement(cardFrame: card, rowScreen: row, size: size, screen: screen)
    XCTAssertGreaterThanOrEqual(f.minY, screen.minY + TimingsDetailLayout.screenInset)
    XCTAssertLessThanOrEqual(f.maxY, screen.maxY)
  }
}
