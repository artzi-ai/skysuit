import AppKit
import XCTest
@testable import SkysuitApp

/// the Settings window opened 580 pt tall and could not be shrunk below 540,
/// and the Welcome pane's cards were taller than the window — no scroll view, so the Agent card
/// and the footer were clipped off the bottom.
final class WelcomePaneLayoutTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("welcome-layout-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func testWelcomePaneScrollsAndTheWindowOpensShorter() throws {
    let controller = SettingsWindowController(root: tempDir())
    controller.openPane(.welcome)
    let window = try XCTUnwrap(controller.windowForTesting)
    let contentHeight = window.contentRect(forFrameRect: window.frame).height
    XCTAssertEqual(contentHeight, SettingsWindowController.contentHeight, accuracy: 1)
    XCTAssertLessThanOrEqual(SettingsWindowController.contentHeight, 520, "the window opens shorter than 580")
    XCTAssertLessThanOrEqual(
      window.minSize.height, 460, "the window must be reducible below the old 540 pt floor")

    let scroll = try XCTUnwrap(controller.currentPaneView as? NSScrollView, "the Welcome pane must scroll")
    XCTAssertTrue(scroll.hasVerticalScroller)
    let doc = try XCTUnwrap(scroll.documentView)
    XCTAssertTrue(doc.isFlipped, "a non-flipped document view floats to the bottom in a tall window")
  }

  func testTheWelcomeHeadingSitsAtTheTopInATallWindow() throws {
    let controller = SettingsWindowController(root: tempDir())
    controller.openPane(.welcome)
    let window = try XCTUnwrap(controller.windowForTesting)
    let height: CGFloat = 900
    window.setContentSize(NSSize(width: SettingsWindowController.contentWidth, height: height))
    let content = try XCTUnwrap(window.contentView)
    window.orderFrontRegardless()
    content.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    content.layoutSubtreeIfNeeded()

    let scroll = try XCTUnwrap(controller.currentPaneView as? NSScrollView)
    let doc = try XCTUnwrap(scroll.documentView)
    func find(_ v: NSView, _ text: String) -> NSTextField? {
      if let tf = v as? NSTextField, tf.stringValue == text { return tf }
      for s in v.subviews { if let f = find(s, text) { return f } }
      return nil
    }
    let heading = try XCTUnwrap(find(doc, "Welcome to Skysuit"))
    let inContent = heading.convert(heading.bounds, to: content)
    XCTAssertEqual(
      inContent.maxY, content.bounds.height - 22, accuracy: 12,
      "the heading must sit at the top of the pane, not float down with the document")
    window.orderOut(nil)
  }
}
