import XCTest
@testable import SkysuitApp

final class DebugTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-debug-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private let sampleJournal = [
    #"{"at":"2026-12-15T13:44:08.181Z","kind":"wake","utterance":"Remember that the first turn ran","sinceLastMs":10310}"#,
    #"{"at":"2026-12-15T13:44:08.181Z","kind":"utterance","chars":34}"#,
    #"{"at":"2026-12-15T13:44:08.181Z","kind":"assemble","messages":2,"chars":1113}"#,
    #"{"at":"2026-12-15T13:44:08.400Z","kind":"model","text":"","toolCalls":1}"#,
    #"{"at":"2026-12-15T13:44:08.500Z","kind":"tool","name":"memory.note","chars":91,"trimmed":false}"#,
    #"{"at":"2026-12-15T13:44:08.500Z","kind":"assemble","messages":3,"chars":1277}"#,
    #"{"at":"2026-12-15T13:44:09.900Z","kind":"model","text":"Noted in memory.","toolCalls":0}"#,
    #"{"at":"2026-12-15T13:44:10.181Z","kind":"settle","reply":"Noted in memory.","annotations":0,"toolCalls":1,"stopRequested":false}"#,
    #"{"at":"2026-12-15T13:44:40.000Z","kind":"wake","utterance":null,"sinceLastMs":29819}"#,
    #"{"at":"2026-12-15T13:44:40.000Z","kind":"assemble","messages":2,"chars":800}"#,
    #"{"at":"2026-12-15T13:44:41.000Z","kind":"model","text":"","toolCalls":1}"#,
    #"{"at":"2026-12-15T13:44:41.100Z","kind":"tool","name":"screen.screenshot","error":"driver null: screenshot is not available"}"#,
    #"{"at":"2026-12-15T13:44:42.000Z","kind":"settle","reply":null,"annotations":0,"toolCalls":0,"stopRequested":false}"#,
  ].joined(separator: "\n")

  func testParsesWakesStepsCountsAndElapsed() {
    let reading = DebugJournal.parse(sampleJournal)
    XCTAssertEqual(reading.records, 13)
    XCTAssertEqual(reading.badLines, 0)
    XCTAssertEqual(reading.wakes.count, 2)

    let turn = reading.wakes[0]
    XCTAssertEqual(turn.index, 1)
    XCTAssertEqual(turn.trigger, "turn")
    XCTAssertFalse(turn.isTick)
    XCTAssertEqual(turn.utterance, "Remember that the first turn ran")
    XCTAssertEqual(turn.sinceLastMs, 10310)
    XCTAssertEqual(turn.modelCalls, 2)
    XCTAssertEqual(turn.toolCalls, 1)
    XCTAssertEqual(turn.errors, 0)
    XCTAssertEqual(turn.annotations, 0)
    XCTAssertEqual(turn.reply, "Noted in memory.")
    XCTAssertEqual(turn.elapsedMs, 2000)
    XCTAssertEqual(turn.steps.count, 7)
    XCTAssertEqual(turn.steps.map(\.kind), ["utterance", "assemble", "model", "tool", "assemble", "model", "settle"])
    XCTAssertTrue(turn.steps[3].summary.contains("memory.note"), turn.steps[3].summary)
    XCTAssertTrue(turn.steps[3].summary.contains("91 ch"), turn.steps[3].summary)

    let tick = reading.wakes[1]
    XCTAssertEqual(tick.trigger, "tick")
    XCTAssertTrue(tick.isTick)
    XCTAssertNil(tick.utterance)
    XCTAssertEqual(tick.modelCalls, 1)
    XCTAssertEqual(tick.toolCalls, 0)
    XCTAssertEqual(tick.errors, 1)
    XCTAssertNil(tick.reply)
    XCTAssertEqual(tick.elapsedMs, 2000)
    XCTAssertTrue(tick.steps[2].isError, "the tool error is flagged as one")
    XCTAssertTrue(tick.steps[2].summary.contains("screen.screenshot"), tick.steps[2].summary)

    XCTAssertEqual(reading.modelCalls, 3)
    XCTAssertEqual(reading.toolCalls, 1)
    XCTAssertEqual(reading.errors, 1)
    XCTAssertEqual(reading.summary, "debug — 2 wake(s) · 3 model · 1 tool · 1 error(s)")
  }

  func testDrawCountsAsAToolCallAndAnAnnotation() {
    let journal = [
      #"{"at":"2026-12-15T13:45:36.194Z","kind":"wake","utterance":"draw a box"}"#,
      #"{"at":"2026-12-15T13:45:40.724Z","kind":"model","text":"","toolCalls":1}"#,
      #"{"at":"2026-12-15T13:45:40.724Z","kind":"draw","annotationId":"a-1234","shape":"rect"}"#,
      #"{"at":"2026-12-15T13:45:41.000Z","kind":"settle","reply":"drawn","annotations":1,"toolCalls":1,"stopRequested":false}"#,
    ].joined(separator: "\n")
    let reading = DebugJournal.parse(journal)
    XCTAssertEqual(reading.wakes.count, 1)
    XCTAssertEqual(reading.wakes[0].annotations, 1)
    XCTAssertEqual(reading.wakes[0].toolCalls, 1)
    XCTAssertEqual(reading.wakes[0].errors, 0)
    XCTAssertTrue(reading.wakes[0].steps[1].summary.contains("rect a-1234"), reading.wakes[0].steps[1].summary)
  }

  func testMalformedLinesAreCountedAndSkipped() {
    let text = """
    {"at":"2026-12-15T13:44:08.181Z","kind":"wake","utterance":null}
    {not json
    {"noKind":true}
    {"at":"2026-12-15T13:44:09.000Z","kind":"settle","reply":"ok","annotations":0,"toolCalls":0,"stopRequested":false}
    """
    let reading = DebugJournal.parse(text)
    XCTAssertEqual(reading.badLines, 2)
    XCTAssertEqual(reading.records, 2)
    XCTAssertEqual(reading.wakes.count, 1)
    XCTAssertEqual(reading.wakes[0].reply, "ok")
    XCTAssertEqual(DebugJournal.parse("").wakes.count, 0)
  }

  func testStateDirFollowsMemoryFileThenDataDir() throws {
    let root = tempRoot()
    XCTAssertEqual(DebugJournal.sessionFile(root: root).path, root.appendingPathComponent("data/session.jsonl").path)

    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    let cfg = #"{"directories":{"data":"./state"},"memory":{"file":"./agent/memory.md"}}"#
    try cfg.write(to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    XCTAssertEqual(DebugJournal.sessionFile(root: root).path, root.appendingPathComponent("agent/session.jsonl").path)
    XCTAssertEqual(
      DebugJournal.stateDir(root: root, memoryFile: nil, dataDir: "./state").path,
      root.appendingPathComponent("state").path
    )
    XCTAssertEqual(
      DebugJournal.stateDir(root: root, memoryFile: "/tmp/elsewhere/memory.md", dataDir: "./state").path,
      "/tmp/elsewhere"
    )
  }

  func testTextRendererShowsHeaderAndWakesAndLimitsLast() {
    let reading = DebugJournal.parse(sampleJournal)
    let all = DebugText.text(for: reading, last: 0)
    XCTAssertTrue(all.hasPrefix("debug — 2 wake(s) · 3 model · 1 tool · 1 error(s)"), all)
    XCTAssertTrue(all.contains("#1 13:44:08Z TURN \"Remember that the first turn ran\""), all)
    XCTAssertTrue(all.contains("#2 13:44:40Z TICK (quiet)"), all)
    XCTAssertTrue(all.contains("memory.note · 91 ch"), all)
    XCTAssertTrue(all.contains("error: driver null: screenshot is not available"), all)
    XCTAssertTrue(all.contains("2.0s"), all)

    let newest = DebugText.text(for: reading, last: 1)
    XCTAssertFalse(newest.contains("#1 "), newest)
    XCTAssertTrue(newest.contains("#2 "), newest)

    XCTAssertEqual(DebugText.clock("2026-12-15T13:44:08.181Z"), "13:44:08Z")
    XCTAssertEqual(DebugText.seconds(2000), "2.0s")
    XCTAssertEqual(DebugText.seconds(nil), "—")
    XCTAssertEqual(DebugText.clip("a  b\nc", 10), "a b c")
    XCTAssertEqual(DebugText.text(for: DebugReading(wakes: [], records: 0, badLines: 0), last: 5).contains("no wakes yet"), true)
  }

  func testControllerReloadsOncePerChangeAndLogsSummary() throws {
    let root = tempRoot()
    let file = DebugJournal.sessionFile(root: root)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try sampleJournal.write(to: file, atomically: true, encoding: .utf8)

    var logs: [String] = []
    var readings: [DebugReading] = []
    let controller = DebugController(root: root, log: { logs.append($0) })
    controller.onChange = { readings.append($0) }
    controller.reload()
    controller.reload()
    XCTAssertEqual(controller.reading.wakes.count, 2)
    XCTAssertEqual(readings.count, 1)
    XCTAssertEqual(logs.count, 1)
    XCTAssertTrue(logs[0].hasPrefix("debug — 2 wake(s)"), logs[0])

    let extra = "\n" + #"{"at":"2026-12-15T13:45:00.000Z","kind":"wake","utterance":"again"}"# + "\n"
    let handle = try FileHandle(forWritingTo: file)
    handle.seekToEndOfFile()
    handle.write(extra.data(using: .utf8)!)
    handle.closeFile()
    controller.reload()
    XCTAssertEqual(controller.reading.wakes.count, 3)
    XCTAssertEqual(readings.count, 2)
  }

  private let hostdJournal = [
    #"{"at":"2026-12-25T10:00:00.000Z","kind":"hostd","event":"turn-start","text":"hello agent"}"#,
    #"{"at":"2026-12-25T10:00:00.010Z","kind":"wake","utterance":"hello agent","sinceLastMs":1000}"#,
    #"{"at":"2026-12-25T10:00:00.010Z","kind":"utterance","chars":11}"#,
    #"{"at":"2026-12-25T10:00:00.010Z","kind":"assemble","messages":2,"chars":900}"#,
    #"{"at":"2026-12-25T10:00:00.510Z","kind":"model","text":"","toolCalls":1,"ms":487}"#,
    #"{"at":"2026-12-25T10:00:00.520Z","kind":"tool","name":"memory.note","chars":12,"trimmed":false,"ms":9}"#,
    #"{"at":"2026-12-25T10:00:00.530Z","kind":"assemble","messages":3,"chars":1000}"#,
    #"{"at":"2026-12-25T10:00:01.200Z","kind":"model","text":"hi there","toolCalls":0,"ms":668}"#,
    #"{"at":"2026-12-25T10:00:01.220Z","kind":"settle","reply":"hi there","annotations":0,"toolCalls":1,"stopRequested":false}"#,
    #"{"at":"2026-12-25T10:00:01.230Z","kind":"hostd","event":"settle","reply":"hi there","toolCalls":1,"ms":1230,"stopRequested":false}"#,
    #"{"at":"2026-12-25T10:01:00.000Z","kind":"hostd","event":"turn-start","text":"second"}"#,
    #"{"at":"2026-12-25T10:01:00.005Z","kind":"hostd","event":"turn-failed","error":"no API key"}"#,
  ].joined(separator: "\n")

  func testHostdLinesFrameTheTurnAndCarryPerStepTiming() {
    let reading = DebugJournal.parse(hostdJournal)
    XCTAssertEqual(reading.wakes.count, 2)

    let turn = reading.wakes[0]
    XCTAssertEqual(turn.utterance, "hello agent")
    XCTAssertEqual(turn.hostdStartAt, "2026-12-25T10:00:00.000Z")
    XCTAssertEqual(turn.hostdStartText, "hello agent")
    XCTAssertNil(turn.hostdError)
    XCTAssertEqual(
      turn.steps.map(\.kind),
      ["utterance", "assemble", "model", "tool", "assemble", "model", "settle", "hostd"]
    )
    XCTAssertEqual(turn.steps[2].ms, 487, "the model line carries its own call time")
    XCTAssertEqual(turn.steps[3].ms, 9, "the tool line carries the call's elapsed ms")
    XCTAssertNil(turn.steps[0].ms)
    let settleStep = turn.steps.last!
    XCTAssertTrue(settleStep.summary.contains("reply \"hi there\""), settleStep.summary)
    XCTAssertEqual(settleStep.ms, 1230, "hostd's settle line carries the turn's ms")

    let failed = reading.wakes[1]
    XCTAssertEqual(failed.utterance, "second")
    XCTAssertEqual(failed.hostdError, "no API key")
    XCTAssertEqual(failed.errors, 1)
    XCTAssertEqual(failed.elapsedMs, 5)
    XCTAssertEqual(failed.steps.last?.isError, true)
    XCTAssertTrue(failed.steps.last?.summary.contains("turn failed — no API key") ?? false, failed.steps.last?.summary ?? "")

    XCTAssertEqual(reading.hostdTurns, 2)
    XCTAssertEqual(reading.hostdFailed, 1)
    XCTAssertTrue(reading.summary.contains("hostd 2 turn(s)"), reading.summary)
    XCTAssertTrue(reading.summary.contains("1 failed"), reading.summary)

    let text = DebugText.text(for: reading, last: 0)
    XCTAssertTrue(text.contains("turn-start \"hello agent\""), text)
    XCTAssertTrue(text.contains("487ms"), text)
    XCTAssertTrue(text.contains("1.2s"), text)
    XCTAssertTrue(text.contains("turn failed — no API key"), text)
    XCTAssertEqual(DebugText.timing(487), "487ms")
    XCTAssertEqual(DebugText.timing(1230), "1.2s")
    XCTAssertEqual(DebugText.timing(nil), "—")
  }
}
