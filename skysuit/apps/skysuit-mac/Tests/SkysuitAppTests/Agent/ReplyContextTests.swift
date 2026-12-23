import AppKit
import XCTest
@testable import SkysuitApp

final class ReplyContextTests: XCTestCase {
  private func mic(
    at: String, start: String, end: String, text: String, echo: Bool = false
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: at, sourceId: "mic", sourceKind: "microphone",
      startedAt: start, endedAt: end, speaker: nil, speakers: nil,
      text: text, mark: nil, echo: echo ? true : nil
    )
  }

  private func deviceAsk(
    at: String, text: String, sourceId: String = "ios-46e2b309", interim: Bool = false
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: at, sourceId: sourceId, sourceKind: "device",
      device: TranscriptDevice(id: sourceId, name: "iPhone", role: nil, platform: nil),
      startedAt: at, endedAt: at, speaker: nil, speakers: nil,
      text: text, mark: nil, interim: interim ? true : nil
    )
  }

  private func reply(
    at: String, text: String, askAt: String? = nil, askAts: [String]? = nil,
    textOnly: Bool? = nil
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: at, sourceId: "skysuit", sourceKind: "agent",
      startedAt: at, endedAt: at, speaker: "Skysuit", speakers: nil,
      text: text, mark: nil, interim: nil, textOnly: textOnly, askAt: askAt, askAts: askAts
    )
  }

  func testAskAtResolvesTheMicRowByEndedAtOrAt() {
    let ended = mic(
      at: "2026-12-15T22:13:54.063Z", start: "2026-12-15T22:13:31.699Z",
      end: "2026-12-15T22:13:46.699Z", text: "one run for the queue")
    let landed = mic(
      at: "2026-12-15T21:52:58.470Z", start: "2026-12-15T21:52:44.592Z",
      end: "2026-12-15T21:52:55.092Z", text: "the ring is still too gentle")
    let a = reply(at: "2026-12-15T22:20:00.000Z", text: "answer", askAt: "2026-12-15T22:13:46.699Z")
    let b = reply(at: "2026-12-15T22:20:01.000Z", text: "answer", askAt: "2026-12-15T21:52:58.470Z")
    let gotA = TranscriptFeed.askedMessages(a, in: [ended, landed, a, b])
    XCTAssertEqual(gotA.map { TranscriptFeed.messageId($0) }, [TranscriptFeed.messageId(ended)])
    let gotB = TranscriptFeed.askedMessages(b, in: [ended, landed, a, b])
    XCTAssertEqual(gotB.map { TranscriptFeed.messageId($0) }, [TranscriptFeed.messageId(landed)])
  }

  func testAskAtsResolvesAListOfOriginalMessagesInOrder() {
    let first = mic(
      at: "2026-12-15T21:59:15.940Z", start: "2026-12-15T21:58:50.863Z",
      end: "2026-12-15T21:59:05.803Z", text: "to the left of it show the original message")
    let second = mic(
      at: "2026-12-15T21:59:27.505Z", start: "2026-12-15T21:59:05.863Z",
      end: "2026-12-15T21:59:20.863Z", text: "message or a list of messages")
    let r = reply(
      at: "2026-12-15T22:20:26.000Z", text: "done",
      askAt: first.endedAt,
      askAts: [first.endedAt, second.endedAt, first.at]
    )
    let got = TranscriptFeed.askedMessages(r, in: [first, second, r])
    XCTAssertEqual(
      got.map { TranscriptFeed.messageId($0) },
      [TranscriptFeed.messageId(first), TranscriptFeed.messageId(second)])
  }

  func testAsksSearchTheDayFileHistoryAndSkipEchoes() {
    let ask = mic(
      at: "2026-12-15T21:59:15.940Z", start: "2026-12-15T21:58:50.863Z",
      end: "2026-12-15T21:59:05.803Z", text: "the original message")
    let echo = mic(
      at: "2026-12-15T22:00:00.000Z", start: "2026-12-15T21:59:50.000Z",
      end: "2026-12-15T21:59:58.000Z", text: "my own voice", echo: true)
    let r = reply(at: "2026-12-15T22:15:00.000Z", text: "the reply", askAt: "2026-12-15T21:59:05.803Z")
    let got = TranscriptFeed.askedMessages(r, in: [echo, r], history: [ask, echo])
    XCTAssertEqual(got.map { TranscriptFeed.messageId($0) }, [TranscriptFeed.messageId(ask)])
    let echoOnly = TranscriptFeed.askedMessages(r, in: [echo, r], history: [echo])
    XCTAssertTrue(echoOnly.isEmpty, "an echo row is never the original message")
  }

  func testAskAtOnTheLastRowOfASpokenThoughtWalksBackOverTheContiguousRows() {
    let r1 = mic(
      at: "2026-12-15T21:59:15.940Z", start: "2026-12-15T21:58:50.863Z",
      end: "2026-12-15T21:59:05.803Z", text: "Okay for the third time when you respond to something")
    let r2 = mic(
      at: "2026-12-15T21:59:27.505Z", start: "2026-12-15T21:59:05.863Z",
      end: "2026-12-15T21:59:20.863Z", text: "to show the original message that caused it")
    let r3 = mic(
      at: "2026-12-15T21:59:44.129Z", start: "2026-12-15T21:59:20.863Z",
      end: "2026-12-15T21:59:35.683Z", text: "of messages that cause it")
    let r4 = mic(
      at: "2026-12-15T21:59:51.217Z", start: "2026-12-15T21:59:35.863Z",
      end: "2026-12-15T21:59:46.813Z", text: "that probably ticked it")
    let earlier = mic(
      at: "2026-12-15T21:58:51.000Z", start: "2026-12-15T21:58:33.613Z",
      end: "2026-12-15T21:58:48.043Z", text: "an earlier separate thought")
    let r = reply(at: "2026-12-15T22:20:00.000Z", text: "done", askAt: "2026-12-15T21:59:46.813Z")
    let got = TranscriptFeed.askedMessages(r, in: [earlier, r1, r2, r3, r4, r])
    XCTAssertEqual(
      got.map { TranscriptFeed.messageId($0) },
      [r1, r2, r3, r4].map { TranscriptFeed.messageId($0) },
      "walks back the whole spoken thought, stopping at the 2.8 s pause before it")
    let answer = reply(at: "2026-12-15T21:59:05.810Z", text: "answered in between")
    let stopped = TranscriptFeed.askedMessages(r, in: [r1, answer, r2, r3, r4, r])
    XCTAssertEqual(
      stopped.map { TranscriptFeed.messageId($0) },
      [r2, r3, r4].map { TranscriptFeed.messageId($0) })
  }

  func testFallbackPicksNewestWearerUtteranceBeforeTheReply() {
    let old = mic(
      at: "2026-12-15T21:00:00.000Z", start: "2026-12-15T20:59:50.000Z",
      end: "2026-12-15T20:59:55.000Z", text: "early")
    let recent = mic(
      at: "2026-12-15T21:50:00.000Z", start: "2026-12-15T21:49:45.000Z",
      end: "2026-12-15T21:49:52.000Z", text: "how long")
    let echo = mic(
      at: "2026-12-15T21:50:10.000Z", start: "2026-12-15T21:50:05.000Z",
      end: "2026-12-15T21:50:09.000Z", text: "my own voice", echo: true)
    let r = reply(at: "2026-12-15T21:50:22.000Z", text: "eight seconds")
    let got = TranscriptFeed.askedMessages(r, in: [old, recent, echo, r])
    XCTAssertEqual(got.map { TranscriptFeed.messageId($0) }, [TranscriptFeed.messageId(recent)])
  }

  func testUnstampedReplyNeverReachesBackPastTheFallbackWindow() {
    let stale = mic(
      at: "2026-12-17T10:42:35.953Z", start: "2026-12-17T10:42:30.046Z",
      end: "2026-12-17T10:42:33.376Z", text: "Exactly! It's gonna be a fucking bitch!")
    let r = reply(at: "2026-12-17T10:53:42.015Z", text: "Hello Tal")
    XCTAssertTrue(TranscriptFeed.askedMessages(r, in: [stale, r]).isEmpty)
    XCTAssertNil(TranscriptFeed.turnLabel(r, in: [stale, r]))
  }

  func testDeviceAskResolvesInsteadOfFallingBackToAStaleMicRow() {
    let stale = mic(
      at: "2026-12-18T08:23:43.859Z", start: "2026-12-18T08:23:39.737Z",
      end: "2026-12-18T08:23:42.287Z", text: "Okay, is that in now? I'm just testing.")
    let phone = deviceAsk(at: "2026-12-18T08:33:08.233Z", text: "I do Ava")
    let r = reply(
      at: "2026-12-18T08:33:13.029Z", text: "Yeah, Ava — I'm right here with you.",
      askAt: phone.at)
    let got = TranscriptFeed.askedMessages(r, in: [stale, phone, r])
    XCTAssertEqual(
      got.map { TranscriptFeed.messageId($0) }, [TranscriptFeed.messageId(phone)],
      "the iPhone row the reply names — not the 10-minute-old Mac-mic line")
    XCTAssertEqual(TranscriptFeed.turnLabel(r, in: [stale, phone, r]), "took 4.8s")
  }

  func testFallbackAndInterimRulesCoverDeviceRows() {
    let interim = deviceAsk(at: "2026-12-18T08:33:00.000Z", text: "I do", interim: true)
    let phone = deviceAsk(at: "2026-12-18T08:33:08.233Z", text: "I do Ava")
    let r = reply(at: "2026-12-18T08:33:13.029Z", text: "right here")
    let got = TranscriptFeed.askedMessages(r, in: [interim, phone, r])
    XCTAssertEqual(got.map { TranscriptFeed.messageId($0) }, [TranscriptFeed.messageId(phone)])
    let onlyInterim = TranscriptFeed.askedMessages(r, in: [interim, r])
    XCTAssertTrue(onlyInterim.isEmpty, "a live phone caption is an interim, never an ask")
  }

  func testOnlyClosedAgentRepliesCarryAskedMessages() {
    let m = mic(
      at: "2026-12-15T21:59:15.940Z", start: "2026-12-15T21:58:50.863Z",
      end: "2026-12-15T21:59:05.803Z", text: "hi")
    XCTAssertTrue(TranscriptFeed.askedMessages(m, in: [m]).isEmpty)
    let live = TranscriptEntry(
      at: "2026-12-15T22:20:00.000Z", sourceId: "skysuit", sourceKind: "agent",
      startedAt: "2026-12-15T22:20:00.000Z", endedAt: "2026-12-15T22:20:00.000Z",
      speaker: "Skysuit", speakers: nil, text: "typing…", mark: nil, interim: true,
      askAt: "2026-12-15T21:59:05.803Z"
    )
    XCTAssertTrue(TranscriptFeed.askedMessages(live, in: [m, live]).isEmpty)
  }

  func testContextCardHangsLeftOfTheReplyAtTheSameHeight() {
    let m = mic(
      at: "2026-12-15T21:59:15.940Z", start: "2026-12-15T21:58:50.863Z",
      end: "2026-12-15T21:59:05.803Z", text: "the original message")
    let r = reply(at: "2026-12-15T22:20:00.000Z", text: "the reply", askAt: "2026-12-15T21:59:05.803Z")
    let width = TranscriptLayout.width
    let entries = [m, r]
    let offsets = TranscriptLayout.rowOffsets(entries, width: width)
    let height = TranscriptLayout.rowHeight(r, width: width)
    let total = TranscriptLayout.height(for: entries, width: width)
    let extra = TranscriptLayout.leftContextOffset(for: entries)
    XCTAssertEqual(extra, TranscriptLayout.contextWidth + TranscriptLayout.contextGap)
    let replyRow = NSRect(x: extra, y: total - offsets[1] - height, width: width, height: height)
    let card = TranscriptLayout.contextCardRect(for: replyRow)
    XCTAssertEqual(card.minY, replyRow.minY)
    XCTAssertEqual(card.maxY, replyRow.maxY)
    XCTAssertEqual(card.maxX + TranscriptLayout.contextGap, replyRow.minX)
    XCTAssertEqual(TranscriptLayout.leftContextOffset(for: [m], history: [m]), 0)
  }

  func testShortReplyRowGrowsToFitTheCardSoTheMessageHasText() {
    let longAsk = mic(
      at: "2026-12-15T22:02:34.000Z", start: "2026-12-15T22:02:00.000Z",
      end: "2026-12-15T22:02:18.283Z",
      text: "I love test. I think you need to give it like a phrase a few words before a few words after and because otherwise it's just popping up as a single word")
    let r = reply(
      at: "2026-12-15T22:20:20.936Z", text: "Pineapple.", askAt: "2026-12-15T22:02:18.283Z")
    let entries = [longAsk, r]
    let contexts = TranscriptLayout.contexts(for: entries)
    XCTAssertEqual(contexts[TranscriptLayout.entryKey(r)]?.count, 1)
    let ownHeight = TranscriptLayout.rowHeight(r, width: TranscriptLayout.width)
    let cardHeight = TranscriptLayout.contextCardHeight([longAsk])
    XCTAssertGreaterThan(cardHeight, ownHeight, "a one-line reply row leaves no room for the old card")
    XCTAssertEqual(
      TranscriptLayout.rowHeight(r, width: TranscriptLayout.width, context: [longAsk]),
      max(ownHeight, cardHeight))
    let offsets = TranscriptLayout.rowOffsets(entries, width: TranscriptLayout.width, contexts: contexts)
    let total = TranscriptLayout.height(for: entries, width: TranscriptLayout.width, contexts: contexts)
    let rowH = TranscriptLayout.rowHeight(
      r, width: TranscriptLayout.width, context: contexts[TranscriptLayout.entryKey(r)] ?? [])
    let row = NSRect(
      x: TranscriptLayout.leftContextOffset(for: entries), y: total - offsets[1] - rowH,
      width: TranscriptLayout.width, height: rowH)
    let card = TranscriptLayout.contextCardRect(for: row)
    XCTAssertGreaterThanOrEqual(card.height + 0.5, cardHeight)
    XCTAssertEqual(card.height, rowH)
  }

  func testWireSayCarriesAskAtsAndItSurvivesFinish() throws {
    let root = URL(fileURLWithPath: "/tmp/sw-replyctx-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let skin = SkinManifest(
      id: "skysuit", name: "Skysuit", version: "0.0.1", description: nil,
      palette: ["ink": "#ffffff"], states: nil, actions: nil, behaviours: nil, voice: nil
    )
    let server = WireServer(root: root, agentSkin: { skin })
    server.start()
    defer { server.stop() }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let sunPathSize = MemoryLayout.size(ofValue: addr.sun_path)
    _ = withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
      ptr.withMemoryRebound(to: CChar.self, capacity: sunPathSize) { dst in
        strcpy(dst, server.socketPath.path)
      }
    }
    let ok = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    XCTAssertEqual(ok, 0)
    defer { close(fd) }
    let asks = ["2026-12-15T21:59:05.803Z", "2026-12-15T21:59:20.863Z"]
    let payload: [String: Any] = [
      "id": "1", "method": "say",
      "params": ["text": "done", "speak": false, "askAts": asks],
    ]
    var line = try JSONSerialization.data(withJSONObject: payload)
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
      if buffer.contains(10) { break }
    }
    let resp = (try JSONSerialization.jsonObject(with: buffer.prefix(while: { $0 != 10 })) as? [String: Any]) ?? [:]
    XCTAssertEqual(resp["ok"] as? Bool, true, "\(resp)")

    let dir = root.appendingPathComponent("data/transcript")
    let rows = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].askAt, asks[0])
    XCTAssertEqual(rows[0].askAts, asks)
    AgentChatFeed.finish(
      dir: dir, startedAt: rows[0].startedAt, sourceId: rows[0].sourceId,
      endedAt: "2026-12-15T22:21:00.000Z"
    )
    let after = AgentChatFeed.read(dir: dir)
    XCTAssertEqual(after[0].askAts, asks)
  }
}
