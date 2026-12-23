import AppKit
import XCTest
@testable import SkysuitApp

private let repoRoot = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

final class TranscriptInkTests: XCTestCase {
  private func look(_ effect: String?, extra: [String: SkinParamValue] = [:]) -> SkinLook {
    var params = extra
    if let effect { params["effect"] = .string(effect) }
    let behaviour = SkinBehaviour(id: "transcript-ink", description: "test", params: params)
    let skin = SkinManifest(
      id: "test", name: "Test", version: "0.0.1", description: nil,
      palette: ["ink": "#ffffff"], states: nil, actions: nil, behaviours: [behaviour], voice: nil
    )
    return SkinLook(skin: skin)
  }

  func testTheSkinCarriesTheEffect() throws {
    XCTAssertEqual(TranscriptInk.from(look("morph", extra: ["wordMs": .number(30), "fadeMs": .number(180)])).effect, .morph)
    XCTAssertEqual(TranscriptInk.from(look("morph", extra: ["wordMs": .number(30), "fadeMs": .number(180)])).wordMs, 30)
    XCTAssertEqual(TranscriptInk.from(look("typewriter", extra: ["charMs": .number(20)])).effect, .typewriter)
    XCTAssertEqual(TranscriptInk.from(look("typewriter", extra: ["charMs": .number(20)])).charMs, 20)
    XCTAssertEqual(TranscriptInk.from(look("plain")).effect, .plain)
    XCTAssertEqual(TranscriptInk.from(look(nil)).effect, .plain)
    XCTAssertEqual(TranscriptInk.from(look("sparkle")).effect, .plain)
    XCTAssertEqual(TranscriptInk.from(SkinLook(skin: nil)).effect, .plain)
  }

  func testShippedSkinsCarryTheirOwnEffect() throws {
    let repo = Skins.loadDir(repoRoot.appendingPathComponent("skins"))
    XCTAssertEqual(TranscriptInk.from(SkinLook(skin: try XCTUnwrap(repo["hal-9000"]))).effect, .typewriter)
    let examples = Skins.loadDir(repoRoot.appendingPathComponent("skysuit/packages/skins/examples"))
    XCTAssertEqual(TranscriptInk.from(SkinLook(skin: try XCTUnwrap(examples["default"]))).effect, .plain)
  }

  func testWordDiffSettlesTheSharedEndsAndAnimatesTheMiddle() {
    let a = TranscriptInkMath.words("hello room how are")
    let b = TranscriptInkMath.words("hello room how are you")
    let grown = TranscriptInkMath.diff(old: a, new: b)
    XCTAssertEqual(grown.prefix, 4)
    XCTAssertEqual(grown.suffix, 0)
    XCTAssertEqual(grown.changed, 4..<5)

    let c = TranscriptInkMath.words("hello room how is it")
    let revised = TranscriptInkMath.diff(old: a, new: c)
    XCTAssertEqual(revised.prefix, 3)
    XCTAssertEqual(revised.suffix, 0)
    XCTAssertEqual(revised.changed, 3..<5)

    let d = TranscriptInkMath.words("hello there how are")
    let mid = TranscriptInkMath.diff(old: a, new: d)
    XCTAssertEqual(mid.prefix, 1)
    XCTAssertEqual(mid.suffix, 2)
    XCTAssertEqual(mid.changed, 1..<2)

    let same = TranscriptInkMath.diff(old: a, new: a)
    XCTAssertTrue(same.changed.isEmpty)
    XCTAssertEqual(same.prefix, 4)
    let fresh = TranscriptInkMath.diff(old: [], new: ["a", "b"])
    XCTAssertEqual(fresh.changed, 0..<2)
  }

  func testMorphStartsKeepSettledWordsAndStaggerOnlyTheNewOnes() {
    let oldTokens = ["hello", "room", "how", "are"]
    let oldStarts: [Double] = [100, 100.045, 100.09, 100.135]
    let newTokens = ["hello", "room", "how", "are", "you", "doing"]
    let starts = TranscriptInkMath.morphStarts(
      oldTokens: oldTokens, oldStarts: oldStarts,
      newTokens: newTokens, now: 105, wordMs: 40
    )
    XCTAssertEqual(Array(starts.prefix(4)), oldStarts)
    XCTAssertEqual(starts[4], 105, accuracy: 0.0001)
    XCTAssertEqual(starts[5], 105.04, accuracy: 0.0001)

    let revised = ["hello", "room", "who", "is", "there"]
    let revisedStarts = TranscriptInkMath.morphStarts(
      oldTokens: ["hello", "room", "how", "are", "there"],
      oldStarts: [100, 100.04, 100.08, 100.12, 100.16],
      newTokens: revised, now: 110, wordMs: 50
    )
    XCTAssertEqual(revisedStarts[0], 100, accuracy: 0.0001)
    XCTAssertEqual(revisedStarts[1], 100.04, accuracy: 0.0001)
    XCTAssertEqual(revisedStarts[2], 110, accuracy: 0.0001)
    XCTAssertEqual(revisedStarts[3], 110.05, accuracy: 0.0001)
    XCTAssertEqual(revisedStarts[4], 100.16, accuracy: 0.0001)
  }

  func testProgressIsEasedAndClamped() {
    XCTAssertEqual(TranscriptInkMath.progress(now: 1, start: 1, duration: 0.2), 0, accuracy: 0.0001)
    XCTAssertEqual(TranscriptInkMath.progress(now: 2, start: 1, duration: 0.2), 1, accuracy: 0.0001)
    let mid = TranscriptInkMath.progress(now: 1.1, start: 1, duration: 0.2)
    XCTAssertGreaterThan(mid, 0.5)
    XCTAssertLessThan(mid, 1.0)
    XCTAssertEqual(TranscriptInkMath.progress(now: 5, start: 1, duration: 0), 1, accuracy: 0.0001)
  }

  func testTypewriterRevealsCharactersAtItsOwnRate() {
    XCTAssertEqual(TranscriptInkMath.revealedCount(base: 0, elapsed: 0, charMs: 20, total: 10), 0)
    XCTAssertEqual(TranscriptInkMath.revealedCount(base: 0, elapsed: 0.1, charMs: 20, total: 10), 5)
    XCTAssertEqual(TranscriptInkMath.revealedCount(base: 0, elapsed: 10, charMs: 20, total: 10), 10)
    XCTAssertEqual(TranscriptInkMath.revealedCount(base: 4, elapsed: 0.05, charMs: 20, total: 20), 6)
    XCTAssertEqual(TranscriptInkMath.commonPrefix("hello roo", "hello room"), 9)
    XCTAssertEqual(TranscriptInkMath.commonPrefix("hello room", "hello bob"), 6)
    XCTAssertEqual(TranscriptInkMath.commonPrefix("", "anything"), 0)
  }

  func testLayoutWordsWrapsByWordAndAgreesWithCaptionHeight() {
    let text = "Instantly . Now we need to show things that are addressed . The speech bubbles need time"
    let width = TranscriptLayout.captionWidth(width: TranscriptLayout.width)
    let words = TranscriptLayout.layoutWords(text, width: width)
    XCTAssertEqual(words.map { $0.text }.joined(separator: " "), text)
    XCTAssertEqual(Set(words.map { $0.line }).count, 2)
    XCTAssertEqual(words.first { $0.line == 1 }?.x, 0)
    let entry = TranscriptEntry(
      at: "2026-12-15T10:00:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: "2026-12-15T10:00:00.000Z", endedAt: "2026-12-15T10:00:01.000Z",
      speaker: nil, speakers: nil, text: text, mark: nil
    )
    XCTAssertEqual(
      TranscriptLayout.captionHeight(entry, width: TranscriptLayout.width),
      CGFloat(2) * TranscriptLayout.captionLineHeight
    )
    for word in words {
      let w = (word.text as NSString).size(withAttributes: [.font: TranscriptLayout.captionFont()]).width
      XCTAssertLessThanOrEqual(word.x + w, width + 1)
    }
  }
}

extension TranscriptInkTests {
  private func entry(_ text: String, interim: Bool = false, startedAt: String = "2026-12-15T10:00:00.000Z") -> TranscriptEntry {
    TranscriptEntry(
      at: "2026-12-15T10:00:00.000Z", sourceId: "mic", sourceKind: "microphone",
      startedAt: startedAt, endedAt: "2026-12-15T10:00:01.000Z",
      speaker: nil, speakers: nil, text: text, mark: nil, interim: interim
    )
  }

  func testTheViewAnimatesAFreshRowThenSettles() throws {
    let repo = Skins.loadDir(repoRoot.appendingPathComponent("skins"))
    let morphLook = look("morph")
    let view = TranscriptView(frame: NSRect(x: 0, y: 0, width: TranscriptLayout.width, height: 200))
    view.look = morphLook
    let ink = TranscriptInk.from(morphLook)
    XCTAssertEqual(ink.effect, .morph)

    view.setEntries([entry("hello room how are you", interim: true)], now: 100)
    XCTAssertTrue(view.isAnimating(ink: ink, now: 100), "words are still materialising")
    XCTAssertFalse(view.isAnimating(ink: ink, now: 100.5), "the fade has settled")

    view.look = SkinLook(skin: nil)
    let plain = TranscriptInk.from(view.look)
    view.setEntries([entry("hello room how are you", interim: true)], now: 100)
    XCTAssertFalse(view.isAnimating(ink: plain, now: 100))

    let typeLook = SkinLook(skin: try XCTUnwrap(repo["hal-9000"]))
    let typeInk = TranscriptInk.from(typeLook)
    XCTAssertEqual(typeInk.effect, .typewriter)
    view.look = typeLook
    view.setEntries([entry("hello room", interim: true, startedAt: "2026-12-15T10:00:05.000Z")], now: 200)
    XCTAssertTrue(view.isAnimating(ink: typeInk, now: 200))
    let full = 10 * typeInk.charMs / 1000
    XCTAssertFalse(view.isAnimating(ink: typeInk, now: 200 + full + 0.05))
  }
}
