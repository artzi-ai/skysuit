import AVFoundation
import XCTest
@testable import SkysuitApp

final class PermissionsScreenTests: XCTestCase {
  func testEveryPermissionNamesItsExactSwitchPath() {
    XCTAssertEqual(
      PermissionKind.allCases.map(\.title),
      ["Microphone", "Screen Recording", "Camera", "Accessibility"])
    XCTAssertEqual(
      PermissionKind.microphone.instruction,
      "System Settings → Privacy & Security → Microphone → turn on Skysuit")
    XCTAssertEqual(
      PermissionKind.screenRecording.instruction,
      "System Settings → Privacy & Security → Screen Recording → turn on Skysuit")
    XCTAssertEqual(
      PermissionKind.camera.instruction,
      "System Settings → Privacy & Security → Camera → turn on Skysuit")
    XCTAssertEqual(
      PermissionKind.accessibility.instruction,
      "System Settings → Privacy & Security → Accessibility → turn on Skysuit")
    for kind in PermissionKind.allCases {
      XCTAssertFalse(kind.why.isEmpty, "\(kind) has no why line")
    }
  }

  func testSettingsDeepLinksPointAtTheRightPrivacyPane() {
    let expected: [PermissionKind: String] = [
      .microphone: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
      .screenRecording: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
      .camera: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera",
      .accessibility: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
    ]
    for kind in PermissionKind.allCases {
      XCTAssertEqual(kind.settingsURL.absoluteString, expected[kind])
    }
  }

  func testGrantedShowsCheckmarkAndAllowedBadge() {
    XCTAssertTrue(PermissionGrant.granted.isGranted)
    XCTAssertEqual(PermissionGrant.granted.badge, "Allowed")
    XCTAssertEqual(PermissionGrant.granted.symbolName, "checkmark.circle.fill")
    for other: PermissionGrant in [.notDetermined, .denied, .restricted] {
      XCTAssertFalse(other.isGranted)
      XCTAssertNotEqual(other.badge, "Allowed")
      XCTAssertEqual(other.symbolName, "circle")
    }
  }

  func testAskMacOSOnlyOffersWhereThePromptExists() {
    for kind in [PermissionKind.microphone, .camera] {
      XCTAssertTrue(kind.canAsk(in: .notDetermined))
      XCTAssertFalse(kind.canAsk(in: .denied), "requestAccess is a no-op once denied — send the user to Settings")
      XCTAssertFalse(kind.canAsk(in: .granted))
    }
    for kind in [PermissionKind.screenRecording, .accessibility] {
      XCTAssertTrue(kind.canAsk(in: .denied))
      XCTAssertFalse(kind.canAsk(in: .granted))
    }
  }

  func testAVAuthorizationStatusMapsToTheGrantStates() {
    XCTAssertEqual(PermissionsProbe.map(.authorized), .granted)
    XCTAssertEqual(PermissionsProbe.map(.notDetermined), .notDetermined)
    XCTAssertEqual(PermissionsProbe.map(.denied), .denied)
    XCTAssertEqual(PermissionsProbe.map(.restricted), .restricted)
  }

  func testSnapshotNamesAllFourPermissions() {
    let snap = PermissionsProbe.snapshot()
    XCTAssertEqual(Set(snap.keys), Set(PermissionKind.allCases.map(\.rawValue)))
    let allowed: Set<String> = ["granted", "notDetermined", "denied", "restricted"]
    for (_, value) in snap { XCTAssertTrue(allowed.contains(value)) }
  }

  func testFirstRunShowsOnceThenStaysQuiet() {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-permissions-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertFalse(PermissionsFirstRun.hasShown(in: dir))
    XCTAssertTrue(PermissionsFirstRun.markShown(in: dir))
    XCTAssertTrue(PermissionsFirstRun.hasShown(in: dir))
    let body = (try? Data(contentsOf: PermissionsFirstRun.path(in: dir)))
      .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    XCTAssertNotNil(body?["at"] as? String)
  }

  private func greenPixels(of row: PermissionRowView) -> Int {
    row.frame = NSRect(x: 0, y: 0, width: 656, height: 140)
    row.layoutSubtreeIfNeeded()
    guard let rep = row.bitmapImageRepForCachingDisplay(in: row.bounds) else { return -1 }
    row.cacheDisplay(in: row.bounds, to: rep)
    var count = 0
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
          if c.greenComponent > 0.55 && c.greenComponent > c.redComponent + 0.2 && c.greenComponent > c.blueComponent + 0.1 { count += 1 }
        }
      }
    }
    return count
  }

  func testARowDrawsTheGreenTickOnlyWhenGranted() {
    let row = PermissionRowView(kind: .camera)
    row.appearance = NSAppearance(named: .darkAqua)
    row.apply(.granted)
    let granted = greenPixels(of: row)
    row.apply(.notDetermined)
    let idle = greenPixels(of: row)
    XCTAssertGreaterThan(granted, 40, "a granted row carries the green checkmark (got \(granted) green px)")
    XCTAssertEqual(idle, 0, "an ungranted row must not draw a green checkmark (got \(idle) green px)")
  }

  func testOnlyScreenRecordingCarriesTheRelaunchNote() {
    XCTAssertNotNil(PermissionKind.screenRecording.relaunchNote)
    XCTAssertNil(PermissionKind.microphone.relaunchNote)
    XCTAssertNil(PermissionKind.camera.relaunchNote)
    XCTAssertNil(PermissionKind.accessibility.relaunchNote)
  }

  private func buttons(in view: NSView) -> [NSButton] {
    var out: [NSButton] = []
    if let button = view as? NSButton { out.append(button) }
    for sub in view.subviews { out.append(contentsOf: buttons(in: sub)) }
    return out
  }

  /// the first-run permissions window carries a Done button at the bottom
  /// (the title-bar X was not enough) and pressing it closes the window.
  func testTheWindowHasADoneButtonAtTheBottomThatClosesIt() {
    _ = NSApplication.shared
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-permissions-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let controller = PermissionsWindowController(dir: dir)
    guard let window = controller.windowForTesting(), let root = window.contentView else {
      return XCTFail("the permissions window did not build")
    }
    defer { window.close() }

    let all = buttons(in: root)
    guard let done = all.first(where: { $0.identifier?.rawValue == "permissions.done" }) else {
      return XCTFail("no Done button in the permissions window: \(all.map(\.title))")
    }
    XCTAssertEqual(done.title, "Done")
    XCTAssertEqual(done.keyEquivalent, "\r", "Return presses Done")

    // AppKit's origin is bottom-left: the button sits below every permission row.
    let frame = done.convert(done.bounds, to: root)
    XCTAssertLessThan(frame.maxY, root.bounds.height * 0.25, "Done must sit at the bottom of the window")
    for row in root.subviews.compactMap({ $0 as? NSStackView }).flatMap(\.arrangedSubviews).compactMap({ $0 as? PermissionRowView }) {
      let rowFrame = row.convert(row.bounds, to: root)
      XCTAssertGreaterThanOrEqual(rowFrame.minY, frame.maxY, "Done must sit below the \(row.kind.rawValue) row")
    }

    controller.show()
    XCTAssertTrue(controller.isVisible)
    done.performClick(nil)
    XCTAssertFalse(controller.isVisible, "Done closes the permissions window")
  }
}
