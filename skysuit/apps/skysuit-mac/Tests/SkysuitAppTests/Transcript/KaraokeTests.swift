import AppKit
import XCTest
@testable import SkysuitApp

final class KaraokeTests: XCTestCase {
  private let dashTokens = ["Got", "it", "—", "the", "text", "row"]

  func testSpansMapOntoDisplayTokensWithPunctuationInheritingItsNeighbour() {
    let words = [
      KaraokeWordSpan(startMs: 10, endMs: 250),
      KaraokeWordSpan(startMs: 320, endMs: 360),
      KaraokeWordSpan(startMs: 640, endMs: 780),
      KaraokeWordSpan(startMs: 780, endMs: 900),
      KaraokeWordSpan(startMs: 900, endMs: 1050),
    ]
    let spans = KaraokeMath.spans(tokens: dashTokens, words: words, durationMs: 1200)
    XCTAssertEqual(spans.count, dashTokens.count)
    XCTAssertEqual(spans[0], KaraokeWordSpan(startMs: 10, endMs: 250))
    XCTAssertEqual(spans[1], KaraokeWordSpan(startMs: 320, endMs: 360))
    XCTAssertEqual(spans[2], spans[1])
    XCTAssertEqual(spans[3], KaraokeWordSpan(startMs: 640, endMs: 780))
    XCTAssertEqual(spans[5], KaraokeWordSpan(startMs: 900, endMs: 1050))
  }

  func testLeadingPunctuationTokenTakesTheNextWordsSpan() {
    let spans = KaraokeMath.spans(
      tokens: ["—", "hello", "world"],
      words: [KaraokeWordSpan(startMs: 50, endMs: 200), KaraokeWordSpan(startMs: 220, endMs: 400)],
      durationMs: 500
    )
    XCTAssertEqual(spans[0], spans[1])
    XCTAssertEqual(spans[1].startMs, 50)
    XCTAssertEqual(spans[2].endMs, 400)
  }

  func testMismatchedWordCountFallsBackToAWeightedEstimateAcrossTheAudio() {
    let tokens = ["twenty", "one", "words", "here"]
    let spans = KaraokeMath.spans(
      tokens: tokens,
      words: [KaraokeWordSpan(startMs: 0, endMs: 100)],
      durationMs: 1000
    )
    XCTAssertEqual(spans.count, tokens.count)
    XCTAssertEqual(spans.first?.startMs, 0)
    XCTAssertLessThanOrEqual(spans.last?.endMs ?? 0, 1000)
    for i in 1..<spans.count { XCTAssertEqual(spans[i].startMs, spans[i - 1].endMs) }
  }

  func testSpelledOutTaskCodesMapBackOntoTheirCaptionToken() {
    let caption = ["SY4R", "is", "calculating,", "SZQR", "and", "SE9E", "now"]
    let counts = SuitVoice.spokenWordCounts(captionTokens: caption, taskCodes: [])
    XCTAssertEqual(counts, [4, 1, 1, 4, 1, 4, 1])
    let spokenWords = (0..<counts.reduce(0, +)).map {
      KaraokeWordSpan(startMs: $0 * 100, endMs: $0 * 100 + 80)
    }
    let spans = KaraokeMath.spans(
      captionTokens: caption, groups: counts, words: spokenWords, durationMs: 1600)
    XCTAssertEqual(spans.count, caption.count, "one span per caption word, so the panel draws karaoke")
    XCTAssertEqual(spans[0], KaraokeWordSpan(startMs: 0, endMs: 380))
    XCTAssertEqual(spans[1], KaraokeWordSpan(startMs: 400, endMs: 480))
    XCTAssertEqual(spans[3], KaraokeWordSpan(startMs: 600, endMs: 980))
    XCTAssertEqual(spans[6], KaraokeWordSpan(startMs: 1500, endMs: 1580))
    let dashCounts = SuitVoice.spokenWordCounts(captionTokens: ["On", "it", "—", "one", "sec."], taskCodes: [])
    XCTAssertEqual(dashCounts, [1, 1, 0, 1, 1])
    let dashSpans = KaraokeMath.spans(
      captionTokens: ["On", "it", "—", "one", "sec."], groups: dashCounts,
      words: Array(spokenWords.prefix(4)), durationMs: 1600)
    XCTAssertEqual(dashSpans.count, 5)
    XCTAssertEqual(dashSpans[2], dashSpans[1])
    let off = KaraokeMath.spans(
      captionTokens: caption, groups: counts, words: [KaraokeWordSpan(startMs: 0, endMs: 10)], durationMs: 1000)
    XCTAssertEqual(off.count, caption.count)
  }

  func testWordIndexAndLitStateWalkTheSpansWithTheClock() {
    let spans = [
      KaraokeWordSpan(startMs: 100, endMs: 300),
      KaraokeWordSpan(startMs: 300, endMs: 500),
      KaraokeWordSpan(startMs: 600, endMs: 800),
    ]
    XCTAssertNil(KaraokeMath.wordIndex(spans: spans, elapsedMs: nil))
    XCTAssertNil(KaraokeMath.wordIndex(spans: spans, elapsedMs: 50))
    XCTAssertEqual(KaraokeMath.wordIndex(spans: spans, elapsedMs: 150), 0)
    XCTAssertEqual(KaraokeMath.wordIndex(spans: spans, elapsedMs: 300), 1)
    XCTAssertEqual(KaraokeMath.wordIndex(spans: spans, elapsedMs: 900), 2)
    XCTAssertEqual(KaraokeMath.litState(index: 0, spans: spans, elapsedMs: 50), 0)
    XCTAssertEqual(KaraokeMath.litState(index: 0, spans: spans, elapsedMs: 400), 1)
    XCTAssertEqual(KaraokeMath.litState(index: 1, spans: spans, elapsedMs: 400), 2)
    XCTAssertEqual(KaraokeMath.litState(index: 2, spans: spans, elapsedMs: 400), 0)
    XCTAssertEqual(KaraokeMath.litState(index: 1, spans: spans, elapsedMs: 550), 1)
  }

  func testAlignBodyAsksForTheAudioAndWordSpansWithoutTheAsr() {
    let body = AlignedSpeech.alignBody(text: "hey there", voice: SkinVoice(engine: "bridge"))
    XCTAssertEqual(body["text"] as? String, "hey there")
    XCTAssertEqual(body["audio"] as? String, "base64")
    XCTAssertEqual(body["asr"] as? String, "off")
    XCTAssertEqual(body["voice"] as? String, SuitVoice.bridgeDefaultVoice)
  }

  func testAlignBodyForTheSayEngineAsksForASayRender() {
    let body = AlignedSpeech.alignBody(text: "hey Ava", voice: SkinVoice(engine: "say"))
    XCTAssertEqual(body["text"] as? String, "hey Ava")
    XCTAssertEqual(body["engine"] as? String, "say")
    XCTAssertEqual(body["audio"] as? String, "base64")
    XCTAssertEqual(body["asr"] as? String, "off")
    XCTAssertNil(body["voice"])
    XCTAssertTrue(AlignedSpeech.isSayEngine(SkinVoice(engine: "say")))
    XCTAssertTrue(AlignedSpeech.isSayEngine(nil), "no voice block = the plain say voice")
    XCTAssertFalse(AlignedSpeech.isSayEngine(SkinVoice(engine: "bridge")))
    let tuned = AlignedSpeech.alignBody(
      text: "hi", voice: SkinVoice(engine: "say", say: "Samantha", rate: 180, pitch: 30))
    XCTAssertEqual(tuned["say"] as? String, "Samantha")
    XCTAssertEqual(tuned["rate"] as? Double, 180)
    XCTAssertEqual(tuned["pitch"] as? Double, 30)
  }

  func testAlignBodySpeaksAForeignScriptInItsOwnVoice() {
    let hebrew = AlignedSpeech.alignBody(
      text: "שלום, Ava", voice: SkinVoice(engine: "say", say: "Samantha", rate: 205, pitch: 50))
    XCTAssertNil(hebrew["engine"])
    XCTAssertEqual(hebrew["voice"] as? String, "he_IL-noa-medium")
    XCTAssertNil(hebrew["say"])
    XCTAssertNil(hebrew["rate"])
    XCTAssertNil(hebrew["pitch"])
    let russian = AlignedSpeech.alignBody(
      text: "Привет, Ava", voice: SkinVoice(engine: "say", say: "Samantha", rate: 205, pitch: 50))
    XCTAssertEqual(russian["engine"] as? String, "say")
    XCTAssertEqual(russian["say"] as? String, "Milena")
    XCTAssertNil(russian["rate"])
    XCTAssertNil(russian["pitch"])
    let english = AlignedSpeech.alignBody(
      text: "hey Ava", voice: SkinVoice(engine: "say", say: "Samantha", rate: 205, pitch: 50))
    XCTAssertEqual(english["say"] as? String, "Samantha")
    XCTAssertEqual(english["rate"] as? Double, 205)
  }

  func testParseAlignResponseReadsAudioBase64WordsAndDuration() throws {
    let wav = Data("RIFF....WAVE".utf8)
    let json: [String: Any] = [
      "audioB64": wav.base64EncodedString(),
      "durationMs": 640,
      "words": [
        ["startMs": 10, "endMs": 200],
        ["startMs": 220, "endMs": 600],
      ],
    ]
    let data = try JSONSerialization.data(withJSONObject: json)
    let parsed = try XCTUnwrap(AlignedSpeech.parseAlignResponse(data))
    XCTAssertEqual(parsed.wav, wav)
    XCTAssertEqual(parsed.durationMs, 640)
    XCTAssertEqual(parsed.words, [KaraokeWordSpan(startMs: 10, endMs: 200), KaraokeWordSpan(startMs: 220, endMs: 600)])
    XCTAssertNil(AlignedSpeech.parseAlignResponse(Data("{\"error\":\"empty text\"}".utf8)))
  }

  func testKaraokeDrawLightsTheCurrentWordInTheAccentColour() {
    let skin = SkinManifest(
      id: "k", name: "K", version: "1", description: nil,
      palette: [
        "ink": "#00ff00", "ink-dim": "#0000ff", "accent": "#ff0000",
        "accent-soft": "#ff000033", "surface": "#000000ff", "danger": "#ffff00",
      ],
      states: nil, actions: nil, behaviours: nil, voice: nil
    )
    let entry = TranscriptEntry(
      at: "2026-12-15T21:07:48.000Z", sourceId: AgentIdentity.skinId, sourceKind: "agent",
      startedAt: "2026-12-15T21:07:48.000Z", endedAt: "2026-12-15T21:07:48.000Z",
      speaker: "Skysuit", speakers: nil, text: "one two three", mark: nil
    )
    let width = TranscriptLayout.width
    let height = TranscriptLayout.height(for: [entry], width: width)
    let view = TranscriptView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    view.look = SkinLook(skin: skin)
    let stamp = TranscriptFeed.instant("2026-12-15T21:07:48.000Z")!
    view.clock = { stamp }
    view.setEntries([entry])
    let spans = [
      KaraokeWordSpan(startMs: 0, endMs: 300),
      KaraokeWordSpan(startMs: 300, endMs: 600),
      KaraokeWordSpan(startMs: 600, endMs: 900),
    ]
    var elapsed: Double? = 400
    let timing = KaraokeTiming(spans: spans, durationMs: 900) { elapsed }
    view.setKaraoke(key: TranscriptLayout.entryKey(entry), timing: timing)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    view.draw(view.bounds)
    NSGraphicsContext.restoreGraphicsState()
    var red = 0, green = 0, blue = 0
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        guard let c = rep.colorAt(x: x, y: y) else { continue }
        if c.redComponent > 0.5 && c.greenComponent < 0.3 && c.blueComponent < 0.3 { red += 1 }
        if c.greenComponent > 0.5 && c.redComponent < 0.3 && c.blueComponent < 0.3 { green += 1 }
        if c.blueComponent > 0.3 && c.redComponent < 0.3 && c.greenComponent < 0.3 { blue += 1 }
      }
    }
    XCTAssertGreaterThan(red, 0, "the current word must be lit in the accent colour")
    XCTAssertGreaterThan(green, 0, "the already-spoken word must be full ink")
    XCTAssertGreaterThan(blue, 0, "the unspoken words must be drawn in dim ink")
    elapsed = 900
    view.setKaraoke(key: TranscriptLayout.entryKey(entry), timing: timing)
  }
}
