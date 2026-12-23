import XCTest
@testable import SkysuitApp

final class ChatWindowTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-chat-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func line(_ obj: [String: Any]) -> String {
    String(data: try! JSONSerialization.data(withJSONObject: obj), encoding: .utf8)!
  }

  func testChatDeviceIsTheMacHostDevice() {
    let d = ChatDevice.hostDevice(host: "demo.local")
    XCTAssertEqual(d.id, "mac-demo")
    XCTAssertEqual(d.role, "host")
    XCTAssertEqual(d.platform, "macOS")
  }

  func testDayFileNamesAreTheTranscriptDaysOnly() {
    XCTAssertTrue(ChatHistory.isDayFile("2026-12-20.jsonl"))
    XCTAssertFalse(ChatHistory.isDayFile("live.json"))
    XCTAssertFalse(ChatHistory.isDayFile("agent.json"))
    XCTAssertFalse(ChatHistory.isDayFile("spoken.jsonl"))
    XCTAssertFalse(ChatHistory.isDayFile("receipts.jsonl"))
    XCTAssertFalse(ChatHistory.isDayFile("2026-12-20.jsonl.bak"))
  }

  func testHistoryMergesEveryDayAndTheLiveRingAndTheAgentRows() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try (line([
      "at": "2026-12-19T10:00:00.000Z", "sourceId": "mic", "sourceKind": "microphone",
      "startedAt": "2026-12-19T10:00:00.000Z", "endedAt": "2026-12-19T10:00:01.000Z",
      "text": "the old day",
    ]) + "\n").write(to: dir.appendingPathComponent("2026-12-19.jsonl"), atomically: true, encoding: .utf8)
    let live = [
      [
        "at": "2026-12-20T10:00:00.000Z", "sourceId": "mic", "sourceKind": "microphone",
        "startedAt": "2026-12-20T10:00:00.000Z", "endedAt": "2026-12-20T10:00:01.000Z",
        "text": "today",
      ],
      [
        "at": "2026-12-20T10:05:00.000Z", "sourceId": "mic", "sourceKind": "microphone",
        "startedAt": "2026-12-20T10:05:00.000Z", "endedAt": "2026-12-20T10:05:01.000Z",
        "text": "today again",
      ],
    ]
    let day20 = line(live[0])
    try (day20 + "\n").write(
      to: dir.appendingPathComponent("2026-12-20.jsonl"), atomically: true, encoding: .utf8)
    try line(["at": "2026-12-20T10:05:00.000Z", "entries": live]).write(
      to: dir.appendingPathComponent("live.json"), atomically: true, encoding: .utf8)
    try line([
      "at": "2026-12-20T10:00:05.000Z",
      "entries": [[
        "at": "2026-12-20T10:00:05.000Z", "sourceId": "skysuit", "sourceKind": "agent",
        "startedAt": "2026-12-20T10:00:05.000Z", "endedAt": "2026-12-20T10:00:05.000Z",
        "speaker": "Skysuit", "text": "my reply", "textOnly": true,
      ]],
    ]).write(to: dir.appendingPathComponent("agent.json"), atomically: true, encoding: .utf8)

    let rows = ChatHistory.load(dir: dir)
    XCTAssertEqual(rows.map(\.text), ["the old day", "today", "my reply", "today again"])
  }

  func testComposerWritesTheDayLedgerAndTheLiveRing() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let device = ChatDevice.hostDevice(host: "demo.local")
    let now = Date(timeIntervalSince1970: 1_766_200_000)
    let entry = try XCTUnwrap(
      ChatOutbox.appendUtterance(dir: dir, text: "  hello from the chat window  ", device: device, now: now))
    XCTAssertEqual(entry.text, "hello from the chat window")
    XCTAssertEqual(entry.sourceKind, "device")
    XCTAssertEqual(entry.sourceId, "mac-demo")
    XCTAssertEqual(entry.device?.platform, "macOS")
    // a typed chat line is addressed to the agent — the in-app host acts on
    // ring entries marked `act`, so the chat outbox must carry the mark
    XCTAssertEqual(entry.mark?.act, true)
    XCTAssertEqual(entry.mark?.by, "chat")
    XCTAssertNil(entry.mark?.acknowledged)

    let day = TranscriptFeed.localDay(now)
    let ledger = TranscriptFeed.readDay(dir: dir, day: day)
    XCTAssertEqual(ledger.map(\.text), ["hello from the chat window"])

    let ring = try TranscriptFeed.read(dir: dir)
    XCTAssertEqual(ring.map(\.text), ["hello from the chat window"])
    XCTAssertEqual(ring.first?.sourceKind, "device")

    XCTAssertEqual(ChatHistory.load(dir: dir).map(\.text), ["hello from the chat window"])
  }

  func testComposerRefusesBlankAndBoundsTheRing() throws {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let device = ChatDevice.hostDevice(host: "demo.local")
    XCTAssertNil(ChatOutbox.appendUtterance(dir: dir, text: "   \n ", device: device))
    for i in 0..<(ChatOutbox.liveRingLimit + 5) {
      let now = Date(timeIntervalSince1970: 1_766_200_000 + Double(i))
      ChatOutbox.appendUtterance(dir: dir, text: "line \(i)", device: device, now: now)
    }
    let ring = try TranscriptFeed.read(dir: dir)
    XCTAssertEqual(ring.count, ChatOutbox.liveRingLimit)
    XCTAssertEqual(ring.last?.text, "line \(ChatOutbox.liveRingLimit + 4)")
  }

  func testDisplayNameIsYouForTheWearerAndTheAgentsOwnNameForReplies() {
    let host = ChatDevice.hostDevice(host: "demo.local")
    let wearer = TranscriptEntry(
      at: "2026-12-20T10:00:00.000Z", sourceId: "mac-demo", sourceKind: "device",
      device: host, startedAt: "2026-12-20T10:00:00.000Z", endedAt: "2026-12-20T10:00:00.000Z",
      speaker: nil, speakers: nil, text: "hi", mark: nil)
    XCTAssertEqual(ChatHistory.displayName(wearer, hostId: host.id), "You")
    let agent = TranscriptEntry(
      at: "2026-12-20T10:00:05.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-20T10:00:05.000Z", endedAt: "2026-12-20T10:00:05.000Z",
      speaker: "Skysuit", speakers: nil, text: "hello", mark: nil)
    XCTAssertEqual(ChatHistory.displayName(agent, hostId: host.id), "Skysuit")
  }

  private func firstTableView(in view: NSView?) -> NSTableView? {
    guard let view else { return nil }
    if let table = view as? NSTableView { return table }
    for sub in view.subviews {
      if let table = firstTableView(in: sub) { return table }
    }
    return nil
  }

  /// after an app restart the chat window's FIRST show measured every row
  /// before the window had been laid out — at the table column's default 132 pt width —
  /// so a long line came out wrapped for a ~104 pt column (5–10× too tall, text at the top
  /// of a mostly blank cell) and the window read "21 messages" while the bottom of the
  /// scroll showed only the last line. Rows must be measured at the width the window
  /// actually gives the table.
  func testFirstShowMeasuresRowsAtTheWindowWidthNotTheColumnDefault() throws {
    _ = NSApplication.shared
    let root = tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let dir = TranscriptController.transcriptDir(root: root)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let now = Date(timeIntervalSince1970: 1_766_200_000)
    let long = String(repeating: "workshop inventory ", count: 14)
      .trimmingCharacters(in: .whitespaces)
    let stamp = TranscriptFeed.isoStamp(now)
    let line = line([
      "at": stamp, "sourceId": "mic", "sourceKind": "microphone",
      "startedAt": stamp, "endedAt": stamp, "text": long,
    ])
    try (line + "\n").write(
      to: dir.appendingPathComponent("\(TranscriptFeed.localDay(now)).jsonl"),
      atomically: true, encoding: .utf8)

    let controller = ChatWindowController(root: root)
    controller.show()
    defer { NSApp.windows.first { $0.title == "Skysuit — Chat" }?.close() }
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))

    let window = try XCTUnwrap(NSApp.windows.first { $0.title == "Skysuit — Chat" })
    let table = try XCTUnwrap(firstTableView(in: window.contentView), "no chat table view")
    XCTAssertGreaterThan(table.frame.width, 400, "the table must be laid out at the window's width")
    let entry = TranscriptEntry(
      at: stamp, sourceId: "mic", sourceKind: "microphone",
      startedAt: stamp, endedAt: stamp, speaker: nil, speakers: nil, text: long, mark: nil)
    let row = ChatHistory.Row(
      entry: entry, name: "You", time: "", text: long,
      isAgent: false, isEcho: false, isEvent: false)
    let atWindow = ChatRowCellView.height(for: row, width: table.frame.width)
    let atColumnDefault = ChatRowCellView.height(for: row, width: 132)
    XCTAssertGreaterThan(atColumnDefault, atWindow + 40, "the probe text must discriminate the two widths")
    XCTAssertEqual(table.rect(ofRow: 0).height, atWindow, accuracy: 2)
  }
}
