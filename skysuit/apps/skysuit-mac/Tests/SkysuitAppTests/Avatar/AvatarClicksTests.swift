import AppKit
import XCTest
@testable import SkysuitApp

final class AvatarClicksTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-avatar-clicks-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func testAGestureIsTheFingerCountOrTheHeldModifier() {
    // the click's finger count is the gesture; a held modifier wins.
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 1), .fingers(1))
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 2), .fingers(2))
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 3), .fingers(3))
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 5), .fingers(5))
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 16), .fingers(16))
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 0), .fingers(1), "a click is at least one finger")
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 99), .fingers(16), "clamped to the 16-finger cap")
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 3, flags: [.control]), .control)
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 2, flags: [.capsLock, .numericPad]), .fingers(2))
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 2, flags: [.command]), .command)
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 2, flags: [.shift]), .shift)
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 3, flags: [.control, .shift]), .control)
    XCTAssertEqual(AvatarClickGesture.gesture(fingers: 3, flags: [.command, .shift]), .command)
    XCTAssertEqual(
      AvatarClickGesture.gesture(fingers: 3, flags: [.control, .command, .shift]), .control)
    // The flags-only entry point is a 1-finger click.
    XCTAssertEqual(AvatarClickGesture.gesture(for: []), .fingers(1))
    XCTAssertEqual(AvatarClickGesture.gesture(for: [.command]), .command)
  }

  func testTheSettingsRowsAreFingerCountsThenModifiers() {
    XCTAssertEqual(
      AvatarClickGesture.listed.map(\.rawValue),
      ["finger1", "finger2", "finger3", "finger4", "finger5", "control", "command", "shift"])
    XCTAssertEqual(
      AvatarClickGesture.listed.map(\.title),
      [
        "1-finger click", "2-finger click", "3-finger click", "4-finger click", "5-finger click",
        "⌃ Click", "⌘ Click", "⇧ Click",
      ])
    // The config file takes any finger count up to 16.
    XCTAssertEqual(AvatarClickGesture.key("finger16"), .fingers(16))
    XCTAssertEqual(AvatarClickGesture.key("finger16")?.title, "16-finger click")
    XCTAssertNil(AvatarClickGesture.key("finger0"))
    XCTAssertNil(AvatarClickGesture.key("finger17"), "capped at 16 fingers xD")
    XCTAssertNil(AvatarClickGesture.key("nonsense"))
  }

  func testTheLegacyClickAndRightClickKeysLoadAsFingerOneAndTwo() {
    XCTAssertEqual(AvatarClickGesture.key("click"), .fingers(1))
    XCTAssertEqual(AvatarClickGesture.key("rightClick"), .fingers(2))
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let saved = #"{"click": "hearingOn", "rightClick": "toggleHud"}"#
    try! saved.data(using: .utf8)!.write(to: AvatarClickBindings.path(in: dir))
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(1), in: dir), .toggleHearing)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(2), in: dir), .toggleHud)
  }

  func testAFingerKeyWinsOverALegacyKeyInTheSameFile() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let saved = #"{"click": "openChat", "finger1": "toggleHud"}"#
    try! saved.data(using: .utf8)!.write(to: AvatarClickBindings.path(in: dir))
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(1), in: dir), .toggleHud)
  }

  func testFingerBindingsPersistAndRestoreByFingerCount() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var map = AvatarClickBindings.load(in: dir)
    map[.fingers(1)] = .toggleHearing
    map[.fingers(2)] = .toggleHud
    map[.fingers(3)] = .openChat
    map[.fingers(4)] = .openSettings
    map[.fingers(5)] = .stopAgent
    XCTAssertTrue(AvatarClickBindings.save(map, in: dir))
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(1), in: dir), .toggleHearing)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(2), in: dir), .toggleHud)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(3), in: dir), .openChat)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(4), in: dir), .openSettings)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(5), in: dir), .stopAgent)
    let obj = try? JSONSerialization.jsonObject(with: Data(contentsOf: AvatarClickBindings.path(in: dir)))
      as? [String: String]
    XCTAssertEqual(obj?["finger1"], "toggleHearing")
    XCTAssertEqual(obj?["finger3"], "openChat")
    XCTAssertEqual(obj?["control"], "typeMessage", "the modifier rows keep their defaults")
  }

  func testASixteenFingerBindingLoadsAndSurvivesASave() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let saved = #"{"finger16": "toggleHud"}"#
    try! saved.data(using: .utf8)!.write(to: AvatarClickBindings.path(in: dir))
    var map = AvatarClickBindings.load(in: dir)
    XCTAssertEqual(map[.fingers(16)], .toggleHud)
    XCTAssertTrue(AvatarClickBindings.keys(for: map).contains(.fingers(16)))
    map[.fingers(1)] = .toggleHearing
    XCTAssertTrue(AvatarClickBindings.save(map, in: dir))
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(16), in: dir), .toggleHud)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(1), in: dir), .toggleHearing)
  }

  func testDefaultsMatchTheAsk() {
    let d = AvatarClickBindings.defaults()
    XCTAssertEqual(d[.fingers(1)], .toggleMute, "a plain click stays the mute toggle")
    XCTAssertEqual(d[.fingers(2)], .toggleHud, "the two-finger click shows / hides the HUD")
    XCTAssertEqual(d[.fingers(3)], .none)
    XCTAssertEqual(d[.fingers(4)], .none)
    XCTAssertEqual(d[.fingers(5)], .none)
    XCTAssertEqual(d[.control], .typeMessage, "⌃ click pops the text input")
    XCTAssertEqual(d[.command], .openChat)
    XCTAssertEqual(d[.shift], .none)
    for action in AvatarClickAction.allCases {
      XCTAssertFalse(action.title.isEmpty, action.rawValue)
    }
  }

  func testFreshDirServesTheDefaults() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertEqual(AvatarClickBindings.load(in: dir), AvatarClickBindings.defaults())
    XCTAssertEqual(AvatarClickBindings.action(for: .control, in: dir), .typeMessage)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(1), in: dir), .toggleMute)
  }

  func testShowHideHudAndTurnHearingAreAvailableActions() {
    XCTAssertEqual(AvatarClickAction.toggleHud.rawValue, "toggleHud")
    XCTAssertEqual(AvatarClickAction.toggleHearing.rawValue, "toggleHearing")
    XCTAssertEqual(AvatarClickAction.toggleHearing.title, "Turn hearing / webcam on / off")
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var map = AvatarClickBindings.load(in: dir)
    map[.fingers(1)] = .toggleHud
    map[.fingers(2)] = .toggleHearing
    XCTAssertTrue(AvatarClickBindings.save(map, in: dir))
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(1), in: dir), .toggleHud)
    XCTAssertEqual(AvatarClickBindings.action(for: .fingers(2), in: dir), .toggleHearing)
    XCTAssertEqual(AvatarClickBindings.action(for: .control, in: dir), .typeMessage)
  }

  func testEditedGesturePersistsAndRestores() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var map = AvatarClickBindings.load(in: dir)
    map[.control] = .openChat
    map[.shift] = .stopAgent
    XCTAssertTrue(AvatarClickBindings.save(map, in: dir))
    let loaded = AvatarClickBindings.load(in: dir)
    XCTAssertEqual(loaded[.control], .openChat)
    XCTAssertEqual(loaded[.shift], .stopAgent)
    XCTAssertEqual(loaded[.fingers(1)], .toggleMute, "an untouched gesture keeps its default")
    XCTAssertEqual(AvatarClickBindings.action(for: .shift, in: dir), .stopAgent)

    let obj = try? JSONSerialization.jsonObject(with: Data(contentsOf: AvatarClickBindings.path(in: dir)))
      as? [String: String]
    XCTAssertEqual(obj?["control"], "openChat")
  }

  func testAJunkEntryFallsBackToItsDefaultAndUnknownActionsAreIgnored() {
    let dir = tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let junk = #"{"control": "launchRocket", "finger1": "openSettings", "nonsense": "openChat"}"#
    try! junk.data(using: .utf8)!.write(to: AvatarClickBindings.path(in: dir))
    let loaded = AvatarClickBindings.load(in: dir)
    XCTAssertEqual(loaded[.control], .typeMessage, "an unknown action falls back to the default")
    XCTAssertEqual(loaded[.fingers(1)], .openSettings, "a valid edit still applies")
    XCTAssertEqual(loaded[.command], .openChat)
    XCTAssertEqual(loaded[.shift], .none)
  }

  func testThePromptSendsATrimmedLineAndBlankSendsNothing() {
    XCTAssertEqual(AvatarTextPromptController.outgoingText("  hello agent \n"), "hello agent")
    XCTAssertNil(AvatarTextPromptController.outgoingText("   \n\t "))
  }

  func testThePromptSitsUnderTheAvatarFaceAndStaysOnScreen() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let face = NSRect(x: 610, y: 840, width: 220, height: 40)
    let f = AvatarTextPromptController.frame(under: face, screen: screen)
    XCTAssertEqual(f.width, AvatarTextPromptController.width)
    XCTAssertEqual(f.midX, face.midX, accuracy: 0.5)
    XCTAssertEqual(f.maxY, face.minY - AvatarTextPromptController.gap, accuracy: 0.5)

    let edge = NSRect(x: -40, y: 10, width: 60, height: 20)
    let clamped = AvatarTextPromptController.frame(under: edge, screen: screen)
    XCTAssertGreaterThanOrEqual(clamped.minX, screen.minX)
    XCTAssertLessThanOrEqual(clamped.maxX, screen.maxX)
    XCTAssertGreaterThanOrEqual(clamped.minY, screen.minY)
    XCTAssertLessThanOrEqual(clamped.maxY, screen.maxY)

    let top = AvatarTextPromptController.frame(under: nil, screen: screen)
    XCTAssertEqual(top.midX, screen.midX, accuracy: 0.5)
    XCTAssertLessThan(top.maxY, screen.maxY)
  }

  func testAMouseClickGetsItsFingersWithoutAskingTheEventForTouches() {
    // `event.touches(matching:in:)` raises NSInternalInconsistencyException on a
    // mouse event ("Invalid message sent to event") — 2.17/2.18 died right there, inside
    // mouseDown/mouseUp, before any gesture could dispatch.
    let view = MuteBubbleView(frame: NSRect(x: 0, y: 0, width: 320, height: 368))
    let down = NSEvent.mouseEvent(
      with: .leftMouseDown, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    let up = NSEvent.mouseEvent(
      with: .leftMouseUp, location: NSPoint(x: 10, y: 10), modifierFlags: [], timestamp: 0,
      windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
    XCTAssertEqual(view.fingers(for: down, fallback: 1), 1)
    XCTAssertEqual(view.fingers(for: up, fallback: 1), 1)
    var clicked: NSEvent.ModifierFlags?
    view.onClickModifiers = { clicked = $0 }
    view.mouseDown(with: down)
    view.mouseUp(with: up)
    XCTAssertNotNil(clicked, "the mouse-up reaches the click dispatch — no exception in the finger read")
  }
}
