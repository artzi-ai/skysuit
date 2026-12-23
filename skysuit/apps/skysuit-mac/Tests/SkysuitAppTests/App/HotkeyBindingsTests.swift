import AppKit
import Carbon.HIToolbox
import XCTest
@testable import SkysuitApp

final class HotkeyBindingsTests: XCTestCase {
  private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("skysuit-hotkeys-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func testDefaultsAreTheFourRegisteredChords() {
    let d = HotkeyBindings.defaults()
    XCTAssertEqual(d.count, 4)
    for (action, expected) in [
      (HotkeyAction.mute, "⌥⌘M"), (HotkeyAction.clean, "⌥⌘H"),
      (HotkeyAction.avatar, "⌥⌘A"), (HotkeyAction.disable, "⌥⌘X"),
    ] {
      XCTAssertEqual(d[action]?.label, expected, action)
    }
    XCTAssertEqual(HotkeyAction.chordId(HotkeyAction.mute), 1)
    XCTAssertEqual(HotkeyAction.chordId(HotkeyAction.disable), 4)
    XCTAssertEqual(HotkeyAction.action(forChordId: 3), HotkeyAction.avatar)
    XCTAssertNil(HotkeyAction.action(forChordId: 9))
  }

  func testEditedBindingsPersistAndRestore() {
    let dir = tempDir()
    XCTAssertEqual(HotkeyBindings.load(in: dir)[HotkeyAction.mute]?.label, "⌥⌘M")

    var map = HotkeyBindings.defaults()
    let edited = HotkeyChordParser.binding(
      action: HotkeyAction.mute, keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | optionKey))!
    XCTAssertEqual(edited.label, "⌥⌘N")
    map[HotkeyAction.mute] = edited
    HotkeyBindings.save(map, in: dir)

    let loaded = HotkeyBindings.load(in: dir)
    XCTAssertEqual(loaded[HotkeyAction.mute]?.keyCode, UInt32(kVK_ANSI_N))
    XCTAssertEqual(loaded[HotkeyAction.mute]?.modifiers, UInt32(cmdKey | optionKey))
    XCTAssertEqual(loaded[HotkeyAction.mute]?.label, "⌥⌘N")
    XCTAssertEqual(loaded[HotkeyAction.clean]?.label, "⌥⌘H")
  }

  func testAnUnusableSavedEntryFallsBackToItsDefault() {
    let dir = tempDir()
    let junk: [String: HotkeyBinding] = [
      HotkeyAction.mute: HotkeyBinding(action: HotkeyAction.mute, keyCode: 250, modifiers: 0, label: "junk")
    ]
    let data = try! JSONEncoder().encode(junk)
    try! data.write(to: HotkeyBindings.path(in: dir))
    let loaded = HotkeyBindings.load(in: dir)
    XCTAssertEqual(loaded[HotkeyAction.mute]?.label, "⌥⌘M", "an unusable chord is ignored, not loaded")
  }

  func testParserLabelsModifiersInMacOrderAndRefusesBadChords() {
    XCTAssertEqual(
      HotkeyChordParser.label(modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey), keyCode: UInt32(kVK_ANSI_M)),
      "⌃⌥⇧⌘M")
    XCTAssertEqual(HotkeyChordParser.label(modifiers: UInt32(cmdKey), keyCode: UInt32(kVK_ANSI_1)), "⌘1")
    XCTAssertEqual(
      HotkeyChordParser.carbonModifiers([.command, .option]),
      UInt32(cmdKey | optionKey))
    XCTAssertNil(
      HotkeyChordParser.binding(action: HotkeyAction.mute, keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(shiftKey)))
    XCTAssertNil(
      HotkeyChordParser.binding(action: HotkeyAction.mute, keyCode: UInt32(kVK_ANSI_M), modifiers: 0))
    XCTAssertNil(
      HotkeyChordParser.binding(action: HotkeyAction.mute, keyCode: 55, modifiers: UInt32(cmdKey | optionKey)))
  }

  func testConflictingActionIsNamed() {
    let map = HotkeyBindings.defaults()
    XCTAssertEqual(
      HotkeyBindings.conflictingAction(
        in: map, keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(cmdKey | optionKey), excluding: HotkeyAction.mute),
      HotkeyAction.clean)
    XCTAssertNil(
      HotkeyBindings.conflictingAction(
        in: map, keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | optionKey), excluding: HotkeyAction.mute))
    XCTAssertNil(
      HotkeyBindings.conflictingAction(
        in: map, keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | optionKey), excluding: HotkeyAction.mute))
  }

  func testTheListRowsFollowTheEditedBindings() {
    var map = HotkeyBindings.defaults()
    map[HotkeyAction.mute] = HotkeyChordParser.binding(
      action: HotkeyAction.mute, keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(cmdKey | optionKey))!
    let rows = HotkeyListContent.rows(bindings: map)
    XCTAssertEqual(rows.first?.chord, "⌥⌘N")
    XCTAssertEqual(rows.first?.action, HotkeyAction.mute)
    XCTAssertEqual(rows.last?.chord, "esc esc")
    XCTAssertNil(rows.last?.action, "the fixed STOP row is not editable")
    XCTAssertEqual(rows.count, 5)
  }

  func testShiftKeepsTheStripOpenAfterThePointerLeaves() {
    var plain = HotkeyListHoverState()
    XCTAssertTrue(plain.tick(hovering: true, shiftHeld: false, wasShown: false))
    XCTAssertFalse(plain.tick(hovering: false, shiftHeld: false, wasShown: true))
    var cold = HotkeyListHoverState()
    XCTAssertFalse(cold.tick(hovering: false, shiftHeld: true, wasShown: false))
    var rec = HotkeyListHoverState()
    XCTAssertTrue(rec.tick(hovering: false, shiftHeld: false, recording: true, wasShown: true))
  }

  func testShiftExitPinsTheStripUntilXOrANoShiftHoverCycle() {
    var s = HotkeyListHoverState()
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: true, wasShown: false))
    XCTAssertTrue(s.tick(hovering: false, shiftHeld: true, wasShown: true))
    XCTAssertTrue(s.latched, "a Shift exit pins the strip")
    XCTAssertTrue(s.tick(hovering: false, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.latched)
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.latched)
    XCTAssertFalse(s.tick(hovering: false, shiftHeld: false, wasShown: true))
    XCTAssertFalse(s.latched)
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: true, wasShown: false))
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.tick(hovering: false, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.latched)
    s.close()
    XCTAssertFalse(s.latched)
    XCTAssertFalse(s.tick(hovering: false, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: true, wasShown: false))
    XCTAssertTrue(s.tick(hovering: false, shiftHeld: true, wasShown: true))
    XCTAssertTrue(s.latched)
    XCTAssertTrue(s.tick(hovering: true, shiftHeld: false, wasShown: true))
    XCTAssertTrue(s.tick(hovering: false, shiftHeld: true, wasShown: true))
    XCTAssertTrue(s.latched)
  }

  func testTheStripCarriesAnXCloseButtonClearOfTheHint() {
    let rows = HotkeyListContent.rows()
    let bounds = NSRect(origin: .zero, size: HotkeyListLayout.size(rows: rows))
    let close = HotkeyListLayout.closeRect(in: bounds)
    let hint = HotkeyListLayout.hintRect(in: bounds)
    XCTAssertTrue(bounds.contains(close), "the ✕ sits inside the strip")
    XCTAssertFalse(close.intersects(hint), "the hint never draws under the ✕")
    XCTAssertTrue(close.width >= 18 && close.height >= 18, "a real hit target")
    XCTAssertNil(
      HotkeyListLayout.editableAction(at: NSPoint(x: close.midX, y: close.midY), in: bounds, rows: rows))
  }

  func testTheHintLineSitsUnderTheLastRowAndRowsAreEditable() {
    let rows = HotkeyListContent.rows()
    let bounds = NSRect(origin: .zero, size: HotkeyListLayout.size(rows: rows))
    let hint = HotkeyListLayout.hintRect(in: bounds)
    let lastRow = HotkeyListLayout.rowRect(rows.count - 1, in: bounds)
    XCTAssertTrue(bounds.contains(hint))
    XCTAssertLessThanOrEqual(hint.maxY, lastRow.minY, "the hint sits below the last row")
    XCTAssertGreaterThanOrEqual(hint.minY, bounds.minY)
    XCTAssertFalse(HotkeyListContent.hint.isEmpty)
    XCTAssertTrue(HotkeyListContent.hint.contains("hold"), "the hint tells him to hold shift")

    XCTAssertGreaterThanOrEqual(HotkeyListLayout.chordFontSize, 16)
    XCTAssertGreaterThanOrEqual(HotkeyListLayout.labelFontSize, 14)

    for i in 0..<rows.count {
      let centre = NSPoint(x: HotkeyListLayout.rowRect(i, in: bounds).midX, y: HotkeyListLayout.rowRect(i, in: bounds).midY)
      let action = HotkeyListLayout.editableAction(at: centre, in: bounds, rows: rows)
      XCTAssertEqual(action, rows[i].action)
    }
    XCTAssertNil(HotkeyListLayout.editableAction(at: NSPoint(x: 4, y: 4), in: bounds, rows: rows))
  }
}
