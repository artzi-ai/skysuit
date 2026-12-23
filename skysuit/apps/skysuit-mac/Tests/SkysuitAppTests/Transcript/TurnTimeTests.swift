import AppKit
import XCTest
@testable import SkysuitApp

final class TurnTimeTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-turntime-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

  private let agent = SkinManifest(
    id: "skysuit", name: "Skysuit", version: "0.0.1", description: nil,
    palette: ["ink": "#ffffff"], states: nil, actions: nil, behaviours: nil, voice: nil
  )

  private func agentRow(
    at: String, text: String, askAt: String? = nil, textOnly: Bool? = nil,
    endedAt: String? = nil, speech: String? = nil
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: at, sourceId: "skysuit", sourceKind: "agent",
      startedAt: at, endedAt: endedAt ?? at,
      speaker: "Skysuit", speakers: nil, text: text, mark: nil, interim: nil,
      textOnly: textOnly, askAt: askAt, speech: speech
    )
  }

  func testTurnLabelIsTheAskToReplySpanSpokenOrTextOnly() {
    let ask = "2026-12-15T21:45:47.963Z"
    let spoken = agentRow(at: "2026-12-15T21:47:52.000Z", text: "said out loud", askAt: ask)
    XCTAssertEqual(TranscriptFeed.turnLabel(spoken), "took 2m 4s")

    let textOnly = agentRow(at: "2026-12-15T21:47:52.000Z", text: "shown, not said", askAt: ask, textOnly: true)
    XCTAssertEqual(TranscriptFeed.turnLabel(textOnly), "took 2m 4s")

    let mic = TranscriptEntry(
      at: "2026-12-15T21:45:53.883Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T21:45:32.963Z", endedAt: ask, speaker: nil, speakers: nil,
      text: "how long did that take", mark: nil
    )
    XCTAssertNil(TranscriptFeed.turnLabel(mic))
  }

  func testSpokenTurnEndsWhenTheVoiceFinishesNotWhenTheRowLands() {
    let ask = "2026-12-15T22:22:31.908Z"
    let queued = agentRow(at: "2026-12-15T22:31:15.153Z", text: "Incredible.", askAt: ask)
    XCTAssertEqual(TranscriptFeed.turnLabel(queued), "took 8m 43s")
    let heard = agentRow(
      at: "2026-12-15T22:31:15.153Z", text: "Incredible.", askAt: ask,
      endedAt: "2026-12-15T22:31:33.631Z", speech: "complete"
    )
    XCTAssertEqual(TranscriptFeed.turnLabel(heard), "took 9m 2s")
    let textOnly = agentRow(
      at: "2026-12-15T22:31:15.153Z", text: "Incredible.", askAt: ask, textOnly: true,
      endedAt: "2026-12-15T22:31:33.631Z"
    )
    XCTAssertEqual(TranscriptFeed.turnLabel(textOnly), "took 8m 43s")
    let cut = agentRow(
      at: "2026-12-15T22:31:15.153Z", text: "Incredible.", askAt: ask,
      endedAt: "2026-12-15T22:31:20.000Z", speech: "cut"
    )
    XCTAssertEqual(TranscriptFeed.turnLabel(cut), "took 8m 48s")
  }

  func testDurationLabelWords() {
    XCTAssertEqual(TranscriptFeed.durationLabel(4.2), "4.2s")
    XCTAssertEqual(TranscriptFeed.durationLabel(42), "42s")
    XCTAssertEqual(TranscriptFeed.durationLabel(120), "2m")
    XCTAssertEqual(TranscriptFeed.durationLabel(134), "2m 14s")
  }

  func testFallbackUsesTheNewestWearerUtteranceBeforeTheRow() {
    let mic = TranscriptEntry(
      at: "2026-12-15T21:50:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T21:49:45.000Z", endedAt: "2026-12-15T21:49:52.000Z",
      speaker: nil, speakers: nil, text: "how long", mark: nil
    )
    let echo = TranscriptEntry(
      at: "2026-12-15T21:50:10.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T21:50:05.000Z", endedAt: "2026-12-15T21:50:09.000Z",
      speaker: nil, speakers: nil, text: "my own voice", mark: nil, echo: true
    )
    let reply = agentRow(at: "2026-12-15T21:50:22.000Z", text: "eight seconds")
    XCTAssertEqual(TranscriptFeed.turnLabel(reply, in: [mic, echo, reply]), "took 30s")

    let stamped = agentRow(at: "2026-12-15T21:50:22.000Z", text: "two minutes", askAt: "2026-12-15T21:48:22.000Z")
    XCTAssertEqual(TranscriptFeed.turnLabel(stamped, in: [mic, echo, stamped]), "took 2m")
  }

  func testAskAtSurvivesTheSpeechFinish() {
    let dir = tempRoot().appendingPathComponent("data/transcript")
    let entry = agentRow(at: "2026-12-15T21:47:52.000Z", text: "said out loud", askAt: "2026-12-15T21:45:47.963Z")
    AgentChatFeed.append(dir: dir, entry: entry)
    AgentChatFeed.finish(
      dir: dir, startedAt: entry.startedAt, sourceId: entry.sourceId,
      endedAt: "2026-12-15T21:48:05.000Z"
    )
    let rows = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].endedAt, "2026-12-15T21:48:05.000Z")
    XCTAssertEqual(rows[0].askAt, "2026-12-15T21:45:47.963Z")
    XCTAssertEqual(TranscriptFeed.turnLabel(rows[0]), "took 2m 4s")
  }

  func testWireSayCarriesAskAtOntoTheRow() throws {
    let root = tempRoot()
    let skin = agent
    let server = WireServer(root: root, agentSkin: { skin })
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let ask = "2026-12-15T21:45:47.963Z"
    let resp = request(c, [
      "id": "1", "method": "say",
      "params": ["text": "pulled up, not said", "speak": false, "askAt": ask],
    ])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")

    let rows = AgentChatFeed.read(dir: root.appendingPathComponent("data/transcript"))
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].askAt, ask)
  }
}
