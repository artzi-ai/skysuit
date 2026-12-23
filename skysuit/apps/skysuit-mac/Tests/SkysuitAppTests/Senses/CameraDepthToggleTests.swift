import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

final class CameraDepthToggleTests: XCTestCase {
  private func tempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-depthview-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func testViewFlagRoundTrip() {
    let dir = tempDir()
    XCTAssertNil(CameraDepthView.read(in: dir), "absent ⇒ on (the default the earlier ask set)")
    let off = CameraDepthView.write(in: dir, showsDepth: false)
    XCTAssertFalse(off.showsDepth)
    XCTAssertEqual(CameraDepthView.path(in: dir).lastPathComponent, "depth-view.json")
    XCTAssertEqual(CameraDepthView.read(in: dir)?.showsDepth, false)
    let raw = (try? String(contentsOf: CameraDepthView.path(in: dir), encoding: .utf8)) ?? ""
    XCTAssertTrue(raw.contains("\"showsDepth\":false"), "the file records the flag: \(raw)")
    CameraDepthView.write(in: dir, showsDepth: true)
    XCTAssertEqual(CameraDepthView.read(in: dir)?.showsDepth, true)
  }

  func testThePillReadsDepthOnAndDepthOff() {
    XCTAssertEqual(CameraViewText.depthToggleLabel(showsDepth: true), "depth on")
    XCTAssertEqual(CameraViewText.depthToggleLabel(showsDepth: false), "depth off")
  }

  func testThePillSitsInsideThePicturesTopRightCorner() {
    let bounds = NSRect(x: 0, y: 0, width: 360, height: 240)
    let aspect = CameraViewLayout.defaultAspect
    let pic = AgentViewLayout.imageRect(in: bounds, aspect: aspect)
    let toggle = CameraViewLayout.depthToggleRect(in: bounds, aspect: aspect)
    XCTAssertTrue(pic.contains(toggle), "the pill is inside the picture: \(toggle) in \(pic)")
    XCTAssertLessThan(pic.maxX - toggle.maxX, 20, "hugging the picture's right edge")
    XCTAssertLessThan(pic.maxY - toggle.maxY, 20, "hugging the picture's top edge")
  }

  func testTheHeaderSaysDepthMapOnlyWhileItIsShown() {
    let now = Date(timeIntervalSince1970: 1_797_414_000)
    let on = CameraViewText.header(
      frameAt: now, hasFrame: true, now: now, showsDepth: true)
    let off = CameraViewText.header(
      frameAt: now, hasFrame: true, now: now, showsDepth: false)
    XCTAssertTrue(on.hasSuffix(" · depth map"))
    XCTAssertFalse(off.contains("depth map"), "plain camera picture header: \(off)")
  }
}
