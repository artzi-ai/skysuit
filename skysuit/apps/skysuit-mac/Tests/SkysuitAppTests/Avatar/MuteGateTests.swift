import Foundation
import XCTest
@testable import SkysuitApp

final class MuteGateTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-mutegate-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func testWriteReadRoundTrip() {
    let dir = tempDir()
    XCTAssertNil(MuteGate.read(in: dir), "no gate file yet = not muted (pre-gate behaviour)")
    let gate = MuteGate.write(dir: dir, muted: true, now: Date(timeIntervalSince1970: 1_797_378_097))
    XCTAssertTrue(gate.muted)
    XCTAssertEqual(MuteGate.read(in: dir), gate)
    XCTAssertEqual(MuteGate.path(in: dir).lastPathComponent, "mute.json")
    let raw = (try? String(contentsOf: MuteGate.path(in: dir), encoding: .utf8)) ?? ""
    XCTAssertTrue(raw.contains("\"muted\":true"), "the watchers read `muted`: \(raw)")
    MuteGate.write(dir: dir, muted: false)
    XCTAssertEqual(MuteGate.read(in: dir)?.muted, false)
  }

  func testRestoredMutedIsTheLastGateAndDefaultsMuted() {
    let dir = tempDir()
    XCTAssertTrue(MuteGate.restoredMuted(in: dir), "no gate file yet = muted (first launch)")
    MuteGate.write(dir: dir, muted: false)
    XCTAssertFalse(MuteGate.restoredMuted(in: dir), "unmuted resumes unmuted")
    MuteGate.write(dir: dir, muted: true)
    XCTAssertTrue(MuteGate.restoredMuted(in: dir), "muted resumes muted")
    try? Data("{not json".utf8).write(to: MuteGate.path(in: dir))
    XCTAssertTrue(MuteGate.restoredMuted(in: dir), "corrupt gate = muted, never a silent unmute")
  }

  func testMuteStateRestoreSeedsWithoutNotify() {
    let state = MuteState()
    XCTAssertTrue(state.isMuted, "a fresh flag starts muted")
    state.restore(false)
    XCTAssertFalse(state.isMuted, "restore seeds the saved state")
    var calls = 0
    state.onChange { calls += 1 }
    XCTAssertEqual(calls, 1, "onChange fires once right away with the restored state")
    XCTAssertFalse(state.isMuted)
  }

  func testHeaderStaysLiveWhileMuted() {
    // the HUD is VIEW ONLY: capture runs off the webcam preference,
    // so a muted suit still shows its frame and the header carries no mute note.
    let now = Date(timeIntervalSince1970: 0)
    XCTAssertEqual(
      CameraViewText.header(frameAt: now, hasFrame: true, now: now).hasPrefix("WEBCAM · live · "),
      true)
    XCTAssertEqual(
      CameraViewText.header(frameAt: now, hasFrame: false, now: now),
      "WEBCAM · no camera frame yet")
  }

  func testWebcamGateFlipsAndNotifies() {
    let gate = WebcamGate()
    var seen: [Bool] = []
    gate.onChange { seen.append(gate.visible) }
    XCTAssertEqual(seen, [true], "shown at launch — the callback fires once right away")
    gate.set(false)
    XCTAssertFalse(gate.visible)
    XCTAssertEqual(seen, [true, false])
    gate.set(false)
    XCTAssertEqual(seen, [true, false], "no spurious notify on an unchanged state")
    gate.set(true)
    XCTAssertTrue(gate.visible)
    XCTAssertEqual(seen, [true, false, true])
  }
}
