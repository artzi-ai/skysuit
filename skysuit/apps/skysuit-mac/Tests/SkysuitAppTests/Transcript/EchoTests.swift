import Foundation
import XCTest
@testable import SkysuitApp

final class EchoTests: XCTestCase {
  private func mic(_ text: String, startedAt: String, echo: Bool = false, echoOf: String? = nil, interim: Bool = false) -> TranscriptEntry {
    TranscriptEntry(
      at: startedAt, sourceId: "mic", sourceKind: "microphone",
      startedAt: startedAt, endedAt: startedAt,
      speaker: nil, speakers: nil, text: text, mark: nil, interim: interim,
      echo: echo ? true : nil, echoOf: echoOf
    )
  }

  func testAnEchoEntryDecodesFromTheLiveFeed() throws {
    let json = """
    {"at":"2026-12-15T21:14:01.511Z","entries":[
      {"at":"2026-12-15T21:14:05.000Z","sourceId":"mic","sourceKind":"microphone",
       "startedAt":"2026-12-15T21:14:01.800Z","endedAt":"2026-12-15T21:14:05.600Z",
       "text":"Fast bridge test, hear this? Under a second now.","echo":true,
       "echoOf":"2026-12-15T21:14:01.436Z"}]}
    """
    let feed = try JSONDecoder().decode(LiveTranscriptFeed.self, from: Data(json.utf8))
    let entry = try XCTUnwrap(feed.entries.first)
    XCTAssertTrue(TranscriptFeed.isEcho(entry))
    XCTAssertEqual(entry.echoOf, "2026-12-15T21:14:01.436Z")
    XCTAssertFalse(TranscriptFeed.isMic(entry), "an echo is not the wearer's mic input")
    XCTAssertFalse(TranscriptFeed.willAct(entry))
    XCTAssertEqual(TranscriptFeed.rowLabel(entry), "echo · mic")
    XCTAssertTrue(TranscriptFeed.line(entry).hasPrefix("[ECH]"))
  }

  func testEchoRowsDoNotGetTheWearersMicWash() {
    let look = SkinLook(skin: nil)
    let wearer = mic("what a lovely day", startedAt: "2026-12-15T10:00:00.000Z")
    let echo = mic("Fast bridge test hear this under a second now", startedAt: "2026-12-15T10:00:05.000Z", echo: true, echoOf: "2026-12-15T10:00:04.000Z")
    XCTAssertTrue(TranscriptFeed.isMic(wearer))
    XCTAssertFalse(TranscriptFeed.isMic(echo))
    XCTAssertEqual(TranscriptLayout.rowFills(act: false, mic: TranscriptLayout.ownMic(wearer), look: look).count, 2)
    XCTAssertEqual(TranscriptLayout.rowFills(act: false, mic: TranscriptLayout.ownMic(echo), look: look).count, 1)
    XCTAssertFalse(TranscriptLayout.accented(echo))
  }

  func testEchoRowsAreNotShownAsMicInputInTheTranscript() {
    let now = TranscriptFeed.instant("2026-12-15T10:00:08.000Z")!
    let wearer = mic("hello there, can you hear me", startedAt: "2026-12-15T10:00:00.000Z")
    let echo = mic("Fast bridge test hear this under a second now", startedAt: "2026-12-15T10:00:01.000Z", echo: true, echoOf: "2026-12-15T10:00:00.000Z")
    let echoLive = mic("Fast bridge test hear this", startedAt: "2026-12-15T10:00:02.000Z", echo: true, interim: true)
    XCTAssertEqual(TranscriptLayout.shown([wearer, echo, echoLive], now: now).map { $0.text }, ["hello there, can you hear me"])
    XCTAssertTrue(TranscriptFeed.line(echo).hasPrefix("[ECH]"))
  }

  func testSpokenLogAppendsOneJsonLinePerSpokenLine() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-spoken-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    SpokenLog.append(text: "Fast bridge test — hear this? Under a second now.", voice: "en_US-ryan-high", durationMs: 2840, startedAt: "2026-12-15T21:14:01.436Z", root: root)
    SpokenLog.append(text: "   ", root: root)
    SpokenLog.append(text: "Glad you like it.", startedAt: "2026-12-15T21:13:23.314Z", root: root)
    let dir = TranscriptController.transcriptDir(root: root)
    let raw = try String(contentsOf: SpokenLog.path(dir: dir), encoding: .utf8)
    let lines = raw.split(separator: "\n").map(String.init)
    XCTAssertEqual(lines.count, 2, "an empty line writes nothing")
    let first = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
    XCTAssertEqual(first["at"] as? String, "2026-12-15T21:14:01.436Z")
    XCTAssertEqual(first["text"] as? String, "Fast bridge test — hear this? Under a second now.")
    XCTAssertEqual(first["voice"] as? String, "en_US-ryan-high")
    XCTAssertEqual(first["durationMs"] as? Int, 2840)
  }
}
