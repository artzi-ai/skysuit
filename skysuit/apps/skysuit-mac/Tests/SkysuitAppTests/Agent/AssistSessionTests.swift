import Foundation
import XCTest
@testable import SkysuitApp

/// THE ASSIST SESSION: the assisted machine's side —
/// relay shapes, the pure state machine (cards · session categories · execute-once), and the
/// hostd exec bridge files.
final class AssistSessionTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = URL(fileURLWithPath: "/tmp/sw-assist-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func action(
    id: String = "a1",
    category: String = "shell",
    ask: AssistJSON? = .string("echo hi"),
    status: String = "pending",
    decision: String? = nil
  ) -> AssistAction {
    AssistAction(
      id: id, requestId: "6058e63408", category: category, ask: ask, status: status,
      decision: decision, result: nil, createdAt: "2026-12-25T12:00:00.000Z", answeredAt: nil,
      completedAt: nil)
  }

  private func poll(
    status: String = "linked",
    sessionCategories: [String] = [],
    actions: [AssistAction] = []
  ) -> AssistPoll {
    AssistPoll(
      role: "assisted",
      request: AssistRequestView(
        id: "6058e63408", machine: "Mac", install: "inst", status: status,
        sessionCategories: sessionCategories, createdAt: "2026-12-25T12:00:00.000Z",
        expiresAt: "2026-12-25T12:15:00.000Z", linkedAt: nil, endedAt: nil),
      actions: actions)
  }

  private let created = AssistCreated(
    id: "6058e63408", code: "K7M2QX", key: "k-1", expiresAt: "2026-12-25T12:15:00.000Z",
    status: "open", pollSec: 2)

  // MARK: - relay shapes

  func testDecodesTheRelayCreateAndPollPayloads() throws {
    let createdJSON = Data(
      #"{"ok":true,"id":"6058e63408","code":"K7M2QX","key":"k-1","expiresAt":"2026-12-25T12:15:00.000Z","status":"open","pollSec":2}"#
        .utf8)
    let decoded = try JSONDecoder().decode(AssistCreated.self, from: createdJSON)
    XCTAssertEqual(decoded.id, "6058e63408")
    XCTAssertEqual(decoded.code, "K7M2QX")
    XCTAssertEqual(decoded.key, "k-1")
    XCTAssertEqual(decoded.pollSec, 2)

    let pollJSON = Data(
      """
      {"ok":true,"role":"assisted","request":{"id":"6058e63408","machine":"Mac","install":"inst","status":"linked","sessionCategories":["logs"],"createdAt":"2026-12-25T12:00:00.000Z","expiresAt":"2026-12-25T12:15:00.000Z","linkedAt":"2026-12-25T12:01:00.000Z","endedAt":null},
       "actions":[{"id":"a1","requestId":"6058e63408","category":"shell","ask":{"command":"sw_vers"},"status":"pending","decision":null,"result":null,"createdAt":"2026-12-25T12:01:00.000Z","answeredAt":null,"completedAt":null},
                  {"id":"a2","requestId":"6058e63408","category":"logs","ask":"2m","status":"allowed","decision":"session","result":null,"createdAt":"2026-12-25T12:01:00.000Z","answeredAt":null,"completedAt":null}]}
      """.utf8)
    let poll = try JSONDecoder().decode(AssistPoll.self, from: pollJSON)
    XCTAssertEqual(poll.role, "assisted")
    XCTAssertEqual(poll.request.status, "linked")
    XCTAssertEqual(poll.request.sessionCategories, ["logs"])
    XCTAssertEqual(poll.actions.count, 2)
    XCTAssertEqual(poll.actions[0].ask, .object(["command": .string("sw_vers")]))
    XCTAssertEqual(poll.actions[1].ask, .string("2m"))
  }

  func testAssistJSONRoundTripsEveryShape() throws {
    let value: AssistJSON = .object([
      "command": .string("echo hi"), "n": .number(2), "ok": .bool(true),
      "list": .array([.string("a"), .null]),
    ])
    let data = try JSONEncoder().encode(value)
    XCTAssertEqual(try JSONDecoder().decode(AssistJSON.self, from: data), value)
    XCTAssertNil(AssistJSON.null.stringValue)
    XCTAssertEqual(AssistJSON.object(["k": .string("v")]).objectValue?["k"]?.stringValue, "v")
    let any = value.anyValue as? [String: Any]
    XCTAssertEqual(any?["command"] as? String, "echo hi")
  }

  func testRelayClientBuildsTheEndpointURLsAndTheErrorCarriesTheCode() {
    let client = AssistRelayClient(base: URL(string: "https://skysuit-web.staging.artzi.ai")!)
    XCTAssertEqual(client.url("/api/assist/request").absoluteString, "https://skysuit-web.staging.artzi.ai/api/assist/request")
    XCTAssertEqual(AssistRelayClient.defaultBase, "https://skysuit.artzi.ai")
    let slashed = AssistRelayClient(base: URL(string: "https://example.test/")!)
    XCTAssertEqual(slashed.url("/api/assist/open").absoluteString, "https://example.test/api/assist/open")
    XCTAssertTrue(AssistRelayError(status: 409, code: "not_allowed_or_done").isAlreadyDone)
    XCTAssertFalse(AssistRelayError(status: 409, code: "not_linked").isAlreadyDone)
    XCTAssertFalse(AssistRelayError(status: 403, code: "bad_code").isAlreadyDone)
  }

  // MARK: - the state machine

  func testOpenThenLinkedThenEndedMovesThePhase() {
    let model = AssistSessionModel()
    XCTAssertFalse(model.isActive)
    model.opened(created)
    XCTAssertEqual(model.phase, .open(id: "6058e63408", code: "K7M2QX", expiresAt: "2026-12-25T12:15:00.000Z"))
    XCTAssertTrue(model.isActive)

    let linked = model.apply(poll(status: "linked"))
    XCTAssertEqual(linked, [.linked(id: "6058e63408")])
    XCTAssertEqual(model.phase, .linked(id: "6058e63408"))
    // a second linked poll is not a second "linked" effect
    XCTAssertEqual(model.apply(poll(status: "linked")), [])

    XCTAssertEqual(model.apply(poll(status: "ended")), [.ended])
    XCTAssertEqual(model.phase, .ended)
    XCTAssertFalse(model.isActive)
    XCTAssertEqual(model.apply(poll(status: "ended")), [], "ended is announced once")
  }

  func testAnExpiredRequestEndsTheSessionLikeAnEndedOne() {
    let model = AssistSessionModel()
    model.opened(created)
    XCTAssertEqual(model.apply(poll(status: "expired")), [.ended])
    XCTAssertFalse(model.isActive)
  }

  func testAPendingActionRaisesOneCardAndAQueueForTheNext() {
    let model = AssistSessionModel()
    model.opened(created)
    let effects = model.apply(
      poll(actions: [action(id: "a1"), action(id: "a2", category: "logs")]))
    XCTAssertEqual(effects.filter { if case .card = $0 { return true } else { return false } }.count, 1)
    XCTAssertEqual(model.shownCard, "a1")
    XCTAssertEqual(model.cardQueue.map { $0.id }, ["a2"])

    // the same poll again does not re-queue or re-show
    XCTAssertEqual(model.apply(poll(actions: [action(id: "a1"), action(id: "a2", category: "logs")])), [])

    // answered a1 → the next card is a2
    model.decided("a1", decision: "once")
    XCTAssertEqual(model.popNextCard()?.id, "a2")
    XCTAssertEqual(model.shownCard, "a2")
  }

  func testAnAllowedActionExecutesOnceAndADeniedOneNeverDoes() {
    let model = AssistSessionModel()
    model.opened(created)
    XCTAssertEqual(model.apply(poll(status: "linked")), [.linked(id: "6058e63408")])
    let allowed = model.apply(poll(actions: [action(id: "a1", status: "allowed", decision: "once")]))
    XCTAssertEqual(allowed, [.execute(action(id: "a1", status: "allowed", decision: "once"))])
    XCTAssertTrue(model.executing.contains("a1"))
    // the next poll with the same allowed action does not execute it again
    XCTAssertEqual(model.apply(poll(actions: [action(id: "a1", status: "allowed", decision: "once")])), [])

    model.markCompleted("a1")
    XCTAssertTrue(model.completed.contains("a1"))
    XCTAssertFalse(model.executing.contains("a1"))

    let denied = model.apply(poll(actions: [action(id: "a2", status: "denied", decision: "deny")]))
    XCTAssertEqual(denied, [])
    XCTAssertTrue(model.completed.contains("a2"))
  }

  func testASessionCategoryAutoAllowsLaterActionsWithoutACard() {
    let model = AssistSessionModel()
    model.opened(created)
    model.apply(poll(status: "linked"))
    // the owner allowed "shell" for the session → the relay reports it in sessionCategories
    let effects = model.apply(
      poll(
        status: "linked", sessionCategories: ["shell"],
        actions: [action(id: "a1", category: "shell")]))
    XCTAssertEqual(effects, [.autoAllow(action(id: "a1", category: "shell"))])
    XCTAssertNil(model.shownCard, "a session-allowed category never raises a card")
    // it is answered, so a repeat poll does not auto-answer it again
    XCTAssertEqual(
      model.apply(poll(status: "linked", sessionCategories: ["shell"], actions: [action(id: "a1", category: "shell")])),
      [])

    // another category still gets its card
    let other = model.apply(
      poll(status: "linked", sessionCategories: ["shell"], actions: [action(id: "a2", category: "logs")]))
    XCTAssertEqual(other, [.card(action(id: "a2", category: "logs"))])
  }

  func testAFailedAnswerLetsTheNextPollAskAgain() {
    let model = AssistSessionModel()
    model.opened(created)
    _ = model.apply(poll(actions: [action(id: "a1")]))
    model.decided("a1", decision: "once")
    model.unanswer("a1")
    XCTAssertFalse(model.answered.contains("a1"))
    let effects = model.apply(poll(actions: [action(id: "a1")]))
    XCTAssertEqual(effects, [.card(action(id: "a1"))])
  }

  // MARK: - who is assisting 

  func testWhoIsAssistingComesFromTheLinkName() throws {
    let named = Data(
      """
      {"ok":true,"role":"assisted","request":{"id":"6058e63408","machine":"Mac","install":"inst","assisterName":"the agent","status":"linked","sessionCategories":[],"createdAt":"2026-12-25T12:00:00.000Z","expiresAt":"2026-12-25T12:15:00.000Z","linkedAt":"2026-12-25T12:01:00.000Z","endedAt":null},"actions":[]}
      """.utf8)
    let poll = try JSONDecoder().decode(AssistPoll.self, from: named)
    XCTAssertEqual(poll.request.assisterName, "the agent")

    // an old relay / an unnamed link carries no assisterName at all
    XCTAssertNil(self.poll().request.assisterName)

    let model = AssistSessionModel()
    model.opened(created)
    XCTAssertNil(model.assisterName)
    XCTAssertEqual(model.apply(poll), [.linked(id: "6058e63408")])
    XCTAssertEqual(model.assisterName, "the agent")
    model.end()
    XCTAssertNil(model.assisterName)

    XCTAssertEqual(
      AssistText.connectedLine(assister: "the agent", machine: "my-mac", id: "6058e63408"),
      "the agent is assisting this Mac · assist 6058e63408")
    XCTAssertEqual(
      AssistText.connectedLine(assister: "  ", machine: "my-mac", id: "6058e63408"),
      "An agent is connected to my-mac · assist 6058e63408")
    XCTAssertEqual(
      AssistText.connectedLine(assister: nil, machine: "my-mac", id: "6058e63408"),
      "An agent is connected to my-mac · assist 6058e63408")
  }

  // MARK: - the hostd bridge files

  func testExecFilesRoundTripAndSanitizeTheId() throws {
    let dir = tempDir()
    let actions = [
      AssistExecAction(id: "abc1234567", category: "shell", ask: .string("echo one")),
      AssistExecAction(id: "def7654321", category: "logs", ask: nil),
    ]
    XCTAssertTrue(AssistExecFiles.writeExec(actions, in: dir))
    let raw = try Data(contentsOf: AssistExecFiles.execPath(in: dir))
    let decoded = try JSONDecoder().decode(AssistExecFile.self, from: raw)
    XCTAssertEqual(decoded.actions, actions)

    // hostd writes one result file per action
    let resultsDir = AssistExecFiles.resultsDir(in: dir)
    try FileManager.default.createDirectory(at: resultsDir, withIntermediateDirectories: true)
    let result = AssistExecResult(
      id: "abc1234567", ok: true,
      result: .object(["stdout": .string("one\n"), "exit": .number(0)]), error: nil,
      at: "2026-12-25T12:02:00.000Z")
    try JSONEncoder().encode(result).write(
      to: resultsDir.appendingPathComponent("abc1234567.json"))
    // a dot-file is never a result
    try Data("{}".utf8).write(to: resultsDir.appendingPathComponent(".tmp-1.json"))
    let results = AssistExecFiles.readResults(in: dir)
    XCTAssertEqual(results, [result])

    AssistExecFiles.removeResult("abc1234567", in: dir)
    XCTAssertEqual(AssistExecFiles.readResults(in: dir), [])

    XCTAssertEqual(AssistExecFiles.resultFileName("abc123"), "abc123.json")
    XCTAssertEqual(AssistExecFiles.resultFileName("../../etc/passwd"), ".._.._etc_passwd.json")
  }

  // MARK: - the card text

  func testCardTextNamesTheCategoryTheAskAndTheSessionWarning() {
    XCTAssertEqual(AssistText.categoryLabel("shell"), "run a command")
    XCTAssertEqual(AssistText.categoryLabel("logs"), "read the system logs")
    XCTAssertEqual(AssistText.categoryLabel("screen-mac"), "see your screen")
    XCTAssertEqual(AssistText.categoryLabel("clipboard"), "clipboard")

    XCTAssertEqual(AssistText.askLine(action(ask: .string("ls -la"))), "ls -la")
    XCTAssertEqual(AssistText.askLine(action(ask: .object(["command": .string("sw_vers")]))), "sw_vers")
    XCTAssertNil(AssistText.askLine(action(ask: .null)))
    XCTAssertEqual(AssistText.actionLine(action(category: "shell", ask: .string("uname -a"))), "run a command — uname -a")
    XCTAssertEqual(AssistText.actionLine(action(category: "logs", ask: .null)), "read the system logs")

    let warning = AssistText.sessionWarning("shell")
    XCTAssertTrue(warning.contains("run a command"))
    XCTAssertTrue(warning.contains("without asking"))
    XCTAssertTrue(warning.contains("session"))
  }
}
