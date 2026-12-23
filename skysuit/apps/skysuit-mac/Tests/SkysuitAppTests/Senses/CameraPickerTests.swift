import Foundation
import XCTest
@testable import SkysuitApp

/// Webcam ▸ Camera: the device rows, the checked pick, the pref file the watch helper reads,
/// and the relay source's `/cameras.json` shape.
final class CameraPickerTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-camerapicker-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private let mac = CameraDeviceInfo(name: "MacBook Pro Camera", uniqueId: "AAA-1", model: "BuiltIn", connected: true)
  private let phone = CameraDeviceInfo(name: "elismini Camera", uniqueId: "BBB-2", model: "iPhone14,4", connected: true)

  func testRowsStartWithAutoThenEveryDevice() {
    let rows = CameraPicker.rows(devices: [mac, phone], selected: nil)
    XCTAssertEqual(rows.map(\.title), ["Auto (built-in)", "MacBook Pro Camera", "elismini Camera"])
    XCTAssertEqual(rows.map(\.checked), [true, false, false], "an absent pref is Auto")
    XCTAssertEqual(rows.first?.camera, CameraPicker.autoName)
  }

  func testAutoAndNamedAndUniqueIdChecks() {
    XCTAssertEqual(
      CameraPicker.rows(devices: [mac, phone], selected: "auto").map(\.checked), [true, false, false])
    XCTAssertEqual(
      CameraPicker.rows(devices: [mac, phone], selected: "").map(\.checked), [true, false, false])
    XCTAssertEqual(
      CameraPicker.rows(devices: [mac, phone], selected: "elismini Camera").map(\.checked),
      [false, false, true])
    XCTAssertEqual(
      CameraPicker.rows(devices: [mac, phone], selected: "bbb-2").map(\.checked), [false, false, true],
      "a uniqueId pref checks that camera too")
  }

  func testRowsWithNoDevicesStillOfferAuto() {
    let rows = CameraPicker.rows(devices: [], selected: "auto")
    XCTAssertEqual(rows.map(\.title), ["Auto (built-in)"])
    XCTAssertEqual(rows.map(\.checked), [true])
  }

  func testWritePrefRoundTripsThroughDeviceJSON() {
    let dir = tempDir().appendingPathComponent("camera", isDirectory: true)
    let pref = CameraPicker.writePref(cameraDir: dir, camera: "elismini Camera")
    XCTAssertEqual(pref.camera, "elismini Camera")
    XCTAssertNotNil(pref.at)
    XCTAssertEqual(CameraDevicePref.path(cameraDir: dir).lastPathComponent, "device.json")
    XCTAssertEqual(CameraDevicePref.read(cameraDir: dir)?.camera, "elismini Camera")
    CameraPicker.writePref(cameraDir: dir, camera: CameraPicker.autoName)
    XCTAssertEqual(CameraDevicePref.read(cameraDir: dir)?.camera, "auto")
  }

  func testRelaySourceIsReadOnlyWhenTheFileNamesAURL() {
    let cameraDir = tempDir()
    XCTAssertNil(RelayCameraSource.read(cameraDir: cameraDir), "no relay.json ⇒ local cameras")
    try? Data(#"{"url":"http://192.168.64.1:7373/","intervalMs":500}"#.utf8)
      .write(to: RelayCameraSource.path(cameraDir: cameraDir))
    XCTAssertEqual(RelayCameraSource.read(cameraDir: cameraDir)?.url, "http://192.168.64.1:7373")
    try? Data(#"{"url":"   "}"#.utf8).write(to: RelayCameraSource.path(cameraDir: cameraDir))
    XCTAssertNil(RelayCameraSource.read(cameraDir: cameraDir), "an empty url is no relay")
  }

  func testTheRelayCameraListDecodesAndToleratesMissingFields() throws {
    let json = """
      {"at":"2026-12-26T15:30:00.000Z","selected":"elismini Camera",
       "devices":[{"name":"MacBook Pro Camera","uniqueId":"AAA-1","model":"BuiltIn","connected":true},
                  {"name":"elismini Camera"}]}
      """
    let list = try JSONDecoder().decode(CameraDeviceList.self, from: Data(json.utf8))
    XCTAssertEqual(list.devices.map(\.name), ["MacBook Pro Camera", "elismini Camera"])
    XCTAssertEqual(list.selected, "elismini Camera")
    XCTAssertNil(list.devices[1].uniqueId)
    XCTAssertEqual(list.devices[0].connected, true)
  }

  // MARK: - multi-cam at once 

  func testMultiCamSlugsAreDirectorySafe() {
    XCTAssertEqual(CameraWatchPlan.slug("MacBook Pro Camera"), "macbook-pro-camera")
    XCTAssertEqual(CameraWatchPlan.slug("elismini Camera"), "elismini-camera")
    XCTAssertEqual(CameraWatchPlan.slug("  USB  Cam #2 "), "usb-cam-2")
    XCTAssertEqual(CameraWatchPlan.slug("***"), "")
  }

  func testMultiCamPrimaryFollowsTheHelperPickAndExtrasAreEveryOtherConnectedCamera() {
    XCTAssertEqual(CameraWatchPlan.primary(devices: [phone, mac], pref: "")?.name, "MacBook Pro Camera")
    XCTAssertEqual(CameraWatchPlan.primary(devices: [mac, phone], pref: "auto")?.name, "MacBook Pro Camera")
    XCTAssertEqual(CameraWatchPlan.primary(devices: [mac, phone], pref: "elismini")?.name, "elismini Camera")
    XCTAssertEqual(CameraWatchPlan.primary(devices: [mac, phone], pref: "BBB-2")?.name, "elismini Camera")
    // auto ⇒ the phone is the extra; a phone primary ⇒ the MacBook is the extra
    XCTAssertEqual(CameraWatchPlan.extras(devices: [mac, phone], pref: "").map(\.slug), ["elismini-camera"])
    XCTAssertEqual(CameraWatchPlan.extras(devices: [mac, phone], pref: "elismini Camera").map(\.slug), ["macbook-pro-camera"])
    // a disconnected camera is not watched; a slug collision gets a suffix
    let gone = CameraDeviceInfo(name: "USB Cam", uniqueId: "CCC-3", model: "USB", connected: false)
    XCTAssertEqual(CameraWatchPlan.extras(devices: [mac, phone, gone], pref: "").map(\.slug), ["elismini-camera"])
    let twin = CameraDeviceInfo(name: "elismini Camera", uniqueId: "DDD-4", model: "iPhone", connected: true)
    XCTAssertEqual(
      CameraWatchPlan.extras(devices: [mac, phone, twin], pref: "").map(\.slug),
      ["elismini-camera", "elismini-camera-2"])
  }

  func testMultiCamIndexFileRoundTripsThroughCamsIndexJSON() {
    let cameraDir = tempDir().appendingPathComponent("camera", isDirectory: true)
    let devices = [mac, phone]
    let primary = CameraWatchPlan.primary(devices: devices, pref: "")!
    let extras = CameraWatchPlan.extras(devices: devices, pref: "")
    CameraWatchPlan.writeIndex(cameraDir: cameraDir, primary: primary, extras: extras)
    let idx = CameraWatchPlan.readIndex(cameraDir: cameraDir)
    XCTAssertEqual(CameraWatchPlan.indexPath(cameraDir: cameraDir).path.hasSuffix("camera/cams/index.json"), true)
    XCTAssertEqual(idx?.primary, "macbook-pro-camera")
    XCTAssertEqual(idx?.cameras.map(\.slug), ["macbook-pro-camera", "elismini-camera"])
    XCTAssertEqual(idx?.cameras.map(\.primary), [true, false])
    XCTAssertEqual(idx?.cameras[1].name, "elismini Camera")
  }
}
