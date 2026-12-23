import XCTest
@testable import SkysuitApp

final class SpeechCacheTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = URL(fileURLWithPath: "/tmp/sw-speech-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func testTheCacheKeepsOneLinesWavAndWordSpansUnderItsEntryKey() {
    let dir = tempDir()
    let key = "2026-12-16T11:50:22.312Z|skysuit"
    let wav = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0x01, 0x02, 0x03])
    let words = [KaraokeWordSpan(startMs: 0, endMs: 120), KaraokeWordSpan(startMs: 140, endMs: 300)]
    SpeechCache.save(key: key, wav: wav, words: words, durationMs: 420, dir: dir)
    let loaded = SpeechCache.load(key: key, dir: dir)
    XCTAssertEqual(loaded, SpeechCache.Cached(wav: wav, words: words, durationMs: 420))
  }

  func testAnUncachedLineIsNil() {
    let dir = tempDir()
    XCTAssertNil(SpeechCache.load(key: "2026-12-16T11:00:00.000Z|skysuit", dir: dir))
    XCTAssertNil(SpeechCache.load(key: "", dir: dir))
  }

  func testASavedLineDoesNotAnswerForAnotherKey() {
    let dir = tempDir()
    let a = "2026-12-16T11:50:22.312Z|skysuit"
    let b = "2026-12-16T11:50:22.312Z|mic"
    let json = try! JSONSerialization.data(withJSONObject: ["key": a, "durationMs": 10, "words": []])
    try! json.write(to: SpeechCache.jsonURL(key: b, dir: dir))
    try! Data([9, 9, 9]).write(to: SpeechCache.wavURL(key: b, dir: dir))
    XCTAssertNil(SpeechCache.load(key: b, dir: dir))
  }

  func testTheFileBaseIsTheRowsOwnMessageId() {
    let key = "2026-12-16T11:50:22.312Z|skysuit"
    XCTAssertEqual(
      SpeechCache.fileBase(key),
      TranscriptFeed.messageId(startedAt: "2026-12-16T11:50:22.312Z", sourceId: "skysuit")
    )
  }
}
