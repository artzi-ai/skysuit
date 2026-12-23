import AppKit
import XCTest
@testable import SkysuitApp

final class TextOnlySayTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = URL(fileURLWithPath: "/tmp/sw-textonly-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

  private let agent = SkinManifest(
    id: "skysuit", name: "Skysuit", version: "0.0.1", description: nil,
    palette: ["ink": "#ffffff"], states: nil, actions: nil, behaviours: nil, voice: nil
  )

  func testSayTextOnlyPutsTheRowOnScreenWithoutSpeaking() throws {
    let root = tempRoot()
    let skin = agent
    let server = WireServer(root: root, agentSkin: { skin })
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let resp = request(c, ["id": "1", "method": "say", "params": ["text": "pulled up, not said", "speak": false]])
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")
    let r = (resp["result"] as? [String: Any]) ?? [:]
    XCTAssertEqual(r["spoken"] as? Bool, false)
    XCTAssertEqual(r["said"] as? String, "pulled up, not said")
    XCTAssertNotNil(r["id"] as? String)

    let rows = AgentChatFeed.read(dir: root.appendingPathComponent("data/transcript"))
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].text, "pulled up, not said")
    XCTAssertTrue(TranscriptFeed.isTextOnly(rows[0]))
    XCTAssertEqual(rows[0].sourceKind, "agent")
    XCTAssertEqual(rows[0].endedAt, rows[0].startedAt, "closed at once — nothing is playing")
  }

  func testSayTextOnlyNeedsTheAgentOn() throws {
    let root = tempRoot()
    let server = WireServer(root: root)
    server.start()
    defer { server.stop() }
    let c = connectClient(server.socketPath.path)
    XCTAssertGreaterThan(c, 0)
    defer { close(c) }

    let resp = request(c, ["id": "1", "method": "say", "params": ["text": "no agent", "speak": false]])
    XCTAssertEqual(resp["ok"] as? Bool, false, "\(resp)")
    XCTAssertTrue((resp["error"] as? String ?? "").contains("speak:false"), "\(resp)")
  }

  func testTheQueueHoldsWhileTheWearersMicInterimIsOpen() {
    let now = TranscriptFeed.instant("2026-12-15T21:40:00.000Z")!
    let open = """
    {"at":"2026-12-15T21:39:59.000Z","entries":[{"at":"2026-12-15T21:39:58.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T21:39:57.000Z","endedAt":"2026-12-15T21:39:58.000Z","text":"and then","interim":true}]}
    """
    XCTAssertTrue(WireServer.micSpeaking(feed: open.data(using: .utf8), now: now))

    let closed = """
    {"at":"2026-12-15T21:39:59.000Z","entries":[{"at":"2026-12-15T21:39:58.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T21:39:57.000Z","endedAt":"2026-12-15T21:39:59.000Z","text":"and then there"}]}
    """
    XCTAssertFalse(WireServer.micSpeaking(feed: closed.data(using: .utf8), now: now))

    let stale = open.replacingOccurrences(of: "2026-12-15T21:39:59.000Z", with: "2026-12-15T21:39:30.000Z")
    XCTAssertFalse(WireServer.micSpeaking(feed: stale.data(using: .utf8), now: now))

    XCTAssertFalse(WireServer.micSpeaking(feed: open.replacingOccurrences(of: "microphone", with: "system").data(using: .utf8), now: now))
    XCTAssertFalse(WireServer.micSpeaking(feed: nil, now: now))
  }

  func testAnEchoInterimNeverHoldsTheQueue() {
    let now = TranscriptFeed.instant("2026-12-15T21:38:00.000Z")!
    let spoken = [(at: "2026-12-15T21:37:32.803Z", text: "Queue test one — before two.")]
    let echo = """
    {"at":"2026-12-15T21:37:45.000Z","entries":[{"at":"2026-12-15T21:37:30.641Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T21:37:30.641Z","endedAt":"2026-12-15T21:37:44.000Z","text":"Q test one before two","interim":true}]}
    """
    XCTAssertTrue(WireServer.interimIsEcho(
      text: "Q test one before two", startedAt: "2026-12-15T21:37:30.641Z",
      endedAt: "2026-12-15T21:37:44.000Z", spoken: spoken
    ))
    XCTAssertFalse(WireServer.micSpeaking(feed: echo.data(using: .utf8), now: now, spoken: spoken))

    let wearer = """
    {"at":"2026-12-15T21:37:55.000Z","entries":[{"at":"2026-12-15T21:37:53.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T21:37:53.000Z","endedAt":"2026-12-15T21:37:54.000Z","text":"you should hold that until I finish speaking","interim":true}]}
    """
    XCTAssertTrue(WireServer.micSpeaking(feed: wearer.data(using: .utf8), now: now, spoken: spoken))
  }

  func testATextOnlyRowIsDrawnDifferentlyAndFlagged() {
    let look = SkinLook(skin: nil)
    let spoken = TranscriptEntry(
      at: "2026-12-15T21:40:00.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T21:40:00.000Z", endedAt: "2026-12-15T21:40:00.000Z",
      speaker: "Skysuit", speakers: nil, text: "said out loud", mark: nil, interim: nil
    )
    let shown = TranscriptEntry(
      at: "2026-12-15T21:40:01.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T21:40:01.000Z", endedAt: "2026-12-15T21:40:01.000Z",
      speaker: "Skysuit", speakers: nil, text: "shown, not said", mark: nil, interim: nil,
      textOnly: true
    )
    XCTAssertFalse(TranscriptFeed.isTextOnly(spoken))
    XCTAssertTrue(TranscriptFeed.isTextOnly(shown))
    XCTAssertTrue(TranscriptFeed.isAgent(shown), "a text-only row is still Skysuit's row")
    XCTAssertFalse(TranscriptFeed.otherSource(shown), "never read as another audio source")
    XCTAssertFalse(TranscriptFeed.isMic(shown))

    let spokenFills = TranscriptLayout.rowFills(
      act: TranscriptLayout.accented(spoken), other: TranscriptLayout.otherSource(spoken),
      mic: TranscriptLayout.ownMic(spoken), textOnly: TranscriptLayout.textOnly(spoken), look: look
    )
    let shownFills = TranscriptLayout.rowFills(
      act: TranscriptLayout.accented(shown), other: TranscriptLayout.otherSource(shown),
      mic: TranscriptLayout.ownMic(shown), textOnly: TranscriptLayout.textOnly(shown), look: look
    )
    XCTAssertEqual(spokenFills.count, 1)
    XCTAssertEqual(shownFills.count, 2, "text-only row gets its own wash")
    XCTAssertEqual(shownFills[0].alphaComponent, look.surface.alphaComponent, accuracy: 0.001)
    XCTAssertTrue(TranscriptFeed.line(shown).contains("[TXT]"), TranscriptFeed.line(shown))
    XCTAssertFalse(TranscriptFeed.line(spoken).contains("[TXT]"))
  }

  func testTheQueueWaitsForAQuietGapAfterTheWearersVoice() {
    let now = TranscriptFeed.instant("2026-12-16T11:44:20.000Z")!
    XCTAssertFalse(WireServer.wearerSpeaking(now: now, lastVoiceAt: nil, level: 0.02, feedSpeaking: false))
    // THE LEVEL IS NOT THE WEARER (2026-12-24): a room video through the speakers
    // holds the mic level high without the wearer saying a word — a level-only gate
    // held every say and cut every line mid-word until the voiceprint took over.
    XCTAssertFalse(WireServer.wearerSpeaking(now: now, lastVoiceAt: nil, level: 0.6, feedSpeaking: false))
    XCTAssertTrue(WireServer.wearerSpeaking(now: now, lastVoiceAt: nil, level: 0, feedSpeaking: true))
    let paused = TranscriptFeed.instant("2026-12-16T11:44:18.700Z")!
    XCTAssertTrue(WireServer.wearerSpeaking(now: now, lastVoiceAt: paused, level: 0.02, feedSpeaking: false))
    let longAgo = TranscriptFeed.instant("2026-12-16T11:44:15.000Z")!
    XCTAssertFalse(WireServer.wearerSpeaking(now: now, lastVoiceAt: longAgo, level: 0.02, feedSpeaking: false))
    XCTAssertEqual(WireServer.holdQuiet, 3.0)
    XCTAssertEqual(WireServer.wearerVoiceLevel, 0.45)
    XCTAssertFalse(WireServer.wearerSpeaking(now: now, lastVoiceAt: nil, level: 0.31, feedSpeaking: false))
  }

  func testANonWearerInterimIsRoomAudioNotABargeIn() {
    let feed = """
    {"at":"2026-12-24T13:09:00.000Z","entries":[
      {"at":"2026-12-24T13:08:58.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-24T13:08:56.000Z","endedAt":"2026-12-24T13:08:58.000Z","text":"a video playing through the speakers","interim":true,"voiceprint":{"match":false,"score":-0.3}}
    ]}
    """
    let now = TranscriptFeed.instant("2026-12-24T13:09:00.000Z")!
    XCTAssertNil(WireServer.openMicInterimText(feed: feed.data(using: .utf8), now: now))
    let wearer = """
    {"at":"2026-12-24T13:09:00.000Z","entries":[
      {"at":"2026-12-24T13:08:58.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-24T13:08:56.000Z","endedAt":"2026-12-24T13:08:58.000Z","text":"okay wait a second","interim":true,"voiceprint":{"match":true,"score":0.22}}
    ]}
    """
    XCTAssertEqual(
      WireServer.openMicInterimText(feed: wearer.data(using: .utf8), now: now), "okay wait a second")
  }

  func testFeedVoiceAtReadsTheNewestWearerMicRow() {
    let feed = """
    {"at":"2026-12-16T11:44:30.000Z","entries":[
      {"at":"2026-12-16T11:44:18.523Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-16T11:44:15.952Z","endedAt":"2026-12-16T11:44:17.032Z","text":"Okay.","voiceprint":{"match":true,"score":0.4}},
      {"at":"2026-12-16T11:44:21.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-16T11:44:19.000Z","endedAt":"2026-12-16T11:44:20.500Z","text":"my own line back","echo":true,"echoOf":"2026-12-16T11:44:15.000Z"},
      {"at":"2026-12-16T11:44:25.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-16T11:44:23.000Z","endedAt":"2026-12-16T11:44:24.000Z","text":"a video playing","voiceprint":{"match":false,"score":0.01}}
    ]}
    """
    let at = WireServer.micFeedVoiceAt(feed: feed.data(using: .utf8))
    XCTAssertEqual(at, TranscriptFeed.instant("2026-12-16T11:44:17.032Z"))
    XCTAssertNil(WireServer.micFeedVoiceAt(feed: nil))
  }

  func testAnInterimRepeatingThePlayingLineIsNeverABargeIn() {
    let playing = "Nice — good, Ava. The timings, the chat and the avatar should stay wherever you drop them now."
    XCTAssertTrue(WireServer.interimRepeatsPlaying(text: "good Ava", playing: playing))
    XCTAssertTrue(WireServer.interimRepeatsPlaying(text: "the chat", playing: playing))
    XCTAssertFalse(WireServer.interimRepeatsPlaying(text: "Okay, and the, um,", playing: playing))
    XCTAssertFalse(WireServer.interimRepeatsPlaying(text: "It needs to stop interrupting me if I'm speaking.", playing: playing))

    let open = """
    {"at":"2026-12-16T11:44:20.000Z","entries":[{"at":"2026-12-16T11:44:18.702Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-16T11:44:18.702Z","endedAt":"2026-12-16T11:44:20.000Z","text":"Okay, and the, um,","interim":true}]}
    """
    let now = TranscriptFeed.instant("2026-12-16T11:44:20.000Z")!
    XCTAssertEqual(WireServer.openMicInterimText(feed: open.data(using: .utf8), now: now), "Okay, and the, um,")
    XCTAssertNil(WireServer.openMicInterimText(feed: nil, now: now))
  }

  func testThePhonesLiveCaptionIsTheWearersVoiceToo() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-wire-phone-voice-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let phone = TranscriptEntry(
      at: "2026-12-18T08:26:50.000Z", sourceId: "ios-46e2b309", sourceKind: "device",
      startedAt: "2026-12-18T08:26:50.000Z", endedAt: "2026-12-18T08:26:53.000Z",
      speaker: nil, speakers: nil, text: "well, you will speak while I'm speaking",
      mark: nil, interim: true)
    try JSONEncoder().encode(LiveTranscriptFeed(at: "2026-12-18T08:26:53.000Z", entries: [phone]))
      .write(to: PhoneLiveFeed.path(in: dir))
    let now = TranscriptFeed.instant("2026-12-18T08:26:53.500Z")!
    let voice = WireServer.phoneLiveVoice(entries: PhoneLiveFeed.read(dir: dir, now: now))
    XCTAssertEqual(voice?.text, "well, you will speak while I'm speaking")
    XCTAssertEqual(voice?.endedAt, TranscriptFeed.instant("2026-12-18T08:26:53.000Z"))
    XCTAssertTrue(
      WireServer.wearerSpeaking(now: now, lastVoiceAt: nil, level: 0.02, feedSpeaking: voice != nil))
    XCTAssertFalse(
      WireServer.interimRepeatsPlaying(
        text: voice!.text, playing: "Go ahead Ava, I'm ready for those two things."))
    let later = TranscriptFeed.instant("2026-12-18T08:27:10.000Z")!
    XCTAssertNil(WireServer.phoneLiveVoice(entries: PhoneLiveFeed.read(dir: dir, now: later)))
    XCTAssertNil(WireServer.phoneLiveVoice(entries: []))
  }

  func testThePhonesEchoInterimIsNotTheWearersVoice() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-wire-phone-echo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let line =
      "Done, Ava — there is a gear button at the top right of the iPhone app that opens Settings, with the Mac address and the list of skins."
    let phone = TranscriptEntry(
      at: "2026-12-18T08:44:51.000Z", sourceId: "ios-46e2b309", sourceKind: "device",
      startedAt: "2026-12-18T08:44:51.000Z", endedAt: "2026-12-18T08:44:54.000Z",
      speaker: nil, speakers: nil,
      text: "I'm done there is a gear button at the top right of the iPhone app",
      mark: nil, interim: true)
    try JSONEncoder().encode(LiveTranscriptFeed(at: "2026-12-18T08:44:54.000Z", entries: [phone]))
      .write(to: PhoneLiveFeed.path(in: dir))
    let spoken: [(at: String, text: String)] = [("2026-12-18T08:44:49.000Z", line)]
    let now = TranscriptFeed.instant("2026-12-18T08:44:54.500Z")!
    let entries = PhoneLiveFeed.read(dir: dir, now: now)
    XCTAssertNil(WireServer.phoneLiveVoice(entries: entries, spoken: spoken))
    XCTAssertNil(WireServer.phoneLiveVoice(entries: entries, spoken: spoken, playing: line))
    XCTAssertEqual(
      WireServer.phoneLiveVoice(entries: entries)?.text,
      "I'm done there is a gear button at the top right of the iPhone app")
  }
}
