import XCTest
@testable import SkysuitApp

/// The ONE camera consent check: `observe camera` (and the camera-mac plugin,
/// reading the same file) allows only when the webcam preference
/// (`camera/enabled.json`) is explicitly on, and fails closed when that state
/// file is missing or unreadable. The webcam is its own stream: mute.json (active listening) and camera/visible.json (the HUD, view
/// only) are NOT camera gates.
final class CameraConsentTests: XCTestCase {
  private func tempDataDir() -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-camera-consent-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func writeConsent(_ dir: URL, muted: Bool = false, enabled: Bool = true, visible: Bool = true) {
    MuteGate.write(dir: dir, muted: muted)
    let cameraDir = dir.appendingPathComponent("camera", isDirectory: true)
    CameraToggleState.write(in: cameraDir, enabled: enabled)
    CameraVisibleState.write(cameraDir: cameraDir, visible: visible)
  }

  func testConsentAllowsWhenTheWebcamPreferenceIsOn() {
    let dir = tempDataDir()
    writeConsent(dir)
    XCTAssertNil(CameraConsent.refusal(in: dir))
  }

  func testConsentIgnoresMuteAndHudVisibility() {
    let dir = tempDataDir()
    // active listening off (mute.json) does not stop the webcam — the agent can look in a turn
    writeConsent(dir, muted: true)
    XCTAssertNil(CameraConsent.refusal(in: dir))
    // the HUD shown/hidden is view only — it never stops the camera
    writeConsent(dir, visible: false)
    XCTAssertNil(CameraConsent.refusal(in: dir))
  }

  func testConsentRefusesTheWebcamPreferenceOff() {
    let dir = tempDataDir()
    writeConsent(dir, enabled: false)
    XCTAssertEqual(CameraConsent.refusal(in: dir)?.contains("camera is off"), true)
  }

  func testConsentFailsClosedWhenEnabledIsMissing() {
    let dir = tempDataDir()
    // nothing written at all — an unknown state never means "allowed"
    XCTAssertEqual(CameraConsent.refusal(in: dir)?.contains("camera/enabled.json missing"), true)
    // mute.json alone does not make it allowed
    MuteGate.write(dir: dir, muted: false)
    XCTAssertEqual(CameraConsent.refusal(in: dir)?.contains("camera/enabled.json missing"), true)
    let cameraDir = dir.appendingPathComponent("camera", isDirectory: true)
    CameraToggleState.write(in: cameraDir, enabled: true)
    XCTAssertNil(CameraConsent.refusal(in: dir))
  }

  func testConsentFailsClosedOnAnUnreadableEnabledFile() {
    let dir = tempDataDir()
    writeConsent(dir)
    try? "{not json".write(
      to: dir.appendingPathComponent("camera/enabled.json"), atomically: true, encoding: .utf8)
    XCTAssertEqual(CameraConsent.refusal(in: dir)?.contains("camera/enabled.json missing or unreadable"), true)
  }
}
