import XCTest
@testable import SkysuitApp

final class WorkboardDetailTests: XCTestCase {
  private func row(
    _ kind: String = "question", title: String = "a question", ref: String = "ITEM-4",
    detail: String? = nil, area: String? = "workspace", since: String? = "2026-12-26T17:01:40.991Z"
  ) -> WorkboardRow {
    WorkboardRow(kind: kind, title: title, ref: ref, detail: detail, area: area, since: since)
  }

  // MARK: the row carries the item's details

  func testBuildCarriesTheItemsDetailAreaAndSince() {
    let feed = WorkboardFeed(
      at: nil,
      items: [
        WorkboardItem(
          key: "item:4", kind: "question", area: "workspace", ref: "ITEM-4", title: "S03 takes",
          detail: "the long detail", since: "2026-12-26T16:24:00Z")
      ])
    let row = WorkboardLayout.build(feed)[0].rows[0]
    XCTAssertEqual(row.detail, "the long detail")
    XCTAssertEqual(row.area, "workspace")
    XCTAssertEqual(row.since, "2026-12-26T16:24:00Z")
  }

  // MARK: the floaty's own words

  func testKindLabelMatchesTheBoardAndUnknownKindsAreUppercased() {
    XCTAssertEqual(WorkboardDetailLayout.label(for: "question"), "NEEDS YOUR WORD")
    XCTAssertEqual(WorkboardDetailLayout.label(for: "working"), "WORKING ON")
    XCTAssertEqual(WorkboardDetailLayout.label(for: "open"), "OPEN")
    XCTAssertEqual(WorkboardDetailLayout.label(for: "later"), "LATER")
  }

  func testFooterJoinsAreaAndSinceAndSkipsMissingParts() {
    XCTAssertEqual(WorkboardDetailLayout.footer(for: row()), "workspace · since 17:01Z")
    XCTAssertEqual(WorkboardDetailLayout.footer(for: row(area: nil)), "since 17:01Z")
    XCTAssertEqual(
      WorkboardDetailLayout.footer(for: row(area: nil, since: nil)), "")
    XCTAssertNil(WorkboardDetailLayout.clock("not a timestamp"))
  }

  // MARK: what the floaty draws

  func testBlocksCarryKindTitleDetailAndFooter() {
    let blocks = WorkboardDetailLayout.blocks(for: row(detail: "the long detail"))
    XCTAssertEqual(blocks.map { $0.role }, [.kind, .title, .detail, .footer])
    XCTAssertEqual(blocks[0].text, "NEEDS YOUR WORD")
    XCTAssertEqual(blocks[1].text, "a question")
    XCTAssertEqual(blocks[2].text, "the long detail")
  }

  func testADetailThatIsJustTheTitleIsNotDrawnTwice() {
    let blocks = WorkboardDetailLayout.blocks(for: row(title: "same", detail: "same", area: nil, since: nil))
    XCTAssertEqual(blocks.map { $0.role }, [.kind, .title])
  }

  func testLongDetailMakesTheFloatyTaller() {
    let short = WorkboardDetailLayout.size(for: row(detail: "short"))
    let long = WorkboardDetailLayout.size(
      for: row(detail: String(repeating: "the long detail text ", count: 12)))
    XCTAssertEqual(short.width, WorkboardDetailLayout.width)
    XCTAssertGreaterThan(long.height, short.height + 40)
  }

  func testPlacedBlocksSitInsideTheFloatyWithPadding() {
    let r = row(detail: String(repeating: "the long detail text ", count: 6))
    let size = WorkboardDetailLayout.size(for: r)
    let placed = WorkboardDetailLayout.place(WorkboardDetailLayout.blocks(for: r), in: size)
    XCTAssertEqual(placed.first?.role, .kind)
    XCTAssertEqual(placed.last?.role, .footer)
    XCTAssertEqual(placed.first?.rect.maxY, size.height - WorkboardDetailLayout.padTop)
    XCTAssertEqual(placed.last?.rect.minY ?? -1, WorkboardDetailLayout.padBottom, accuracy: 0.01)
    for p in placed {
      XCTAssertGreaterThanOrEqual(p.rect.minY, 0)
      XCTAssertLessThanOrEqual(p.rect.maxY, size.height)
    }
  }

  // MARK: the runs block

  private func run(_ id: String, at: String? = nil, state: String? = nil) -> WorkboardRun {
    WorkboardRun(id: id, at: at, state: state)
  }

  func testBuildCarriesTheItemsRuns() {
    let feed = WorkboardFeed(
      at: nil,
      items: [
        WorkboardItem(
          key: "item:4", kind: "question", area: "workspace", ref: "ITEM-4", title: "S03 takes",
          detail: nil, since: nil,
          runs: [
            run("cur123456", at: "2026-12-26T17:16:00Z", state: "running"),
            run("old123456", at: "2026-12-26T17:02:00Z", state: nil),
          ])
      ])
    let row = WorkboardLayout.build(feed)[0].rows[0]
    XCTAssertEqual(row.runs.map(\.id), ["cur123456", "old123456"])
    XCTAssertEqual(row.runs[0].state, "running")
  }

  func testFeedDecodesTheRunsArrayAndToleratesAMissingOne() throws {
    let json = """
      {"at":"2026-12-26T17:30:00Z","items":[
        {"key":"item:4","kind":"question","title":"S03","ref":"ITEM-4",
         "runs":[{"id":"abc123456","at":"2026-12-26T17:02:00Z","state":"running"}]},
        {"key":"item:9","kind":"open","title":"no runs","ref":"ITEM-9"}
      ]}
      """
    let feed = try JSONDecoder().decode(WorkboardFeed.self, from: Data(json.utf8))
    XCTAssertEqual(feed.items[0].runs?.count, 1)
    XCTAssertEqual(feed.items[0].runs?.first?.state, "running")
    XCTAssertNil(feed.items[1].runs)
  }

  func testRunsBlockListsPreviousAndCurrentRunsBeforeTheFooter() {
    let r = WorkboardRow(
      kind: "question", title: "a question", ref: "ITEM-4", detail: nil, area: "workspace",
      since: nil,
      runs: [
        run("cur123456", at: "2026-12-26T17:16:00Z", state: "running"),
        run("old123456", at: "2026-12-26T17:02:00Z", state: nil),
      ])
    let blocks = WorkboardDetailLayout.blocks(for: r)
    XCTAssertEqual(blocks.map { $0.role }, [.kind, .title, .runs, .footer])
    let text = blocks.first { $0.role == .runs }?.text ?? ""
    XCTAssertTrue(text.hasPrefix("RUNS · 2"))
    XCTAssertTrue(text.contains("● cur123456 working"))
    XCTAssertTrue(text.contains("old123456 17:02Z"))
  }

  func testNoRunsMeansNoRunsBlock() {
    let blocks = WorkboardDetailLayout.blocks(for: row(detail: nil))
    XCTAssertEqual(blocks.map { $0.role }, [.kind, .title, .footer])
  }

  func testAFailedRunIsMarkedFailedAndMoreRunsMakeTheFloatyTaller() {
    let one = WorkboardRow(
      kind: "open", title: "t", ref: "r", detail: nil, area: nil, since: nil,
      runs: [run("fail12345", at: "2026-12-26T17:02:00Z", state: "failed")])
    XCTAssertTrue(
      WorkboardDetailLayout.runsText(for: one).contains("fail12345 17:02Z failed"))
    let many = WorkboardRow(
      kind: "open", title: "t", ref: "r", detail: nil, area: nil, since: nil,
      runs: (0..<20).map { run(String(format: "run%06d", $0), at: "2026-12-26T17:02:00Z") })
    XCTAssertGreaterThan(
      WorkboardDetailLayout.size(for: many).height, WorkboardDetailLayout.size(for: one).height + 20)
  }

  // MARK: where it goes

  private let screen = NSRect(x: 0, y: 0, width: 1800, height: 1100)
  private let size = NSSize(width: 380, height: 120)

  func testSitsToTheRightOfTheCardAlignedToTheHoveredRow() {
    let card = NSRect(x: 620, y: 800, width: 560, height: 260)
    let hit = NSRect(x: 620, y: 980, width: 560, height: 21)
    let f = WorkboardDetailLayout.placement(cardFrame: card, rowScreen: hit, size: size, screen: screen)
    XCTAssertEqual(f.minX, card.maxX + WorkboardDetailLayout.gap)
    XCTAssertEqual(f.maxY, hit.maxY)
    XCTAssertEqual(f.width, size.width)
    XCTAssertEqual(f.height, size.height)
  }

  func testFlipsToTheLeftWhenTheRightSideHasNoRoom() {
    let card = NSRect(x: 1100, y: 800, width: 660, height: 260)
    let hit = NSRect(x: 1100, y: 980, width: 660, height: 21)
    let f = WorkboardDetailLayout.placement(cardFrame: card, rowScreen: hit, size: size, screen: screen)
    XCTAssertEqual(f.maxX, card.minX - WorkboardDetailLayout.gap)
  }

  func testStaysInsideTheScreenWhenTheRowIsLow() {
    let card = NSRect(x: 620, y: 40, width: 560, height: 260)
    let hit = NSRect(x: 620, y: 60, width: 560, height: 21)
    let f = WorkboardDetailLayout.placement(cardFrame: card, rowScreen: hit, size: size, screen: screen)
    XCTAssertGreaterThanOrEqual(f.minY, screen.minY + WorkboardDetailLayout.screenInset)
    XCTAssertLessThanOrEqual(f.maxY, screen.maxY - WorkboardDetailLayout.screenInset)
  }
}
