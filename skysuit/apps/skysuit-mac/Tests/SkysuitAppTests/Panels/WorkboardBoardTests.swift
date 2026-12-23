import XCTest
@testable import SkysuitApp

final class WorkboardBoardTests: XCTestCase {
  private func item(_ kind: String, _ title: String, ref: String = "") -> WorkboardItem {
    WorkboardItem(key: nil, kind: kind, area: "workspace", ref: ref, title: title, detail: nil, since: nil)
  }

  func testBuildGroupsByKindInBoardOrderAndDropsEmptyKinds() {
    let feed = WorkboardFeed(
      at: "2026-12-26T16:45:00Z",
      items: [
        item("open", "an open thing", ref: "ITEM-1"),
        item("question", "a question", ref: "ITEM-2"),
        item("working", "a run", ref: "run x"),
      ])
    let sections = WorkboardLayout.build(feed)
    XCTAssertEqual(sections.map { $0.kind }, ["question", "working", "open"])
    XCTAssertEqual(sections[0].rows.first?.title, "a question")
    XCTAssertEqual(sections[0].more, 0)
  }

  // every row of a kind is in the section's rows — the view is a
  // 12-row viewport over all of them, scrolled in place with no click-to-show step.
  func testBuildKeepsEveryRowAndCountsTheRowsBelowTheViewport() {
    let items = (0..<(WorkboardLayout.maxRows + 3)).map { item("open", "open \($0)") }
    let sections = WorkboardLayout.build(WorkboardFeed(at: nil, items: items))
    XCTAssertEqual(sections.count, 1)
    XCTAssertEqual(sections[0].rows.count, WorkboardLayout.maxRows + 3)
    XCTAssertEqual(sections[0].rows.last?.title, "open \(WorkboardLayout.maxRows + 2)")
    XCTAssertEqual(sections[0].total, WorkboardLayout.maxRows + 3)
    XCTAssertEqual(sections[0].more, 3)
    XCTAssertTrue(WorkboardLayout.isScrollable(sections[0]))
    XCTAssertEqual(WorkboardLayout.maxScroll(sections[0]), CGFloat(3) * WorkboardLayout.rowHeight)
    XCTAssertEqual(WorkboardLayout.clampScroll(-40, in: sections[0]), 0)
    XCTAssertEqual(
      WorkboardLayout.clampScroll(9999, in: sections[0]), CGFloat(3) * WorkboardLayout.rowHeight)
    // the card never grows past the `maxRows` viewport
    let short = WorkboardLayout.build(
      WorkboardFeed(at: nil, items: (0..<WorkboardLayout.maxRows).map { item("open", "open \($0)") }))
    XCTAssertEqual(
      WorkboardLayout.size(sections: sections).height,
      WorkboardLayout.size(sections: short).height)
  }

  // each list is a viewport of `maxRows` (12) rows; fewer
  // rows means a shorter list that cannot scroll.
  func testEachListShowsTwelveRowsBeforeItScrolls() {
    XCTAssertEqual(WorkboardLayout.maxRows, 12)
    let items = (0..<14).map { item("question", "q \($0)") }
    let s = WorkboardLayout.build(WorkboardFeed(at: nil, items: items))[0]
    XCTAssertEqual(WorkboardLayout.rowsHeight(s), 12 * WorkboardLayout.rowHeight)
    XCTAssertEqual(s.more, 2)
    let shortItems = (0..<5).map { item("question", "q \($0)") }
    let short = WorkboardLayout.build(WorkboardFeed(at: nil, items: shortItems))[0]
    XCTAssertFalse(WorkboardLayout.isScrollable(short))
    XCTAssertEqual(WorkboardLayout.maxScroll(short), 0)
    XCTAssertEqual(WorkboardLayout.rowsHeight(short), 5 * WorkboardLayout.rowHeight)
  }

  // the viewport clips its rows to 12 rows tall and scrolling
  // (a wheel/trackpad event — no expand click) moves the window down to the hidden
  // rows and clamps at both ends.
  func testViewportClipsItsRowsAndScrollsWithoutAClick() {
    let items = (0..<14).map { i in
      WorkboardItem(
        key: "k\(i)", kind: "open", area: "workspace", ref: "", title: "open \(i)", detail: nil,
        since: nil)
    }
    let sections = WorkboardLayout.build(WorkboardFeed(at: nil, items: items))
    let size = WorkboardLayout.size(sections: sections)
    let view = WorkboardView(frame: NSRect(origin: .zero, size: size))
    view.sections = sections
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    XCTAssertNotNil(view.rowRect(key: "k0"))
    XCTAssertNotNil(view.rowRect(key: "k11"))
    XCTAssertNil(view.rowRect(key: "k12"))  // the 13th row waits below the viewport
    XCTAssertNil(view.rowRect(key: "k13"))
    // one wheel notch = one row; the offset clamps at the last hidden row
    XCTAssertEqual(view.scrollSection("open", by: WorkboardLayout.rowHeight), 21)
    view.cacheDisplay(in: view.bounds, to: rep)
    XCTAssertNil(view.rowRect(key: "k0"))
    XCTAssertNotNil(view.rowRect(key: "k12"))
    XCTAssertEqual(view.scrollSection("open", by: 10_000), 2 * WorkboardLayout.rowHeight)
    view.cacheDisplay(in: view.bounds, to: rep)
    XCTAssertNotNil(view.rowRect(key: "k13"))
    XCTAssertEqual(view.scrollSection("open", by: -10_000), 0)
    view.resetScroll("open")
    XCTAssertEqual(view.scrollOffset(for: "open"), 0)
  }

  func testEachLongSectionScrollsItsOwnViewportIndependently() {
    let feed = WorkboardFeed(
      at: nil,
      items: (0..<(WorkboardLayout.maxRows + 2)).map { item("open", "open \($0)") }
        + (0..<(WorkboardLayout.maxRows + 4)).map { item("question", "q \($0)") })
    let sections = WorkboardLayout.build(feed)
    let question = sections.first { $0.kind == "question" }!
    let open = sections.first { $0.kind == "open" }!
    XCTAssertTrue(WorkboardLayout.isScrollable(question))
    XCTAssertTrue(WorkboardLayout.isScrollable(open))
    XCTAssertEqual(WorkboardLayout.rowsHeight(question), 12 * WorkboardLayout.rowHeight)
    XCTAssertEqual(WorkboardLayout.rowsHeight(open), 12 * WorkboardLayout.rowHeight)
    XCTAssertEqual(WorkboardLayout.maxScroll(question), 4 * WorkboardLayout.rowHeight)
    XCTAssertEqual(WorkboardLayout.maxScroll(open), 2 * WorkboardLayout.rowHeight)
  }

  // every section title carries the list's TOTAL count — even a
  // list at or under the cap, and a scrollable list's title keeps the total too.
  func testSectionTitleCarriesTheTotalCount() {
    let items = (0..<(WorkboardLayout.maxRows + 2)).map { item("question", "q \($0)") }
      + [item("working", "a run"), item("open", "o1"), item("open", "o2")]
    let feed = WorkboardFeed(at: nil, items: items)
    let sections = WorkboardLayout.build(feed)
    let q = sections.first { $0.kind == "question" }!
    let w = sections.first { $0.kind == "working" }!
    let o = sections.first { $0.kind == "open" }!
    XCTAssertEqual(q.total, WorkboardLayout.maxRows + 2)
    XCTAssertEqual(
      WorkboardLayout.heading(q), "NEEDS YOUR WORD · \(WorkboardLayout.maxRows + 2)")
    XCTAssertEqual(WorkboardLayout.heading(w), "WORKING ON · 1")
    XCTAssertEqual(WorkboardLayout.heading(o), "OPEN · 2")
  }

  func testBuildTrimsRefsAndTitleIsKept() {
    let sections = WorkboardLayout.build(
      WorkboardFeed(at: nil, items: [item("question", "who", ref: "ITEM-116")]))
    XCTAssertEqual(sections[0].rows.first?.ref, "ITEM-116")
  }

  func testEmptyFeedIsNoSectionsAndAShortCard() {
    XCTAssertTrue(WorkboardLayout.build(.empty).isEmpty)
    let empty = WorkboardLayout.size(sections: [])
    let some = WorkboardLayout.size(sections: WorkboardLayout.build(
      WorkboardFeed(at: nil, items: [item("question", "q"), item("open", "o")])))
    XCTAssertGreaterThan(some.height, empty.height)
  }

  // a section can be folded to its title line — title + count only.
  func testCollapsedSectionShowsOnlyItsTitleAndCount() {
    let items = (0..<(WorkboardLayout.maxRows + 2)).map { item("question", "q \($0)") }
      + [item("working", "a run"), item("open", "o1")]
    let feed = WorkboardFeed(at: nil, items: items)
    let open = WorkboardLayout.build(feed)
    let folded = WorkboardLayout.build(feed, collapsed: ["question"])
    let qOpen = open.first { $0.kind == "question" }!
    let qFold = folded.first { $0.kind == "question" }!
    XCTAssertFalse(qOpen.collapsed)
    XCTAssertTrue(qFold.collapsed)
    // the title still carries the list's own total
    XCTAssertEqual(WorkboardLayout.heading(qFold), WorkboardLayout.heading(qOpen))
    XCTAssertEqual(
      WorkboardLayout.heading(qFold), "NEEDS YOUR WORD · \(WorkboardLayout.maxRows + 2)")
    // no rows height, nothing to scroll
    XCTAssertEqual(WorkboardLayout.rowsHeight(qFold), 0)
    XCTAssertFalse(WorkboardLayout.isScrollable(qFold))
    XCTAssertEqual(WorkboardLayout.maxScroll(qFold), 0)
    // the other lists are untouched, and the card is shorter by the folded rows
    XCTAssertEqual(
      WorkboardLayout.rowsHeight(folded.first { $0.kind == "working" }!), WorkboardLayout.rowHeight)
    XCTAssertEqual(
      WorkboardLayout.size(sections: open).height - WorkboardLayout.size(sections: folded).height,
      WorkboardLayout.rowsHeight(qOpen))
  }

  // a collapsed section draws its title line only (no row rects),
  // and a click anywhere on that line asks the panel to toggle the section.
  func testViewFoldsASectionToItsTitleAndTogglesOnATitleClick() {
    let items = (0..<14).map { i in
      WorkboardItem(
        key: "q\(i)", kind: "question", area: "workspace", ref: "", title: "q \(i)", detail: nil,
        since: nil)
    } + [
      WorkboardItem(
        key: "o0", kind: "open", area: "workspace", ref: "", title: "open 0", detail: nil, since: nil)
    ]
    let feed = WorkboardFeed(at: nil, items: items)
    let sections = WorkboardLayout.build(feed, collapsed: ["question"])
    let size = WorkboardLayout.size(sections: sections)
    let view = WorkboardView(frame: NSRect(origin: .zero, size: size))
    view.sections = sections
    var toggled: [String] = []
    view.onToggleCollapse = { toggled.append($0) }
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    // folded: no question rows drawn, the open list is still there
    XCTAssertNil(view.rowRect(key: "q0"))
    XCTAssertNotNil(view.rowRect(key: "o0"))
    let title = view.titleRect(kind: "question")
    XCTAssertNotNil(title)
    // click on the title line asks to unfold it — the toggle itself is the panel's
    XCTAssertTrue(view.clickTitle(at: NSPoint(x: title!.midX, y: title!.midY)))
    XCTAssertEqual(toggled, ["question"])
    // clicking a row is not a title click
    let row = view.rowRect(key: "o0")!
    XCTAssertFalse(view.clickTitle(at: NSPoint(x: row.midX, y: row.midY)))
    XCTAssertEqual(toggled, ["question"])
  }

  // the quiet caption counts the rows ABOVE and BELOW the viewport
  // ("15 before · 6 ahead") instead of "scroll for N more".
  func testScrollHintCountsRowsBeforeAndAhead() {
    let items = (0..<34).map { item("question", "q \($0)") }
    let s = WorkboardLayout.build(WorkboardFeed(at: nil, items: items))[0]
    let row = WorkboardLayout.rowHeight
    XCTAssertEqual(WorkboardLayout.scrollHint(s, offset: 0), "22 ahead")
    XCTAssertEqual(WorkboardLayout.scrollHint(s, offset: 3 * row), "3 before · 19 ahead")
    XCTAssertEqual(WorkboardLayout.scrollHint(s, offset: 15 * row), "15 before · 7 ahead")
    XCTAssertEqual(WorkboardLayout.scrollHint(s, offset: 22 * row), "22 before")
    // clamping beyond either end reads the same as the end itself
    XCTAssertEqual(WorkboardLayout.scrollHint(s, offset: 99_999), "22 before")
    XCTAssertEqual(WorkboardLayout.scrollHint(s, offset: -50), "22 ahead")
    // a list that fits entirely carries no hint, and neither does a folded one
    let short = WorkboardLayout.build(
      WorkboardFeed(at: nil, items: (0..<12).map { item("open", "o \($0)") }))[0]
    XCTAssertEqual(WorkboardLayout.scrollHint(short, offset: 0), "")
    let folded = WorkboardLayout.build(
      WorkboardFeed(at: nil, items: (0..<14).map { item("open", "o \($0)") }), collapsed: ["open"])[0]
    XCTAssertFalse(WorkboardLayout.isScrollable(folded))
  }

  func testFeedDecodesWhatTheHouseWrites() throws {
    let json = """
    {"at":"2026-12-26T16:45:00Z","items":[{"key":"item:2","kind":"question","area":"workspace",
    "ref":"ITEM-2","title":"a question","detail":"long text","since":null}]}
    """
    let feed = try JSONDecoder().decode(WorkboardFeed.self, from: Data(json.utf8))
    XCTAssertEqual(feed.items.count, 1)
    XCTAssertEqual(feed.items[0].kind, "question")
    XCTAssertEqual(feed.items[0].ref, "ITEM-2")
  }
}
