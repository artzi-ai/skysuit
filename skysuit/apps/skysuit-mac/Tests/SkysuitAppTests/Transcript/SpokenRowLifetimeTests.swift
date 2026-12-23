import Foundation
import XCTest
@testable import SkysuitApp

final class SpokenRowLifetimeTests: XCTestCase {
  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  private func agentRow(
    _ text: String, startedAt: String, endedAt: String, textOnly: Bool? = nil
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: startedAt, sourceId: "skysuit", sourceKind: "agent",
      startedAt: startedAt, endedAt: endedAt,
      speaker: "Skysuit", speakers: nil, text: text, mark: nil, interim: nil,
      textOnly: textOnly
    )
  }

  private func micRow(_ text: String, startedAt: String, endedAt: String) -> TranscriptEntry {
    TranscriptEntry(
      at: endedAt, sourceId: "mic", sourceKind: "microphone",
      startedAt: startedAt, endedAt: endedAt,
      speaker: nil, speakers: nil, text: text, mark: nil, interim: nil
    )
  }

  func testASpokenRowIsPendingUntilItsSpeechFinishes() {
    let row = agentRow("a long line", startedAt: "2026-12-15T21:30:00.000Z", endedAt: "2026-12-15T21:30:00.000Z")
    XCTAssertTrue(TranscriptFeed.speechPending(row, now: at("2026-12-15T21:30:10.000Z")))
    XCTAssertTrue(TranscriptFeed.speechPending(row, now: at("2026-12-15T21:30:40.000Z")))
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:40.000Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.rowAlpha(row, now: at("2026-12-15T21:31:00.000Z")), 1)
    XCTAssertNil(TranscriptLayout.nextEvent([row], now: at("2026-12-15T21:30:40.000Z")), "no timer while pending")
  }

  func testAFinishedSpokenRowKeepsFifteenSecondsMoreAfterItsEnd() {
    let row = agentRow("a long line", startedAt: "2026-12-15T21:30:00.000Z", endedAt: "2026-12-15T21:30:20.000Z")
    XCTAssertFalse(TranscriptFeed.speechPending(row, now: at("2026-12-15T21:30:30.000Z")))
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:44.000Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:45.000Z")).count, 0)
    XCTAssertEqual(TranscriptLayout.rowAlpha(row, now: at("2026-12-15T21:30:40.000Z")), 1, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.rowAlpha(row, now: at("2026-12-15T21:30:43.750Z")), 0.5, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.nextEvent([row], now: at("2026-12-15T21:30:30.000Z")), at("2026-12-15T21:30:42.500Z"))
  }

  func testATextOnlyAgentRowHasNoSpokenGrace() {
    let row = agentRow(
      "shown, not said", startedAt: "2026-12-15T21:30:00.000Z", endedAt: "2026-12-15T21:30:00.000Z",
      textOnly: true
    )
    XCTAssertFalse(TranscriptFeed.speechPending(row, now: at("2026-12-15T21:30:05.000Z")))
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:09.000Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:10.000Z")).count, 0)
  }

  func testAMicRowKeepsItsOwnTTL() {
    let row = micRow("heard", startedAt: "2026-12-15T21:30:00.000Z", endedAt: "2026-12-15T21:30:02.000Z")
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:11.000Z")).count, 1)
    XCTAssertEqual(TranscriptLayout.shown([row], now: at("2026-12-15T21:30:12.000Z")).count, 0)
  }

  func testFinishEndsPendingAndStartsItsLifetime() {
    let dir = URL(fileURLWithPath: "/tmp/sw-spoken-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let started = "2026-12-15T21:30:00.000Z"
    let pending = agentRow("queued say", startedAt: started, endedAt: started)
    AgentChatFeed.append(dir: dir, entry: pending, now: at("2026-12-15T21:30:01.000Z"))
    XCTAssertTrue(TranscriptFeed.speechPending(AgentChatFeed.read(dir: dir)[0], now: at("2026-12-15T21:30:20.000Z")))

    AgentChatFeed.finish(dir: dir, startedAt: started, sourceId: "skysuit", endedAt: "2026-12-15T21:30:25.000Z")
    let after = AgentChatFeed.read(dir: dir)[0]
    XCTAssertEqual(after.endedAt, "2026-12-15T21:30:25.000Z")
    XCTAssertFalse(TranscriptFeed.speechPending(after, now: at("2026-12-15T21:30:26.000Z")))
    XCTAssertEqual(TranscriptLayout.shown([after], now: at("2026-12-15T21:30:49.000Z")).count, 1, "25 s from the real end")
    XCTAssertEqual(TranscriptLayout.shown([after], now: at("2026-12-15T21:30:50.000Z")).count, 0)
  }

  func testAnOrphanedPendingRowEventuallyExpires() {
    let row = agentRow("quit mid-say", startedAt: "2026-12-15T21:00:00.000Z", endedAt: "2026-12-15T21:00:00.000Z")
    XCTAssertTrue(TranscriptFeed.speechPending(row, now: at("2026-12-15T21:02:00.000Z")))
    let later = at("2026-12-15T21:00:00.000Z").addingTimeInterval(TranscriptFeed.pendingHold + 1)
    XCTAssertFalse(TranscriptFeed.speechPending(row, now: later))
    XCTAssertEqual(TranscriptLayout.shown([row], now: later).count, 0)
  }

  func testTheRingNeverEvictsAPendingRow() throws {
    let dir = URL(fileURLWithPath: "/tmp/sw-ring-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let base = at("2026-12-15T21:30:00.000Z")
    let stamp: (Int) -> String = { i in TranscriptFeed.isoStamp(base.addingTimeInterval(Double(i))) }
    AgentChatFeed.append(dir: dir, entry: agentRow("pending", startedAt: stamp(0), endedAt: stamp(0)), now: base)
    for i in 1..<(AgentChatFeed.limit) {
      AgentChatFeed.append(
        dir: dir,
        entry: agentRow("closed \(i)", startedAt: stamp(i), endedAt: TranscriptFeed.isoStamp(base.addingTimeInterval(Double(i) + 2))),
        now: base
      )
    }
    XCTAssertEqual(AgentChatFeed.read(dir: dir).count, AgentChatFeed.limit)
    AgentChatFeed.append(
      dir: dir,
      entry: agentRow("closed last", startedAt: stamp(30), endedAt: TranscriptFeed.isoStamp(base.addingTimeInterval(32))),
      now: base
    )
    let texts = AgentChatFeed.read(dir: dir).map { $0.text }
    XCTAssertEqual(texts.count, AgentChatFeed.limit)
    XCTAssertEqual(texts.first, "pending", "a queued row is never evicted")
    XCTAssertFalse(texts.contains("closed 1"), "the oldest closed row is the one dropped")
    XCTAssertEqual(texts.last, "closed last")
  }
}
