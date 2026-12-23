import AppKit
import XCTest
@testable import SkysuitApp

/// hovering a toggle in the menubar icon menu highlights the on-screen
/// element it controls (or ghosts where it would appear when it is off).
final class MenuPreviewTests: XCTestCase {
  private let timingsFrame = NSRect(x: 40, y: 60, width: 260, height: 120)
  private let debugFrame = NSRect(x: 800, y: 600, width: 560, height: 420)

  private func element(
    _ target: MenuPreviewTarget, _ title: String, _ frame: NSRect, on: Bool
  ) -> MenuPreviewElement {
    MenuPreviewElement(target: target, title: title, frame: frame, isOn: on)
  }

  func testAnElementOnScreenIsHighlightedAndOneOffScreenIsGhosted() {
    let on = MenuPreviewModel.box(element(.timings, "Timings (debug)", timingsFrame, on: true))
    XCTAssertEqual(on.phase, .highlight, "an element already on screen gets the highlight ring")
    XCTAssertEqual(on.frame, timingsFrame)
    XCTAssertEqual(
      MenuPreviewModel.caption(title: on.title, phase: on.phase), "Timings (debug) — will hide")

    let off = MenuPreviewModel.box(element(.timings, "Timings (debug)", timingsFrame, on: false))
    XCTAssertEqual(off.phase, .ghost, "an element that is off gets a ghosted outline")
    XCTAssertEqual(
      MenuPreviewModel.caption(title: off.title, phase: off.phase), "Timings (debug) — will appear")
  }

  func testATargetWithNoKnownElementDrawsNothing() {
    let boxes = MenuPreviewModel.boxes(for: .webcam, in: [])
    XCTAssertTrue(boxes.isEmpty, "no element → no overlay, never a stray box")
  }

  func testHoveringATogglePicksThatElementsBox() {
    let elements = [
      element(.timings, "Timings (debug)", timingsFrame, on: false),
      element(.debugView, "Debug view", debugFrame, on: true),
    ]
    let boxes = MenuPreviewModel.boxes(for: .timings, in: elements)
    XCTAssertEqual(boxes.count, 1)
    XCTAssertEqual(boxes[0].target, .timings)
    XCTAssertEqual(boxes[0].phase, .ghost)
    XCTAssertEqual(boxes[0].title, "Timings (debug)")
  }

  func testCleanViewHighlightsEveryVisiblePanelButNotTheAvatar() {
    let elements = [
      element(.timings, "Timings (debug)", timingsFrame, on: true),
      element(.debugView, "Debug view", debugFrame, on: true),
      element(.webcam, "Webcam", debugFrame, on: false),
      element(.avatar, "Avatar", timingsFrame, on: true),
      element(.agent, "Agent", timingsFrame, on: true),
    ]
    let boxes = MenuPreviewModel.boxes(for: .cleanMode, in: elements)
    XCTAssertEqual(Set(boxes.map(\.target)), [.timings, .debugView])
    XCTAssertTrue(boxes.allSatisfy { $0.phase == .highlight })
  }

  func testDisableHighlightsEverythingVisibleIncludingTheAvatar() {
    let elements = [
      element(.timings, "Timings (debug)", timingsFrame, on: true),
      element(.webcam, "Webcam", debugFrame, on: false),
      element(.avatar, "Avatar", timingsFrame, on: true),
    ]
    let boxes = MenuPreviewModel.boxes(for: .disableSkysuit, in: elements)
    XCTAssertEqual(Set(boxes.map(\.target)), [.timings, .avatar])
    XCTAssertTrue(boxes.allSatisfy { $0.phase == .highlight })
  }

  func testTheOverlaySpansAllScreensAndConvertsScreenRects() {
    let left = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let right = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
    let union = MenuPreviewOverlay.union([left, right])
    XCTAssertEqual(union, NSRect(x: 0, y: 0, width: 3360, height: 1080))

    let rect = NSRect(x: 1500, y: 100, width: 200, height: 80)
    let converted = MenuPreviewOverlay.viewRect(rect, union: union)
    XCTAssertEqual(converted, rect, "a zero-origin union leaves screen coordinates unchanged")

    let shifted = MenuPreviewOverlay.viewRect(
      rect, union: NSRect(x: 100, y: 50, width: 3360, height: 1080))
    XCTAssertEqual(shifted, NSRect(x: 1400, y: 50, width: 200, height: 80))
  }

  func testTheCaptionStaysInsideTheScreen() {
    let bounds = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let caption = NSSize(width: 160, height: 26)

    // Above a box in the middle of the screen.
    let middle = MenuPreviewModel.captionOrigin(
      for: timingsFrame, phase: .highlight, captionSize: caption, bounds: bounds)
    XCTAssertEqual(middle, NSPoint(x: 40, y: timingsFrame.maxY + 8))

    // Above a box at the top edge has no room → tucked inside its top-left corner.
    let topEdge = NSRect(x: 40, y: 880, width: 260, height: 120)
    let tucked = MenuPreviewModel.captionOrigin(
      for: topEdge, phase: .highlight, captionSize: caption, bounds: bounds)
    XCTAssertLessThanOrEqual(tucked.y + caption.height, bounds.maxY)
    XCTAssertGreaterThanOrEqual(tucked.y, bounds.minY)

    // Below a ghost near the bottom edge has no room → tucked inside.
    let bottomEdge = NSRect(x: 40, y: 0, width: 260, height: 120)
    let ghost = MenuPreviewModel.captionOrigin(
      for: bottomEdge, phase: .ghost, captionSize: caption, bounds: bounds)
    XCTAssertGreaterThanOrEqual(ghost.y, bounds.minY)
    XCTAssertLessThanOrEqual(ghost.y + caption.height, bounds.maxY)
  }

  func testTheMenuItemsCarryTheirPreviewTargets() throws {
    let menu = AppController().buildStatusMenu()
    func allItems(_ menu: NSMenu) -> [NSMenuItem] {
      var out: [NSMenuItem] = []
      for item in menu.items {
        out.append(item)
        if let sub = item.submenu { out.append(contentsOf: allItems(sub)) }
      }
      return out
    }
    let items = allItems(menu)
    func target(_ title: String) throws -> MenuPreviewTarget {
      let item = try XCTUnwrap(
        items.first { $0.title == title && $0.submenu == nil },
        "menu item \(title) exists")
      return try XCTUnwrap(
        item.representedObject as? MenuPreviewTarget, "\(title) carries a preview target")
    }

    XCTAssertEqual(try target("Timings (debug)"), .timings)
    XCTAssertEqual(try target("Overlay demo"), .overlayDemo)
    XCTAssertEqual(try target("Drawing layer"), .drawingLayer)
    XCTAssertEqual(try target("Debug view"), .debugView)
    XCTAssertEqual(try target("What the agent sees"), .agentView)
    XCTAssertEqual(try target("Webcam"), .webcam)
    XCTAssertEqual(try target("Webcam depth map"), .webcamDepth)
    XCTAssertEqual(try target("Audio layer"), .audioLayer)
    XCTAssertEqual(try target("Live caption layer"), .liveCaption)
    let avatarItem = try XCTUnwrap(
      items.first { $0.title.hasPrefix("Avatar (") }, "the avatar toggle exists")
    XCTAssertEqual(avatarItem.representedObject as? MenuPreviewTarget, .avatar)
    let cleanItem = try XCTUnwrap(items.first { $0.title.hasPrefix("Hide all but the avatar (") })
    XCTAssertEqual(cleanItem.representedObject as? MenuPreviewTarget, .cleanMode)
    let disableItem = try XCTUnwrap(items.first { $0.title.hasPrefix("Disable skysuit (") })
    XCTAssertEqual(disableItem.representedObject as? MenuPreviewTarget, .disableSkysuit)
    let agentItem = try XCTUnwrap(items.first { $0.title.hasSuffix(" agent") })
    XCTAssertEqual(agentItem.representedObject as? MenuPreviewTarget, .agent)
  }
}
