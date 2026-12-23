import AppKit
import XCTest
@testable import SkysuitApp

final class PanelAnchorTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-anchor-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func dataDir(_ root: URL) -> URL { AgentStatusFile.dataDir(root: root) }

  func testAnchorHangsThePanelDownFromItsTopLeft() {
    let size = NSSize(width: 200, height: 80)
    let anchor = PanelAnchor(x: 300, top: 700)
    let f = anchor.frame(size: size)
    XCTAssertEqual(f.minX, 300)
    XCTAssertEqual(f.maxY, 700)
    XCTAssertEqual(f.width, 200)
    XCTAssertEqual(f.height, 80)
    XCTAssertEqual(PanelAnchor.of(f), anchor)
    let taller = anchor.frame(size: NSSize(width: 200, height: 140))
    XCTAssertEqual(taller.maxY, 700)
    XCTAssertEqual(taller.minY, 560)
  }

  func testAnchorRoundTripsThroughItsFile() throws {
    let root = tempRoot()
    let dir = dataDir(root)
    XCTAssertNil(PanelAnchor.read(dir: dir, fileName: "timings-panel.json"))
    let a = PanelAnchor(x: 412.5, top: 905)
    PanelAnchor.write(a, dir: dir, fileName: "timings-panel.json")
    XCTAssertEqual(PanelAnchor.read(dir: dir, fileName: "timings-panel.json"), a)
    XCTAssertNil(PanelAnchor.read(dir: dir, fileName: "lens-panel.json"))
  }

  func testAnchorClampsSoThePanelStaysReachable() {
    let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
    let size = NSSize(width: 200, height: 100)
    let off = PanelAnchor(x: 5000, top: -500).clamped(size: size, screen: screen)
    XCTAssertLessThanOrEqual(CGFloat(off.x), 1000 - 48)
    XCTAssertGreaterThanOrEqual(CGFloat(off.top), 48)
    let ok = PanelAnchor(x: 300, top: 600).clamped(size: size, screen: screen)
    XCTAssertEqual(ok, PanelAnchor(x: 300, top: 600))
  }

  func testTimingsPanelReadsItsSavedAnchorAndKeepsTheTop() throws {
    let root = tempRoot()
    let saved = PanelAnchor(x: 320, top: 640)
    PanelAnchor.write(saved, dir: dataDir(root), fileName: TimingsPanel.anchorFileName)
    let panel = TimingsPanel(root: root)
    panel.render(nil)
    let f = panel.frame
    XCTAssertEqual(f.minX, saved.x, accuracy: 1)
    XCTAssertEqual(f.maxY, saved.top, accuracy: 1)
    let written = PanelAnchor.read(dir: dataDir(root), fileName: TimingsPanel.anchorFileName)
    XCTAssertEqual(written?.x ?? 0, saved.x, accuracy: 1)
    XCTAssertEqual(written?.top ?? 0, saved.top, accuracy: 1)
    panel.hide()
  }

  func testTranscriptPanelReadsItsSavedAnchorAndHangsUnderIt() throws {
    let root = tempRoot()
    let saved = PanelAnchor(x: 500, top: 700)
    PanelAnchor.write(saved, dir: dataDir(root), fileName: TranscriptPanel.anchorFileName)
    let panel = TranscriptPanel(root: root)
    let json = """
    {
      "at": "2026-12-15T10:00:06.000Z",
      "entries": [
        {"at":"2026-12-15T10:00:00.000Z","sourceId":"mic","sourceKind":"microphone","startedAt":"2026-12-15T09:59:58.000Z","endedAt":"2026-12-15T10:00:00.000Z","text":"hello room"}
      ]
    }
    """
    let dir = dataDir(root).appendingPathComponent("transcript", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try json.write(to: TranscriptFeed.path(in: dir), atomically: true, encoding: .utf8)
    let entries = try TranscriptFeed.read(dir: dir)
    panel.render(entries, now: TranscriptFeed.instant("2026-12-15T10:00:06.000Z")!)
    let f = panel.frame
    XCTAssertEqual(f.minX, saved.x, accuracy: 1)
    XCTAssertEqual(f.maxY, saved.top, accuracy: 1)
    XCTAssertEqual(f.width, TranscriptLayout.width, accuracy: 1)
    panel.setSuppressed(true)
  }

  func testAudioLayerReadsItsSavedAnchor() {
    let root = tempRoot()
    let saved = PanelAnchor(x: 150, top: 400)
    PanelAnchor.write(saved, dir: dataDir(root), fileName: AudioLayerPanel.anchorFileName)
    let layer = AudioLayerPanel(root: root)
    XCTAssertEqual(layer.frame.minX, saved.x, accuracy: 1)
    XCTAssertEqual(layer.frame.maxY, saved.top, accuracy: 1)
    layer.hide()
  }

  func testAudioLayerWaveformFollowsTheLevel() {
    let silent = AudioLayerView.barHeight(index: 3, level: 0, phase: 0.2)
    let loud = AudioLayerView.barHeight(index: 3, level: 0.9, phase: 0.2)
    XCTAssertEqual(silent, 0.08, accuracy: 0.001)
    XCTAssertGreaterThan(loud, silent)
    XCTAssertLessThanOrEqual(AudioLayerView.barHeight(index: 3, level: 1, phase: 0.75), 1.0)
    XCTAssertEqual(AudioLayerView.barCount, 24)
  }

  func testAvatarAnchorFileIsReadOnLaunch() {
    let root = tempRoot()
    let saved = PanelAnchor(x: 700, top: 600)
    PanelAnchor.write(saved, dir: dataDir(root), fileName: MuteBubblePanel.anchorFileName)
    let panel = MuteBubblePanel(root: root)
    XCTAssertEqual(panel.frame.minX, saved.x, accuracy: 1)
    XCTAssertEqual(panel.frame.maxY, saved.top, accuracy: 1)
    panel.hide()
  }
}
