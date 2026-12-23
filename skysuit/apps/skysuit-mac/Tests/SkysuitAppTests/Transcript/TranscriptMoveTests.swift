import AppKit
import XCTest
@testable import SkysuitApp

final class TranscriptMoveTests: XCTestCase {
  private func entry(
    _ text: String, startedAt: String, interim: Bool = false, sourceId: String = "mic"
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: startedAt, sourceId: sourceId, sourceKind: sourceId == "mic" ? "microphone" : "system",
      startedAt: startedAt, endedAt: startedAt,
      speaker: nil, speakers: nil, text: text, mark: nil, interim: interim
    )
  }

  func testEveryRowCarriesAStableShortMessageId() {
    let a = entry("you see the point", startedAt: "2026-12-15T15:02:54.048Z")
    let b = entry("something else", startedAt: "2026-12-15T15:03:12.769Z")
    let idA = TranscriptFeed.messageId(a)
    XCTAssertEqual(idA.count, 6)
    XCTAssertTrue(idA.allSatisfy { $0.isLowercase || $0.isNumber }, idA)
    XCTAssertEqual(idA, TranscriptFeed.messageId(a), "the same utterance keeps its id")
    XCTAssertNotEqual(idA, TranscriptFeed.messageId(b), "two utterances get two ids")

    let interim = entry("you see the", startedAt: a.startedAt, interim: true)
    let closed = entry("you see the point", startedAt: a.startedAt)
    XCTAssertEqual(TranscriptFeed.messageId(interim), TranscriptFeed.messageId(closed))

    XCTAssertTrue(TranscriptFeed.line(a).contains("#\(idA)"))
  }

  func testTheLiveCaptionIsSeparatedFromTheHistoryByAMargin() {
    let closed = entry("first thing said", startedAt: "2026-12-15T10:00:00.000Z")
    let live = entry("and then we", startedAt: "2026-12-15T10:00:05.000Z", interim: true)
    let entries = TranscriptLayout.shown([closed, live], now: TranscriptFeed.instant("2026-12-15T10:00:09.000Z")!)
    XCTAssertEqual(entries.map { TranscriptLayout.caption($0) }, ["and then we", "first thing said"])
    let offsets = TranscriptLayout.rowOffsets(entries, width: TranscriptLayout.width)
    XCTAssertEqual(offsets.count, 2)
    XCTAssertEqual(offsets[0], 0)
    let liveHeight = TranscriptLayout.rowHeight(live, width: TranscriptLayout.width)
    XCTAssertEqual(
      offsets[1], liveHeight + TranscriptLayout.rowGap + TranscriptLayout.liveGap,
      "the history starts one liveGap below the live caption"
    )
    XCTAssertGreaterThan(TranscriptLayout.liveGap, TranscriptLayout.rowGap)
    XCTAssertEqual(
      TranscriptLayout.height(for: entries, width: TranscriptLayout.width),
      offsets[1] + TranscriptLayout.rowHeight(closed, width: TranscriptLayout.width)
    )
    let second = entry("second thing said", startedAt: "2026-12-15T10:00:09.000Z")
    let closedOnly = TranscriptLayout.rowOffsets([closed, second], width: TranscriptLayout.width)
    XCTAssertEqual(closedOnly[1], TranscriptLayout.rowHeight(closed, width: TranscriptLayout.width) + TranscriptLayout.rowGap)
  }

  func testTheClosingCardIsDrawnSettledAndMovesToTheHistory() throws {
    let typeLook = SkinLook(skin: try XCTUnwrap(Skins.loadDir(skinsDir)["hal-9000"]))
    let ink = TranscriptInk.from(typeLook)
    XCTAssertEqual(ink.effect, .typewriter)

    let view = TranscriptView(frame: NSRect(x: 0, y: 0, width: TranscriptLayout.width, height: 300))
    view.clock = { TranscriptFeed.instant("2026-12-15T15:04:26.000Z")! }
    view.look = typeLook
    let first = entry("first thing said", startedAt: "2026-12-15T15:04:20.000Z")
    let long = "want to kind of move what we said from the top to the bottom now to the chat conversation"
    let startedAt = "2026-12-15T15:04:24.386Z"
    view.setEntries([entry(long, startedAt: startedAt, interim: true), first], now: 100)
    XCTAssertTrue(view.isAnimating(ink: ink, now: 100), "the live caption is still typing")

    let closed = entry(long, startedAt: startedAt)
    view.setEntries([first, closed], now: 102)
    XCTAssertTrue(view.isAnimating(ink: ink, now: 102), "the row is travelling to its new slot")
    XCTAssertFalse(
      view.isAnimating(ink: ink, now: 102 + TranscriptView.moveMs / 1000 + 0.02),
      "settled words are never re-typed once the move is done"
    )

    view.setEntries([first, entry(long, startedAt: startedAt, interim: true)], now: 200)
    view.setEntries([first, entry(long + " — settled.", startedAt: startedAt)], now: 202)
    XCTAssertFalse(
      view.isAnimating(ink: ink, now: 202 + TranscriptView.moveMs / 1000 + 0.02),
      "a closed row is drawn settled however its ASR final differed"
    )
  }

  func testTheMoveIsAnimatedUnderAPlainSkinToo() {
    let view = TranscriptView(frame: NSRect(x: 0, y: 0, width: TranscriptLayout.width, height: 300))
    view.clock = { TranscriptFeed.instant("2026-12-15T15:04:26.000Z")! }
    view.look = SkinLook(skin: nil)
    let ink = TranscriptInk.from(view.look)
    let first = entry("first thing said", startedAt: "2026-12-15T15:04:20.000Z")
    let startedAt = "2026-12-15T15:04:24.386Z"
    view.setEntries([entry("hello room", startedAt: startedAt, interim: true), first], now: 100)
    view.setEntries([first, entry("hello room", startedAt: startedAt)], now: 101)
    XCTAssertTrue(view.isAnimating(ink: ink, now: 101), "the layout move runs under a plain skin")
    XCTAssertFalse(view.isAnimating(ink: ink, now: 101 + TranscriptView.moveMs / 1000 + 0.02))
  }

  private var skinsDir: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("skins")
  }
}
