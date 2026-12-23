import AppKit
import XCTest
@testable import SkysuitApp

final class HotkeyListTests: XCTestCase {
  func testEveryGlobalChordHasItsOwnIdKeyAndLabel() {
    let all = GlobalHotKey.Chord.all
    XCTAssertEqual(all.count, 4)
    XCTAssertEqual(Set(all.map(\.id)).count, all.count, "two chords sharing an id fire together")
    XCTAssertEqual(Set(all.map(\.keyCode)).count, all.count)
    XCTAssertEqual(GlobalHotKey.Chord.muteToggle.label, "⌥⌘M")
    XCTAssertEqual(GlobalHotKey.Chord.cleanToggle.label, "⌥⌘H")
    XCTAssertEqual(GlobalHotKey.Chord.avatarToggle.label, "⌥⌘A")
    XCTAssertEqual(GlobalHotKey.Chord.disableToggle.label, "⌥⌘X")
  }

  func testTheListNamesEveryGlobalChordAndStop() {
    let rows = HotkeyListContent.rows
    let chords = rows.map(\.chord)
    for chord in GlobalHotKey.Chord.all {
      XCTAssertTrue(chords.contains(chord.label), "the hotkey list misses \(chord.label)")
    }
    XCTAssertTrue(chords.contains("esc esc"), "Escape twice (STOP) is a hotkey too")
    XCTAssertEqual(rows.first?.chord, GlobalHotKey.Chord.muteToggle.label)
    XCTAssertTrue(rows.allSatisfy { !$0.label.isEmpty })
    let known = Set(GlobalHotKey.Chord.all.map(\.label)).union(["esc esc"])
    XCTAssertTrue(chords.allSatisfy { known.contains($0) })
  }

  func testTheStripSitsCentredAtTheBottomOfTheVisibleFrame() {
    let rows = HotkeyListContent.rows
    let size = HotkeyListLayout.size(rows: rows)
    XCTAssertGreaterThan(size.width, 100)
    XCTAssertGreaterThan(size.height, CGFloat(rows.count) * HotkeyListLayout.lineHeight())

    let vis = NSRect(x: 0, y: 0, width: 1440, height: 875)
    let origin = HotkeyListLayout.origin(size: size, visibleFrame: vis)
    let frame = NSRect(origin: origin, size: size)
    XCTAssertEqual(frame.midX, vis.midX, accuracy: 0.5)
    XCTAssertEqual(frame.minY, vis.minY + HotkeyListLayout.bottomInset)
    XCTAssertGreaterThan(frame.minY, vis.minY)
    XCTAssertTrue(vis.contains(frame), "the strip stays inside the visible frame")
  }

  func testTheRowsStackTopDownWithTwoNonOverlappingColumns() {
    let rows = HotkeyListContent.rows
    let bounds = NSRect(origin: .zero, size: HotkeyListLayout.size(rows: rows))
    var previous: NSRect?
    for i in rows.indices {
      let row = HotkeyListLayout.rowRect(i, in: bounds)
      let chord = HotkeyListLayout.chordRect(i, in: bounds, rows: rows)
      let label = HotkeyListLayout.labelRect(i, in: bounds, rows: rows)
      XCTAssertTrue(bounds.contains(row))
      XCTAssertLessThanOrEqual(row.maxY, bounds.maxY)
      XCTAssertGreaterThanOrEqual(row.minY, bounds.minY)
      XCTAssertLessThanOrEqual(chord.maxX, label.minX, "the chord column stays clear of the label column")
      XCTAssertGreaterThan(label.width, 20)
      if let previous {
        XCTAssertLessThan(row.maxY, previous.minY, "rows stack downward")
      }
      previous = row
    }
  }

  func testHoverIsTheRoundLensOrTheSmallAvatarBesideIt() {
    let lens = NSRect(x: 600, y: 700, width: 88, height: 88)
    XCTAssertTrue(AvatarHover.contains(point: NSPoint(x: lens.midX, y: lens.midY), lensFrame: lens))
    XCTAssertTrue(AvatarHover.contains(point: NSPoint(x: lens.midX + 41, y: lens.midY), lensFrame: lens))
    XCTAssertFalse(AvatarHover.contains(point: NSPoint(x: lens.minX + 2, y: lens.minY + 2), lensFrame: lens))
    XCTAssertFalse(AvatarHover.contains(point: NSPoint(x: 50, y: 50), lensFrame: lens))

    let agent = NSRect(x: lens.maxX + 30, y: lens.maxY - 20, width: 37, height: 37)
    XCTAssertTrue(
      AvatarHover.contains(point: NSPoint(x: agent.midX, y: agent.midY), lensFrame: lens, agentFrame: agent))
    XCTAssertFalse(AvatarHover.contains(point: NSPoint(x: agent.midX, y: agent.midY), lensFrame: lens))
  }
}
