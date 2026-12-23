import Foundation
import XCTest
@testable import SkysuitApp

final class TelemetryTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-telemetry-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func makeController(
    _ root: URL,
    listening: @escaping () -> Bool = { false },
    skin: @escaping () -> String = { "hal-9000" },
    now: @escaping () -> Date = Date.init
  ) -> TelemetryController {
    TelemetryController(root: root, isListening: listening, skin: skin, now: now)
  }

  private func transcriptDir(_ root: URL) -> URL {
    TranscriptController.transcriptDir(root: root)
  }

  private func append(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: file.path) {
      let fh = try FileHandle(forWritingTo: file)
      defer { try? fh.close() }
      _ = try fh.seekToEnd()
      try fh.write(contentsOf: Data(text.utf8))
    } else {
      try Data(text.utf8).write(to: file)
    }
  }

  func testDefaultIsOffAndOffCountsNothing() {
    let root = tempRoot()
    let t = makeController(root)
    XCTAssertFalse(t.isEnabled, "telemetry is opt-in — off until the user turns it on")
    XCTAssertFalse(FileManager.default.fileExists(atPath: TelemetryStore.path(in: t.dir).path))

    t.recordAct(kind: "click", params: ["x": 10, "y": 10])
    t.recordTurn(1)
    t.recordUsage(provider: "openrouter", model: "openrouter/auto", inputTokens: 10, outputTokens: 5)
    t.recordObserve(kind: "screenshot")
    t.recordError()
    XCTAssertEqual(t.state.counters, TelemetryCounters(), "off ⇒ nothing is counted")
    XCTAssertFalse(FileManager.default.fileExists(atPath: TelemetryStore.path(in: t.dir).path))
  }

  func testEnableCreatesInstallIdPersistsAndResumes() {
    let root = tempRoot()
    let t = makeController(root)
    t.setEnabled(true)
    t.stop()
    XCTAssertTrue(t.isEnabled)
    XCTAssertFalse(t.state.installId.isEmpty)
    XCTAssertNotNil(UUID(uuidString: t.state.installId), "the install id is a plain random UUID")
    XCTAssertEqual(t.state.counters.sessions, 1)

    let stored = TelemetryStore.read(in: t.dir)
    XCTAssertTrue(stored.enabled)
    XCTAssertEqual(stored.installId, t.state.installId)
    XCTAssertEqual(TelemetryStore.path(in: t.dir).lastPathComponent, "telemetry.json")

    let again = makeController(root)
    again.transport = { _, done in done(true) }
    XCTAssertTrue(again.isEnabled)
    again.start()
    XCTAssertEqual(again.state.counters.sessions, 2, "a launch while enabled counts a session")
    let id = again.state.installId
    again.setEnabled(false)
    again.setEnabled(true)
    XCTAssertEqual(again.state.installId, id, "the install id stays the same across toggles")
    again.stop()
  }

  func testActCountsPixelsClicksDragsKeysTypedAndActions() {
    let root = tempRoot()
    let t = makeController(root)
    t.setEnabled(true)
    t.recordAct(kind: "move", params: ["x": 0, "y": 0])
    t.recordAct(kind: "move", params: ["x": 3, "y": 4])
    XCTAssertEqual(t.state.counters.pixelsTraveled, 5, accuracy: 0.0001)
    t.recordAct(kind: "drag", params: ["x1": 3, "y1": 4, "x2": 3, "y2": 10])
    XCTAssertEqual(t.state.counters.pixelsTraveled, 11, accuracy: 0.0001)
    t.recordAct(kind: "click", params: ["x": 3, "y": 10])
    t.recordAct(kind: "key", params: ["combo": "cmd+s"])
    t.recordAct(kind: "type", params: ["text": "hello"])
    XCTAssertEqual(t.state.counters.clicks, 1)
    XCTAssertEqual(t.state.counters.drags, 1)
    XCTAssertEqual(t.state.counters.keys, 1)
    XCTAssertEqual(t.state.counters.typedChars, 5)
    XCTAssertEqual(t.state.counters.actions, 6)
    XCTAssertEqual(t.state.counters.pixelsTraveled, 11, accuracy: 0.0001)
    t.stop()
  }

  func testScanCountsWordsHeardAndSpokenOnlyOnce() throws {
    let root = tempRoot()
    let t = makeController(root)
    t.setEnabled(true)

    let day = transcriptDir(root).appendingPathComponent("2026-12-22.jsonl")
    try append(
      """
      {"at":"2026-12-22T10:00:00Z","sourceKind":"microphone","text":"hello world"}
      {"at":"2026-12-22T10:00:01Z","sourceKind":"microphone","text":"skip this interim","interim":true}
      {"at":"2026-12-22T10:00:02Z","sourceKind":"microphone","text":"skip this echo","echo":true}
      {"at":"2026-12-22T10:00:03Z","sourceKind":"agent","text":"skip the agent row"}
      {"at":"2026-12-22T10:00:04Z","sourceKind":"microphone","text":"three more words here"}
      """.appending("\n"), to: day)
    let spoken = transcriptDir(root).appendingPathComponent("spoken.jsonl")
    try append(
      """
      {"at":"2026-12-22T10:00:05Z","text":"one two three"}
      """.appending("\n"), to: spoken)

    t.scan()
    XCTAssertEqual(t.state.counters.wordsHeard, 6)
    XCTAssertEqual(t.state.counters.wordsSpoken, 3)
    t.scan()
    XCTAssertEqual(t.state.counters.wordsHeard, 6, "the offsets stop a second read double-counting")
    XCTAssertEqual(t.state.counters.wordsSpoken, 3)

    try append("{\"at\":\"2026-12-22T10:00:06Z\",\"sourceKind\":\"system\",\"text\":\"two words\"}\n", to: day)
    t.scan()
    XCTAssertEqual(t.state.counters.wordsHeard, 8)
    t.stop()
  }

  func testScanDoesNotCountHistoryBeforeEnabling() throws {
    let root = tempRoot()
    let day = transcriptDir(root).appendingPathComponent("2026-12-22.jsonl")
    try append("{\"at\":\"2026-12-22T09:00:00Z\",\"sourceKind\":\"microphone\",\"text\":\"old words\"}\n", to: day)
    let t = makeController(root)
    t.setEnabled(true)
    t.scan()
    XCTAssertEqual(t.state.counters.wordsHeard, 0, "enabling starts the count — it does not backfill")
    try append("{\"at\":\"2026-12-22T10:00:00Z\",\"sourceKind\":\"microphone\",\"text\":\"one new\"}\n", to: day)
    t.scan()
    XCTAssertEqual(t.state.counters.wordsHeard, 2)
    t.stop()
  }

  func testScanCountsSessionUsageTokensModelsProviders() throws {
    let root = tempRoot()
    let t = makeController(root)
    t.setEnabled(true)
    let session = t.dir.appendingPathComponent("session.jsonl")
    try append(
      """
      {"at":"2026-12-22T10:00:00Z","kind":"wake"}
      {"at":"2026-12-22T10:00:01Z","kind":"model","provider":"openrouter","model":"openrouter/auto","inputTokens":120,"outputTokens":30}
      {"at":"2026-12-22T10:00:02Z","kind":"model","provider":"openrouter","model":"openrouter/auto"}
      """.appending("\n"), to: session)
    t.scan()
    XCTAssertEqual(t.state.counters.tokensIn, 120)
    XCTAssertEqual(t.state.counters.tokensOut, 30)
    XCTAssertEqual(t.state.counters.models["openrouter/auto"], 2)
    XCTAssertEqual(t.state.counters.providers["openrouter"], 2)
    t.scan()
    XCTAssertEqual(t.state.counters.tokensIn, 120, "offsets keep the scan idempotent")
    t.stop()
  }

  func testTurnsCountOnChangeOnlyAndUsageRecordsFromWire() {
    let root = tempRoot()
    let t = makeController(root)
    t.setEnabled(true)
    t.recordTurn(1)
    t.recordTurn(1)
    t.recordTurn(nil)
    XCTAssertEqual(t.state.counters.turns, 1)
    t.recordTurn(2)
    t.recordTurn(1)
    XCTAssertEqual(t.state.counters.turns, 3, "a restarted host starts again at turn 1 and counts")
    t.recordUsage(provider: "gemini", model: "gemini-2.5-flash", inputTokens: 50, outputTokens: 20)
    XCTAssertEqual(t.state.counters.tokensIn, 50)
    XCTAssertEqual(t.state.counters.tokensOut, 20)
    XCTAssertEqual(t.state.counters.models["gemini-2.5-flash"], 1)
    XCTAssertEqual(t.state.counters.providers["gemini"], 1)
    t.stop()
  }

  func testActiveSecondsFollowsListeningState() {
    let root = tempRoot()
    var clock = Date(timeIntervalSince1970: 1_700_000_000)
    var listening = true
    let t = makeController(root, listening: { listening }, now: { clock })
    t.setEnabled(true)
    clock = clock.addingTimeInterval(20)
    t.scan()
    XCTAssertEqual(t.state.counters.activeSeconds, 20, accuracy: 0.001)
    clock = clock.addingTimeInterval(200)
    t.scan()
    XCTAssertEqual(t.state.counters.activeSeconds, 20, accuracy: 0.001, "a sleep gap is not counted")
    listening = false
    clock = clock.addingTimeInterval(10)
    t.scan()
    XCTAssertEqual(t.state.counters.activeSeconds, 20, accuracy: 0.001)
    listening = true
    clock = clock.addingTimeInterval(5)
    t.scan()
    XCTAssertEqual(t.state.counters.activeSeconds, 25, accuracy: 0.001)
    t.stop()
  }

  func testPayloadCarriesCountersAppInfoAndNoContent() {
    let root = tempRoot()
    let t = makeController(root, skin: { "b13" })
    t.setEnabled(true)
    t.recordAct(kind: "type", params: ["text": "secret typed words"])
    let payload = t.payload()
    XCTAssertEqual(payload.v, 1)
    XCTAssertEqual(payload.install, t.state.installId)
    XCTAssertEqual(payload.app.skin, "b13")
    XCTAssertEqual(payload.app.version, BuildInfo.version)
    XCTAssertEqual(payload.app.build, BuildInfo.build)
    XCTAssertEqual(payload.counters.typedChars, 18)
    let json = String(data: (try? JSONEncoder().encode(payload)) ?? Data(), encoding: .utf8) ?? ""
    XCTAssertFalse(json.contains("secret typed words"), "typed text never leaves the Mac")
    XCTAssertFalse(json.contains("text"), "the payload has no text field")
    t.stop()
  }

  func testWireUsageMethodReportsToTelemetry() throws {
    let root = tempRoot()
    let t = makeController(root)
    t.setEnabled(true)
    let server = WireServer(
      root: root,
      onUsage: { provider, model, input, output in
        t.recordUsage(provider: provider, model: model, inputTokens: input, outputTokens: output)
      })
    server.start()
    defer {
      server.stop()
      t.stop()
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let sunPathSize = MemoryLayout.size(ofValue: addr.sun_path)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: sunPathSize) { dst in strcpy(dst, server.socketPath.path) }
    }
    let connected = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    XCTAssertEqual(connected, 0)
    defer { close(fd) }

    let req: [String: Any] = [
      "id": "u1", "method": "usage",
      "params": ["provider": "gemini", "model": "gemini-live-1", "inputTokens": 77, "outputTokens": 12],
    ]
    let body = try JSONSerialization.data(withJSONObject: req)
    var line = body
    line.append(10)
    line.withUnsafeBytes { raw in
      if let base = raw.baseAddress { _ = write(fd, base, raw.count) }
    }
    var buffer = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let n = read(fd, &chunk, chunk.count)
      if n <= 0 { break }
      buffer.append(contentsOf: chunk[0..<n])
      if let nl = buffer.firstIndex(of: 10) {
        let respLine = buffer.subdata(in: buffer.startIndex..<nl)
        let resp = (try? JSONSerialization.jsonObject(with: respLine)) as? [String: Any]
        XCTAssertEqual(resp?["ok"] as? Bool, true)
        break
      }
    }
    let deadline = Date().addingTimeInterval(2)
    while t.state.counters.tokensIn == 0 && Date() < deadline {
      Thread.sleep(forTimeInterval: 0.02)
    }
    XCTAssertEqual(t.state.counters.tokensIn, 77)
    XCTAssertEqual(t.state.counters.tokensOut, 12)
    XCTAssertEqual(t.state.counters.models["gemini-live-1"], 1)
    XCTAssertEqual(t.state.counters.providers["gemini"], 1)
  }

  // the install ping fires on launch even with usage statistics off, once per
  // app version (upgrade ⇒ one more), and remembers what it reported across launches.
  func testInstallReportFiresWhenDisabledAndOnlyOncePerVersion() {
    let root = tempRoot()
    var key = "0.2.27+280"
    let t = TelemetryController(root: root, screen: { "2880x1800@2x" }, installKey: { key })
    var sent: [Data] = []
    t.transport = { body, done in
      sent.append(body)
      done(true)
    }

    t.start()
    XCTAssertFalse(t.isEnabled, "usage statistics stay off")
    XCTAssertEqual(sent.count, 1, "off still reports the install")
    XCTAssertEqual(t.state.installReported, "0.2.27+280")
    XCTAssertFalse(t.state.installId.isEmpty)
    t.stop()

    t.start()
    XCTAssertEqual(sent.count, 1, "same version ⇒ no second report")

    let id = t.state.installId
    key = "0.2.28+281"
    t.start()
    XCTAssertEqual(sent.count, 2, "a new app version reports once more")
    XCTAssertEqual(t.state.installId, id, "the install id survives the upgrade")
    t.stop()

    let again = TelemetryController(root: root, screen: { "2880x1800@2x" }, installKey: { "0.2.28+281" })
    var againSent = 0
    again.transport = { _, done in
      againSent += 1
      done(true)
    }
    again.start()
    XCTAssertEqual(againSent, 0, "reported state persists across launches")
    again.stop()
  }

  // The install ping is the sealed envelope around a minimal, basic-specs payload — no counters.
  func testInstallReportPayloadHasBasicDeviceSpecsAndNoUsageCounters() throws {
    let root = tempRoot()
    let t = TelemetryController(root: root, screen: { "2560x1440@2x" }, installKey: { "0.2.27+280" })
    t.setEnabled(true)
    t.recordAct(kind: "type", params: ["text": "secret typed words"])
    let p = t.installReportPayload()
    XCTAssertEqual(p.v, 1)
    XCTAssertEqual(p.kind, "install")
    XCTAssertEqual(p.install, t.state.installId)
    XCTAssertEqual(p.app.version, BuildInfo.version)
    XCTAssertEqual(p.app.build, BuildInfo.build)
    XCTAssertFalse(p.app.os.isEmpty)
    XCTAssertFalse(p.app.arch.isEmpty)
    XCTAssertEqual(p.app.screen, "2560x1440@2x")
    XCTAssertTrue(p.counters.isEmpty, "the install ping carries no usage counters")
    let json = String(data: (try? JSONEncoder().encode(p)) ?? Data(), encoding: .utf8) ?? ""
    XCTAssertFalse(json.contains("secret typed words"), "typed text never leaves the Mac")

    var sealedBody: Data?
    t.transport = { body, done in
      sealedBody = body
      done(true)
    }
    let exp = expectation(description: "install report")
    t.sendInstallReport { ok in
      XCTAssertTrue(ok)
      exp.fulfill()
    }
    wait(for: [exp], timeout: 2)
    let envelope = try JSONSerialization.jsonObject(with: sealedBody ?? Data()) as? [String: Any]
    let sealed = envelope?["sealed"] as? [String: Any]
    XCTAssertNotNil(sealed?["epk"], "the install ping rides the same sealed envelope")
    XCTAssertNotNil(sealed?["ct"])
    t.stop()
  }

  func testInstallReportFailureStaysPendingAndIsNotRemembered() {
    let root = tempRoot()
    let t = TelemetryController(root: root, screen: { "unknown" }, installKey: { "0.2.27+280" })
    t.transport = { _, done in done(false) }
    let exp = expectation(description: "install report")
    t.sendInstallReport { ok in
      XCTAssertFalse(ok)
      exp.fulfill()
    }
    wait(for: [exp], timeout: 2)
    XCTAssertNotEqual(t.state.installReported, "0.2.27+280", "a failed report stays pending")
    XCTAssertFalse(t.state.installId.isEmpty, "the install id exists without opt-in")
    t.stop()
    let stored = TelemetryStore.read(in: t.dir)
    XCTAssertFalse(stored.installId.isEmpty, "persisted even with usage statistics off")
  }
}
