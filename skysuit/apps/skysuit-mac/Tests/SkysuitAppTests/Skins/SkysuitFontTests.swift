import AppKit
import CoreText
import XCTest
@testable import SkysuitApp

final class SkysuitFontTests: XCTestCase {
  func testMonospacedIsCachedAndConcrete() {
    let regular = SkysuitFont.monospaced(10, weight: .regular)
    let again = SkysuitFont.monospaced(10, weight: .regular)
    XCTAssertTrue(regular === again, "the same size+weight is the same cached font instance")
    XCTAssertEqual(regular.pointSize, 10)
    XCTAssertEqual(regular.fontName, "Menlo-Regular", "a concrete bundled face, not the system UI font")

    let semibold = SkysuitFont.monospaced(10, weight: .semibold)
    XCTAssertEqual(semibold.fontName, "Menlo-Bold")
    XCTAssertFalse(semibold === regular)
    XCTAssertEqual(SkysuitFont.monospaced(11, weight: .regular).pointSize, 11)
  }

  func testMonospacedDrawsThroughCoreTextWithoutANilAttribute() {
    let font = SkysuitFont.monospaced(10, weight: .semibold)
    let accent = NSColor(srgbRed: 0.30, green: 0.64, blue: 1.0, alpha: 0.9)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: accent]
    for _ in 0..<200 {
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: "Camera · live", attributes: attrs))
      XCTAssertGreaterThan(CTLineGetTypographicBounds(line, nil, nil, nil), 0)
    }
    let traits = CTFontCopyTraits(font) as NSDictionary
    XCTAssertGreaterThan(traits.count, 0, "the traits dictionary ApplyFont copies is populated")
  }
}
