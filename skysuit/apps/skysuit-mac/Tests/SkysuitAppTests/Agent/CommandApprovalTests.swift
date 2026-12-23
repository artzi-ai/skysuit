import Foundation
import XCTest
@testable import SkysuitApp

/// THE APPROVAL CARD: the host mirrors a pending permission card to
/// `<data>/approvals.json`; the app shows it and answers (Allow once · Allow always · Deny);
/// "Allow always" also flips the active agent's shell switch in `<data>/agents.json`.
final class CommandApprovalTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-approval-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let config = root.appendingPathComponent("config", isDirectory: true)
    try? FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    try? Data(#"{"directories":{"data":"./data"}}"#.utf8)
      .write(to: config.appendingPathComponent("skysuit.config.json"))
    try? FileManager.default.createDirectory(
      at: root.appendingPathComponent("data", isDirectory: true), withIntermediateDirectories: true)
    return root
  }

  private func writeFeed(_ cards: [[String: Any]], in dir: URL) throws {
    let body: [String: Any] = ["at": "2026-12-23T18:00:00.000Z", "approvals": cards]
    let data = try JSONSerialization.data(withJSONObject: body)
    try data.write(to: CommandApprovalFiles.feedPath(in: dir), options: .atomic)
  }

  private func claudeBashCard(id: String = "claude:1", command: String = "python scan.py") -> [String: Any] {
    [
      "id": id,
      "kind": "claude/permission",
      "command": "Bash",
      "reason": "Claude asked to run a command on this Mac.",
      "details": "{\n  \"command\" : \"\(command)\"\n}",
      "always": "persistent",
    ]
  }

  private func agentRecord(_ id: String, name: String) -> AgentRecord {
    AgentRecord(
      id: id, name: name, provider: "local", model: "qwen2.5:7b-instruct", skin: "default",
      skinPreference: nil, createdAt: "2026-12-23T12:00:00.000Z")
  }

  // MARK: - the host's mirror

  func testReadFeedDecodesTheHostsPendingCardsAndMissingFileReadsEmpty() throws {
    let root = tempRoot()
    let dir = SkysuitPaths.dataDir(root: root)
    XCTAssertEqual(CommandApprovalFiles.readFeed(in: dir), [], "no mirror yet = no card")

    try writeFeed([claudeBashCard()], in: dir)
    let cards = CommandApprovalFiles.readFeed(in: dir)
    XCTAssertEqual(cards.count, 1)
    XCTAssertEqual(cards[0].id, "claude:1")
    XCTAssertEqual(cards[0].command, "Bash")
    XCTAssertEqual(CommandApprovalText.shellCommand(cards[0]), "python scan.py")
    XCTAssertEqual(CommandApprovalText.headline(cards[0]), "python scan.py")
  }

  func testShellCommandReadsTheClaudeDetailsAndTheCodexCommand() {
    let claude = ApprovalCard(
      id: "claude:1", kind: "claude/permission", command: "Bash",
      reason: "asked", cwd: nil, details: #"{"command":"ls -la"}"#, always: "persistent")
    XCTAssertEqual(CommandApprovalText.shellCommand(claude), "ls -la")

    // codex carries the command itself in `command`
    let codex = ApprovalCard(
      id: "7", kind: "item/commandExecution/requestApproval", command: "git status",
      reason: "asked", cwd: "/tmp", details: nil, always: "session")
    XCTAssertEqual(CommandApprovalText.shellCommand(codex), "git status")
    XCTAssertEqual(CommandApprovalText.headline(codex), "git status")

    // a card naming neither still has a heading, never an empty one
    let bare = ApprovalCard(id: "x", kind: nil, command: nil, reason: nil, cwd: nil, details: nil, always: nil)
    XCTAssertEqual(CommandApprovalText.headline(bare), "tool call")
  }

  // MARK: - the answer

  func testAnswerAllowOnceWritesTheAnswerAndLeavesTheShellSwitchOff() throws {
    let root = tempRoot()
    let dir = SkysuitPaths.dataDir(root: root)
    try writeFeed([claudeBashCard()], in: dir)
    var roster = AgentRoster()
    roster.upsert(agentRecord("muse", name: "Muse"))
    roster.activate("muse")
    XCTAssertTrue(AgentRosterStore.write(roster, in: dir))

    let controller = CommandApprovalController(root: root)
    let card = try XCTUnwrap(controller.pendingCards().first)
    controller.answer(card, accept: true, always: false)

    let answer = try JSONDecoder().decode(
      ApprovalAnswer.self, from: Data(contentsOf: CommandApprovalFiles.answerPath(in: dir)))
    XCTAssertEqual(answer.id, "claude:1")
    XCTAssertTrue(answer.accept)

    XCTAssertFalse(AgentRosterStore.read(in: dir).active?.shellEnabled ?? true, "Allow once never flips the switch")
    XCTAssertTrue(controller.pendingCards().isEmpty, "the answered card is not offered again before the host clears it")
  }

  func testAnswerAllowAlwaysFlipsTheActiveAgentsShellSwitch() throws {
    let root = tempRoot()
    let dir = SkysuitPaths.dataDir(root: root)
    try writeFeed([claudeBashCard()], in: dir)
    var roster = AgentRoster()
    roster.upsert(agentRecord("muse", name: "Muse"))
    roster.upsert(agentRecord("other", name: "Other"))
    roster.activate("muse")
    XCTAssertTrue(AgentRosterStore.write(roster, in: dir))

    let controller = CommandApprovalController(root: root)
    let card = try XCTUnwrap(controller.pendingCards().first)
    controller.answer(card, accept: true, always: true)

    let after = AgentRosterStore.read(in: dir)
    XCTAssertEqual(after.agent("muse")?.shellAccess, true, "Allow always is the shell switch for the active agent")
    XCTAssertEqual(after.agent("other")?.shellAccess, nil, "another agent's switch is untouched")

    let answer = try JSONDecoder().decode(
      ApprovalAnswer.self, from: Data(contentsOf: CommandApprovalFiles.answerPath(in: dir)))
    XCTAssertEqual(answer.id, "claude:1")
    XCTAssertTrue(answer.accept)
  }

  func testDenyWritesARefusalAndNeverFlipsTheSwitch() throws {
    let root = tempRoot()
    let dir = SkysuitPaths.dataDir(root: root)
    try writeFeed([claudeBashCard()], in: dir)
    var roster = AgentRoster()
    roster.upsert(agentRecord("muse", name: "Muse"))
    roster.activate("muse")
    XCTAssertTrue(AgentRosterStore.write(roster, in: dir))

    let controller = CommandApprovalController(root: root)
    let card = try XCTUnwrap(controller.pendingCards().first)
    controller.answer(card, accept: false, always: false)

    let answer = try JSONDecoder().decode(
      ApprovalAnswer.self, from: Data(contentsOf: CommandApprovalFiles.answerPath(in: dir)))
    XCTAssertFalse(answer.accept)
    XCTAssertFalse(AgentRosterStore.read(in: dir).active?.shellEnabled ?? true)
  }

  // MARK: - the switch survives the roster store

  func testShellAccessRoundTripsTheRosterStoreAndLegacyRecordsReadOff() throws {
    let dir = URL(fileURLWithPath: "/tmp/sw-shellswitch-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    var roster = AgentRoster()
    roster.upsert(agentRecord("muse", name: "Muse"))
    roster.activate("muse")
    XCTAssertTrue(roster.setShellAccess(true, for: "muse"))
    XCTAssertTrue(AgentRosterStore.write(roster, in: dir))

    let read = AgentRosterStore.read(in: dir)
    XCTAssertEqual(read.agent("muse")?.shellEnabled, true)

    // a roster written before the switch existed (no shellAccess key) reads as off
    let legacy = """
      {"active":"old","agents":[{"id":"old","name":"Old","provider":"local","model":"m","skin":"default","createdAt":"2026-12-23T12:00:00.000Z"}]}
      """
    try Data(legacy.utf8).write(to: AgentRosterStore.path(in: dir), options: .atomic)
    let old = AgentRosterStore.read(in: dir)
    XCTAssertEqual(old.agent("old")?.shellAccess, nil)
    XCTAssertFalse(old.agent("old")?.shellEnabled ?? true)
  }
}
