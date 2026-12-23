import Foundation
import XCTest
@testable import SkysuitApp

final class WireTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-wire-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func writeLive(_ json: String, root: URL) throws {
    let dir = root.appendingPathComponent("data/transcript", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try json.write(to: dir.appendingPathComponent("live.json"), atomically: true, encoding: .utf8)
  }

  private let sampleLive = """
  {"at":"2026-12-15T14:00:00.000Z","entries":[
    {"at":"2026-12-15T13:59:00.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T13:58:59.000Z","endedAt":"2026-12-15T13:59:00.000Z","text":"first utterance"},
    {"at":"2026-12-15T14:00:00.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T13:59:59.000Z","endedAt":"2026-12-15T14:00:00.000Z","text":"second utterance"}
  ]}
  """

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
    let body = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    var line = body
    line.append(10)
    line.withUnsafeBytes { raw in
      if let base = raw.baseAddress { _ = write(fd, base, raw.count) }
    }
    return readLine(fd)
  }

  private func result(_ resp: [String: Any]) -> [String: Any] {
    (resp["result"] as? [String: Any]) ?? [:]
  }

  func testSeatHandshakeIsOneSeat() throws {
    let root = tempRoot()
    try writeLive(sampleLive, root: root)
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }

    let a = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(a, 0)
    defer { close(a) }
    let helloA = request(a, ["id": "1", "method": "hello", "params": ["name": "desk"]])
    XCTAssertEqual(helloA["ok"] as? Bool, true, "\(helloA)")
    XCTAssertEqual(result(helloA)["seat"] as? String, "desk")
    XCTAssertEqual(result(helloA)["granted"] as? Bool, true)

    let b = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(b, 0)
    defer { close(b) }
    let helloB = request(b, ["id": "2", "method": "hello", "params": ["name": "built-in"]])
    XCTAssertEqual(helloB["ok"] as? Bool, false)
    XCTAssertTrue((helloB["error"] as? String ?? "").contains("seat taken: desk"), "\(helloB)")

    let again = request(a, ["id": "3", "method": "hello", "params": ["name": "desk"]])
    XCTAssertEqual(again["ok"] as? Bool, true)
    XCTAssertEqual(result(again)["seat"] as? String, "desk")

    let bye = request(a, ["id": "4", "method": "bye", "params": ["name": "desk"]])
    XCTAssertEqual(bye["ok"] as? Bool, true)
    let helloB2 = request(b, ["id": "5", "method": "hello", "params": ["name": "built-in"]])
    XCTAssertEqual(helloB2["ok"] as? Bool, true)
    XCTAssertEqual(result(helloB2)["seat"] as? String, "built-in")
  }

  func testLedgerReturnsTheLiveRingAndHonoursSinceAndLimit() throws {
    let root = tempRoot()
    try writeLive(sampleLive, root: root)
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    defer { close(c) }

    let all = request(c, ["id": "1", "method": "ledger", "params": [:]])
    XCTAssertEqual(all["ok"] as? Bool, true, "\(all)")
    let entries = result(all)["entries"] as? [Any] ?? []
    XCTAssertEqual(entries.count, 2)
    XCTAssertEqual(result(all)["count"] as? Int, 2)

    let since = request(c, ["id": "2", "method": "ledger", "params": ["since": "2026-12-15T14:00:00.000Z"]])
    XCTAssertEqual((result(since)["entries"] as? [Any])?.count, 1)

    let limited = request(c, ["id": "3", "method": "ledger", "params": ["limit": 1]])
    let limitedEntries = result(limited)["entries"] as? [Any] ?? []
    XCTAssertEqual(limitedEntries.count, 1)
    XCTAssertEqual(((limitedEntries[0] as? [String: Any])?["text"] as? String), "second utterance")
  }

  func testMarkHandledWritesTheDatedMarkOnTheEntry() throws {
    let root = tempRoot()
    try writeLive(sampleLive, root: root)
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    defer { close(c) }

    let mark = request(c, [
      "id": "1", "method": "mark-handled",
      "params": ["at": "2026-12-15T13:59:00.000Z", "sourceId": "mic", "by": "desk", "reason": "handled"],
    ])
    XCTAssertEqual(mark["ok"] as? Bool, true, "\(mark)")
    XCTAssertEqual(result(mark)["marked"] as? Bool, true)

    let after = try TranscriptFeed.read(dir: root.appendingPathComponent("data/transcript"))
    XCTAssertEqual(after.count, 2)
    XCTAssertEqual(after[0].mark?.by, "desk")
    XCTAssertEqual(after[0].mark?.act, false)
    XCTAssertEqual(after[0].mark?.reason, "handled")
    XCTAssertNil(after[1].mark, "the other entry is untouched")

    let missing = request(c, [
      "id": "2", "method": "mark-handled",
      "params": ["at": "nope", "sourceId": "mic"],
    ])
    XCTAssertEqual(missing["ok"] as? Bool, false)
    XCTAssertTrue((missing["error"] as? String ?? "").contains("no entry"), "\(missing)")
  }

  func testDrawAppendsAnAnnotationToTheFeed() throws {
    let root = tempRoot()
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    defer { close(c) }

    let drawn = request(c, [
      "id": "1", "method": "draw",
      "params": [
        "kind": "rect", "id": "wire-1", "interaction": "pass-through", "lifetime": "persistent",
        "rect": ["x": 10.0, "y": 20.0, "width": 100.0, "height": 50.0],
      ],
    ])
    XCTAssertEqual(drawn["ok"] as? Bool, true, "\(drawn)")
    XCTAssertEqual(result(drawn)["id"] as? String, "wire-1")

    let file = root.appendingPathComponent("data/drawings/annotations.json")
    let data = try Data(contentsOf: file)
    let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    let annotations = obj?["annotations"] as? [Any] ?? []
    XCTAssertEqual(annotations.count, 1)
    let a = annotations[0] as? [String: Any]
    XCTAssertEqual(a?["kind"] as? String, "rect")
    XCTAssertEqual(a?["interaction"] as? String, "pass-through")
    XCTAssertNotNil(a?["createdAt"] as? String)
    let rect = a?["rect"] as? [String: Any]
    XCTAssertEqual(rect?["width"] as? Double, 100.0)

    _ = request(c, ["id": "2", "method": "draw", "params": ["kind": "circle", "centre": ["x": 1.0, "y": 2.0], "radius": 5.0]])
    let obj2 = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    XCTAssertEqual((obj2?["annotations"] as? [Any])?.count, 2)

    let img = request(c, [
      "id": "2b", "method": "draw",
      "params": [
        "kind": "image", "id": "wire-img",
        "src": "/tmp/draft.png",
        "rect": ["x": 0.0, "y": 0.0, "width": 200.0, "height": 100.0],
      ],
    ])
    XCTAssertEqual(img["ok"] as? Bool, true, "\(img)")
    let objImg = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    let anns = objImg?["annotations"] as? [Any] ?? []
    let imgAnn = anns.last as? [String: Any]
    XCTAssertEqual(imgAnn?["kind"] as? String, "image")
    XCTAssertEqual(imgAnn?["src"] as? String, "/tmp/draft.png")

    let bad = request(c, ["id": "3", "method": "draw", "params": ["kind": "nope"]])
    XCTAssertEqual(bad["ok"] as? Bool, false)
  }

  func testStateShowsSeatAndVersion() throws {
    let root = tempRoot()
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    defer { close(c) }

    let state = request(c, ["id": "1", "method": "state", "params": [:]])
    XCTAssertEqual(state["ok"] as? Bool, true)
    XCTAssertEqual(result(state)["seat"] is NSNull, true, "no seat held yet")
    XCTAssertNotNil(result(state)["version"] as? String)
    XCTAssertTrue((result(state)["dataDir"] as? String ?? "").hasSuffix("/data"))

    _ = request(c, ["id": "2", "method": "hello", "params": ["name": "desk"]])
    let after = request(c, ["id": "3", "method": "state", "params": [:]])
    XCTAssertEqual(result(after)["seat"] as? String, "desk")
  }

  func testAcknowledgeMarksTheRowInItsFeedAndClearUndoesIt() throws {
    let root = tempRoot()
    try writeLive(sampleLive, root: root)
    let dir = root.appendingPathComponent("data/transcript", isDirectory: true)
    let row = TranscriptEntry(
      at: "2026-12-18T07:55:46.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-18T07:55:46.000Z", endedAt: "2026-12-18T07:55:46.000Z",
      speaker: "Skysuit", speakers: nil, text: "hello Ava", mark: nil)
    AgentChatFeed.append(dir: dir, entry: row)
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }

    XCTAssertTrue(server.acknowledge(at: row.at, sourceId: row.sourceId, acknowledged: true))
    var rows = AgentChatFeed.read(dir: dir)
    XCTAssertTrue(TranscriptFeed.acknowledged(rows[0]))
    XCTAssertFalse(TranscriptFeed.willAct(rows[0]))
    XCTAssertEqual(rows[0].mark?.by, "wearer")
    XCTAssertEqual(rows[0].mark?.reason, "acknowledged")

    XCTAssertTrue(server.acknowledge(at: "2026-12-15T13:59:00.000Z", sourceId: "mic", acknowledged: true))
    var live = try TranscriptFeed.read(dir: dir)
    XCTAssertTrue(TranscriptFeed.acknowledged(live[0]))

    Thread.sleep(forTimeInterval: 0.01)
    XCTAssertTrue(server.acknowledge(at: row.at, sourceId: row.sourceId, acknowledged: false))
    rows = AgentChatFeed.read(dir: dir)
    XCTAssertFalse(TranscriptFeed.acknowledged(rows[0]))
    XCTAssertFalse(TranscriptFeed.willAct(rows[0]))
    XCTAssertEqual(rows[0].mark?.reason, "acknowledged cleared")
    XCTAssertTrue(server.acknowledge(at: "2026-12-15T13:59:00.000Z", sourceId: "mic", acknowledged: false))
    live = try TranscriptFeed.read(dir: dir)
    XCTAssertFalse(TranscriptFeed.acknowledged(live[0]))

    XCTAssertFalse(server.acknowledge(at: "nope", sourceId: "mic", acknowledged: true))
  }

  func testAcknowledgeSkipsAQueuedLineAndClosesItsRowCut() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("data/transcript", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = TranscriptFeed.isoStamp()
    let live = """
    {"at":"\(now)","entries":[{"at":"\(now)","sourceId":"mic","sourceKind":"microphone","startedAt":"\(now)","endedAt":"\(now)","text":"still talking","interim":true}]}
    """
    try live.write(to: dir.appendingPathComponent("live.json"), atomically: true, encoding: .utf8)
    let skin = SkinManifest(
      id: "skysuit", name: "Skysuit", version: "0.0.1", description: nil,
      palette: ["ink": "#ffffff"], states: nil, actions: nil, behaviours: nil, voice: nil)
    let server = WireServer(root: root, agentSkin: { skin })
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    defer { close(c) }

    let resp = request(c, ["id": "1", "method": "say", "params": ["text": "a line still coming up"]])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")
    let at = result(resp)["at"] as? String ?? ""

    var rows = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(rows.count, 1)
    XCTAssertNil(rows[0].speech, "queued — not said yet")

    let key = "\(at)|\(AgentIdentity.skinId)"
    XCTAssertTrue(server.skipSpeech(key: key))
    rows = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(rows[0].speech, "cut")
    XCTAssertNotEqual(rows[0].endedAt, rows[0].startedAt)
    XCTAssertFalse(server.skipSpeech(key: key), "nothing left to skip")
  }

  func testSaySpeakerAndAgentStateNameUseTheNamedAgentNotItsSkin() throws {
    let root = tempRoot()
    let data = root.appendingPathComponent("data", isDirectory: true)
    try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let roster = """
    {"active":"charlie","agents":[{"id":"charlie","name":"Charlie","provider":"local","model":"qwen2.5:7b-instruct","skin":"b13","createdAt":"2026-12-25T15:00:00.000Z"}]}
    """
    try roster.write(to: data.appendingPathComponent(AgentRosterStore.fileName), atomically: true, encoding: .utf8)
    let skin = SkinManifest(
      id: "b13", name: "B13", version: "0.0.1", description: nil,
      palette: ["ink": "#ffffff"], states: nil, actions: nil, behaviours: nil, voice: nil)
    let server = WireServer(root: root, agentSkin: { skin })
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    defer { close(c) }

    let state = request(c, ["id": "1", "method": "state"])
    let agent = result(state)["agent"] as? [String: Any] ?? [:]
    XCTAssertEqual(agent["name"] as? String, "Charlie", "the agent's name, not the skin's")

    let resp = request(c, ["id": "2", "method": "say", "params": ["text": "hello there", "speak": false]])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")
    let rows = AgentChatFeed.read(dir: root.appendingPathComponent("data/transcript", isDirectory: true))
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].speaker, "Charlie", "the chat row carries the agent's name, not B13")
  }

  func testFeedbackMethodRoutesModesAndRefusesUnknownKind() throws {
    let root = tempRoot()
    var seen: [[String: Any]] = []
    let server = WireServer(
      root: root,
      onFeedback: { kind, params in
        seen.append([
          "kind": kind,
          "mode": params["mode"] as? String ?? "",
          "message": params["message"] as? String ?? "",
        ])
        return ["ok": true, "opened": true, "mode": "form", "kind": kind]
      })
    server.start()
    defer { server.stop() }
    let fd = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(fd, 0)
    defer { close(fd) }

    let form = request(
      fd,
      ["id": "1", "method": "feedback", "params": ["kind": "bug", "mode": "form", "message": "it broke"]])
    XCTAssertEqual(form["ok"] as? Bool, true)
    XCTAssertEqual(result(form)["opened"] as? Bool, true)
    XCTAssertEqual(seen.count, 1)
    XCTAssertEqual(seen[0]["kind"] as? String, "bug")
    XCTAssertEqual(seen[0]["message"] as? String, "it broke")

    let badKind = request(fd, ["id": "2", "method": "feedback", "params": ["kind": "other"]])
    XCTAssertEqual(badKind["ok"] as? Bool, false)
    let badMode = request(fd, ["id": "3", "method": "feedback", "params": ["kind": "feedback", "mode": "x"]])
    XCTAssertEqual(badMode["ok"] as? Bool, false)
  }

}
