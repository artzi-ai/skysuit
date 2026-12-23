import AppKit
import Foundation
import XCTest
@testable import SkysuitApp

final class WorkingChipTests: XCTestCase {
  private func feed(_ json: String) throws -> TimingsFeed {
    try JSONDecoder().decode(TimingsFeed.self, from: Data(json.utf8))
  }

  func testTheBoxShowsTheTopWorkingItemsShortLabel() throws {
    let f = try feed("""
    {
      "at": "2026-12-16T09:37:00.000Z",
      "turns": [],
      "working": {
        "at": "2026-12-16T09:37:00.000Z",
        "count": 2,
        "items": [
          {"id": "a", "at": "2026-12-16T09:32:11.591Z", "text": "older", "short": "interface blocking view"},
          {"id": "b", "at": "2026-12-16T09:33:22.467Z", "text": "newer", "short": "hide hotkey"}
        ]
      }
    }
    """)
    XCTAssertEqual(WorkingChipText.label(f), "interface blocking view", "the TOP working item's short wins")
  }

  func testTheBoxSkipsABareAcknowledgementLabel() throws {
    let f = try feed("""
    {
      "at": "…", "turns": [],
      "working": {"at": "…", "count": 2, "items": [
        {"id": "a", "at": "…", "text": "Yes, exactly"},
        {"id": "b", "at": "…", "text": "hide hotkey", "short": "hide hotkey"}
      ]}
    }
    """)
    XCTAssertEqual(WorkingChipText.label(f), "hide hotkey")
  }

  func testNothingInFlightHidesTheBox() throws {
    let empty = try feed("""
    {"at": "2026-12-16T09:37:00.000Z", "turns": [], "working": {"at": "…", "count": 0, "items": []}}
    """)
    XCTAssertNil(WorkingChipText.label(empty))
    XCTAssertNil(WorkingChipText.label(nil))
  }

  func testTheLabelFallsBackToTheTextsFirstContentWords() throws {
    let f = try feed("""
    {
      "at": "2026-12-16T09:37:00.000Z",
      "turns": [],
      "working": {"at": "…", "count": 1, "items": [
        {"id": "a", "at": "…", "text": "Okay now the interface is blocking the view and we need a hotkey"}
      ]}
    }
    """)
    XCTAssertEqual(WorkingChipText.label(f), "interface blocking view")
  }

  func testTheFallbackLabelCarriesNoTaskNamesOrIDs() throws {
    XCTAssertNil(WorkingChipText.short("Not SVCB. SU. VQ."), "an all-caps code is not a label")
    XCTAssertEqual(
      WorkingChipText.short("skysuit 12:08:24Z: adding an outline around the version label"),
      "adding outline around",
      "task names and IDs are dropped from the fallback label"
    )
    let f = try feed("""
    {
      "at": "2026-12-16T09:37:00.000Z",
      "turns": [],
      "working": {"at": "…", "count": 2, "items": [
        {"id": "a", "at": "…", "text": "Not SVCB. SU. VQ."},
        {"id": "b", "at": "…", "text": "…", "short": "hide hotkey"}
      ]}
    }
    """)
    XCTAssertEqual(WorkingChipText.label(f), "hide hotkey", "an item with only codes is skipped")
  }

  func testTheWorkingItemCarriesTheShortLabel() throws {
    let f = try feed("""
    {
      "at": "2026-12-16T09:37:00.000Z",
      "turns": [],
      "working": {"at": "…", "count": 1, "items": [
        {"id": "a", "at": "…", "text": "…", "short": "hide hotkey"}
      ]}
    }
    """)
    XCTAssertEqual(f.working?.items?.first?.short, "hide hotkey")
  }

  func testTheBoxSitsCentredBelowTheAvatar() {
    let lens = NSRect(x: 1000, y: 900, width: 110, height: 110)
    let text = "hide hotkey"
    let size = WorkingChipLayout.size(for: text)
    let origin = WorkingChipLayout.origin(text: text, lensFrame: lens)
    XCTAssertEqual(origin.x + size.width / 2, lens.midX, accuracy: 0.5, "centred under the avatar")
    XCTAssertEqual(origin.y + size.height + WorkingChipLayout.gapBelowAvatar, lens.minY, accuracy: 0.5, "just below the avatar")
    XCTAssertTrue(size.width > size.height, "a small horizontal box")
  }

  func testTheTwoHotKeysCarryDistinctCarbonIds() {
    XCTAssertNotEqual(GlobalHotKey.Chord.muteToggle.id, GlobalHotKey.Chord.cleanToggle.id)
    XCTAssertNotEqual(GlobalHotKey.Chord.muteToggle.keyCode, GlobalHotKey.Chord.cleanToggle.keyCode)
    XCTAssertEqual(GlobalHotKey.Chord.cleanToggle.label, "⌥⌘H")
  }

  private func renderView(_ view: NSView) -> NSBitmapImageRep? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
  }

  private func inkRows(_ rep: NSBitmapImageRep) -> (top: Int, bottom: Int?) {
    var top = Int.max
    var bottom = -1
    for y in 0..<rep.pixelsHigh {
      for x in 0..<rep.pixelsWide {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
        if c.alphaComponent > 0.7,
          c.blueComponent > 0.55, c.blueComponent - c.redComponent > 0.22 {
          top = min(top, y)
          bottom = max(bottom, y)
        }
      }
    }
    return (top, bottom >= 0 ? bottom : nil)
  }

  func testTheChipTextIsNotClippedAtTheTop() throws {
    let text = "bubble shows re"
    let size = WorkingChipLayout.size(for: text)
    let rect = WorkingChipLayout.textRect(in: NSRect(origin: .zero, size: size))
    XCTAssertLessThanOrEqual(rect.maxY, size.height, "the text rect never hangs above the box")
    XCTAssertGreaterThanOrEqual(rect.minY, 0, "nor below it")
    let view = WorkingChipView(frame: NSRect(origin: .zero, size: size))
    view.look = SkinLook(skin: nil)
    view.text = text
    let rep = try XCTUnwrap(renderView(view))
    let ink = inkRows(rep)
    let bottom = try XCTUnwrap(ink.bottom, "the glyphs painted something")

    let ref = try XCTUnwrap(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width)) + 40, pixelsHigh: 80,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let gfx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: ref))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gfx
    (text as NSString).draw(
      at: NSPoint(x: 4, y: 40),
      withAttributes: [
        .font: SkysuitFont.monospaced(WorkingChipLayout.fontSize, weight: .semibold),
        .foregroundColor: SkinLook(skin: nil).accent,
      ])
    gfx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    let refInk = inkRows(ref)
    let refBottom = try XCTUnwrap(refInk.bottom)

    let scale = CGFloat(rep.pixelsWide) / size.width
    let chipInkH = CGFloat(bottom - ink.top + 1) / scale
    let refInkH = CGFloat(refBottom - refInk.top + 1)
    XCTAssertLessThanOrEqual(
      abs(chipInkH - refInkH), 1,
      "the whole line of text is drawn — nothing cut off the top (chip \(chipInkH) pt vs free \(refInkH) pt)")
    XCTAssertGreaterThan(ink.top, 0, "the glyph ink starts inside the box, not at its top edge")
  }
}
