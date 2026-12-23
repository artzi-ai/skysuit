import AppKit
import XCTest
@testable import SkysuitApp

final class TranscriptFeedbackTests: XCTestCase {
  private func entry(_ text: String, startedAt: String, interim: Bool = false, sourceId: String = "mic") -> TranscriptEntry {
    TranscriptEntry(
      at: startedAt, sourceId: sourceId, sourceKind: sourceId == "mic" ? "microphone" : "system",
      startedAt: startedAt, endedAt: startedAt,
      speaker: nil, speakers: nil, text: text, mark: nil, interim: interim
    )
  }

  func testTheLiveRowIsDrawnDifferentlyFromAClosedLogRow() {
    let look = SkinLook(skin: nil)
    let closed = entry("what a lovely day", startedAt: "2026-12-15T10:00:00.000Z")
    let live = entry("and then we", startedAt: "2026-12-15T10:00:05.000Z", interim: true)
    XCTAssertFalse(TranscriptLayout.accented(closed))
    XCTAssertTrue(TranscriptLayout.accented(live))
    let closedFills = TranscriptLayout.rowFills(act: TranscriptLayout.accented(closed), look: look)
    let liveFills = TranscriptLayout.rowFills(act: TranscriptLayout.accented(live), look: look)
    XCTAssertEqual(closedFills.count, 1)
    XCTAssertEqual(liveFills.count, 2)
    XCTAssertEqual(liveFills[0].alphaComponent, look.surface.alphaComponent, accuracy: 0.001)
    XCTAssertEqual(liveFills[1].alphaComponent, look.accentSoft.alphaComponent, accuracy: 0.001)
  }

  func testOnlyTheNewestInterimPerSourceIsTheLiveRow() {
    let closed = entry("first thing said", startedAt: "2026-12-15T10:00:18.000Z")
    let stale = entry("how are", startedAt: "2026-12-15T10:00:08.000Z", interim: true)
    let live = entry("and then", startedAt: "2026-12-15T10:00:20.000Z", interim: true)
    let now = TranscriptFeed.instant("2026-12-15T10:00:25.000Z")!
    let shown = TranscriptLayout.shown([closed, stale, live], now: now)
    XCTAssertEqual(shown.map { TranscriptLayout.caption($0) }, ["and then", "first thing said"])
    XCTAssertEqual(shown.filter { $0.interim == true }.count, 1, "one LIVE row, not two")

    let system = entry("from the speakers", startedAt: "2026-12-15T10:00:21.000Z", interim: true, sourceId: "system")
    let both = TranscriptLayout.shown([closed, stale, live, system], now: now)
    XCTAssertEqual(both.filter { $0.interim == true }.count, 2)
  }

  func testANonMicSourceRowIsDrawnDifferentlyFromAMicRow() {
    let look = SkinLook(skin: nil)
    let mic = entry("what a lovely day", startedAt: "2026-12-15T10:00:00.000Z")
    let system = entry("okay yeah thanks", startedAt: "2026-12-15T10:00:03.000Z", sourceId: "system")
    XCTAssertFalse(TranscriptFeed.otherSource(mic))
    XCTAssertTrue(TranscriptFeed.otherSource(system))
    XCTAssertEqual(TranscriptFeed.rowLabel(mic), "mic")
    XCTAssertEqual(TranscriptFeed.rowLabel(system), "♪ system")
    XCTAssertTrue(TranscriptFeed.line(system).contains(" ♪ system: "))

    let micFills = TranscriptLayout.rowFills(
      act: TranscriptLayout.accented(mic), other: TranscriptLayout.otherSource(mic),
      mic: TranscriptFeed.isMic(mic), look: look)
    let sysFills = TranscriptLayout.rowFills(
      act: TranscriptLayout.accented(system), other: TranscriptLayout.otherSource(system),
      mic: TranscriptFeed.isMic(system), look: look)
    XCTAssertEqual(micFills.count, 2)
    XCTAssertEqual(sysFills.count, 2)
    XCTAssertEqual(sysFills[0].alphaComponent, look.surface.alphaComponent, accuracy: 0.001)
    XCTAssertEqual(sysFills[1].alphaComponent, 0.14, accuracy: 0.001)
    XCTAssertNotEqual(sysFills[1].alphaComponent, look.accentSoft.alphaComponent, accuracy: 0.001)
    XCTAssertNotEqual(micFills[1].alphaComponent, sysFills[1].alphaComponent, accuracy: 0.001)

    let liveSystem = entry("and then he said", startedAt: "2026-12-15T10:00:06.000Z", interim: true, sourceId: "system")
    XCTAssertTrue(TranscriptLayout.accented(liveSystem))
    XCTAssertEqual(TranscriptFeed.rowLabel(liveSystem), "♪ system")
    XCTAssertEqual(TranscriptLayout.rowFills(act: true, other: true, look: look).count, 2)

    XCTAssertEqual(TranscriptLayout.rowFills(act: false, look: look).count, 1)
  }

  func testAMicRowAndAnAgentRowDoNotShareOneBackground() {
    let look = SkinLook(skin: nil)
    let mic = entry("change the background", startedAt: "2026-12-15T10:00:00.000Z")
    let agent = TranscriptEntry(
      at: "2026-12-15T10:00:05.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T10:00:05.000Z", endedAt: "2026-12-15T10:00:05.000Z",
      speaker: "Skysuit", speakers: nil, text: "on it", mark: nil, interim: nil
    )
    XCTAssertTrue(TranscriptFeed.isMic(mic))
    XCTAssertFalse(TranscriptFeed.isMic(agent), "Skysuit's own row is not a mic row")
    let micFills = TranscriptLayout.rowFills(
      act: TranscriptLayout.accented(mic), other: TranscriptLayout.otherSource(mic),
      mic: TranscriptFeed.isMic(mic), look: look)
    let agentFills = TranscriptLayout.rowFills(
      act: TranscriptLayout.accented(agent), other: TranscriptLayout.otherSource(agent),
      mic: TranscriptFeed.isMic(agent), look: look)
    XCTAssertEqual(agentFills.count, 1, "Skysuit's row keeps the plain surface")
    XCTAssertEqual(micFills.count, 2, "the wearer's mic row adds one subtle wash")
    XCTAssertEqual(micFills[0].alphaComponent, look.surface.alphaComponent, accuracy: 0.001)
    XCTAssertGreaterThanOrEqual(micFills[1].alphaComponent, 0.08, "pronounced enough to tell apart")
    XCTAssertLessThanOrEqual(micFills[1].alphaComponent, 0.12, "a slight wash, not a new surface")
    XCTAssertNotEqual(micFills[1].alphaComponent, look.accentSoft.alphaComponent, accuracy: 0.01)
    XCTAssertNotEqual(micFills[1].alphaComponent, 0.14, accuracy: 0.01)
    let liveMic = entry("and then", startedAt: "2026-12-15T10:00:08.000Z", interim: true)
    XCTAssertTrue(TranscriptLayout.accented(liveMic))
    XCTAssertEqual(TranscriptLayout.rowFills(act: true, mic: true, look: look).count, 2)
    XCTAssertEqual(TranscriptLayout.rowFills(act: false, look: look).count, 1)
  }

  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-pick-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func writeSkin(root: URL, id: String) throws {
    let dir = root.appendingPathComponent("skins/\(id)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let json = """
    {"id":"\(id)","name":"\(id.capitalized)","version":"0.0.1","palette":{"ink":"#ffffff"},"states":{"idle":{"look":{"ink":"var:ink"}}}}
    """
    try json.write(to: dir.appendingPathComponent("skin.json"), atomically: true, encoding: .utf8)
  }

  private func writeConfig(root: URL, skin: String) throws {
    let dir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let json = """
    {"identity":{"skin":"\(skin)"},"directories":{"data":"./data-a","skins":"./skins"}}
    """
    try json.write(to: dir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
  }

  func testTheMenuSkinPickIsRememberedAcrossARestart() throws {
    let root = tempRoot()
    try writeSkin(root: root, id: "alpha")
    try writeSkin(root: root, id: "beta")
    try writeSkin(root: root, id: "gamma")
    try writeConfig(root: root, skin: "alpha")

    let first = SkinController(root: root)
    first.reload(initial: true)
    XCTAssertEqual(first.resolved?.id, "alpha")

    first.activate(["beta"])
    XCTAssertEqual(first.resolved?.id, "beta")
    XCTAssertEqual(SkinController.readPick(first.pickFileURL), "beta")
    XCTAssertEqual(SkinController.readConfig(root: root).skin, "alpha", "the menu pick never rewrites the config file")

    let second = SkinController(root: root)
    second.reload(initial: true)
    XCTAssertEqual(second.resolved?.id, "beta")
    XCTAssertEqual(second.pickFileURL.path, root.appendingPathComponent("data-a/skin-pick.json").path)

    second.activate(["alpha", "beta"])
    let mixed = SkinController(root: root)
    mixed.reload(initial: true)
    XCTAssertEqual(mixed.resolved?.id, "alpha+beta")

    try writeConfig(root: root, skin: "gamma")
    mixed.reload()
    XCTAssertEqual(mixed.resolved?.id, "gamma")
    let after = SkinController(root: root)
    after.reload(initial: true)
    XCTAssertEqual(after.resolved?.id, "gamma")
  }
}
