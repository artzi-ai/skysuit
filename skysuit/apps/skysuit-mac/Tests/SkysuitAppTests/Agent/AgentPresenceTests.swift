import Foundation
import XCTest
@testable import SkysuitApp

final class AgentPresenceTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-agent-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func entry(
    _ text: String, startedAt: String, sourceKind: String = "agent", speaker: String? = "Skysuit"
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: startedAt, sourceId: "skysuit", sourceKind: sourceKind,
      startedAt: startedAt, endedAt: startedAt,
      speaker: speaker, speakers: nil, text: text, mark: nil, interim: nil
    )
  }

  func testAgentPickDefaultsOnAndPersistsTheToggle() throws {
    let root = tempRoot()
    XCTAssertTrue(AgentPick.readEnabled(root: root), "no pick file = Skysuit on")
    XCTAssertEqual(AgentPick.path(root: root).lastPathComponent, "agent-pick.json")

    AgentPick.writeEnabled(false, root: root)
    XCTAssertFalse(AgentPick.readEnabled(root: root))
    let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: AgentPick.path(root: root))) as? [String: Any]
    XCTAssertEqual(obj?["enabled"] as? Bool, false)
    XCTAssertEqual(obj?["agent"] as? String, AgentIdentity.skinId)

    AgentPick.writeEnabled(true, root: root)
    XCTAssertTrue(AgentPick.readEnabled(root: root))
  }

  func testGuestBadgeHidesWhenARosterAgentIsTheMainAvatar() {
    XCTAssertTrue(
      AgentBadgePolicy.showsGuestBadge(presenceEnabled: true, hasActiveRosterAgent: false),
      "the guest avatar shows when the guest agent is on and no roster agent is active")
    XCTAssertFalse(
      AgentBadgePolicy.showsGuestBadge(presenceEnabled: true, hasActiveRosterAgent: true),
      "an active roster agent is the main avatar — no second badge beside it ")
    XCTAssertFalse(AgentBadgePolicy.showsGuestBadge(presenceEnabled: false, hasActiveRosterAgent: false))
    XCTAssertFalse(AgentBadgePolicy.showsGuestBadge(presenceEnabled: false, hasActiveRosterAgent: true))
  }

  func testPresenceControllerWritesThePickAndFiresOnChange() throws {
    let root = tempRoot()
    let controller = AgentPresenceController(root: root)
    XCTAssertTrue(controller.enabled)
    var changes: [Bool] = []
    controller.onChange = { changes.append($0) }

    controller.setEnabled(false)
    XCTAssertFalse(controller.enabled)
    XCTAssertEqual(changes, [false])
    XCTAssertFalse(AgentPick.readEnabled(root: root), "the toggle is persisted for the next launch")

    AgentPick.writeEnabled(true, root: root)
    controller.reload()
    XCTAssertTrue(controller.enabled)
    XCTAssertEqual(changes, [false, true])

    controller.setEnabled(true)
    XCTAssertEqual(changes, [false, true])
  }

  func testAgentChatFeedAppendsFinishesAndMergesChronologically() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    XCTAssertEqual(AgentChatFeed.read(dir: dir).count, 0, "a missing file is the empty ring")

    let t1 = "2026-12-15T20:50:00.000Z"
    let t2 = "2026-12-15T20:50:02.000Z"
    AgentChatFeed.append(dir: dir, entry: entry("hello there", startedAt: t1))
    AgentChatFeed.append(dir: dir, entry: entry("second line", startedAt: t2))
    XCTAssertEqual(AgentChatFeed.read(dir: dir).map { $0.text }, ["hello there", "second line"])

    let done = "2026-12-15T20:50:01.500Z"
    AgentChatFeed.finish(dir: dir, startedAt: t1, sourceId: "skysuit", endedAt: done)
    let after = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(after[0].endedAt, done)
    XCTAssertEqual(after[1].endedAt, t2, "the other row is untouched")

    let liveEntry = TranscriptEntry(
      at: "2026-12-15T20:49:59.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T20:49:58.000Z", endedAt: "2026-12-15T20:49:59.000Z",
      speaker: nil, speakers: nil, text: "what did you say", mark: nil, interim: nil
    )
    let merged = AgentChatFeed.merged(live: [liveEntry], agent: after)
    XCTAssertEqual(merged.map { $0.text }, ["what did you say", "hello there", "second line"])
  }

  func testAgentChatRingIsBoundedToTheLiveRingSize() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    for i in 0..<(AgentChatFeed.limit + 3) {
      let stamp = String(format: "2026-12-15T20:5%d:00.000Z", i % 10)
      AgentChatFeed.append(dir: dir, entry: entry("line \(i)", startedAt: stamp))
    }
    let rows = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(rows.count, AgentChatFeed.limit)
    XCTAssertEqual(rows.last?.text, "line \(AgentChatFeed.limit + 2)")
  }

  func testAgentRowsCarryTheAgentsNameNotAnAudioSource() throws {
    let row = entry("I am here", startedAt: "2026-12-15T20:50:00.000Z")
    XCTAssertTrue(TranscriptFeed.isAgent(row))
    XCTAssertFalse(TranscriptFeed.otherSource(row), "Skysuit's row is not a ♪ audio source")
    XCTAssertEqual(TranscriptFeed.rowLabel(row), "Skysuit", "the row carries his own name")
    XCTAssertEqual(TranscriptFeed.speakerLabel(row), "Skysuit")
    XCTAssertFalse(TranscriptFeed.willAct(row))
    XCTAssertGreaterThanOrEqual(TranscriptFeed.messageId(row).count, 6, "an agent row has a message id")

    let mic = TranscriptEntry(
      at: "2026-12-15T20:50:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T20:50:00.000Z", endedAt: "2026-12-15T20:50:00.000Z",
      speaker: nil, speakers: nil, text: "hi", mark: nil, interim: nil
    )
    XCTAssertEqual(TranscriptFeed.rowLabel(mic), "mic")
    XCTAssertFalse(TranscriptFeed.isAgent(mic))
  }

  func testAgentAvatarSitsSmallerToTheRightOfTheLens() {
    let lens: CGFloat = 88
    let lensFrame = NSRect(x: 0, y: 0, width: lens, height: lens)
    let d = AgentAvatarPanel.diameter(lens: lens)
    XCTAssertLessThan(d, lens, "the agent avatar is smaller than the main avatar")
    XCTAssertEqual(d, 37, "42 % of the 88 pt lens")
    let origin = AgentAvatarPanel.origin(lensFrame: lensFrame, lens: lens)
    let centre = NSPoint(x: origin.x + d / 2, y: origin.y + d / 2)
    let oldCentreX = lensFrame.maxX - 0.22 * lens
    XCTAssertEqual(centre.x - oldCentreX, 1.5 * d, accuracy: 0.001, "1.5 avatar widths to the right")
    XCTAssertGreaterThan(origin.x, lensFrame.maxX, "clear of the lens's right edge")
    XCTAssertGreaterThan(centre.y, lensFrame.midY, "still at the lens's upper right")
  }

  func testAgentAvatarDrawsItsFaceAndReactsWhileSpeaking() throws {
    let look = SkinLook(skin: try XCTUnwrap(allSkins()["cylon"]))
    let idle = try XCTUnwrap(SkinGlyph.render(look: look, state: "idle", size: 37))
    let speaking = try XCTUnwrap(SkinGlyph.render(look: look, state: "listening", level: 0.8, phase: 0.25, size: 37))
    XCTAssertNotEqual(idle.tiffRepresentation, speaking.tiffRepresentation, "the speaking face differs from idle")
    let view = AgentAvatarView(frame: NSRect(x: 0, y: 0, width: 37, height: 37))
    view.look = look
    view.phase = 0.25
    let idleRep = try XCTUnwrap(renderView(view))
    view.speaking = true
    let speakRep = try XCTUnwrap(renderView(view))
    XCTAssertNotEqual(idleRep.tiffRepresentation, speakRep.tiffRepresentation, "speaking changes the drawn avatar")
  }

  private func allSkins() -> [String: SkinManifest] {
    let repoRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    var pool: [String: SkinManifest] = [:]
    for (id, skin) in Skins.loadDir(repoRoot.appendingPathComponent("skins")) { pool[id] = skin }
    return pool
  }

  private func renderView(_ view: NSView) -> NSBitmapImageRep? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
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
    let body = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    var line = body
    line.append(10)
    line.withUnsafeBytes { raw in
      if let base = raw.baseAddress { _ = write(fd, base, raw.count) }
    }
    return readLine(fd)
  }

  func testWireAgentMethodReflectsAndTogglesThePresence() throws {
    let root = tempRoot()
    // the agent's name is the ACTIVE roster record's (never the skin's) — give this temp root its
    // own roster so the answer does not depend on the host's ~/.skysuit config 
    let data = root.appendingPathComponent("data", isDirectory: true)
    try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let roster = """
    {"active":"charlie","agents":[{"id":"charlie","name":"Charlie","provider":"local","model":"qwen2.5:7b-instruct","skin":"cylon","createdAt":"2026-12-25T15:00:00.000Z"}]}
    """
    try roster.write(to: data.appendingPathComponent(AgentRosterStore.fileName), atomically: true, encoding: .utf8)
    let skin = try XCTUnwrap(allSkins()["cylon"])
    var on = true
    let server = WireServer(
      root: root,
      agentSkin: { on ? skin : nil },
      setAgentEnabled: { want in on = want; return on }
    )
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let asked = request(c, ["id": "1", "method": "agent", "params": [:]])
    XCTAssertEqual((asked["result"] as? [String: Any])?["enabled"] as? Bool, true)
    XCTAssertEqual((asked["result"] as? [String: Any])?["name"] as? String, "Charlie", "the named agent, not the skin's Cylon")

    let off = request(c, ["id": "2", "method": "agent", "params": ["enabled": false]])
    XCTAssertEqual((off["result"] as? [String: Any])?["enabled"] as? Bool, false)
    XCTAssertFalse(on)

    let stateOff = request(c, ["id": "3", "method": "state", "params": [:]])
    let agent = (stateOff["result"] as? [String: Any])?["agent"] as? [String: Any]
    XCTAssertEqual(agent?["enabled"] as? Bool, false)
    XCTAssertEqual(agent?["id"] as? String, AgentIdentity.skinId)

    let backOn = request(c, ["id": "4", "method": "agent", "params": ["enabled": true]])
    XCTAssertEqual((backOn["result"] as? [String: Any])?["enabled"] as? Bool, true)
  }
}
