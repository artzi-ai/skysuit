import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

final class VisionWebcamToggleTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-toggles-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func testVisionGateIsActiveOnlyWhenVisibleAndEnabled() {
    let gate = VisionGate()
    var seen: [Bool] = []
    gate.onChange { seen.append(gate.active) }
    XCTAssertEqual(seen, [true], "the callback fires once right away (shown + on at launch)")

    gate.setVisible(false)
    XCTAssertFalse(gate.active)
    XCTAssertEqual(seen, [true, false])
    gate.setVisible(false)
    XCTAssertEqual(seen.count, 2, "no spurious notify on an unchanged state")

    gate.setVisible(true)
    XCTAssertTrue(gate.active)
    gate.setEnabled(false)
    XCTAssertFalse(gate.active, "the pill off stops the capture while the window stays shown")
    XCTAssertTrue(gate.visible)
    gate.setVisible(false)
    gate.setEnabled(true)
    XCTAssertFalse(gate.active, "shown again with the pill on ⇒ active")
  }

  func testWebcamGateEnabledIsThePill() {
    let gate = WebcamGate()
    var seen: [Bool] = []
    gate.onChange { seen.append(gate.active) }
    XCTAssertEqual(seen, [true])
    gate.setEnabled(false)
    XCTAssertFalse(gate.active)
    XCTAssertTrue(gate.visible, "the window stays shown")
    gate.set(false)
    XCTAssertFalse(gate.active)
    gate.setEnabled(true)
    XCTAssertFalse(gate.active, "pill back on but the window hidden ⇒ still off")
    gate.set(true)
    XCTAssertTrue(gate.active)
    XCTAssertEqual(seen, [true, false, false, false, true])
  }

  func testVisionToggleStateRoundTrip() {
    let dir = tempDir()
    XCTAssertNil(VisionToggleState.read(in: dir), "absent ⇒ on")
    XCTAssertEqual(VisionToggleState.path(in: dir).lastPathComponent, "vision.json")
    VisionToggleState.write(in: dir, enabled: false)
    XCTAssertEqual(VisionToggleState.read(in: dir)?.enabled, false)
    let raw = (try? String(contentsOf: VisionToggleState.path(in: dir), encoding: .utf8)) ?? ""
    XCTAssertTrue(raw.contains("\"enabled\":false"), "the file records the flag: \(raw)")
    VisionToggleState.write(in: dir, enabled: true)
    XCTAssertEqual(VisionToggleState.read(in: dir)?.enabled, true)
  }

  func testCameraToggleStateRoundTrip() {
    let dir = tempDir()
    XCTAssertNil(CameraToggleState.read(in: dir), "absent ⇒ on")
    XCTAssertEqual(CameraToggleState.path(in: dir).lastPathComponent, "enabled.json")
    CameraToggleState.write(in: dir, enabled: false)
    XCTAssertEqual(CameraToggleState.read(in: dir)?.enabled, false)
    CameraToggleState.write(in: dir, enabled: true)
    XCTAssertEqual(CameraToggleState.read(in: dir)?.enabled, true)
  }

  func testPanelVisibilityRoundTripAndFileNames() {
    let dir = tempDir()
    XCTAssertNil(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.agentViewFileName),
      "absent ⇒ shown")
    XCTAssertEqual(PanelVisibility.agentViewFileName, "agentview-visible.json")
    XCTAssertEqual(PanelVisibility.cameraViewFileName, "cameraview-visible.json")
    XCTAssertEqual(PanelVisibility.timingsFileName, "timings-visible.json")
    XCTAssertNil(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.timingsFileName),
      "absent ⇒ shown — the host keeps the timings HUD until it is turned off")
    PanelVisibility.write(in: dir, visible: false, fileName: PanelVisibility.timingsFileName)
    XCTAssertEqual(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.timingsFileName)?.visible, false,
      "a recorded screen writes timings-visible.json false and starts without the HUD")
    XCTAssertNil(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.agentViewFileName),
      "timings has its own file — the agent view is untouched")
    PanelVisibility.write(in: dir, visible: false, fileName: PanelVisibility.agentViewFileName)
    XCTAssertEqual(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.agentViewFileName)?.visible, false)
    XCTAssertNil(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.cameraViewFileName),
      "each window has its own file")
    PanelVisibility.write(in: dir, visible: true, fileName: PanelVisibility.agentViewFileName)
    XCTAssertEqual(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.agentViewFileName)?.visible, true)
    // the workboard's shown/hidden state has its own file 
    XCTAssertEqual(PanelVisibility.workboardFileName, "workboard-visible.json")
    XCTAssertNil(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.workboardFileName),
      "absent ⇒ hidden — the card is closed until he opens it")
    PanelVisibility.write(in: dir, visible: true, fileName: PanelVisibility.workboardFileName)
    XCTAssertEqual(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.workboardFileName)?.visible, true)
    PanelVisibility.write(in: dir, visible: false, fileName: PanelVisibility.workboardFileName)
    XCTAssertEqual(
      PanelVisibility.read(in: dir, fileName: PanelVisibility.workboardFileName)?.visible, false,
      "closing the card writes false — a restart keeps it hidden")
  }

  func testTheVisionPillReadsVisionOnAndVisionOff() {
    XCTAssertEqual(AgentViewText.visionToggleLabel(enabled: true), "vision on")
    XCTAssertEqual(AgentViewText.visionToggleLabel(enabled: false), "vision off")
  }

  func testTheVisionHeaderSaysVisionOffWhileSwitchedOff() {
    let now = Date(timeIntervalSince1970: 1_787_414_000)
    let at = now.addingTimeInterval(-1)
    XCTAssertEqual(
      AgentViewText.liveHeader(at: at, now: now, enabled: false), "WHAT I SEE · vision off")
    XCTAssertEqual(
      AgentViewText.liveHeader(at: at, now: now, enabled: true), "WHAT I SEE · live · 1 s ago")
    XCTAssertEqual(
      AgentViewText.liveHeader(at: at, now: now), "WHAT I SEE · live · 1 s ago",
      "enabled defaults to on — the earlier callers are unchanged")
  }

  func testTheVisionPillSitsInsideThePicturesTopRightCorner() {
    let bounds = NSRect(x: 0, y: 0, width: 380, height: 300)
    let aspect = AgentViewLayout.defaultAspect
    let pic = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    let toggle = AgentViewLayout.visionToggleRect(in: bounds, aspect: aspect)
    XCTAssertTrue(pic.contains(toggle), "the pill is inside the picture: \(toggle) in \(pic)")
    XCTAssertLessThan(pic.maxX - toggle.maxX, 20, "hugging the picture's right edge")
    XCTAssertLessThan(pic.maxY - toggle.maxY, 20, "hugging the picture's top edge")
  }

  func testTheWebcamPillReadsWebcamOnAndWebcamOff() {
    XCTAssertEqual(CameraViewText.enabledToggleLabel(enabled: true), "webcam on")
    XCTAssertEqual(CameraViewText.enabledToggleLabel(enabled: false), "webcam off")
  }

  func testTheCameraHeaderSaysCameraOffWhileSwitchedOff() {
    let now = Date(timeIntervalSince1970: 1_787_414_000)
    XCTAssertEqual(
      CameraViewText.header(frameAt: now, hasFrame: true, now: now, enabled: false),
      "WEBCAM · camera off", "the webcam preference is the gate ")
    XCTAssertTrue(
      CameraViewText.header(frameAt: now, hasFrame: true, now: now).hasPrefix("WEBCAM · live · "),
      "enabled defaults to on — the earlier callers are unchanged")
  }

  func testTheWebcamPillSitsInsideThePicturesTopLeftCorner() {
    let bounds = NSRect(x: 0, y: 0, width: 360, height: 240)
    let aspect = CameraViewLayout.defaultAspect
    let pic = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    let toggle = CameraViewLayout.enabledToggleRect(in: bounds, aspect: aspect)
    XCTAssertTrue(pic.contains(toggle), "the pill is inside the picture: \(toggle) in \(pic)")
    XCTAssertLessThan(toggle.minX - pic.minX, 20, "hugging the picture's left edge")
    XCTAssertLessThan(pic.maxY - toggle.maxY, 20, "hugging the picture's top edge")
    let depth = CameraViewLayout.depthToggleRect(in: bounds, aspect: aspect)
    XCTAssertFalse(
      toggle.intersects(depth), "the webcam pill (left) never covers the depth pill (right)")
  }
}
