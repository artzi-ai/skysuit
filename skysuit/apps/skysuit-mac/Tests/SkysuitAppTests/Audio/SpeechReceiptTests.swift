import XCTest
@testable import SkysuitApp

final class SpeechReceiptTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-receipt-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func connectClient(_ path: String) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let sunPathSize = MemoryLayout.size(ofValue: addr.sun_path)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: sunPathSize) { dst in strcpy(dst, path) }
    }
    let ok = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if ok != 0 { close(fd); return -1 }
    return fd
  }

  private func readLine(_ fd: Int32) -> [String: Any] {
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let n = read(fd, &chunk, chunk.count)
      if n <= 0 { break }
      buffer.append(contentsOf: chunk[0..<n])
      if let nl = buffer.firstIndex(of: 10) {
        let line = buffer.subdata(in: buffer.startIndex..<nl)
        return (try? JSONSerialization.jsonObject(with: line) as? [String: Any]) ?? [:]
      }
    }
    return [:]
  }

  private func request(_ fd: Int32, _ obj: [String: Any]) -> [String: Any] {
    var line = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    line.append(10)
    line.withUnsafeBytes { raw in
      if let base = raw.baseAddress { _ = write(fd, base, raw.count) }
    }
    return readLine(fd)
  }

  func testOutcomeReportsTheExactWordReachedAndTheUnspokenTail() {
    let tokens = TranscriptInkMath.words("one two three four")
    let spans = (0..<4).map { KaraokeWordSpan(startMs: 500 + $0 * 1000, endMs: 1500 + $0 * 1000) }

    let none = SpeechReceiptMath.outcome(tokens: tokens, spans: spans, playedMs: 200)
    XCTAssertNil(none.word)
    XCTAssertEqual(none.spokenWords, 0)
    XCTAssertEqual(none.spokenText, "")
    XCTAssertEqual(none.unspokenText, "one two three four")

    let mid = SpeechReceiptMath.outcome(tokens: tokens, spans: spans, playedMs: 2500)
    XCTAssertEqual(mid.word, 2)
    XCTAssertEqual(mid.spokenWords, 3)
    XCTAssertEqual(mid.totalWords, 4)
    XCTAssertEqual(mid.spokenText, "one two three")
    XCTAssertEqual(mid.unspokenText, "four")

    let all = SpeechReceiptMath.outcome(tokens: tokens, spans: spans, playedMs: 4500)
    XCTAssertEqual(all.word, 3)
    XCTAssertEqual(all.spokenText, "one two three four")
    XCTAssertEqual(all.unspokenText, "")
  }

  func testOutcomeSkipsPunctuationOnlyTokens() {
    let tokens = TranscriptInkMath.words("yes — that is it")
    let spans = [
      KaraokeWordSpan(startMs: 0, endMs: 1000),
      KaraokeWordSpan(startMs: 0, endMs: 1000),
      KaraokeWordSpan(startMs: 1000, endMs: 2000),
      KaraokeWordSpan(startMs: 2000, endMs: 3000),
      KaraokeWordSpan(startMs: 3000, endMs: 4000),
    ]
    let cut = SpeechReceiptMath.outcome(tokens: tokens, spans: spans, playedMs: 1200)
    XCTAssertEqual(cut.word, 2)
    XCTAssertEqual(cut.spokenText, "yes — that")
    XCTAssertEqual(cut.unspokenText, "is it")
    XCTAssertEqual(cut.spokenWords, 2)
    XCTAssertEqual(cut.totalWords, 4)
  }

  func testOutcomeFallsBackToAnEstimateWithoutSpans() {
    let cut = SpeechReceiptMath.outcome(text: "one two three four", durationMs: 4000, playedMs: 2000)
    XCTAssertNotNil(cut.word)
    XCTAssertNotNil(cut.spokenText)
    XCTAssertTrue(cut.spokenText!.hasPrefix("one"))
    XCTAssertFalse(cut.unspokenText!.isEmpty)
    XCTAssertEqual(cut.spokenText! + " " + cut.unspokenText!, "one two three four")
  }

  func testCompleteAndUnknownOutcomes() {
    let done = SpeechReceiptMath.complete(text: "two words")
    XCTAssertEqual(done.word, 1)
    XCTAssertEqual(done.spokenWords, 2)
    XCTAssertEqual(done.totalWords, 2)
    XCTAssertEqual(done.spokenText, "two words")
    XCTAssertEqual(done.unspokenText, "")

    let unknown = SpeechReceiptMath.unknown(text: "three whole words")
    XCTAssertNil(unknown.word)
    XCTAssertNil(unknown.spokenWords)
    XCTAssertNil(unknown.spokenText)
    XCTAssertNil(unknown.unspokenText)
    XCTAssertEqual(unknown.totalWords, 3)
  }

  func testReceiptsAppendReadAndFilterById() {
    let dir = tempRoot().appendingPathComponent("data/transcript")
    let cut = SpeechReceiptMath.outcome(text: "one two three four", durationMs: 4000, playedMs: 1200)
    SpeechReceipt.append(
      dir: dir, id: "abc123", at: "2026-12-15T21:00:00.000Z", endedAt: "2026-12-15T21:00:01.200Z",
      state: "cut", text: "one two three four", outcome: cut, durationMs: 4000, playedMs: 1200,
      reason: "stop", agent: true, speaker: "Skysuit"
    )
    SpeechReceipt.append(
      dir: dir, id: "def456", at: "2026-12-15T21:00:02.000Z", endedAt: "2026-12-15T21:00:04.000Z",
      state: "complete", text: "all said", outcome: SpeechReceiptMath.complete(text: "all said"),
      durationMs: 2000, playedMs: 2000, agent: true, speaker: "Skysuit"
    )

    let all = SpeechReceipt.read(dir: dir)
    XCTAssertEqual(all.count, 2)
    XCTAssertEqual(all[0]["state"] as? String, "cut")
    XCTAssertEqual(all[0]["word"] as? Int, 1)
    XCTAssertEqual(all[0]["spokenText"] as? String, "one two")
    XCTAssertEqual(all[0]["unspokenText"] as? String, "three four")
    XCTAssertEqual(all[0]["reason"] as? String, "stop")
    XCTAssertEqual(all[1]["state"] as? String, "complete")
    XCTAssertEqual(all[1]["unspokenText"] as? String, "")

    let one = SpeechReceipt.read(dir: dir, id: "abc123")
    XCTAssertEqual(one.count, 1)
    let line = SpeechReceipt.describe(one[0])
    XCTAssertTrue(line.contains("CUT"), line)
    XCTAssertTrue(line.contains("NOT said: \"three four\""), line)
    let happy = SpeechReceipt.describe(all[1])
    XCTAssertTrue(happy.contains("complete"), happy)
  }

  func testFinishStampsTheSpeechReceiptOnTheRow() throws {
    let dir = tempRoot().appendingPathComponent("data/transcript")
    let at = "2026-12-15T21:00:00.000Z"
    let entry = TranscriptEntry(
      at: at, sourceId: AgentIdentity.skinId, sourceKind: "agent", startedAt: at, endedAt: at,
      speaker: "Skysuit", speakers: nil, text: "one two three four", mark: nil, interim: nil,
      textOnly: nil
    )
    AgentChatFeed.append(dir: dir, entry: entry)
    AgentChatFeed.finish(
      dir: dir, startedAt: at, sourceId: AgentIdentity.skinId,
      endedAt: "2026-12-15T21:00:01.200Z", speech: "cut", speechMs: 1200, cutWord: 1
    )
    let rows = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].speech, "cut")
    XCTAssertEqual(rows[0].speechMs, 1200)
    XCTAssertEqual(rows[0].cutWord, 1)
    XCTAssertTrue(TranscriptFeed.isCut(rows[0]))
    XCTAssertTrue(TranscriptFeed.line(rows[0]).contains("[CUT]"), TranscriptFeed.line(rows[0]))
  }

  func testLaunchReconcilesAPendingRowAsCut() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("data/transcript")
    let pending = TranscriptEntry(
      at: "2026-12-15T21:00:00.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T21:00:00.000Z", endedAt: "2026-12-15T21:00:00.000Z",
      speaker: "Skysuit", speakers: nil, text: "the line the rebuild interrupted",
      mark: nil, interim: nil, textOnly: nil
    )
    let textOnly = TranscriptEntry(
      at: "2026-12-15T20:59:00.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T20:59:00.000Z", endedAt: "2026-12-15T20:59:00.000Z",
      speaker: "Skysuit", speakers: nil, text: "shown only", mark: nil, interim: nil, textOnly: true
    )
    let done = TranscriptEntry(
      at: "2026-12-15T20:58:00.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T20:58:00.000Z", endedAt: "2026-12-15T20:58:02.000Z",
      speaker: "Skysuit", speakers: nil, text: "finished before", mark: nil, interim: nil, textOnly: nil,
      speech: "complete"
    )
    AgentChatFeed.write(dir: dir, entries: [done, textOnly, pending])
    XCTAssertEqual(AgentChatFeed.reconcilePendingOnLaunch(dir: dir).count, 1)

    let rows = AgentChatFeed.read(dir: dir)
    let reconciled = try XCTUnwrap(rows.first { $0.text == "the line the rebuild interrupted" })
    XCTAssertEqual(reconciled.speech, "cut")
    XCTAssertNotEqual(reconciled.endedAt, reconciled.startedAt, "closed — it will not hang pending")
    let textOnlyRow = try XCTUnwrap(rows.first { $0.text == "shown only" })
    XCTAssertNil(textOnlyRow.speech, "a text-only row is not a spoken line")
    let doneRow = try XCTUnwrap(rows.first { $0.text == "finished before" })
    XCTAssertEqual(doneRow.speech, "complete")
  }

  func testWireReceiptsAndStopWithNothingPlaying() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("data/transcript")
    SpeechReceipt.append(
      dir: dir, id: "abc123", at: "2026-12-15T21:00:00.000Z", endedAt: "2026-12-15T21:00:01.200Z",
      state: "cut", text: "one two three four",
      outcome: SpeechReceiptMath.outcome(text: "one two three four", durationMs: 4000, playedMs: 1200),
      playedMs: 1200, reason: "stop"
    )
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let receipts = request(c, ["id": "1", "method": "receipts", "params": ["id": "abc123"]])
    XCTAssertEqual(receipts["ok"] as? Bool, true, "\(receipts)")
    let r = (receipts["result"] as? [String: Any]) ?? [:]
    XCTAssertEqual(r["count"] as? Int, 1)
    let rows = (r["receipts"] as? [[String: Any]]) ?? []
    XCTAssertEqual(rows.first?["state"] as? String, "cut")
    XCTAssertEqual(rows.first?["reason"] as? String, "stop")

    let stop = request(c, ["id": "2", "method": "stop", "params": [:]])
    XCTAssertEqual(stop["ok"] as? Bool, false, "nothing is playing — stop refuses")
    XCTAssertTrue((stop["error"] as? String ?? "").contains("nothing is being said"), "\(stop)")
  }
}
