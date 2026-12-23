import XCTest
@testable import SkysuitApp

final class AgentStatusTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-status-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func testEscapeTwiceFiresOnlyWithinTheWindow() {
    var fired: [(String, Date)] = []
    let detector = EscapeStopDetector(window: 1.5)
    detector.onStop = { by, at in fired.append((by, at)) }
    let t0 = Date(timeIntervalSince1970: 1_000)

    XCTAssertFalse(detector.escape(at: t0), "first Escape arms, never fires")
    XCTAssertTrue(detector.escape(at: t0.addingTimeInterval(0.9)), "second Escape within 1.5 s fires")
    XCTAssertEqual(fired.count, 1)
    XCTAssertEqual(fired[0].0, "escape-twice")

    XCTAssertFalse(detector.escape(at: t0.addingTimeInterval(3.0)), "a lone Escape after the reset arms again")
    XCTAssertFalse(detector.escape(at: t0.addingTimeInterval(5.0)), "5 s apart is not a double press")
    XCTAssertTrue(detector.escape(at: t0.addingTimeInterval(5.4)), "0.4 s after the arm fires")
    XCTAssertEqual(fired.count, 2)

    detector.reset()
    XCTAssertFalse(detector.escape(at: t0.addingTimeInterval(7.0)))
    XCTAssertEqual(fired.count, 2, "reset drops a half press")
  }

  func testBubblePresentationMapsAgentStatesAndMuteFlag() {
    XCTAssertEqual(BubblePresentation.state(agent: nil, muted: true), "idle")
    XCTAssertEqual(BubblePresentation.state(agent: nil, muted: false), "listening")

    XCTAssertEqual(BubblePresentation.state(agent: "thinking", muted: true), "thinking")

    XCTAssertEqual(BubblePresentation.state(agent: "acting", muted: true), "acting")
    XCTAssertEqual(BubblePresentation.state(agent: "paused", muted: true), "paused")

    XCTAssertEqual(BubblePresentation.state(agent: "stopped", muted: true), "stopped")
    XCTAssertEqual(BubblePresentation.state(agent: "idle", muted: false), "listening")
  }

  func testStoppedAndIdleAreRestingFacesNotAwake() {
    XCTAssertFalse(BubblePresentation.isAwake("idle"))
    XCTAssertFalse(BubblePresentation.isAwake("stopped"))
    XCTAssertTrue(BubblePresentation.isAwake("listening"))
    XCTAssertTrue(BubblePresentation.isAwake("thinking"))
    XCTAssertTrue(BubblePresentation.isAwake("acting"))
    XCTAssertTrue(BubblePresentation.isAwake("paused"))
  }

  func testStatusFileReadsWhatTheHarnessWrites() throws {
    let dir = tempDir()
    XCTAssertNil(try AgentStatusFile.read(dir: dir), "missing file = no turn yet")

    let json = """
    { "at": "2026-12-15T14:10:00.000Z", "state": "paused", "since": "2026-12-15T14:10:00.000Z",
      "turn": 2, "utterance": "click send", "tool": "pointer.click", "note": "pausing 3000 ms before pointer.click" }
    """
    try json.write(to: AgentStatusFile.path(in: dir), atomically: true, encoding: .utf8)
    let feed = try AgentStatusFile.read(dir: dir)
    XCTAssertEqual(feed?.state, "paused")
    XCTAssertEqual(feed?.tool, "pointer.click")
    XCTAssertEqual(feed?.turn, 2)
    XCTAssertEqual(feed?.utterance, "click send")
  }

  func testWriteStopCreatesTheSignalFileWithEpochMilliseconds() throws {
    let dir = tempDir()
    let ms = AgentStatusFile.writeStop(dir: dir, by: "escape-twice", now: Date(timeIntervalSince1970: 1_000))
    XCTAssertEqual(ms, 1_000_000, accuracy: 0.5)
    let file = AgentStatusFile.stopPath(in: dir)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    XCTAssertEqual(obj?["by"] as? String, "escape-twice")
    XCTAssertEqual((obj?["at"] as? NSNumber)?.doubleValue ?? 0, 1_000_000, accuracy: 0.5)
  }

  func testStatusControllerReloadsAndLogsChangesOnce() throws {
    let rig = tempDir()
    try FileManager.default.createDirectory(at: rig.appendingPathComponent("config"), withIntermediateDirectories: true)
    try #"{ "directories": { "data": "./d" } }"#.write(
      to: rig.appendingPathComponent("config/skysuit.config.json"), atomically: true, encoding: .utf8)
    let dataDir = rig.appendingPathComponent("d", isDirectory: true)
    try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)

    var seen: [String?] = []
    let c = AgentStatusController(root: rig) { _ in }
    c.onChange = { seen.append($0?.state) }
    c.reload()
    XCTAssertNil(c.status)
    XCTAssertEqual(seen, [nil])

    let at = "2026-12-15T14:10:00.000Z"
    try #"{ "at": "\#(at)", "state": "thinking", "since": "\#(at)", "turn": 1 }"#.write(
      to: AgentStatusFile.path(in: dataDir), atomically: true, encoding: .utf8)
    c.reload()
    XCTAssertEqual(c.status?.state, "thinking")
    XCTAssertEqual(seen, [nil, "thinking"])
    c.reload()
    XCTAssertEqual(seen.count, 2, "same signature = no second callback")

    try #"{ "at": "\#(at)", "state": "acting", "since": "\#(at)", "turn": 1, "tool": "pointer.click" }"#.write(
      to: AgentStatusFile.path(in: dataDir), atomically: true, encoding: .utf8)
    c.reload()
    XCTAssertEqual(c.status?.state, "acting")
    XCTAssertEqual(c.status?.tool, "pointer.click")
    XCTAssertEqual(seen, [nil, "thinking", "acting"])

    c.reload(force: true)
    XCTAssertEqual(seen, [nil, "thinking", "acting", "acting"])
  }

  func testTheLensIsHalfTheNotchWidth() {
    XCTAssertEqual(MuteBubblePanel.lensDiameter(notchWidth: 220), 110)
    XCTAssertEqual(MuteBubblePanel.lensDiameter(notchWidth: nil), 88)
    XCTAssertEqual(MuteBubblePanel.lensPadding, 50, "the outer ring's padding")
    let size = MuteBubblePanel.size
    XCTAssertEqual(size.width, size.height, "the panel is square")
    XCTAssertEqual(size.width, MuteBubblePanel.lensDiameter(notchWidth: MuteBubblePanel.notchWidth(for: NSScreen.main ?? NSScreen.screens.first)) + 2 * MuteBubblePanel.lensPadding, "the panel is the lens plus its padding")
    XCTAssertGreaterThanOrEqual(size.width, 44)
    if let screen = NSScreen.main, let notch = MuteBubblePanel.notchWidth(for: screen) {
      XCTAssertEqual(MuteBubblePanel.lensDiameter(for: screen), (notch * 0.5).rounded(), accuracy: 0.001)
      XCTAssertGreaterThan(notch, 100)
    }
    let view = MuteBubbleView(frame: NSRect(origin: .zero, size: size))
    let lensR = MuteBubblePanel.lensDiameter(for: NSScreen.main ?? NSScreen.screens.first) / 2
    let c = NSPoint(x: size.width / 2, y: size.height / 2)
    XCTAssertEqual(view.hitTest(c), view)
    XCTAssertEqual(view.hitTest(NSPoint(x: c.x, y: c.y + lensR - 1)), view, "the round lens takes the click")
    XCTAssertNil(view.hitTest(NSPoint(x: c.x, y: c.y + lensR + 2)), "the padding passes through")
    XCTAssertNil(view.hitTest(NSPoint(x: 1, y: 1)), "the corner passes through — only the lens takes the click")
    if let screen = NSScreen.main ?? NSScreen.screens.first {
      let origin = MuteBubblePanel.origin(for: screen)
      let s = MuteBubblePanel.size(for: screen)
      XCTAssertLessThanOrEqual(origin.y + s.height, screen.frame.maxY + 0.001, "no part of the panel is off the top of the screen")
      let lensTop = origin.y + s.height - MuteBubblePanel.lensPadding
      XCTAssertGreaterThanOrEqual(screen.frame.maxY - lensTop, MuteBubblePanel.lensPadding - 0.001, "the ring has its padding above it")
      XCTAssertLessThanOrEqual(lensTop, screen.visibleFrame.maxY + 0.001, "the lens sits below the menu bar")
      XCTAssertGreaterThanOrEqual(MuteBubblePanel.lensTopInset(for: screen), 0)
    }
  }

  func testLensFocusFeedDrivesTheFocusAndClamps() throws {
    let root = tempDir()
    try FileManager.default.createDirectory(at: root.appendingPathComponent("config"), withIntermediateDirectories: true)
    try #"{"identity":{"skin":"default"},"directories":{"data":"./data"}}"#.write(
      to: root.appendingPathComponent("config/skysuit.config.json"), atomically: true, encoding: .utf8)
    let c = LensFocusController(root: root)
    c.reload()
    XCTAssertEqual(c.focus, SkinGlyph.defaultFocus, accuracy: 0.001, "no file = the default focus")
    let dataDir = root.appendingPathComponent("data", isDirectory: true)
    try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    var seen: [Double] = []
    c.onChange = { seen.append($0) }
    try #"{"at":"2026-12-15T14:00:00Z","focus":0.8}"#.write(
      to: dataDir.appendingPathComponent("lens.json"), atomically: true, encoding: .utf8)
    c.reload()
    XCTAssertEqual(c.focus, 0.8, accuracy: 0.001)
    XCTAssertEqual(seen.count, 1)
    c.reload()
    XCTAssertEqual(seen.count, 1, "same value = no second callback")
    try #"{"focus":2.5}"#.write(
      to: dataDir.appendingPathComponent("lens.json"), atomically: true, encoding: .utf8)
    c.reload()
    XCTAssertEqual(c.focus, 1.0, accuracy: 0.001, "clamped to 0…1")
    XCTAssertEqual(seen.count, 2)
  }

  func testLensEaseGlidesTowardTheTargetWithoutJumpingOrOvershooting() {
    let one = LensEase.step(current: 0, target: 1, dt: 1.0 / 24.0)
    XCTAssertGreaterThan(one, 0.0)
    XCTAssertLessThan(one, 0.5, "one frame is a step on the glide, not a jump to the target")

    var v = 0.0
    for _ in 0..<24 {
      let next = LensEase.step(current: v, target: 1, dt: 1.0 / 24.0)
      XCTAssertGreaterThanOrEqual(next, v, "the glide never backs up")
      XCTAssertLessThanOrEqual(next, 1.0, "and never overshoots")
      v = next
    }
    XCTAssertGreaterThan(v, 0.99, "inside 1 s of the tick the lens is at the reading")

    let a = LensEase.step(current: 0, target: 1, dt: 0.5 / 24.0)
    let b = LensEase.step(current: a, target: 1, dt: 0.5 / 24.0)
    XCTAssertEqual(b, LensEase.step(current: 0, target: 1, dt: 1.0 / 24.0), accuracy: 0.0001)

    XCTAssertEqual(LensEase.step(current: 1, target: 1, dt: 0.1), 1, accuracy: 0.0001)
    XCTAssertEqual(LensEase.step(current: 0.4, target: 0.9, dt: 0), 0.4, accuracy: 0.0001)
    XCTAssertEqual(LensEase.step(current: 0.5, target: 2, dt: 1), 1, accuracy: 0.0001)
    XCTAssertEqual(LensEase.step(current: 0.5, target: -2, dt: 1), 0, accuracy: 0.0001)
  }
}
