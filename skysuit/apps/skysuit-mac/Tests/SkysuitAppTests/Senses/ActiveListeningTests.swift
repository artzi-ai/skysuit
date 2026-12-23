import Foundation
import XCTest
@testable import SkysuitApp

/// THE ACTIVE-LISTENING MODEL:
///   master ON  ⇒ each sense streams iff its own preference is on (and its window is shown)
///   master OFF ⇒ all three stop regardless of the preferences, which are kept
/// The master is `MuteGate` / `MuteState` (`mute.json`); the preferences are
/// `MicGate` (`mic.json`) · `WebcamGate.enabled` (`camera/enabled.json`) ·
/// `VisionGate.enabled` (`vision.json`).
final class ActiveListeningTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-listening-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func testTheMasterOffStopsAllThreeSensesAndKeepsThePreferences() {
    let mic = MicGate()
    let cam = WebcamGate()
    let vision = VisionGate()
    // preferences on, all visible ⇒ all three active while listening
    XCTAssertTrue(mic.active)
    XCTAssertTrue(cam.active)
    XCTAssertTrue(vision.active)

    mic.setListening(false)
    cam.setListening(false)
    vision.setListening(false)
    XCTAssertFalse(mic.active, "active listening off ⇒ the mic stops")
    XCTAssertFalse(cam.active, "active listening off ⇒ the camera stops")
    XCTAssertFalse(vision.active, "active listening off ⇒ the screen capture stops")
    XCTAssertTrue(mic.enabled, "the mic preference is kept")
    XCTAssertTrue(cam.enabled, "the webcam preference is kept")
    XCTAssertTrue(vision.enabled, "the vision preference is kept")

    mic.setListening(true)
    cam.setListening(true)
    vision.setListening(true)
    XCTAssertTrue(mic.active)
    XCTAssertTrue(cam.active)
    XCTAssertTrue(vision.active)
  }

  func testActiveListeningWithOnePreferenceOffLeavesTheOthersOn() {
    let mic = MicGate()
    let cam = WebcamGate()
    let vision = VisionGate()
    mic.setEnabled(false)
    XCTAssertFalse(mic.active, "mic preference off while active ⇒ not hearing")
    XCTAssertTrue(cam.active, "seeing (camera) still runs")
    XCTAssertTrue(vision.active, "seeing (screen) still runs")
    cam.setEnabled(false)
    XCTAssertTrue(vision.active)
    vision.setEnabled(false)
    XCTAssertFalse(vision.active)
  }

  func testAPreferenceFlippedWhileActiveTakesEffectImmediately() {
    let cam = WebcamGate()
    var seen: [Bool] = []
    cam.onChange { seen.append(cam.active) }
    cam.setEnabled(false)
    XCTAssertEqual(cam.active, false, "webcam off while active stops the camera")
    cam.setEnabled(true)
    XCTAssertEqual(cam.active, true, "webcam back on while active starts it again")
    XCTAssertEqual(seen, [true, false, true])
    // and with the master off a preference flip never activates the camera
    cam.setListening(false)
    cam.setEnabled(false)
    cam.setEnabled(true)
    XCTAssertFalse(cam.active, "the master stays the gate")
  }

  func testTheVisionGateListensToTheMaster() {
    let gate = VisionGate()
    var seen: [Bool] = []
    gate.onChange { seen.append(gate.active) }
    gate.setListening(false)
    XCTAssertFalse(gate.active)
    gate.setEnabled(false)
    gate.setListening(true)
    XCTAssertFalse(gate.active, "master on but the vision preference is off")
    gate.setEnabled(true)
    XCTAssertTrue(gate.active)
    XCTAssertEqual(seen, [true, false, false, false, true])
  }

  func testMicToggleStateRoundTrip() {
    let dir = tempDir()
    XCTAssertNil(MicToggleState.read(in: dir), "absent ⇒ preferred on")
    XCTAssertEqual(MicToggleState.path(in: dir).lastPathComponent, "mic.json")
    MicToggleState.write(in: dir, enabled: false)
    XCTAssertEqual(MicToggleState.read(in: dir)?.enabled, false)
    let raw = (try? String(contentsOf: MicToggleState.path(in: dir), encoding: .utf8)) ?? ""
    XCTAssertTrue(raw.contains("\"enabled\":false"), "the file records the preference: \(raw)")
    MicToggleState.write(in: dir, enabled: true)
    XCTAssertEqual(MicToggleState.read(in: dir)?.enabled, true)
  }

  func testTheCameraWatchStopReasonNamesTheMasterFirst() {
    XCTAssertEqual(
      CameraWatchController.stopReason(listening: false, enabled: false, visible: false),
      "muted — active listening off — camera off", "the master is the strongest note")
    XCTAssertEqual(
      CameraWatchController.stopReason(listening: true, enabled: false, visible: true),
      "webcam off — camera off")
    XCTAssertEqual(
      CameraWatchController.stopReason(listening: true, enabled: true, visible: false),
      "webcam hidden — camera off")
  }

  func testCameraConsentNamesActiveListeningWhenTheMasterIsOff() {
    let dir = tempDir()
    MuteGate.write(dir: dir, muted: true)
    let cameraDir = dir.appendingPathComponent("camera", isDirectory: true)
    CameraToggleState.write(in: cameraDir, enabled: true)
    CameraVisibleState.write(cameraDir: cameraDir, visible: true)
    let refusal = CameraConsent.refusal(in: dir) ?? ""
    XCTAssertTrue(refusal.contains("muted"), "names the mode: \(refusal)")
    XCTAssertTrue(refusal.contains("active listening"), "names the master: \(refusal)")
    // master on + webcam preference on + shown ⇒ allowed
    MuteGate.write(dir: dir, muted: false)
    XCTAssertNil(CameraConsent.refusal(in: dir))
    // master on but the webcam preference off ⇒ refused by the preference
    CameraToggleState.write(in: cameraDir, enabled: false)
    XCTAssertEqual(CameraConsent.refusal(in: dir)?.contains("camera is off"), true)
  }
}
