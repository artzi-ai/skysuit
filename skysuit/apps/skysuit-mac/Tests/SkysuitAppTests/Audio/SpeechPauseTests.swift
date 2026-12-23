import AppKit
import XCTest
@testable import SkysuitApp

final class SpeechPauseTests: XCTestCase {
  private func litPixels(_ draw: (CGContext) -> Void) -> Int {
    let side = Int(TranscriptLayout.replaySize)
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.black.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    draw(NSGraphicsContext.current!.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    var lit = 0
    for y in 0..<side {
      for x in 0..<side {
        if let c = rep.colorAt(x: x, y: y), c.redComponent > 0.3 { lit += 1 }
      }
    }
    return lit
  }

  func testThePauseGlyphPaintsTwoBarsInsideItsBox() {
    let lit = litPixels { ctx in
      TranscriptLayout.drawPauseGlyph(
        in: ctx, rect: NSRect(x: 0, y: 0, width: 16, height: 16), color: .white)
    }
    XCTAssertGreaterThan(lit, 16, "the pause bars must paint visible ink")
  }

  func testThePlayGlyphPaintsInsideItsBox() {
    let lit = litPixels { ctx in
      TranscriptLayout.drawPlayGlyph(
        in: ctx, rect: NSRect(x: 0, y: 0, width: 16, height: 16), color: .white)
    }
    XCTAssertGreaterThan(lit, 16, "the play triangle must paint visible ink")
  }

  func testTheButtonShowsPauseOnlyOnTheRowBeingSpoken() {
    XCTAssertEqual(TranscriptPanel.buttonMode(row: "a", speaking: nil, paused: false), .replay)
    XCTAssertEqual(TranscriptPanel.buttonMode(row: "a", speaking: "b", paused: false), .replay)
    XCTAssertEqual(TranscriptPanel.buttonMode(row: "a", speaking: "a", paused: false), .pause)
    XCTAssertEqual(TranscriptPanel.buttonMode(row: "a", speaking: "a", paused: true), .play)
  }

  func testAClickOnTheSpeakingRowFindsItAndAClickElsewhereDoesNot() {
    let rows: [String: NSRect] = [
      "a": NSRect(x: 0, y: 60, width: 420, height: 40),
      "b": NSRect(x: 0, y: 10, width: 420, height: 40),
    ]
    XCTAssertEqual(TranscriptPanel.clickedRow(at: NSPoint(x: 200, y: 80), rows: rows), "a")
    XCTAssertEqual(TranscriptPanel.clickedRow(at: NSPoint(x: 10, y: 20), rows: rows), "b")
    XCTAssertNil(TranscriptPanel.clickedRow(at: NSPoint(x: 200, y: 55), rows: rows))
    XCTAssertNil(TranscriptPanel.clickedRow(at: NSPoint(x: 500, y: 80), rows: rows))
  }

  func testVoicePlaybackPausesAndResumesOnce() {
    let playback = VoicePlayback()
    XCTAssertFalse(playback.pause(), "a playback with no pause impl refuses")
    var calls: [String] = []
    playback.setPause(
      { calls.append("pause"); return true },
      resume: { calls.append("resume"); return true })
    XCTAssertTrue(playback.pause())
    XCTAssertTrue(playback.isPaused)
    XCTAssertFalse(playback.pause(), "an already paused playback cannot pause again")
    XCTAssertTrue(playback.resume())
    XCTAssertFalse(playback.isPaused)
    XCTAssertEqual(calls, ["pause", "resume"])
    playback.terminate()
    XCTAssertFalse(playback.pause(), "a terminated playback cannot pause")
    XCTAssertFalse(playback.resume())
  }

  func testAFailedPauseLeavesThePlaybackPlaying() {
    let playback = VoicePlayback()
    playback.setPause({ false }, resume: { true })
    XCTAssertFalse(playback.pause())
    XCTAssertFalse(playback.isPaused)
    XCTAssertFalse(playback.resume(), "not paused — nothing to resume")
  }

  func testPausingWithNothingPlayingIsRefused() {
    let root = URL(fileURLWithPath: "/tmp/sw-pause-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let server = WireServer(root: root)
    XCTAssertFalse(server.pauseSpeech())
    XCTAssertFalse(server.resumeSpeech())
    XCTAssertFalse(server.toggleSpeechPause())
    try? FileManager.default.removeItem(at: root)
  }
}
