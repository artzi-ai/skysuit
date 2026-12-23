import AppKit
import XCTest
@testable import SkysuitApp

final class ReactionTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-reaction-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

  func testReactStoresTheReactionAndPlaysItInTheAvatar() throws {
    let root = tempRoot()
    var played: [String] = []
    let server = WireServer(root: root, onReact: { played.append($0) })
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let askAt = "2026-12-16T09:37:52.092Z"
    let resp = request(c, [
      "id": "1", "method": "react",
      "params": ["emoji": "👍", "askAt": askAt],
    ])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")
    let r = (resp["result"] as? [String: Any]) ?? [:]
    XCTAssertEqual(r["reacted"] as? String, "👍")
    XCTAssertEqual(r["askAt"] as? String, askAt)

    let dir = root.appendingPathComponent("data/transcript")
    let stored = ReactionStore.read(dir: dir)
    XCTAssertEqual(stored.count, 1)
    XCTAssertEqual(stored[0].emoji, "👍")
    XCTAssertEqual(stored[0].askAt, askAt)
    let until = Date().addingTimeInterval(0.5)
    while played.isEmpty && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    XCTAssertEqual(played, ["👍"], "the small avatar plays the reaction")
    XCTAssertTrue(AgentChatFeed.read(dir: dir).isEmpty, "no spoken or text row is added")
  }

  func testReactNeedsAnEmoji() throws {
    let root = tempRoot()
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }
    let resp = request(c, ["id": "1", "method": "react", "params": ["askAt": "2026-12-16T09:37:52.092Z"]])
    XCTAssertEqual(resp["ok"] as? Bool, false, "\(resp)")
    XCTAssertTrue((resp["error"] as? String ?? "").contains("emoji"), "\(resp)")
  }

  func testReactionMatchesTheWearerMessageByAskAt() throws {
    let mic = TranscriptEntry(
      at: "2026-12-16T09:37:54.374Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-16T09:37:51.102Z", endedAt: "2026-12-16T09:37:52.092Z",
      speaker: "Ava", speakers: nil, text: "Super.", mark: nil
    )
    let other = TranscriptEntry(
      at: "2026-12-16T09:36:22.113Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-16T09:36:19.000Z", endedAt: "2026-12-16T09:36:22.113Z",
      speaker: "Ava", speakers: nil, text: "raise it to eight please.", mark: nil
    )
    let r = Reaction(emoji: "👍", at: "2026-12-16T09:37:55.000Z", askAt: "2026-12-16T09:37:52.092Z", messageId: nil)
    let byRow = ReactionStore.byRowKey([other, mic], reactions: [r])
    XCTAssertEqual(byRow[TranscriptLayout.entryKey(mic)]?.emoji, "👍")
    XCTAssertNil(byRow[TranscriptLayout.entryKey(other)])

    let named = Reaction(
      emoji: "🙏", at: "2026-12-16T09:38:00.000Z", askAt: "2026-12-16T09:00:00.000Z",
      messageId: TranscriptFeed.messageId(mic)
    )
    XCTAssertEqual(ReactionStore.reaction(for: mic, in: [named])?.emoji, "🙏")
    XCTAssertNil(ReactionStore.reaction(for: other, in: [named]))
  }

  func testReactionStoreIsBoundedAndRoundTrips() throws {
    let dir = tempRoot().appendingPathComponent("data/transcript")
    for i in 0..<(ReactionStore.limit + 5) {
      ReactionStore.append(
        dir: dir,
        reaction: Reaction(
          emoji: "👍", at: "2026-12-16T09:38:\(String(format: "%02d", i % 60)).000Z",
          askAt: "2026-12-16T09:37:\(String(format: "%02d", i % 60)).000Z", messageId: "m\(i)"
        )
      )
    }
    let read = ReactionStore.read(dir: dir)
    XCTAssertEqual(read.count, ReactionStore.limit)
    XCTAssertEqual(read.last?.messageId, "m\(ReactionStore.limit + 4)")
  }
}
