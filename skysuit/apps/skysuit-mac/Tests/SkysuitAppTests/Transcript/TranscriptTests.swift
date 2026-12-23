import AppKit
import XCTest
@testable import SkysuitApp

final class TranscriptTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-transcript-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func writeFeed(_ json: String, to dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try json.write(to: TranscriptFeed.path(in: dir), atomically: true, encoding: .utf8)
  }

  private let sampleFeed = """
  {
    "at": "2026-12-15T10:05:00.000Z",
    "entries": [
      {"at":"2026-12-15T10:00:00.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T09:59:58.000Z","endedAt":"2026-12-15T10:00:00.000Z","text":"Skysuit, draw a box around the button","mark":{"act":true,"by":"name","reason":"heard \\"Skysuit\\"","at":"2026-12-15T10:00:00.000Z"}},
      {"at":"2026-12-15T10:00:05.000Z","sourceId":"sys","sourceKind":"system","startedAt":"2026-12-15T10:00:03.000Z","endedAt":"2026-12-15T10:00:05.000Z","speaker":"Ava","speakers":["Ava"],"text":"what a lovely day"}
    ]
  }
  """

  func testReadsTheLiveFeedShapeAndItsMarks() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    try writeFeed(sampleFeed, to: dir)
    let entries = try TranscriptFeed.read(dir: dir)
    XCTAssertEqual(entries.count, 2)
    XCTAssertEqual(TranscriptFeed.speakerLabel(entries[0]), "mic")
    XCTAssertEqual(TranscriptFeed.speakerLabel(entries[1]), "Ava")
    XCTAssertTrue(TranscriptFeed.willAct(entries[0]))
    XCTAssertFalse(TranscriptFeed.willAct(entries[1]))
    XCTAssertEqual(entries[0].mark?.by, "name")
    XCTAssertEqual(entries[0].mark?.act, true)
    XCTAssertEqual(TranscriptFeed.line(entries[0]), "[ACT] #\(TranscriptFeed.messageId(entries[0])) mic: Skysuit, draw a box around the button")
    XCTAssertEqual(TranscriptFeed.line(entries[1]), "[   ] #\(TranscriptFeed.messageId(entries[1])) ♪ Ava: what a lovely day")
  }

  func testInterimCaptionDecodesAndKeepsTheWholeText() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    let json = """
    {
      "at": "2026-12-15T10:00:01.000Z",
      "entries": [
        {"at":"2026-12-15T10:00:00.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T10:00:00.000Z","endedAt":"2026-12-15T10:00:01.000Z","text":"hello roo","interim":true},
        {"at":"2026-12-15T10:00:02.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T10:00:00.000Z","endedAt":"2026-12-15T10:00:02.000Z","text":"hello room"}
      ]
    }
    """
    try writeFeed(json, to: dir)
    let entries = try TranscriptFeed.read(dir: dir)
    XCTAssertEqual(entries.count, 2)
    XCTAssertEqual(entries[0].interim, true)
    XCTAssertNil(entries[1].interim)
    XCTAssertFalse(TranscriptFeed.willAct(entries[0]))
    XCTAssertEqual(TranscriptFeed.line(entries[0]), "[ ~ ] #\(TranscriptFeed.messageId(entries[0])) mic: hello roo")
    XCTAssertEqual(TranscriptFeed.line(entries[1]), "[   ] #\(TranscriptFeed.messageId(entries[1])) mic: hello room")
    XCTAssertEqual(TranscriptLayout.caption(entries[0]), "hello roo")
    XCTAssertEqual(TranscriptLayout.caption(entries[1]), "hello room")
  }

  func testCaptionStyleWrapsByWordNeverTruncatesOneLine() {
    XCTAssertEqual(TranscriptLayout.captionStyle().lineBreakMode, .byWordWrapping)
  }

  func testCaptionDrawsItsSecondLineInsteadOfAnEllipsis() {
    let entry = TranscriptEntry(
      at: "2026-12-15T10:00:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:01.000Z",
      speaker: nil, speakers: nil,
      text: "Instantly . Now we need to show things that are addressed . The speech bubbles need time", mark: nil
    )
    let width = TranscriptLayout.captionWidth(width: TranscriptLayout.width)
    let height = TranscriptLayout.captionHeight(entry, width: TranscriptLayout.width)
    XCTAssertEqual(height, CGFloat(2) * TranscriptLayout.captionLineHeight)
    let w = Int(width), h = Int(height)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    (TranscriptLayout.caption(entry) as NSString).draw(
      with: NSRect(x: 0, y: 0, width: width, height: height),
      options: [.usesLineFragmentOrigin],
      attributes: [
        .font: TranscriptLayout.captionFont(),
        .foregroundColor: NSColor.white,
        .paragraphStyle: TranscriptLayout.captionStyle(),
      ]
    )
    NSGraphicsContext.restoreGraphicsState()
    var bands = 0
    var inBand = false
    for y in 0..<h {
      var lit = false
      for x in stride(from: 0, to: w, by: 2) {
        if let c = rep.colorAt(x: x, y: y), c.redComponent > 0.3 { lit = true; break }
      }
      if lit && !inBand { bands += 1 }
      inBand = lit
    }
    XCTAssertEqual(bands, 2, "a two-line caption must draw two lines, not one line + ellipsis")
  }

  func testLiveInterimIsDrawnFirstUnderTheBubbleAndFinalsBelow() {
    let a = TranscriptEntry(
      at: "2026-12-15T10:00:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:01.000Z",
      speaker: nil, speakers: nil, text: "first", mark: nil
    )
    let b = TranscriptEntry(
      at: "2026-12-15T10:00:05.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:05.000Z", endedAt: "2026-12-15T10:00:06.000Z",
      speaker: nil, speakers: nil, text: "second", mark: nil
    )
    let live = TranscriptEntry(
      at: "2026-12-15T10:00:09.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:09.000Z", endedAt: "2026-12-15T10:00:10.000Z",
      speaker: nil, speakers: nil, text: "still talking", mark: nil, interim: true
    )
    let now = TranscriptFeed.instant("2026-12-15T10:00:10.000Z")!
    XCTAssertEqual(TranscriptLayout.shown([a, b, live], now: now).map { TranscriptLayout.caption($0) }, ["still talking", "first", "second"])
    let closed = TranscriptEntry(
      at: live.at, sourceId: live.sourceId, sourceKind: live.sourceKind,
      startedAt: live.startedAt, endedAt: live.endedAt,
      speaker: nil, speakers: nil, text: "still talking", mark: nil
    )
    XCTAssertEqual(TranscriptLayout.shown([a, b, closed], now: now).map { TranscriptLayout.caption($0) }, ["first", "second", "still talking"])
  }

  func testMissingFeedIsEmptyAndMalformedFeedThrows() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    XCTAssertEqual(try TranscriptFeed.read(dir: dir).count, 0)
    try writeFeed("{not json", to: dir)
    XCTAssertThrowsError(try TranscriptFeed.read(dir: dir))
  }

  func testTranscriptDirFollowsDirectoriesData() throws {
    let root = tempRoot()
    XCTAssertEqual(TranscriptController.transcriptDir(root: root).path, root.appendingPathComponent("data/transcript").path)
    let configDir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
    let cfg = #"{"directories":{"data":"./state","skins":"./skins"}}"#
    try cfg.write(to: configDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    XCTAssertEqual(TranscriptController.transcriptDir(root: root).path, root.appendingPathComponent("state/transcript").path)
  }

  func testLayoutSizesRowsToTheFullWrappedCaption() throws {
    let entries = [TranscriptEntry(
      at: "2026-12-15T10:00:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:01.000Z",
      speaker: nil, speakers: nil,
      text: String(repeating: "a very long caption ", count: 40), mark: nil
    )]
    let short = TranscriptEntry(
      at: "2026-12-15T10:00:02.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:02.000Z", endedAt: "2026-12-15T10:00:03.000Z",
      speaker: nil, speakers: nil, text: "hi", mark: nil
    )
    let twoLines = TranscriptEntry(
      at: "2026-12-15T10:00:03.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:03.000Z", endedAt: "2026-12-15T10:00:04.000Z",
      speaker: nil, speakers: nil,
      text: "Instantly . Now we need to show things that are addressed . The speech bubbles need time", mark: nil
    )
    XCTAssertEqual(TranscriptLayout.captionHeight(short, width: TranscriptLayout.width), TranscriptLayout.captionLineHeight)
    XCTAssertGreaterThan(
      TranscriptLayout.captionHeight(entries[0], width: TranscriptLayout.width),
      CGFloat(2) * TranscriptLayout.captionLineHeight
    )
    XCTAssertEqual(TranscriptLayout.captionHeight(twoLines, width: TranscriptLayout.width), CGFloat(2) * TranscriptLayout.captionLineHeight)
    XCTAssertGreaterThan(TranscriptLayout.height(for: entries, width: TranscriptLayout.width), 0)
    XCTAssertGreaterThan(
      TranscriptLayout.height(for: [short, short], width: TranscriptLayout.width),
      TranscriptLayout.height(for: [short], width: TranscriptLayout.width)
    )
    XCTAssertEqual(TranscriptLayout.normalise(" a  b\n c "), "a b c")
  }

  func testTheTranscriptClearsTheLensRingNotJustTheCircle() throws {
    let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
    let inset = MuteBubblePanel.lensTopInset(for: screen)
    let d = MuteBubblePanel.lensDiameter(for: screen)
    let centre = inset + d / 2
    let ringReach = 1.27 * d / 2
    XCTAssertGreaterThanOrEqual(
      TranscriptLayout.topOffset, centre + d / 2 + TranscriptLayout.gapBelowBubble,
      "the transcript sits below the lens circle")
    XCTAssertGreaterThanOrEqual(
      TranscriptLayout.topOffset, centre + ringReach + TranscriptLayout.gapBelowBubble,
      "the transcript sits below the widest ring the HAL eye paints (ring + halo)")
  }

  func testActRowLayersTheTintOverTheSurfaceNeverAlone() {
    let look = SkinLook(skin: nil)
    let plain = TranscriptLayout.rowFills(act: false, look: look)
    XCTAssertEqual(plain.count, 1)
    XCTAssertEqual(plain[0].alphaComponent, look.surface.alphaComponent, accuracy: 0.001)
    let act = TranscriptLayout.rowFills(act: true, look: look)
    XCTAssertEqual(act.count, 2)
    XCTAssertEqual(act[0].alphaComponent, look.surface.alphaComponent, accuracy: 0.001)
    XCTAssertEqual(act[1].alphaComponent, look.accentSoft.alphaComponent, accuracy: 0.001)
    XCTAssertGreaterThanOrEqual(act[0].alphaComponent, 0.6)
    let skin = SkinManifest(
      id: "demo", name: "Demo", version: "0.0.1", description: nil,
      palette: ["ink": "#eef4f6", "accent": "#57d1c9", "accent-soft": "#57d1c933", "surface": "#0b1518d9"],
      states: nil, actions: nil, behaviours: nil, voice: nil
    )
    let own = SkinLook(skin: skin)
    let ownAct = TranscriptLayout.rowFills(act: true, look: own)
    XCTAssertEqual(ownAct.count, 2)
    XCTAssertEqual(ownAct[0].alphaComponent, own.surface.alphaComponent, accuracy: 0.001)
    XCTAssertGreaterThanOrEqual(ownAct[0].alphaComponent, 0.75)
  }

  func testCoughIsDrawnAsAStageDirectionNotASpeechRow() throws {
    let entry = TranscriptEntry(
      at: "2026-12-15T22:09:16.579Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T22:08:58.282Z", endedAt: "2026-12-15T22:09:13.282Z",
      speaker: nil, speakers: nil, text: "*cough* *c ough *", mark: nil
    )
    XCTAssertEqual(TranscriptFeed.eventKind(entry), "cough")
    XCTAssertTrue(TranscriptFeed.isEvent(entry))
    XCTAssertEqual(TranscriptLayout.caption(entry), "*cough*")
    let marked = TranscriptEntry(
      at: entry.at, sourceId: "mic", sourceKind: "microphone",
      startedAt: entry.startedAt, endedAt: entry.endedAt, speaker: nil, speakers: nil, text: entry.text,
      mark: TranscriptMark(act: true, by: "desk · skysuit", reason: "taking", at: entry.at)
    )
    XCTAssertFalse(TranscriptLayout.accented(marked))
    let skin = SkinLook(skin: SkinManifest(
      id: "demo", name: "Demo", version: "0.0.1", description: nil,
      palette: ["ink": "#eef4f6", "accent": "#57d1c9", "accent-soft": "#57d1c933", "surface": "#0b1518d9"],
      states: nil, actions: nil, behaviours: nil, voice: nil
    ))
    let fills = TranscriptLayout.rowFills(act: false, mic: true, event: true, look: skin)
    XCTAssertEqual(fills.count, 1)
    XCTAssertTrue(TranscriptFeed.line(entry).contains("mic: *cough*"), TranscriptFeed.line(entry))
    XCTAssertTrue(TranscriptFeed.line(entry).hasPrefix("[EVT]"), TranscriptFeed.line(entry))
  }

  func testListenerEventStampAndSpeechRowsStaySpeech() {
    let stamped = TranscriptEntry(
      at: "2026-12-15T22:09:16.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T22:08:58.000Z", endedAt: "2026-12-15T22:09:13.000Z",
      speaker: nil, speakers: nil, text: "(coughs)", mark: nil, event: "cough"
    )
    XCTAssertEqual(TranscriptFeed.eventKind(stamped), "cough")
    XCTAssertEqual(TranscriptLayout.caption(stamped), "*cough*")
    let mixed = TranscriptEntry(
      at: "2026-12-15T14:21:54.342Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T14:21:38.172Z", endedAt: "2026-12-15T14:21:53.172Z",
      speaker: nil, speakers: nil, text: "Oh can't you hear me? am ... An- *coughing* ...calling you .", mark: nil
    )
    XCTAssertNil(TranscriptFeed.eventKind(mixed))
    XCTAssertTrue(TranscriptLayout.accented(
      TranscriptEntry(at: mixed.at, sourceId: "mic", sourceKind: "microphone", startedAt: mixed.startedAt,
                      endedAt: mixed.endedAt, speaker: nil, speakers: nil, text: mixed.text,
                      mark: TranscriptMark(act: true, by: "name", reason: nil, at: mixed.at)))
    )
    XCTAssertEqual(TranscriptLayout.caption(mixed), "Oh can't you hear me? am ... An- *coughing* ...calling you .")
  }

  func testAcknowledgedRowReadsAcknowledgedNotWillAct() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    let json = """
    {
      "at": "2026-12-17T09:48:25.000Z",
      "entries": [
        {"at":"2026-12-17T09:47:17.245Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-17T09:47:15.516Z","endedAt":"2026-12-17T09:47:16.026Z","speaker":"Ava","text":"Never mind","mark":{"act":false,"acknowledged":true,"by":"desk · skysuit","reason":"acknowledged","at":"2026-12-17T09:47:18.000Z"}}
      ]
    }
    """
    try writeFeed(json, to: dir)
    let entries = try TranscriptFeed.read(dir: dir)
    XCTAssertEqual(entries.count, 1)
    let e = entries[0]
    XCTAssertTrue(TranscriptFeed.acknowledged(e))
    XCTAssertFalse(TranscriptFeed.willAct(e))
    XCTAssertFalse(TranscriptLayout.accented(e))
    XCTAssertEqual(TranscriptFeed.line(e), "[ACK] #\(TranscriptFeed.messageId(e)) Ava: Never mind")
  }

  func testNonEnglishRowWearsItsLanguageTagAndHebrewIsRTL() throws {
    let dir = tempRoot().appendingPathComponent("transcript", isDirectory: true)
    let json = """
    {
      "at": "2026-12-17T09:56:45.000Z",
      "entries": [
        {"at":"2026-12-17T09:56:45.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-17T09:56:44.000Z","endedAt":"2026-12-17T09:56:45.000Z","speaker":"Ava","text":"אוקיי בוא ננסה","language":"he"}
      ]
    }
    """
    try writeFeed(json, to: dir)
    let entries = try TranscriptFeed.read(dir: dir)
    XCTAssertEqual(entries.count, 1)
    let hebrew = entries[0]
    XCTAssertEqual(hebrew.language, "he")
    XCTAssertEqual(TranscriptFeed.languageTag(hebrew), "HEBREW")
    XCTAssertTrue(TranscriptFeed.isRTL(hebrew))

    let english = TranscriptEntry(
      at: "2026-12-17T09:52:55.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-17T09:52:54.000Z", endedAt: "2026-12-17T09:52:55.000Z",
      speaker: nil, speakers: nil, text: "mark the incoming language", mark: nil, language: "en"
    )
    XCTAssertNil(TranscriptFeed.languageTag(english))
    XCTAssertFalse(TranscriptFeed.isRTL(english))

    let old = TranscriptEntry(
      at: "2026-12-17T09:56:57.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-17T09:56:56.000Z", endedAt: "2026-12-17T09:56:57.000Z",
      speaker: nil, speakers: nil, text: "אבל אתה לא יכול לענות בעברית", mark: nil
    )
    XCTAssertTrue(TranscriptFeed.isRTL(old))
  }

  func testControllerReloadsOncePerChangeAndLogsTheActCount() throws {
    let root = tempRoot()
    let dir = TranscriptController.transcriptDir(root: root)
    try writeFeed(sampleFeed, to: dir)
    var logs: [String] = []
    var calls = 0
    let controller = TranscriptController(root: root, log: { logs.append($0) })
    controller.onChange = { _, _, _, _ in calls += 1 }
    controller.reload()
    controller.reload()
    XCTAssertEqual(controller.entries.count, 2)
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(logs.count, 1)
    XCTAssertTrue(logs[0].contains("transcript: 2 entry(ies) — 1 will act"), logs[0])
  }
}
