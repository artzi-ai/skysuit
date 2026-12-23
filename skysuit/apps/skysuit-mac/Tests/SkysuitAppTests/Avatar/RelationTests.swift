import AppKit
import XCTest
@testable import SkysuitApp

final class RelationTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-relate-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

  private func mic(start: String, end: String, text: String) -> TranscriptEntry {
    TranscriptEntry(
      at: end, sourceId: "mic", sourceKind: "microphone",
      startedAt: start, endedAt: end, speaker: nil, speakers: nil,
      text: text, mark: nil
    )
  }

  private func agent(at: String, text: String) -> TranscriptEntry {
    TranscriptEntry(
      at: at, sourceId: "skysuit", sourceKind: "agent",
      startedAt: at, endedAt: at, speaker: "Skysuit", speakers: nil,
      text: text, mark: nil
    )
  }

  func testRelateStoresTheConnectionBetweenTwoRows() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("data/transcript")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let earlier = mic(
      start: "2026-12-16T11:48:58.000Z", end: "2026-12-16T11:49:05.000Z",
      text: "where does the SXU8 run stand?")
    let newer = mic(
      start: "2026-12-16T11:49:16.000Z", end: "2026-12-16T11:49:26.172Z",
      text: "and what is the SXU8 run waiting on now?")
    let feed = LiveTranscriptFeed(at: "2026-12-16T11:49:26.200Z", entries: [earlier, newer])
    try JSONEncoder().encode(feed).write(to: dir.appendingPathComponent("live.json"))

    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let resp = request(c, [
      "id": "1", "method": "relate",
      "params": [
        "from": newer.endedAt, "to": TranscriptFeed.messageId(earlier), "note": "same run · SXU8",
      ],
    ])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")
    let r = (resp["result"] as? [String: Any]) ?? [:]
    XCTAssertEqual(r["related"] as? Bool, true)
    XCTAssertEqual(r["from"] as? String, TranscriptFeed.messageId(newer))
    XCTAssertEqual(r["to"] as? String, TranscriptFeed.messageId(earlier))
    XCTAssertEqual(r["note"] as? String, "same run · SXU8")

    let stored = RelationStore.read(dir: dir)
    XCTAssertEqual(stored.count, 1)
    XCTAssertEqual(stored[0].from, TranscriptFeed.messageId(newer))
    XCTAssertEqual(stored[0].to, TranscriptFeed.messageId(earlier))
    XCTAssertEqual(stored[0].note, "same run · SXU8")
  }

  func testRelateCanPointAtAnAgentRow() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("data/transcript")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let reply = agent(at: "2026-12-16T11:49:00.000Z", text: "SXU8 is the run on your 10:55 ask.")
    let newer = mic(
      start: "2026-12-16T11:49:10.000Z", end: "2026-12-16T11:49:20.000Z",
      text: "and how long has SXU8 been at it?")
    AgentChatFeed.write(dir: dir, entries: [reply])
    let feed = LiveTranscriptFeed(at: "2026-12-16T11:49:20.100Z", entries: [newer])
    try JSONEncoder().encode(feed).write(to: dir.appendingPathComponent("live.json"))

    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let resp = request(c, [
      "id": "1", "method": "relate",
      "params": ["from": TranscriptFeed.messageId(newer), "to": TranscriptFeed.messageId(reply)],
    ])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")
    let r = (resp["result"] as? [String: Any]) ?? [:]
    XCTAssertEqual(r["from"] as? String, TranscriptFeed.messageId(newer))
    XCTAssertEqual(r["to"] as? String, TranscriptFeed.messageId(reply))
    XCTAssertEqual(RelationStore.read(dir: dir).count, 1)
  }

  func testRelateRefusesAnUnknownRowAndTheSameRow() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("data/transcript")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let one = mic(
      start: "2026-12-16T11:49:16.000Z", end: "2026-12-16T11:49:26.172Z", text: "one")
    let feed = LiveTranscriptFeed(at: "2026-12-16T11:49:26.200Z", entries: [one])
    try JSONEncoder().encode(feed).write(to: dir.appendingPathComponent("live.json"))

    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let missing = request(c, [
      "id": "1", "method": "relate",
      "params": ["from": TranscriptFeed.messageId(one), "to": "zzzzzz"],
    ])
    XCTAssertEqual(missing["ok"] as? Bool, false, "\(missing)")
    XCTAssertTrue((missing["error"] as? String ?? "").contains("no row matches to"), "\(missing)")

    let same = request(c, [
      "id": "2", "method": "relate",
      "params": ["from": TranscriptFeed.messageId(one), "to": TranscriptFeed.messageId(one)],
    ])
    XCTAssertEqual(same["ok"] as? Bool, false, "\(same)")
    XCTAssertTrue((same["error"] as? String ?? "").contains("same message"), "\(same)")

    let noFrom = request(c, ["id": "3", "method": "relate", "params": ["to": "zzzzzz"]])
    XCTAssertEqual(noFrom["ok"] as? Bool, false, "\(noFrom)")
    XCTAssertTrue((noFrom["error"] as? String ?? "").contains("params.from"), "\(noFrom)")

    XCTAssertTrue(RelationStore.read(dir: dir).isEmpty, "nothing is stored on a refusal")
  }

  func testRelationStoreDedupesAndIsBounded() throws {
    let dir = tempRoot().appendingPathComponent("data/transcript")
    RelationStore.append(
      dir: dir,
      relation: Relation(from: "aaaaaa", to: "bbbbbb", at: "2026-12-16T11:50:00.000Z", note: nil))
    RelationStore.append(
      dir: dir,
      relation: Relation(from: "aaaaaa", to: "bbbbbb", at: "2026-12-16T11:50:05.000Z", note: "again"))
    let once = RelationStore.read(dir: dir)
    XCTAssertEqual(once.count, 1)
    XCTAssertEqual(once[0].note, "again")
    XCTAssertEqual(once[0].at, "2026-12-16T11:50:05.000Z")

    for i in 0..<(RelationStore.limit + 5) {
      RelationStore.append(
        dir: dir,
        relation: Relation(
          from: "f\(i)", to: "t\(i)", at: "2026-12-16T11:51:\(String(format: "%02d", i % 60)).000Z",
          note: nil))
    }
    let read = RelationStore.read(dir: dir)
    XCTAssertEqual(read.count, RelationStore.limit)
    XCTAssertEqual(read.last?.to, "t\(RelationStore.limit + 4)")
  }

  func testResolveAcceptsTheHashPrefixedIdAndTheInstant() {
    let row = mic(
      start: "2026-12-16T11:49:16.000Z", end: "2026-12-16T11:49:26.172Z", text: "second")
    let id = TranscriptFeed.messageId(row)
    XCTAssertEqual(RelationStore.resolve("#\(id)", rows: [row])?.startedAt, row.startedAt)
    XCTAssertEqual(RelationStore.resolve(id, rows: [row])?.startedAt, row.startedAt)
    XCTAssertEqual(RelationStore.resolve(row.endedAt, rows: [row])?.startedAt, row.startedAt)
    XCTAssertNil(RelationStore.resolve("#zzzzzz", rows: [row]))
  }

  func testOutgoingByRowKeysOnlyTheNewerRow() {
    let earlier = mic(
      start: "2026-12-16T11:48:58.000Z", end: "2026-12-16T11:49:05.000Z", text: "first")
    let newer = mic(
      start: "2026-12-16T11:49:16.000Z", end: "2026-12-16T11:49:26.172Z", text: "second")
    let relation = Relation(
      from: TranscriptFeed.messageId(newer), to: TranscriptFeed.messageId(earlier),
      at: "2026-12-16T11:49:30.000Z", note: nil)
    let byRow = RelationStore.outgoingByRow([earlier, newer], relations: [relation])
    XCTAssertEqual(byRow[TranscriptLayout.entryKey(newer)]?.map { $0.to }, [TranscriptFeed.messageId(earlier)])
    XCTAssertNil(byRow[TranscriptLayout.entryKey(earlier)])

    let orphan = Relation(from: "zzzzzz", to: "yyyyyy", at: "2026-12-16T11:49:31.000Z", note: nil)
    XCTAssertTrue(RelationStore.outgoingByRow([earlier, newer], relations: [orphan]).isEmpty)
  }

  func testAFreshRelationKeepsBothRowsOnScreenForItsGrace() {
    let earlier = mic(
      start: "2026-12-16T11:48:58.000Z", end: "2026-12-16T11:49:05.000Z", text: "first")
    let newer = mic(
      start: "2026-12-16T11:49:16.000Z", end: "2026-12-16T11:49:26.172Z", text: "second")
    let relation = Relation(
      from: TranscriptFeed.messageId(newer), to: TranscriptFeed.messageId(earlier),
      at: "2026-12-16T11:50:30.000Z", note: nil)

    let during = TranscriptFeed.instant("2026-12-16T11:50:34.000Z")!
    XCTAssertTrue(TranscriptLayout.shown([earlier, newer], now: during).isEmpty)
    let shown = TranscriptLayout.shown([earlier, newer], now: during, relations: [relation])
    XCTAssertEqual(shown.map { TranscriptFeed.messageId($0) }, [
      TranscriptFeed.messageId(earlier), TranscriptFeed.messageId(newer),
    ])
    XCTAssertEqual(TranscriptLayout.rowAlpha(earlier, now: during, relations: [relation]), 1, accuracy: 0.0001)
    XCTAssertEqual(TranscriptLayout.rowAlpha(newer, now: during, relations: [relation]), 1, accuracy: 0.0001)
    XCTAssertEqual(
      TranscriptLayout.nextEvent([earlier, newer], now: during, relations: [relation]),
      TranscriptFeed.instant("2026-12-16T11:50:39.500Z"))

    let after = TranscriptFeed.instant("2026-12-16T11:50:43.000Z")!
    XCTAssertTrue(TranscriptLayout.shown([earlier, newer], now: after, relations: [relation]).isEmpty)
    XCTAssertEqual(TranscriptLayout.rowAlpha(earlier, now: after, relations: [relation]), 0, accuracy: 0.0001)
    XCTAssertNil(TranscriptLayout.nextEvent([earlier, newer], now: after, relations: [relation]))
  }

  func testARelationNeverShortensARowsOwnClock() {
    let row = mic(
      start: "2026-12-16T11:49:16.000Z", end: "2026-12-16T11:49:26.172Z", text: "second")
    let relation = Relation(
      from: "zzzzzz", to: TranscriptFeed.messageId(row),
      at: "2026-12-16T11:49:20.000Z", note: nil)
    let at = TranscriptFeed.instant("2026-12-16T11:49:34.000Z")!
    XCTAssertEqual(TranscriptLayout.shown([row], now: at, relations: [relation]).count, 1)
    XCTAssertEqual(
      TranscriptLayout.visibleUntil(row, relations: [relation]),
      TranscriptLayout.expiry(row))
  }
}
