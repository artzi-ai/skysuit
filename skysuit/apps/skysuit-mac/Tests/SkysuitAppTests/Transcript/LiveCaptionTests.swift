import AppKit
import XCTest
@testable import SkysuitApp

final class LiveCaptionTests: XCTestCase {
  private func entry(
    _ text: String, startedAt: String, endedAt: String, interim: Bool = false,
    sourceKind: String = "microphone", sourceId: String = "mic", echo: Bool = false
  ) -> TranscriptEntry {
    TranscriptEntry(
      at: endedAt, sourceId: sourceId, sourceKind: sourceKind,
      startedAt: startedAt, endedAt: endedAt,
      speaker: nil, speakers: nil, text: text, mark: nil, interim: interim, echo: echo
    )
  }

  private func at(_ iso: String) -> Date { TranscriptFeed.instant(iso)! }

  func testTheLayerShowsTheNewestOpenInterimMicCaption() {
    let closed = entry(
      "what I said before", startedAt: "2026-12-16T10:00:00.000Z", endedAt: "2026-12-16T10:00:01.000Z")
    let interim = entry(
      "what I am say", startedAt: "2026-12-16T10:00:05.000Z", endedAt: "2026-12-16T10:00:06.000Z",
      interim: true)
    let now = at("2026-12-16T10:00:06.500Z")
    let shown = LiveCaptionPanel.captionEntry([closed, interim], now: now)
    XCTAssertEqual(shown?.text, "what I am say")
    XCTAssertEqual(shown?.interim, true)
  }

  func testAEchoOrAgentRowIsNeverTheLiveCaption() {
    let mic = entry(
      "my words", startedAt: "2026-12-16T10:00:00.000Z", endedAt: "2026-12-16T10:00:01.000Z")
    let echo = entry(
      "my own spoken line", startedAt: "2026-12-16T10:00:05.000Z", endedAt: "2026-12-16T10:00:06.000Z",
      interim: true, echo: true)
    let agent = entry(
      "Skysuit said this", startedAt: "2026-12-16T10:00:07.000Z", endedAt: "2026-12-16T10:00:08.000Z",
      sourceKind: "agent", sourceId: "agent")
    let system = entry(
      "a video", startedAt: "2026-12-16T10:00:09.000Z", endedAt: "2026-12-16T10:00:10.000Z",
      sourceKind: "system", sourceId: "system")
    let now = at("2026-12-16T10:00:10.500Z")
    XCTAssertEqual(LiveCaptionPanel.captionEntry([mic, echo, agent, system], now: now)?.text, "my words")
    let later = at("2026-12-16T10:00:11.500Z")
    XCTAssertNil(LiveCaptionPanel.captionEntry([mic, echo, agent, system], now: later))
  }

  func testTheClosedFinalStaysOnItsOwnClockThenTheLayerRests() {
    let final = entry(
      "a sentence I finished", startedAt: "2026-12-16T10:00:00.000Z", endedAt: "2026-12-16T10:00:01.000Z")
    XCTAssertEqual(
      LiveCaptionPanel.captionEntry([final], now: at("2026-12-16T10:00:10.999Z"))?.text,
      "a sentence I finished")
    XCTAssertNil(LiveCaptionPanel.captionEntry([final], now: at("2026-12-16T10:00:11.000Z")))
  }

  func testThePhoneMicsLiveCaptionShowsOnTheLayerWhileTheMacMicIsOff() {
    let phone = TranscriptEntry(
      at: "2026-12-18T08:11:40.000Z", sourceId: "ios-AAA", sourceKind: "device",
      device: TranscriptDevice(id: "ios-AAA", name: "iPhone 18 Pro", role: "companion", platform: "iOS"),
      startedAt: "2026-12-18T08:11:40.000Z", endedAt: "2026-12-18T08:11:41.000Z",
      speaker: nil, speakers: nil, text: "send real time speech to the computer", mark: nil,
      interim: true)
    let now = at("2026-12-18T08:11:41.500Z")
    XCTAssertEqual(LiveCaptionPanel.captionEntry([phone], now: now)?.text, "send real time speech to the computer")
    XCTAssertEqual(LiveCaptionPanel.captionEntry([phone], now: now)?.interim, true)
    XCTAssertEqual(TranscriptFeed.rowLabel(phone), "from iPhone 18 Pro")
    XCTAssertFalse(TranscriptFeed.otherSource(phone))
    let shown = TranscriptLayout.shown([phone], now: now)
    XCTAssertEqual(shown.map(\.text), ["send real time speech to the computer"])
  }

  func testPhoneLiveFeedReadsOnlyFreshInterims() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-phone-live-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fresh = TranscriptEntry(
      at: "2026-12-18T08:11:40.000Z", sourceId: "ios-AAA", sourceKind: "device",
      startedAt: "2026-12-18T08:11:40.000Z", endedAt: "2026-12-18T08:11:41.000Z",
      speaker: nil, speakers: nil, text: "live words", mark: nil, interim: true)
    let closed = TranscriptEntry(
      at: "2026-12-18T08:11:30.000Z", sourceId: "ios-AAA", sourceKind: "device",
      startedAt: "2026-12-18T08:11:30.000Z", endedAt: "2026-12-18T08:11:31.000Z",
      speaker: nil, speakers: nil, text: "a final", mark: nil)
    let feed = LiveTranscriptFeed(at: "2026-12-18T08:11:41.000Z", entries: [closed, fresh])
    try JSONEncoder().encode(feed).write(to: PhoneLiveFeed.path(in: dir))
    XCTAssertEqual(PhoneLiveFeed.read(dir: dir, now: at("2026-12-18T08:11:50.000Z")).map(\.text), ["live words"])
    XCTAssertEqual(PhoneLiveFeed.read(dir: dir, now: at("2026-12-18T08:11:55.000Z")).count, 0)
    XCTAssertEqual(PhoneLiveFeed.read(dir: dir.appendingPathComponent("nope"), now: at("2026-12-18T08:11:41.000Z")).count, 0)
  }

  func testTheHeightFollowsTheWrappedWords() {
    XCTAssertEqual(LiveCaptionPanel.height(for: ""), LiveCaptionPanel.idleHeight)
    let one = LiveCaptionPanel.height(for: "short words")
    XCTAssertEqual(
      one,
      LiveCaptionPanel.padding + LiveCaptionPanel.headerHeight + LiveCaptionPanel.headerGap
        + TranscriptLayout.captionLineHeight + LiveCaptionPanel.padding)
    let many = LiveCaptionPanel.height(
      for: String(repeating: "word ", count: 80))
    XCTAssertGreaterThan(many, one)
    XCTAssertEqual(
      LiveCaptionPanel.captionLines("short words"), 1)
    XCTAssertGreaterThan(LiveCaptionPanel.captionLines(String(repeating: "word ", count: 80)), 1)
  }

  func testTheLayerAnchorRoundTripsInItsOwnFile() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-live-caption-\(UUID().uuidString)", isDirectory: true)
    let dir = AgentStatusFile.dataDir(root: root)
    let a = PanelAnchor(x: 120, top: 300)
    PanelAnchor.write(a, dir: dir, fileName: LiveCaptionPanel.anchorFileName)
    XCTAssertEqual(PanelAnchor.read(dir: dir, fileName: LiveCaptionPanel.anchorFileName), a)
    XCTAssertNil(PanelAnchor.read(dir: dir, fileName: "audio-layer.json"))
  }

  private func renderView(_ view: NSView) -> NSBitmapImageRep? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
  }

  private func inkedPixels(_ rep: NSBitmapImageRep) -> Int {
    var count = 0
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        if let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.02 { count += 1 }
      }
    }
    return count
  }

  func testTheLayerDrawsTheLiveCardAndTheRestingStrip() throws {
    let look = SkinLook(skin: nil)
    let caption = "hello there, this is my live message"
    let live = LiveCaptionView(
      frame: NSRect(x: 0, y: 0, width: LiveCaptionPanel.width, height: LiveCaptionPanel.height(for: caption)))
    live.look = look
    live.caption = caption
    live.live = true
    live.muted = false
    let liveRep = try XCTUnwrap(renderView(live))
    XCTAssertGreaterThan(inkedPixels(liveRep), 0)

    let rest = LiveCaptionView(
      frame: NSRect(x: 0, y: 0, width: LiveCaptionPanel.width, height: LiveCaptionPanel.height(for: "")))
    rest.look = look
    rest.caption = ""
    rest.live = false
    rest.muted = true
    let restRep = try XCTUnwrap(renderView(rest))
    XCTAssertGreaterThan(inkedPixels(restRep), 0)
    XCTAssertGreaterThan(inkedPixels(liveRep), inkedPixels(restRep))
  }
}
