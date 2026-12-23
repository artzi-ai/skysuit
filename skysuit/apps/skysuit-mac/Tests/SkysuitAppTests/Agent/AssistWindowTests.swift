import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

/// F1: the approval cards must sit ONE STEP ABOVE the live-caption floater.
/// `LiveCaptionPanel` is `.floating` (`Transcript/LiveCaptionPanel.swift`) and calls
/// `orderFrontRegardless()` on every transcript update; among equal window levels the last
/// call wins, and the caption bubble covered the assist card's title in shot 03
/// (`work/skysuit-assist-shots-vision-1225/NOTE.md` §F1).
final class AssistWindowTests: XCTestCase {
  private let floating = NSWindow.Level.floating.rawValue

  func testTheAssistApprovalCardSitsAboveTheLiveCaptionFloater() {
    _ = NSApplication.shared
    let controller = AssistCardController()
    let panel = controller.build()
    XCTAssertGreaterThan(
      panel.level.rawValue, floating,
      "the assist approval card must sit above the .floating live-caption panel ")
  }

  func testTheCommandApprovalCardSitsAboveTheLiveCaptionFloater() {
    _ = NSApplication.shared
    let root = URL(fileURLWithPath: "/tmp/sw-card-level-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let controller = CommandApprovalController(root: root)
    let panel = controller.buildPanel()
    XCTAssertGreaterThan(
      panel.level.rawValue, floating,
      "the command approval card must sit above the .floating live-caption panel ")
  }
}
