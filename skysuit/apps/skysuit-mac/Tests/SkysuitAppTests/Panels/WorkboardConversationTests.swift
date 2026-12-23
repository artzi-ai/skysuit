import XCTest
@testable import SkysuitApp

final class WorkboardConversationTests: XCTestCase {
  private var dir: URL!

  override func setUpWithError() throws {
    dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("workboard-conv-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: dir)
  }

  // MARK: the thread store

  func testAppendAndReadRoundTripKeepsTheThreadUnderTheItemKey() {
    let e = WorkboardConversationStore.append(key: "item:4", text: "what is S03?", by: "user", dir: dir)
    XCTAssertNotNil(e)
    XCTAssertEqual(e?.by, "user")
    let j = WorkboardConversationStore.append(
      key: "item:4", text: "the S03 re-take is queued", by: "agent", replyTo: e?.id, dir: dir)
    XCTAssertEqual(j?.replyTo, e?.id)
    let thread = WorkboardConversationStore.thread(for: "item:4", dir: dir)
    XCTAssertEqual(thread.count, 2)
    XCTAssertEqual(thread[0].text, "what is S03?")
    XCTAssertEqual(thread[1].text, "the S03 re-take is queued")
    XCTAssertTrue(thread[1].isAgent)
    XCTAssertFalse(thread[0].isAgent)
    XCTAssertEqual(WorkboardConversationStore.thread(for: "item:999", dir: dir).count, 0)
  }

  func testEmptyTextOrKeyWritesNothing() {
    XCTAssertNil(WorkboardConversationStore.append(key: "item:4", text: "   \n", dir: dir))
    XCTAssertNil(WorkboardConversationStore.append(key: "", text: "hi", dir: dir))
    XCTAssertEqual(WorkboardConversationStore.thread(for: "item:4", dir: dir).count, 0)
  }

  func testMissingFileReadsAsEmptyAndGarbageToo() throws {
    XCTAssertTrue(WorkboardConversationStore.read(dir: dir).threads.isEmpty)
    try "not json".write(to: WorkboardConversationStore.path(in: dir), atomically: true, encoding: .utf8)
    XCTAssertTrue(WorkboardConversationStore.read(dir: dir).threads.isEmpty)
  }

  // MARK: the item key the thread is stored under

  func testBuildCarriesTheFeedKeyAndRowKeyFallsBackWhenMissing() {
    let feed = WorkboardFeed(
      at: nil,
      items: [
        WorkboardItem(
          key: "item:4", kind: "question", area: "workspace", ref: "ITEM-4", title: "S03 takes",
          detail: nil, since: nil),
        WorkboardItem(
          key: nil, kind: "open", area: "workspace", ref: "ITEM-9", title: "no key", detail: nil,
          since: nil),
      ])
    let rows = WorkboardLayout.build(feed).flatMap(\.rows)
    XCTAssertEqual(rows[0].key, "item:4")
    XCTAssertEqual(rows[0].rowKey, "item:4")
    XCTAssertEqual(rows[1].key, "")
    XCTAssertEqual(rows[1].rowKey, "open|ITEM-9|no key")
  }

  // MARK: the tabs

  func testTabRectsSitUnderTheKindLineSideBySide() {
    let rects = WorkboardDetailLayout.tabRects(width: WorkboardDetailLayout.width, top: 200)
    XCTAssertEqual(rects.map(\.tab), [.details, .conversation])
    XCTAssertLessThan(rects[0].rect.maxX, rects[1].rect.minX)
    XCTAssertEqual(rects[0].rect.minX, WorkboardDetailLayout.padX)
    for r in rects {
      XCTAssertEqual(r.rect.height, WorkboardDetailLayout.tabsHeight)
      XCTAssertEqual(r.rect.maxY, 200)
      XCTAssertTrue(r.rect.contains(NSPoint(x: r.rect.midX, y: r.rect.midY)))
    }
    XCTAssertGreaterThan(rects[1].rect.width, rects[0].rect.width)  // "Conversation" is longer
  }

  func testPinnedDetailsIsTallerThanHoverAndConversationTallerThanPinnedDetails() {
    let row = WorkboardRow(
      key: "item:4", kind: "question", title: "S03 takes", ref: "ITEM-4",
      detail: "the long detail", area: "workspace", since: nil)
    let hover = WorkboardDetailLayout.size(for: row)
    let pinned = WorkboardDetailLayout.size(for: row, pinned: true, tab: .details)
    XCTAssertEqual(pinned.height, hover.height + WorkboardDetailLayout.blockGap + WorkboardDetailLayout.tabsHeight)
    let empty = WorkboardDetailLayout.size(for: row, pinned: true, tab: .conversation, messages: [])
    XCTAssertGreaterThan(empty.height, pinned.height)
    let withOne = WorkboardDetailLayout.size(
      for: row, pinned: true, tab: .conversation,
      messages: [WorkboardMessage(id: "e-1", at: "2026-12-26T17:30:00Z", by: "user", text: "hello", replyTo: nil)])
    XCTAssertGreaterThanOrEqual(empty.height, withOne.height)  // short thread stays at the min body
    let long = (0..<12).map {
      WorkboardMessage(id: "e-\($0)", at: "2026-12-26T17:30:00Z", by: "user", text: "a long message line that wraps ", replyTo: nil)
    }
    let full = WorkboardDetailLayout.size(for: row, pinned: true, tab: .conversation, messages: long)
    XCTAssertGreaterThan(full.height, withOne.height)
    XCTAssertLessThanOrEqual(
      full.height, rowDetailCap(row))
  }

  private func rowDetailCap(_ row: WorkboardRow) -> CGFloat {
    // the conversation body is clamped to conversationBodyMax, so the tallest floaty
    // is the details floaty plus tabs + gap + body max + composer
    let pinned = WorkboardDetailLayout.size(for: row, pinned: true, tab: .details)
    return pinned.height + WorkboardDetailLayout.blockGap + WorkboardDetailLayout.conversationGap
      + WorkboardDetailLayout.conversationBodyMax + WorkboardDetailLayout.composerGap
      + WorkboardDetailLayout.composerHeight + 1
  }

  // MARK: the thread's own lines

  func testLinesNameWhoAndClockAndQuoteTheRepliedToMessage() {
    let ask = WorkboardMessage(id: "e-1", at: "2026-12-26T17:30:00Z", by: "user", text: "what is S03?", replyTo: nil)
    let reply = WorkboardMessage(
      id: "j-2", at: "2026-12-26T17:31:00Z", by: "agent", text: "the re-take is queued", replyTo: "e-1")
    let lines = WorkboardConversationLayout.lines(messages: [ask, reply], width: 380)
    XCTAssertEqual(lines.count, 2)
    XCTAssertEqual(lines[0].header, "You · 17:30Z")
    XCTAssertNil(lines[0].replyNote)
    XCTAssertFalse(lines[0].isAgent)
    XCTAssertEqual(lines[1].header, "Agent · 17:31Z")
    XCTAssertTrue(lines[1].isAgent)
    XCTAssertEqual(lines[1].replyNote, "↳ replying to You: “what is S03?”")
  }

  func testARepliesUnknownTargetIsIgnoredAndAGeneralReplyCarriesNoNote() {
    let msg = WorkboardMessage(id: "j-1", at: "2026-12-26T17:31:00Z", by: "agent", text: "general answer", replyTo: nil)
    let bad = WorkboardMessage(id: "j-2", at: "2026-12-26T17:32:00Z", by: "agent", text: "x", replyTo: "e-999")
    let lines = WorkboardConversationLayout.lines(messages: [msg, bad], width: 380)
    XCTAssertNil(lines[0].replyNote)
    XCTAssertNil(lines[1].replyNote)
  }

  func testVisibleLinesKeepTheNewestWhenTheThreadOutgrowsTheFloaty() {
    let many = (0..<10).map { i in
      WorkboardConversationLayout.Line(
        id: "\(i)", header: "You · 17:30Z", replyNote: nil, body: "body", height: 40, isAgent: false)
    }
    let visible = WorkboardConversationLayout.visibleLines(many, available: 100)
    XCTAssertLessThan(visible.count, many.count)
    XCTAssertEqual(visible.last?.id, "9")  // the newest are kept
    XCTAssertEqual(WorkboardConversationLayout.visibleLines(many, available: 1000).count, many.count)
  }
}
