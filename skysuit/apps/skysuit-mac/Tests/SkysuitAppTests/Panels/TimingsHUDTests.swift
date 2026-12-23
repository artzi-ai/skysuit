import Foundation
import XCTest
@testable import SkysuitApp

final class TimingsHUDTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-timings-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  private func feed(_ json: String) throws -> TimingsFeed {
    try JSONDecoder().decode(TimingsFeed.self, from: Data(json.utf8))
  }

  private let doneFeed = """
  {
    "at": "2026-12-15T21:58:10.000Z",
    "turns": [
      {
        "key": "2026-12-15T21:57:51.141Z|mic",
        "text": "show me the timings",
        "at": "2026-12-15T21:57:51.141Z",
        "endedAt": "2026-12-15T21:57:48.833Z",
        "bootAt": "2026-12-15T21:57:51.700Z",
        "sayAt": "2026-12-15T21:57:52.300Z",
        "voiceAt": "2026-12-15T21:57:52.910Z",
        "voiceMs": 4200,
        "state": "spoken",
        "legs": {"catchMs": 2308, "waitMs": 559, "replyMs": 600, "renderMs": 610, "totalMs": 4077}
      }
    ],
    "avg": {"n": 5, "catchMs": 2400, "waitMs": 956047, "replyMs": 62909, "renderMs": 44707, "totalMs": 1048205}
  }
  """

  private let waitingFeed = """
  {
    "at": "2026-12-15T21:58:10.000Z",
    "turns": [
      {
        "key": "2026-12-15T21:57:51.141Z|mic",
        "text": "show me the timings",
        "at": "2026-12-15T21:57:51.141Z",
        "endedAt": "2026-12-15T21:57:48.833Z",
        "bootAt": null, "sayAt": null, "voiceAt": null, "voiceMs": null,
        "state": "waiting",
        "legs": {"catchMs": 2308, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null}
      }
    ],
    "avg": {"n": 0, "catchMs": null, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null}
  }
  """

  func testDurationsRenderInTheShortestUnit() {
    XCTAssertEqual(TimingsText.duration(nil), "—")
    XCTAssertEqual(TimingsText.duration(-5), "—")
    XCTAssertEqual(TimingsText.duration(850), "850 ms")
    XCTAssertEqual(TimingsText.duration(1400), "1.40 s")
    XCTAssertEqual(TimingsText.duration(59_600), "59.60 s")
    XCTAssertEqual(TimingsText.duration(61_000), "1 m 1 s")
    XCTAssertEqual(TimingsText.duration(1_048_205), "17 m 28 s")
  }

  func testACompletedTurnShowsEveryLegAndTheTotal() throws {
    let rows = TimingsText.rows(try feed(doneFeed), now: at("2026-12-15T21:58:10.000Z"))
    let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
    XCTAssertEqual(rows.first?.label, "TIMINGS")
    XCTAssertEqual(rows.first?.value, "21:57:51Z")
    XCTAssertEqual(byLabel["mic → text"], "2.31 s")
    XCTAssertEqual(byLabel["wait for run"], "559 ms")
    XCTAssertEqual(byLabel["reply"], "600 ms")
    XCTAssertEqual(byLabel["say → voice"], "610 ms")
    XCTAssertEqual(byLabel["TOTAL"], "4.08 s")
    XCTAssertEqual(byLabel["avg"], "n=5 · total 17 m 28 s")
    XCTAssertEqual(rows.first(where: { $0.label == "TOTAL" })?.emphasis, true)
    XCTAssertEqual(rows.map(\.label), ["TIMINGS", "mic → text", "wait for run", "reply", "say → voice", "TOTAL", "avg"])
  }

  func testAQueuedTurnTicksItsWaitOnTheWallClock() throws {
    let now = at("2026-12-15T21:58:13.141Z")
    let rows = TimingsText.rows(try feed(waitingFeed), now: now)
    let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
    XCTAssertEqual(byLabel["mic → text"], "2.31 s")
    XCTAssertEqual(byLabel["wait for run"], "waiting 22.00 s…")
    XCTAssertEqual(byLabel["reply"], "—")
    XCTAssertEqual(byLabel["say → voice"], "—")
    XCTAssertEqual(byLabel["TOTAL"], "—")
    XCTAssertNil(byLabel["avg"])
    let later = TimingsText.rows(try feed(waitingFeed), now: at("2026-12-15T21:58:13.391Z"))
    XCTAssertEqual(later.first(where: { $0.label == "wait for run" })?.value, "waiting 22.25 s…")
  }

  private let bootedFeed = """
  {
    "at": "2026-12-15T21:57:52.000Z",
    "turns": [
      {
        "key": "2026-12-15T21:57:51.141Z|mic",
        "text": "show me the timings",
        "at": "2026-12-15T21:57:51.141Z",
        "endedAt": "2026-12-15T21:57:48.833Z",
        "bootAt": "2026-12-15T21:57:51.700Z",
        "sayAt": null, "voiceAt": null, "voiceMs": null,
        "state": "booted",
        "legs": {"catchMs": 2308, "waitMs": 559, "replyMs": null, "renderMs": null, "totalMs": null}
      }
    ],
    "avg": {"n": 0, "catchMs": null, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null}
  }
  """

  func testABootedTurnTicksItsReplyOnTheWallClock() throws {
    let now = at("2026-12-15T21:57:55.700Z")
    let rows = TimingsText.rows(try feed(bootedFeed), now: now)
    let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
    XCTAssertEqual(byLabel["wait for run"], "559 ms")
    XCTAssertEqual(byLabel["reply"], "waiting 4.00 s…")
    XCTAssertEqual(byLabel["say → voice"], "—")
    XCTAssertEqual(byLabel["TOTAL"], "—")
    let later = TimingsText.rows(try feed(bootedFeed), now: at("2026-12-15T21:57:55.950Z"))
    XCTAssertEqual(later.first(where: { $0.label == "reply" })?.value, "waiting 4.25 s…")
    let done = TimingsText.rows(try feed(doneFeed), now: now)
    XCTAssertEqual(done.first(where: { $0.label == "reply" })?.value, "600 ms")
  }

  private let askLinkedFeed = """
  {
    "at": "2026-12-16T01:16:36.000Z",
    "turns": [
      {
        "key": "2026-12-15T23:53:35.645Z|mic",
        "text": "No, it's catching the YouTube video.",
        "at": "2026-12-15T23:53:35.645Z",
        "endedAt": "2026-12-15T23:53:33.770Z",
        "bootAt": null,
        "sayAt": "2026-12-16T00:47:31.493Z",
        "voiceAt": "2026-12-16T00:47:32.745Z",
        "voiceMs": 25519,
        "state": "spoken",
        "legs": {"catchMs": 1875, "waitMs": null, "replyMs": null, "renderMs": 1252, "totalMs": 3238975}
      }
    ],
    "avg": {"n": 22, "catchMs": 3789, "waitMs": null, "replyMs": null, "renderMs": 959, "totalMs": 3277957}
  }
  """

  func testAnAskLinkedReplyIsNotWaitingOnTheWallClock() throws {
    let now = at("2026-12-16T01:16:36.039Z")
    let rows = TimingsText.rows(try feed(askLinkedFeed), now: now)
    let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
    XCTAssertEqual(byLabel["wait for run"], "—", "an answered turn must not read waiting …")
    XCTAssertEqual(byLabel["reply"], "—")
    XCTAssertEqual(byLabel["say → voice"], "1.25 s")
    XCTAssertEqual(byLabel["TOTAL"], "53 m 59 s")
  }

  func testAnEmptyFeedShowsItsNoteInsteadOfAFakeNumber() {
    let rows = TimingsText.rows(nil, now: Date())
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].value, TimingsText.empty)
  }

  func testCLILinesCarryTheSameRows() throws {
    let lines = TimingsText.lines(try feed(doneFeed), now: at("2026-12-15T21:58:10.000Z"))
    XCTAssertTrue(lines[0].hasPrefix("TIMINGS"), lines[0])
    XCTAssertTrue(lines.contains { $0.contains("4.08 s") }, lines.joined(separator: " | "))
    XCTAssertTrue(lines.last?.hasPrefix("avg") == true, lines.last ?? "")
  }

  private let costFeed = """
  {
    "at": "2026-12-15T22:11:30.000Z",
    "turns": [
      {
        "key": "2026-12-15T22:11:02.072Z|mic",
        "text": "see what you see",
        "at": "2026-12-15T22:11:02.072Z",
        "endedAt": "2026-12-15T22:10:58.111Z",
        "bootAt": null, "sayAt": null, "voiceAt": null, "voiceMs": null,
        "state": "waiting",
        "legs": {"catchMs": 3961, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null}
      }
    ],
    "avg": {"n": 0, "catchMs": null, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null},
    "cost": {
      "at": "2026-12-15T22:11:12.000Z",
      "leftUsd": 25.54,
      "hourlyUsd": 4.35,
      "hourlyHours": 0.25,
      "last1hUsd": 3.7,
      "last3hUsd": 5.68,
      "last24hUsd": 12.34
    }
  }
  """

  func testCostRowsShowHourlyAndLastHourAndLastThreeHoursAndLastDay() throws {
    let rows = TimingsText.rows(try feed(costFeed), now: at("2026-12-15T22:11:30.000Z"))
    let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
    XCTAssertEqual(byLabel["COST"], "22:11:12Z · $25.54 left")
    XCTAssertEqual(byLabel["$/h"], "$4.35/h over 0.25 h")
    XCTAssertEqual(byLabel["last 1 h"], "$3.70")
    XCTAssertEqual(byLabel["last 3 h"], "$5.68")
    XCTAssertEqual(byLabel["last 24 h"], "$12.34")
    XCTAssertEqual(
      rows.map(\.label),
      ["TIMINGS", "mic → text", "wait for run", "reply", "say → voice", "TOTAL", "COST", "$/h", "last 1 h", "last 3 h", "last 24 h"])
  }

  func testACostReadingThatIsMissingShowsADashNotAFakeZero() throws {
    let json = costFeed.replacingOccurrences(
      of: "\"last3hUsd\": 5.68", with: "\"last3hUsd\": null").replacingOccurrences(
      of: "\"last24hUsd\": 12.34", with: "\"last24hUsd\": null")
    let rows = TimingsText.rows(try feed(json), now: at("2026-12-15T22:11:30.000Z"))
    XCTAssertEqual(rows.first(where: { $0.label == "last 3 h" })?.value, "—")
    XCTAssertEqual(rows.first(where: { $0.label == "last 24 h" })?.value, "—")
    XCTAssertEqual(TimingsText.money(nil), "—")
    XCTAssertEqual(TimingsText.money(3.7), "$3.70")
  }

  private let queueFeed = """
  {
    "at": "2026-12-15T22:10:00.000Z",
    "turns": [
      {
        "key": "2026-12-15T22:09:58.000Z|mic",
        "text": "hello",
        "at": "2026-12-15T22:09:58.000Z",
        "endedAt": "2026-12-15T22:09:57.000Z",
        "bootAt": null, "sayAt": null, "voiceAt": null, "voiceMs": null,
        "state": "waiting",
        "legs": {"catchMs": 1000, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null}
      }
    ],
    "avg": {"n": 0, "catchMs": null, "waitMs": null, "replyMs": null, "renderMs": null, "totalMs": null},
    "queue": {
      "at": "2026-12-15T22:10:00.000Z",
      "waiting": 45,
      "running": 3,
      "oldestAt": "2026-12-15T22:04:10.532Z",
      "oldestMs": 349468,
      "items": [
        {"at": "2026-12-15T22:04:10.532Z", "text": "We can't have that long of a queue. We need to understand"},
        {"at": "2026-12-15T22:09:00.000Z", "text": "along."}
      ]
    }
  }
  """

  func testQueueRowsShowTheWaitingUtterancesUnderTheTimings() throws {
    let now = at("2026-12-15T22:10:00.000Z")
    let rows = TimingsText.rows(try feed(queueFeed), now: now)
    let queueIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "QUEUE" }))
    XCTAssertEqual(rows[queueIdx].value, "45 waiting · 3 running")
    XCTAssertEqual(rows[queueIdx + 1].label, "oldest")
    XCTAssertEqual(rows[queueIdx + 1].value, "5 m 49 s")
    XCTAssertEqual(rows[queueIdx + 2].label, "5 m 49 s")
    XCTAssertEqual(
      rows[queueIdx + 2].value.components(separatedBy: "\n"),
      ["We can't have that long of a", "queue. We need to understand"])
    XCTAssertEqual(rows[queueIdx + 3].label, "1 m 0 s")
    XCTAssertEqual(rows[queueIdx + 3].value, "along.")
    XCTAssertEqual(queueIdx + 3, rows.count - 1)
  }

  func testDebugOptionHidesTheWholeTimingsHUD() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-timings-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let panel = TimingsPanel(root: root)
    panel.render(try feed(queueFeed))
    panel.show()
    XCTAssertTrue(panel.debugShown)
    XCTAssertTrue(panel.isVisible)
    XCTAssertEqual(panel.feed?.queue?.waiting, 45)

    panel.setDebugShown(false)
    XCTAssertFalse(panel.debugShown)
    XCTAssertFalse(panel.isVisible)

    panel.render(try feed(doneFeed))
    XCTAssertFalse(panel.debugShown)
    XCTAssertFalse(panel.isVisible)

    panel.setDebugShown(true)
    XCTAssertTrue(panel.debugShown)
    XCTAssertTrue(panel.isVisible)
    XCTAssertEqual(panel.feed?.turns.first?.legs?.totalMs, 4077)
    panel.hide()
  }

  private let workingFeed = """
  {
    "at": "2026-12-15T23:04:30.000Z",
    "turns": [],
    "avg": null,
    "cost": null,
    "queue": {
      "at": "2026-12-15T23:04:30.000Z",
      "waiting": 45,
      "running": 2,
      "oldestAt": "2026-12-15T23:00:00.000Z",
      "oldestMs": 270000,
      "items": [
        {"at": "2026-12-15T23:00:00.000Z", "text": "raspberry took 20 minutes"}
      ]
    },
    "working": {
      "at": "2026-12-15T23:04:30.000Z",
      "count": 2,
      "items": [
        {"id": "kz2axf937", "code": "SKZ2", "at": "2026-12-15T23:02:04.000Z", "text": "Please swap the voice that we're using right now for Skysuit"},
        {"id": "awurmdcgx", "code": "MAWU", "at": "2026-12-15T23:03:40.000Z", "text": "gate the timings HUD on DEBUG"}
      ]
    }
  }
  """

  func testWorkingRowsListTheInFlightRunsUnderTheQueue() throws {
    let now = at("2026-12-15T23:04:30.000Z")
    let rows = TimingsText.rows(try feed(workingFeed), now: now)
    let queueIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "QUEUE" }))
    let workIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "WORKING" }))
    XCTAssertEqual(rows[workIdx].value, "2 running")
    XCTAssertGreaterThan(workIdx, queueIdx)
    XCTAssertEqual(rows[workIdx + 1].label, "2 m 26 s")
    XCTAssertEqual(rows[workIdx + 1].value, "Please swap the voice that we're\nusing right now for Skysuit")
    XCTAssertEqual(rows[workIdx + 1].code, "SKZ2")
    XCTAssertEqual(rows[workIdx + 2].label, "50.00 s")
    XCTAssertEqual(rows[workIdx + 2].value, "gate the timings HUD on DEBUG")
    XCTAssertEqual(rows[workIdx + 2].code, "MAWU")
    XCTAssertEqual(workIdx + 2, rows.count - 1)
    let none = """
    {"at":"2026-12-15T23:04:30.000Z","turns":[],"avg":null,"cost":null,
     "working":{"at":"2026-12-15T23:04:30.000Z","count":0,"items":[]}}
    """
    let zeroRows = TimingsText.rows(try feed(none), now: now)
    XCTAssertEqual(zeroRows.last?.label, "WORKING")
    XCTAssertEqual(zeroRows.last?.value, "0 running")
  }

  func testWorkingRowsListEveryInFlightRunWithItsFourCharCode() throws {
    let now = at("2026-12-16T10:18:38.000Z")
    let items = (0..<8).map { i in
      "{\"id\":\"run0000\(i)\",\"code\":\"S00\(i)\",\"at\":\"2026-12-16T10:0\(i):00.000Z\",\"text\":\"work item \(i)\"}"
    }
    let json = """
    {"at":"2026-12-16T10:18:38.000Z","turns":[],"avg":null,"cost":null,
     "working":{"at":"2026-12-16T10:18:38.000Z","count":8,"items":[\(items.joined(separator: ","))]}}
    """
    let rows = TimingsText.rows(try feed(json), now: now)
    let workIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "WORKING" }))
    XCTAssertEqual(rows[workIdx].value, "8 running")
    XCTAssertEqual(rows.count - workIdx - 1, 8)
    for i in 0..<8 {
      let row = rows[workIdx + 1 + i]
      XCTAssertEqual(row.code, "S00\(i)", "row \(i) must carry its 4-char task-type ID")
      XCTAssertEqual(row.code?.count, 4)
      XCTAssertEqual(row.value, "work item \(i)", "the id does not flow with the message text")
    }
    XCTAssertEqual(
      TimingsText.workingCode(
        TimingsWorkingItem(id: "kz2axf937", code: nil, at: nil, text: nil, short: nil, priority: nil, fastlane: nil, detail: nil)),
      "KZ2A")
  }
  func testQueueRowsCarryFourCharQueueCodes() throws {
    let json = """
    {"at":"2026-12-16T11:00:00.000Z","turns":[],"avg":null,"cost":null,
     "queue":{"at":"2026-12-16T11:00:00.000Z","waiting":2,"running":0,
              "oldestAt":"2026-12-16T10:58:00.000Z","oldestMs":120000,
              "items":[
                {"id":"53cb8419-c0c9-4e19-8394-1d67a18ebc61","code":"Q53C","at":"2026-12-16T10:58:00.000Z","text":"show the beer logo"},
                {"id":"aaaa1111-bbbb","code":null,"at":"2026-12-16T10:59:00.000Z","text":"old feed item"}]}}
    """
    let rows = TimingsText.rows(try feed(json), now: at("2026-12-16T11:00:00.000Z"))
    let queueIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "QUEUE" }))
    XCTAssertEqual(rows[queueIdx + 2].code, "Q53C")
    XCTAssertEqual(rows[queueIdx + 2].value, "show the beer logo", "the id does not flow with the message text")
    XCTAssertEqual(rows[queueIdx + 3].code, "QAAA", "legacy feed: Q + first 3 chars of the inbox id")
    XCTAssertEqual(TimingsText.codeParts(rows[queueIdx + 2].code!).head, "Q")
  }

  func testCodeSplitsItsTypeLetterFromTheRest() {
    let parts = TimingsText.codeParts("SS3S")
    XCTAssertEqual(parts.head, "S")
    XCTAssertEqual(parts.rest, "S3S")
    let k = TimingsText.codeParts("K")
    XCTAssertEqual(k.head, "K")
    XCTAssertEqual(k.rest, "")
    XCTAssertEqual(TimingsText.codeParts("").head, "")
  }

  func testQueueAndWorkingRowsCarryTheirPriority() throws {
    let json = """
    {"at":"2026-12-16T11:20:00.000Z","turns":[],"avg":null,"cost":null,
     "queue":{"at":"2026-12-16T11:20:00.000Z","waiting":3,"running":0,
              "oldestAt":"2026-12-16T11:18:00.000Z","oldestMs":120000,
              "items":[
                {"id":"scr11111","code":"QSCR","at":"2026-12-16T11:18:00.000Z","text":"show the timings bigger","priority":"P1"},
                {"id":"ask22222","code":"QASK","at":"2026-12-16T11:18:30.000Z","text":"how do you feel","priority":"P2"},
                {"id":"cha33333","code":"QCHA","at":"2026-12-16T11:19:00.000Z","text":"okay um","priority":"P3"}]},
     "working":{"at":"2026-12-16T11:20:00.000Z","count":2,"items":[
        {"id":"abcd1234e","code":"SABC","at":"2026-12-16T11:19:10.000Z","text":"draw an arrow","short":"draw arrow","priority":"P1"},
        {"id":"tick0000a","code":"KTIC","at":"2026-12-16T11:19:20.000Z","text":"tick","short":"tick","priority":"P3"}]}}
    """
    let rows = TimingsText.rows(try feed(json), now: at("2026-12-16T11:20:00.000Z"))
    let queueIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "QUEUE" }))
    let workIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "WORKING" }))
    XCTAssertEqual(rows[queueIdx + 2].priority, "P1")
    XCTAssertEqual(rows[queueIdx + 3].priority, "P2")
    XCTAssertEqual(rows[queueIdx + 4].priority, "P3")
    XCTAssertEqual(rows[workIdx + 1].priority, "P1")
    XCTAssertEqual(rows[workIdx + 2].priority, "P3")
    XCTAssertNil(TimingsText.priorityCode(nil))
    XCTAssertEqual(TimingsText.priorityCode(" p1 "), "P1")
    let lines = TimingsText.lines(try feed(json), now: at("2026-12-16T11:20:00.000Z"))
    XCTAssertTrue(lines.contains { $0.contains("QSCR") && $0.contains("P1") }, lines.joined(separator: " | "))
  }

  func testQueueShowsEvenWhenNoTurnHasLanded() throws {
    let json = """
    {"at":"2026-12-15T22:10:00.000Z","turns":[],"avg":null,"cost":null,
     "queue":{"at":"2026-12-15T22:10:00.000Z","waiting":2,"running":0,
              "oldestAt":"2026-12-15T22:05:00.000Z","oldestMs":300000,
              "items":[{"at":"2026-12-15T22:05:00.000Z","text":"hello there"}]}}
    """
    let rows = TimingsText.rows(try feed(json), now: at("2026-12-15T22:10:00.000Z"))
    XCTAssertEqual(rows.first?.value, TimingsText.empty)
    XCTAssertTrue(rows.contains { $0.label == "QUEUE" && $0.value == "2 waiting" })
    XCTAssertTrue(rows.contains { $0.label == "5 m 0 s" && $0.value == "hello there" })
    XCTAssertEqual(TimingsText.shortText(nil), "")
    XCTAssertEqual(TimingsText.shortText("  a   b  "), "a b")
  }

  func testReadReturnsNilWhenMissingAndThrowsOnMalformed() throws {
    let root = tempRoot()
    let file = root.appendingPathComponent(TimingsFeed.fileName)
    XCTAssertNil(try TimingsFeed.read(file: file))
    try "{ not json".write(to: file, atomically: true, encoding: .utf8)
    XCTAssertThrowsError(try TimingsFeed.read(file: file))
  }

  func testControllerReloadsOncePerChange() throws {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try doneFeed.write(to: dir.appendingPathComponent(TimingsFeed.fileName), atomically: true, encoding: .utf8)
    var calls = 0
    let controller = TimingsController(root: root)
    controller.onChange = { _ in calls += 1 }
    controller.reload()
    controller.reload()
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(controller.feed?.turns.first?.legs?.totalMs, 4077)
    XCTAssertEqual(controller.feed?.avg?.n, 5)
  }

  func testRowRectsStackInsideThePanel() {
    let size = TimingsLayout.size(rows: 7)
    XCTAssertEqual(size.width, TimingsLayout.width)
    let first = TimingsLayout.rowRect(index: 0, count: 7)
    let last = TimingsLayout.rowRect(index: 6, count: 7)
    XCTAssertGreaterThan(first.minY, last.minY)
    XCTAssertGreaterThanOrEqual(last.minY, TimingsLayout.padding)
    XCTAssertLessThanOrEqual(first.maxY, size.height - TimingsLayout.padding + 0.001)
    let screen = NSScreen.main ?? NSScreen.screens[0]
    let origin = TimingsLayout.origin(size: size, screen: screen)
    let vis = screen.visibleFrame
    XCTAssertEqual(origin.x, vis.minX + TimingsLayout.margin)
    XCTAssertEqual(origin.y + size.height, vis.maxY - TimingsLayout.margin)
  }

  private let sparkFeed = """
  {
    "at": "2026-12-16T09:59:00.000Z",
    "turns": [],
    "avg": null,
    "cost": {
      "at": "2026-12-16T09:48:53.000Z", "leftUsd": 10.45, "hourlyUsd": 1.92,
      "hourlyHours": 0.27, "last1hUsd": 1.26, "last3hUsd": 2.91, "last24hUsd": 30.2
    },
    "sparkline": {
      "at": "2026-12-16T09:59:00.000Z",
      "bucketMs": 3600000,
      "hours": 4,
      "burnUsdPerHour": [null, 1.0, 3.58, 0.16],
      "tokensPerHour": [12000000, 115434047, 67081321, null]
    }
  }
  """

  func testSparklineRowsNameBothSeriesAndTheirRanges() throws {
    let rows = TimingsText.rows(try feed(sparkFeed), now: at("2026-12-16T09:59:00.000Z"))
    let byLabel = Dictionary(uniqueKeysWithValues: rows.map { ($0.label, $0.value) })
    XCTAssertEqual(byLabel["SPARK"], "last 4 h")
    XCTAssertEqual(byLabel["burn $/h"], "0.16 – 3.58")
    XCTAssertEqual(byLabel["tokens/h"], "12.0 M – 115.4 M")
    let costIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "$/h" }))
    let sparkIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "SPARK" }))
    XCTAssertGreaterThan(sparkIdx, costIdx)
    XCTAssertTrue(TimingsText.lines(try feed(sparkFeed)).contains { $0.hasPrefix("SPARK") })
  }

  private let windowFeed = """
  {
    "at": "2026-12-16T09:59:00.000Z",
    "turns": [],
    "avg": null,
    "sparkline": {
      "at": "2026-12-16T09:59:00.000Z",
      "bucketMs": 3600000,
      "hours": 2,
      "burnUsdPerHour": [null, 0.5],
      "tokensPerHour": [1000, 2000],
      "windows": {
        "hour": {"bucketMs": 3600000, "buckets": 2, "burnUsdPerHour": [null, 0.5], "tokensPerHour": [1000, 2000]},
        "minute": {"bucketMs": 60000, "buckets": 60, "burnUsdPerHour": [0.01, 0.02], "tokensPerHour": [120, 340]},
        "second": {"bucketMs": 1000, "buckets": 60, "burnUsdPerHour": [0.0005, 0.0002], "tokensPerHour": [12, 34]}
      }
    }
  }
  """

  func testTheSparkWindowSwitchesHourToMinuteToSecond() throws {
    let now = at("2026-12-16T09:59:00.000Z")
    let f = try feed(windowFeed)

    let hour = Dictionary(uniqueKeysWithValues: TimingsText.rows(f, now: now, window: .hour).map { ($0.label, $0.value) })
    XCTAssertEqual(hour["SPARK"], "last 2 h")
    XCTAssertEqual(hour["burn $/h"], "0.50 – 0.50")
    XCTAssertEqual(hour["tokens/h"], "1 k – 2 k")

    let minute = Dictionary(uniqueKeysWithValues: TimingsText.rows(f, now: now, window: .minute).map { ($0.label, $0.value) })
    XCTAssertEqual(minute["SPARK"], "last 2 m")
    XCTAssertEqual(minute["burn $/m"], "0.01 – 0.02")
    XCTAssertEqual(minute["tokens/m"], "120 – 340")

    let second = Dictionary(uniqueKeysWithValues: TimingsText.rows(f, now: now, window: .second).map { ($0.label, $0.value) })
    XCTAssertEqual(second["SPARK"], "last 2 s")
    XCTAssertEqual(second["burn $/s"], "0.0002 – 0.0005", "a per-second dollar keeps 4 decimals")
    XCTAssertEqual(second["tokens/s"], "12 – 34")

    // the spark block sits after the SPARK row in EVERY window (the insert index skips the unit labels)
    for w in TimingsSparkWindow.allCases {
      let rows = TimingsText.rows(f, now: now, window: w)
      let sparkIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "SPARK" }))
      let insert = try XCTUnwrap(TimingsText.sparkInsertIndex(rows))
      XCTAssertEqual(insert, sparkIdx + 3, "SPARK + the two series rows")
    }
  }

  func testAFeedWithoutWindowsFallsBackToTheHourWindow() throws {
    let now = at("2026-12-16T09:59:00.000Z")
    let f = try feed(sparkFeed)
    let minute = Dictionary(uniqueKeysWithValues: TimingsText.rows(f, now: now, window: .minute).map { ($0.label, $0.value) })
    XCTAssertEqual(minute["SPARK"], "last 4 h", "an older writer's feed keeps drawing the hour window")
    XCTAssertEqual(minute["burn $/h"], "0.16 – 3.58")
  }

  func testTheChosenWindowPersistsAndTheChipClickSelectsIt() throws {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    XCTAssertEqual(TimingsWindowStore.read(dir: dir), .hour)
    TimingsWindowStore.write(.second, dir: dir)
    XCTAssertEqual(TimingsWindowStore.read(dir: dir), .second)

    let panel = TimingsPanel(root: root)
    XCTAssertEqual(panel.sparkWindow, .second, "the panel opens on the persisted window")
    panel.render(try feed(windowFeed))

    let rows = TimingsText.rows(try feed(windowFeed), now: Date(), window: .second)
    let chips = TimingsLayout.sparkChipRects(rows: rows)
    XCTAssertEqual(chips.map { $0.0 }, TimingsSparkWindow.allCases)
    XCTAssertEqual(chips.count, 4, "D | H | M | S")
    XCTAssertEqual(TimingsSparkWindow.allCases, [.day, .hour, .minute, .second])
    XCTAssertTrue(chips.allSatisfy { $0.1.maxX <= TimingsLayout.width - TimingsLayout.padding })
    let sparkRow = try XCTUnwrap(TimingsText.rows(try feed(windowFeed), now: Date(), window: .second)
      .firstIndex(where: { $0.label == "SPARK" }))
    let sparkAt = try XCTUnwrap(TimingsText.sparkInsertIndex(TimingsText.rows(try feed(windowFeed), now: Date(), window: .second)))
    let rowRect = TimingsLayout.rowRect(index: sparkRow, rows: TimingsText.rows(try feed(windowFeed), now: Date(), window: .second), sparkAt: sparkAt)
    XCTAssertTrue(chips.allSatisfy { rowRect.contains($0.1.origin) }, "the chips sit on the SPARK row")

    let minute = try XCTUnwrap(chips.first(where: { $0.0 == .minute })).1
    panel.chipClicked(at: NSPoint(x: minute.midX, y: minute.midY))
    XCTAssertEqual(panel.sparkWindow, .minute)
    XCTAssertEqual(TimingsWindowStore.read(dir: dir), .minute, "a click persists the choice")

    panel.chipClicked(at: NSPoint(x: 1, y: 1))
    XCTAssertEqual(panel.sparkWindow, .minute, "a click off the chips changes nothing")
  }

  func testASparklineWithNoReadingIsNotDrawn() throws {
    let json = """
    {"at":"2026-12-16T09:59:00.000Z","turns":[],"avg":null,
     "sparkline":{"burnUsdPerHour":[null,null],"tokensPerHour":[null,null]}}
    """
    let f = try feed(json)
    XCTAssertNil(TimingsText.sparkline(f))
    XCTAssertFalse(TimingsText.rows(f, now: at("2026-12-16T09:59:00.000Z")).contains { $0.label == "SPARK" })
  }

  func testSparkPlaneScalesEachSeriesToItsOwnPeakAndKeepsGaps() {
    let burn: [Double?] = [1, 2.5, nil, 0.5, 1.25]
    let tokens: [Double?] = [10_000_000, 25_000_000, 30_000_000, 15_000_000, 5_000_000]
    let nb = TimingsSparkPlane.normalise(burn)
    let nt = TimingsSparkPlane.normalise(tokens)
    XCTAssertEqual(nb.count, 5)
    XCTAssertNil(nb[2])
    XCTAssertEqual(try! XCTUnwrap(nb[0]), 0.4, accuracy: 1e-9)
    XCTAssertEqual(try! XCTUnwrap(nb[1]), 1.0, accuracy: 1e-9)
    XCTAssertEqual(try! XCTUnwrap(nb[3]), 0.2, accuracy: 1e-9)
    XCTAssertEqual(try! XCTUnwrap(nb[4]), 0.5, accuracy: 1e-9)
    XCTAssertEqual(try! XCTUnwrap(nt[2]), 1.0, accuracy: 1e-9)
    XCTAssertEqual(try! XCTUnwrap(nt[0]), 1.0 / 3.0, accuracy: 1e-9)

    let rect = NSRect(x: 10, y: 20, width: 120, height: 30)
    let segs = TimingsSparkPlane.segments(burn, in: rect)
    XCTAssertEqual(segs.count, 2, "the null bucket splits the line into two runs")
    XCTAssertEqual(segs[0].count, 2)
    XCTAssertEqual(segs[1].count, 2)
    XCTAssertEqual(segs[0][0].x, 10, accuracy: 0.001)
    XCTAssertEqual(segs[0][1].x, 40, accuracy: 0.001)
    XCTAssertEqual(segs[1][1].x, 130, accuracy: 0.001, "the newest bucket sits at the right edge")
    XCTAssertEqual(segs[0][0].y, 32, accuracy: 0.001)
    XCTAssertEqual(segs[0][1].y, 50, accuracy: 0.001, "the peak reaches the top of the plane")
    XCTAssertEqual(segs[1][1].y, 20 + 0.5 * 30, accuracy: 0.001)
    let one = TimingsSparkPlane.segments([2.0], in: rect)
    XCTAssertEqual(one.count, 1)
    XCTAssertEqual(one[0].count, 1)
    XCTAssertEqual(one[0][0].x, rect.midX, accuracy: 0.001)
    XCTAssertTrue(TimingsSparkPlane.segments([nil, nil], in: rect).isEmpty)
  }

  func testTheTwoSparkSeriesUseDistinctColours() {
    func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
      let x = a.usingColorSpace(.sRGB)!
      let y = b.usingColorSpace(.sRGB)!
      return abs(x.redComponent - y.redComponent) + abs(x.greenComponent - y.greenComponent)
        + abs(x.blueComponent - y.blueComponent)
    }
    let look = SkinLook(skin: nil)
    XCTAssertGreaterThan(distance(look.accent, look.sparkTokens), 0.2)
    let red = NSColor(srgbRed: 1.0, green: 69.0 / 255.0, blue: 58.0 / 255.0, alpha: 1)
    let redAccent = NSColor(srgbRed: 1.0, green: 43.0 / 255.0, blue: 43.0 / 255.0, alpha: 1)
    XCTAssertGreaterThan(distance(look.sparkTokens, red), 0.2)
    XCTAssertGreaterThan(distance(look.sparkTokens, redAccent), 0.2)
  }

  func testTheSparkPlaneSitsUnderTheCostsAndAboveTheQueue() throws {
    let json = """
    {"at":"2026-12-16T10:07:17.000Z","turns":[],"avg":null,
     "cost":{"at":"2026-12-16T09:48:53.000Z","leftUsd":10.45,"hourlyUsd":1.92,
             "hourlyHours":0.27,"last1hUsd":1.26,"last3hUsd":2.91,"last24hUsd":30.2},
     "sparkline":{"at":"2026-12-16T09:59:00.000Z","bucketMs":3600000,"hours":4,
                  "burnUsdPerHour":[null,1.0,3.58,0.16],
                  "tokensPerHour":[12000000,115434047,67081321,null]},
     "queue":{"at":"2026-12-16T10:07:17.000Z","waiting":2,"running":0,
              "oldestAt":"2026-12-16T10:05:00.000Z",
              "items":[{"at":"2026-12-16T10:05:00.000Z","text":"waiting ask"}]},
     "working":{"at":"2026-12-16T10:07:17.000Z","count":1,
                "items":[{"id":"abc123","at":"2026-12-16T10:04:00.000Z","text":"a run"}]}}
    """
    let rows = TimingsText.rows(try feed(json), now: at("2026-12-16T10:07:17.000Z"))
    let at0 = try XCTUnwrap(TimingsText.sparkInsertIndex(rows))
    XCTAssertEqual(rows[at0].label, "QUEUE", "the plane is inserted right above the QUEUE block")
    XCTAssertEqual(rows[at0 - 1].label, "tokens/h", "…and right under the last SPARK row")
    let costIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "COST" }))
    XCTAssertGreaterThan(at0, costIdx)

    let count = rows.count
    let plain = TimingsLayout.size(rows: count)
    let with = TimingsLayout.size(rows: count, sparkAt: at0)
    XCTAssertEqual(with.height, plain.height + TimingsLayout.sparkGap + TimingsLayout.sparkHeight)
    let plane = TimingsLayout.sparkRect(count: count, sparkAt: at0)
    let above = TimingsLayout.rowRect(index: at0 - 1, count: count, sparkAt: at0)
    let below = TimingsLayout.rowRect(index: at0, count: count, sparkAt: at0)
    let belowNext = TimingsLayout.rowRect(index: at0 + 1, count: count, sparkAt: at0)
    XCTAssertLessThanOrEqual(plane.maxY, above.minY, "the plane is under the SPARK rows")
    XCTAssertGreaterThanOrEqual(plane.minY, below.maxY, "the plane is above the QUEUE row")
    XCTAssertEqual(below.maxY - belowNext.maxY, TimingsLayout.lineHeight, accuracy: 0.001)
    XCTAssertGreaterThanOrEqual(plane.minY, TimingsLayout.padding)
    XCTAssertEqual(plane.width, TimingsLayout.width - TimingsLayout.padding * 2, accuracy: 0.001)
    let topGapPlain = plain.height - TimingsLayout.rowRect(index: 0, count: count).maxY
    let topGapSpark = with.height - TimingsLayout.rowRect(index: 0, count: count, sparkAt: at0).maxY
    XCTAssertEqual(topGapPlain, topGapSpark, accuracy: 0.001)
    let plainRows = TimingsText.rows(nil)
    XCTAssertNil(TimingsText.sparkInsertIndex(plainRows))
  }

  func testQueueRowsWrapTheirWholeTextAndGrowTheRow() throws {
    let ask = "Okay, point and arrow are TTZB and tell me about the run and what it's doing"
    let json = """
    {"at":"2026-12-16T12:00:00.000Z","turns":[],"avg":null,"cost":null,
     "queue":{"at":"2026-12-16T12:00:00.000Z","waiting":1,"running":0,
              "oldestAt":"2026-12-16T11:23:36.700Z","oldestMs":120000,
              "items":[{"id":"20a26388-f786-41e3-8f9f-d87bffcceda7","code":"Q20A","at":"2026-12-16T11:23:36.700Z","text":"\(ask)","priority":"P1"}]},
     "working":{"at":"2026-12-16T12:00:00.000Z","count":1,
                "items":[{"id":"abcd1234e","code":"SABC","at":"2026-12-16T11:59:00.000Z","text":"close the blender"}]}}
    """
    let rows = TimingsText.rows(try feed(json), now: at("2026-12-16T12:00:00.000Z"))
    let queueIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "QUEUE" }))
    let row = rows[queueIdx + 2]
    XCTAssertEqual(row.code, "Q20A")
    let lines = row.value.components(separatedBy: "\n")
    XCTAssertGreaterThan(lines.count, 1, "a 75-char ask must wrap onto more than one line")
    XCTAssertTrue(lines.allSatisfy { $0.count <= TimingsText.queueLineChars }, "every line fits the text column")
    XCTAssertEqual(lines.joined(separator: " "), ask, "the WHOLE ask is kept — no ellipsis")
    XCTAssertFalse(row.value.contains("…"))
    XCTAssertEqual(TimingsLayout.rowLines(row), lines.count)
    XCTAssertEqual(TimingsLayout.rowHeight(row), CGFloat(lines.count) * TimingsLayout.lineHeight, accuracy: 0.001)
    let size = TimingsLayout.size(rows: rows)
    let sum = rows.reduce(CGFloat(0)) { $0 + TimingsLayout.rowHeight($1) }
    XCTAssertEqual(size.height, TimingsLayout.padding * 2 + max(sum, 3 * TimingsLayout.lineHeight), accuracy: 0.001)
    let wrapped = TimingsLayout.rowRect(index: queueIdx + 2, rows: rows)
    let oldest = TimingsLayout.rowRect(index: queueIdx + 1, rows: rows)
    let workHead = TimingsLayout.rowRect(index: queueIdx + 3, rows: rows)
    XCTAssertEqual(wrapped.height, CGFloat(lines.count) * TimingsLayout.lineHeight, accuracy: 0.001)
    XCTAssertEqual(oldest.minY, wrapped.maxY, accuracy: 0.001)
    XCTAssertEqual(wrapped.minY, workHead.maxY, accuracy: 0.001)
    XCTAssertEqual(TimingsText.wrappedText("show the beer logo"), "show the beer logo")
    XCTAssertEqual(TimingsText.wrap("  a   b  "), ["a b"])
    let long = TimingsText.wrap(String(repeating: "x", count: 70))
    XCTAssertEqual(long.map(\.count), [32, 32, 6])
  }

  func testControllerReloadsWhenOnlyTheSparklineMoves() throws {
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent(TimingsFeed.fileName)
    try sparkFeed.write(to: file, atomically: true, encoding: .utf8)
    var calls = 0
    let controller = TimingsController(root: root)
    controller.onChange = { _ in calls += 1 }
    controller.reload()
    controller.reload()
    XCTAssertEqual(calls, 1)
    let moved = sparkFeed.replacingOccurrences(
      of: "\"tokensPerHour\": [12000000, 115434047, 67081321, null]",
      with: "\"tokensPerHour\": [12000000, 115434047, 70000000, null]")
    try moved.write(to: file, atomically: true, encoding: .utf8)
    controller.reload()
    XCTAssertEqual(calls, 2, "a graph-only change must still reload the HUD")
  }

  func testControllerReloadIgnoresAgeOnlyChangesAndLogsOneLinePerTurn() throws {
    // The FSWatcher fires ~2x/s because skysuit-timings.mjs rewrites timings.json
    // every 500 ms; the reload signature was built from TimingsText.lines(read, now: Date())
    // whose WORKING/QUEUE age labels are now-derived, so the signature always differed and
    // one "timings:" line re-logged ~2x/s (66 MB). The signature must ignore ages; the log
    // must fire once per turn identity.
    let root = tempRoot()
    let dir = AgentStatusFile.dataDir(root: root)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent(TimingsFeed.fileName)
    let fmt = DateFormatter()
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(identifier: "UTC")
    fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
    let recent = fmt.string(from: Date().addingTimeInterval(-5))  // age under 60 s => "%.2f s", moves every 10 ms
    let json = """
    {"at":"2026-12-22T09:00:00.000Z","turns":[
       {"key":"k","text":"hi","at":"2026-12-22T08:59:59.000Z","endedAt":null,"bootAt":null,"sayAt":null,"voiceAt":null,"voiceMs":null,"state":"waiting","legs":null}
     ],"avg":null,"cost":null,
     "working":{"at":"2026-12-22T09:00:00.000Z","count":1,"items":[
       {"id":"run0001","code":"SRUN","at":"\(recent)","text":"an agent run"}]}}
    """
    try json.write(to: file, atomically: true, encoding: .utf8)
    var calls = 0
    var logs: [String] = []
    let controller = TimingsController(root: root, log: { logs.append($0) })
    controller.onChange = { _ in calls += 1 }
    controller.reload()
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(logs.count, 1)
    usleep(120_000)  // now advances => the WORKING age label moves
    controller.reload()
    XCTAssertEqual(calls, 1, "an age-only move must not reload the HUD (the 0.25 s tick redraws ages)")
    XCTAssertEqual(logs.count, 1, "the same turn must not re-log its timings line")
    XCTAssertEqual(Set(logs).count, 1)
    // a real turn change still reloads and logs
    let moved = json.replacingOccurrences(of: "\"at\":\"2026-12-22T08:59:59.000Z\"", with: "\"at\":\"2026-12-22T08:58:59.000Z\"")
    try moved.write(to: file, atomically: true, encoding: .utf8)
    controller.reload()
    XCTAssertEqual(calls, 2, "a new turn must still reload")
    XCTAssertEqual(logs.count, 2, "a new turn must log one new line")
  }

  func testWorkingHeaderShowsTheAllowedLimitAndFastLaneRowsAreMarkedFAST() throws {
    let now = at("2026-12-16T13:02:00.000Z")
    let json = """
    {"at":"2026-12-16T13:02:00.000Z","turns":[],"avg":null,"cost":null,
     "working":{"at":"2026-12-16T13:02:00.000Z","count":3,"allowed":6,"items":[
       {"id":"run0001","code":"SAB1","at":"2026-12-16T13:01:00.000Z","text":"an agent run","priority":"P2"},
       {"id":"reflex:1","code":"FAST","at":"2026-12-16T13:01:55.000Z","text":"what object am I holding","priority":"P2","fastlane":true}
     ]}}
    """
    let rows = TimingsText.rows(try feed(json), now: now)
    let workIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "WORKING" }))
    XCTAssertEqual(rows[workIdx].value, "3 of 6 running", "the header carries the allowed run limit")
    let fastIdx = try XCTUnwrap(rows.firstIndex(where: { $0.code == "FAST" }))
    XCTAssertEqual(rows[fastIdx].value, "what object am I holding", "the fast-lane job is on the board")
    XCTAssertEqual(rows[fastIdx].priority, "P2")
    let old = """
    {"at":"2026-12-16T13:02:00.000Z","turns":[],"avg":null,"cost":null,
     "working":{"at":"2026-12-16T13:02:00.000Z","count":1,"items":[
       {"id":"x","at":"2026-12-16T13:01:00.000Z","text":"no code here","fastlane":true}
     ]}}
    """
    let oldRows = TimingsText.rows(try feed(old), now: now)
    let oldIdx = try XCTUnwrap(oldRows.firstIndex(where: { $0.label == "WORKING" }))
    XCTAssertEqual(oldRows[oldIdx].value, "1 running")
    XCTAssertEqual(oldRows[oldIdx + 1].code, "FAST", "a fastlane item without a code still draws FAST")
  }

  func testWorkingRowDrawsTheTitleWrappedPlusTheDoingDetail() throws {
    let now = at("2026-12-17T10:27:37.000Z")
    let json = """
    {"at":"2026-12-17T10:27:37.000Z","turns":[],"avg":null,"cost":null,
     "working":{"at":"2026-12-17T10:27:37.000Z","count":2,"items":[
       {"id":"run0001","code":"SRUN","at":"2026-12-17T10:26:00.000Z",
        "text":"Also, please, can you open Tal's profile on Facebook?","detail":"opening Tal's Facebook profile","priority":"P1"},
       {"id":"run0002","code":"STWO","at":"2026-12-17T10:26:30.000Z","text":"a bare ask","priority":"P2"}
     ]}}
    """
    let rows = TimingsText.rows(try feed(json), now: now)
    let workIdx = try XCTUnwrap(rows.firstIndex(where: { $0.label == "WORKING" }))
    let first = rows[workIdx + 1]
    let lines = first.value.components(separatedBy: "\n")
    XCTAssertEqual(lines.first, "Also, please, can you open Tal's", "the title wraps at the text column")
    XCTAssertEqual(lines.last, "opening Tal's Facebook profile", "and the doing detail is drawn under it")
    XCTAssertGreaterThan(lines.count, 2, "a row is more than just the title")
    XCTAssertTrue(lines.allSatisfy { $0.count <= TimingsText.workingTextMax })
    XCTAssertEqual(TimingsLayout.rowLines(first), lines.count)
    XCTAssertEqual(TimingsLayout.rowHeight(first), CGFloat(lines.count) * TimingsLayout.lineHeight, accuracy: 0.001)
    let second = rows[workIdx + 2]
    XCTAssertEqual(second.value, "a bare ask")
    let rowRect = TimingsLayout.rowRect(index: workIdx + 1, rows: rows)
    let next = TimingsLayout.rowRect(index: workIdx + 2, rows: rows)
    XCTAssertEqual(rowRect.height, CGFloat(lines.count) * TimingsLayout.lineHeight, accuracy: 0.001)
    XCTAssertEqual(rowRect.minY, next.maxY, accuracy: 0.001)
    let long = String(repeating: "word ", count: 40)
    let item = TimingsWorkingItem(
      id: "x", code: "SXXX", at: nil, text: long, short: nil, priority: nil, fastlane: nil, detail: long)
    let value = TimingsText.workingValue(item).components(separatedBy: "\n")
    XCTAssertEqual(value.count, 4, "2 title lines + 2 detail lines")
    XCTAssertTrue(value.allSatisfy { $0.count <= TimingsText.workingTextMax })
    XCTAssertTrue(value[1].hasSuffix("…"), "a clipped title ends in an ellipsis")
    XCTAssertTrue(value[3].hasSuffix("…"))
  }

  // MARK: the SPARK hover floaty — daily, hourly, minute, second stacked 

  private let stackedFeed = """
  {
    "at": "2026-12-26T17:30:00.000Z",
    "turns": [],
    "avg": null,
    "cost": null,
    "sparkline": {
      "at": "2026-12-26T17:30:00.000Z",
      "bucketMs": 3600000,
      "hours": 24,
      "burnUsdPerHour": [0.5, 1.0],
      "tokensPerHour": [1000, 2000],
      "windows": {
        "day": {"bucketMs": 86400000, "buckets": 14, "burnUsdPerHour": [1.0, 2.0, 3.0], "tokensPerHour": [10, 20, 30]},
        "hour": {"bucketMs": 3600000, "buckets": 24, "burnUsdPerHour": [0.5, 1.0], "tokensPerHour": [1000, 2000]},
        "minute": {"bucketMs": 60000, "buckets": 60, "burnUsdPerHour": [0.01], "tokensPerHour": [120]},
        "second": {"bucketMs": 1000, "buckets": 60, "burnUsdPerHour": [0.0005], "tokensPerHour": [12]}
      }
    }
  }
  """

  func testTheSparkHoverStacksDailyHourlyMinuteAndSecond() throws {
    let entries = TimingsSparkHoverModel.entries(try feed(stackedFeed))
    XCTAssertEqual(
      entries.map(\.window), [.day, .hour, .minute, .second],
      "his order: daily, hourly, minute, second")
    XCTAssertEqual(entries.map(\.title), [
      "DAILY · last 14 d", "HOURLY · last 24 h", "MINUTE · last 60 m", "SECOND · last 60 s",
    ])
    XCTAssertEqual(entries.map(\.burnLabel), ["burn $/d", "burn $/h", "burn $/m", "burn $/s"])
    XCTAssertEqual(entries.map(\.tokenLabel), ["tokens/d", "tokens/h", "tokens/m", "tokens/s"])
    XCTAssertTrue(entries.allSatisfy { $0.data != nil }, "every stated window has its own series")
    XCTAssertEqual(entries[0].data?.buckets, 3, "the fixture's day series has three buckets")
    XCTAssertEqual(entries[1].data?.buckets, 2)
  }

  func testAHoverWindowWithNoReadingIsNamedAndNotFilledWithTheHourSeries() throws {
    // windowFeed carries hour/minute/second — NO day window (an older writer)
    let entries = TimingsSparkHoverModel.entries(try feed(windowFeed))
    XCTAssertEqual(entries.map(\.window), [.day, .hour, .minute, .second])
    XCTAssertNil(
      entries[0].data,
      "no day series in the feed => the day block says so, it is NOT the hour graph")
    XCTAssertEqual(entries[0].title, "DAILY · last 14 d")
    XCTAssertNotNil(entries[1].data)
    XCTAssertNotNil(entries[2].data)
    XCTAssertNotNil(entries[3].data)
    let size = TimingsSparkHoverLayout.size(entries)
    let blocks = TimingsSparkHoverLayout.place(entries, in: size)
    XCTAssertNil(blocks[0].plot, "a window with no reading draws no plot")
    XCTAssertNotNil(blocks[0].note, "and a `no reading` line instead")
    XCTAssertNotNil(blocks[1].plot)
  }

  func testTheSparkHoverBlocksStackOneOnTopOfTheOther() throws {
    let entries = TimingsSparkHoverModel.entries(try feed(stackedFeed))
    let size = TimingsSparkHoverLayout.size(entries)
    XCTAssertEqual(size.width, TimingsSparkHoverLayout.width)
    let blocks = TimingsSparkHoverLayout.place(entries, in: size)
    XCTAssertEqual(blocks.count, 4)
    for i in 1..<blocks.count {
      XCTAssertLessThan(
        blocks[i].head.maxY, blocks[i - 1].head.minY,
        "block \(i) sits strictly below block \(i - 1)")
    }
    for b in blocks {
      let plot = try XCTUnwrap(b.plot)
      XCTAssertEqual(plot.width, size.width - TimingsSparkHoverLayout.padX * 2)
      XCTAssertLessThanOrEqual(plot.maxY, b.head.minY)
      XCTAssertGreaterThanOrEqual(plot.minY, 0)
    }
    XCTAssertEqual(
      blocks[0].head.maxY, size.height - TimingsSparkHoverLayout.padTop, accuracy: 0.001)
  }

  func testHoveringTheSparkGraphFiresSparkHoverAndLeavingItClears() throws {
    let now = at("2026-12-16T09:59:00.000Z")
    let f = try feed(stackedFeed)
    let rows = TimingsText.rows(f, now: now)
    let sparkAt = try XCTUnwrap(TimingsText.sparkInsertIndex(rows))
    let size = TimingsLayout.size(rows: rows, sparkAt: sparkAt)
    let view = TimingsView(frame: NSRect(origin: .zero, size: size))
    view.feed = f
    view.now = now
    final class Calls {
      var spark: [(Bool, NSRect)] = []
      var item: [TimingsItemDetail?] = []
    }
    let calls = Calls()
    view.onSparkHover = { on, r in calls.spark.append((on, r)) }
    view.onHover = { item, _ in calls.item.append(item) }

    let sr = TimingsLayout.sparkRect(rows: rows, sparkAt: sparkAt)
    view.hover(at: NSPoint(x: sr.midX, y: sr.midY))
    XCTAssertTrue(view.isSparkHovered)
    XCTAssertEqual(calls.spark.last?.0, true)
    XCTAssertEqual(calls.spark.last?.1, sr)
    // a second move inside the graph does not fire again (same hover key)
    let n = calls.spark.count
    view.hover(at: NSPoint(x: sr.midX + 5, y: sr.midY))
    XCTAssertEqual(calls.spark.count, n)

    // moving off the graph onto a plain row clears the spark hover
    let top = TimingsLayout.rowRect(index: 0, rows: rows, sparkAt: sparkAt)
    view.hover(at: NSPoint(x: top.midX, y: top.midY))
    XCTAssertFalse(view.isSparkHovered)
    XCTAssertEqual(calls.spark.last?.0, false)
  }

  func testRefreshHoverKeepsTheSparkFloatyOnTheShiftedGraph() throws {
    let now = at("2026-12-16T09:59:00.000Z")
    let f = try feed(stackedFeed)
    let rows = TimingsText.rows(f, now: now)
    let sparkAt = try XCTUnwrap(TimingsText.sparkInsertIndex(rows))
    let size = TimingsLayout.size(rows: rows, sparkAt: sparkAt)
    let view = TimingsView(frame: NSRect(origin: .zero, size: size))
    view.feed = f
    view.now = now
    final class Calls { var spark: [(Bool, NSRect)] = [] }
    let calls = Calls()
    view.onSparkHover = { on, r in calls.spark.append((on, r)) }
    let sr = TimingsLayout.sparkRect(rows: rows, sparkAt: sparkAt)
    view.hover(at: NSPoint(x: sr.midX, y: sr.midY))
    XCTAssertTrue(view.isSparkHovered)

    // the feed grows a queue below the spark: the window grows, the graph moves up
    let grownJson = stackedFeed.replacingOccurrences(
      of: "\"cost\": null,",
      with: "\"cost\": null, \"queue\": {\"at\": \"2026-12-26T17:30:00.000Z\", \"waiting\": 1, \"running\": 0, \"items\": [{\"id\": \"m1\", \"code\": \"QM00\", \"at\": \"2026-12-26T17:20:00.000Z\", \"text\": \"a waiting thought\", \"priority\": \"P2\"}]},")
    let grown = try feed(grownJson)
    view.feed = grown
    view.refreshHover()
    let after = TimingsText.rows(grown, now: now)
    let sparkAt2 = try XCTUnwrap(TimingsText.sparkInsertIndex(after))
    let sr2 = TimingsLayout.sparkRect(rows: after, sparkAt: sparkAt2)
    XCTAssertNotEqual(sr2, sr, "the graph moved with the grown window")
    XCTAssertTrue(view.isSparkHovered)
    XCTAssertEqual(calls.spark.last?.0, true)
    XCTAssertEqual(calls.spark.last?.1, sr2, "the floaty follows the moved graph")

    // no sparkline left => the spark hover clears
    let bare = try feed("""
    {"at":"2026-12-16T09:59:00.000Z","turns":[],"avg":null,"sparkline":{"burnUsdPerHour":[null],"tokensPerHour":[null]}}
    """)
    view.feed = bare
    view.refreshHover()
    XCTAssertFalse(view.isSparkHovered)
    XCTAssertEqual(calls.spark.last?.0, false)
  }

  func testSparkKeyCarriesTheDaySeriesSoADayOnlyChangeReloads() throws {
    let a = try feed(stackedFeed)
    let moved = stackedFeed.replacingOccurrences(
      of: "\"tokensPerHour\": [10, 20, 30]", with: "\"tokensPerHour\": [10, 20, 99]")
    let b = try feed(moved)
    XCTAssertNotEqual(
      TimingsText.sparkKey(a.sparkline), TimingsText.sparkKey(b.sparkline),
      "a day-window change is a sparkline change")
  }

}
