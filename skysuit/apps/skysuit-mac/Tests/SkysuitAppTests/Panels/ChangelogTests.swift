import XCTest
@testable import SkysuitApp

final class ChangelogTests: XCTestCase {
  private func doc() -> ChangelogDoc {
    ChangelogDoc(
      generatedAt: "2026-12-26T19:50:00Z",
      current: ChangelogCurrent(version: "0.2.41", build: "299"),
      releases: [
        ChangelogRelease(
          version: "0.2.41", build: "299", date: "2026-12-26",
          items: [
            ChangelogItem(date: "2026-12-26", text: "timings window: WORKING/QUEUE rows carry the run mark"),
            ChangelogItem(date: "2026-12-26", text: "workboard details get a CONVERSATION tab"),
          ]),
        ChangelogRelease(
          version: "0.2.39", build: "297", date: "2026-12-26",
          items: [
            ChangelogItem(date: "2026-12-26", text: "workboard card remembers where it was dragged")
          ]),
        ChangelogRelease(
          version: "0.2.38", build: "296", date: "2026-12-26",
          items: [
            ChangelogItem(date: "2026-12-26", text: "workboard: the workbar's own button + its panel")
          ]),
      ])
  }

  // MARK: the data

  func testDecodesTheGeneratedShape() throws {
    let json = """
      {"generatedAt":"2026-12-26T19:50:00Z",
       "current":{"version":"0.2.41","build":"299"},
       "releases":[{"version":"0.2.41","build":"299","date":"2026-12-26",
                    "items":[{"date":"2026-12-26","text":"a change"}]}]}
      """
    let decoded = try XCTUnwrap(ChangelogStore.decode(Data(json.utf8)))
    XCTAssertEqual(decoded.current.version, "0.2.41")
    XCTAssertEqual(decoded.releases.count, 1)
    XCTAssertEqual(decoded.releases[0].items[0].text, "a change")
  }

  func testLoadReadsTheChangelogAtTheRuntimeRoot() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-changelog-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let json = """
      {"generatedAt":"2026-12-26T19:50:00Z","current":{"version":"0.2.41","build":"299"},
       "releases":[]}
      """
    try json.write(to: root.appendingPathComponent("CHANGELOG.json"), atomically: true, encoding: .utf8)
    XCTAssertNotNil(ChangelogStore.load(root: root))
  }

  // MARK: the floaty's words

  func testHeadCarriesVersionBuildAndDate() {
    XCTAssertEqual(ChangelogLayout.head(for: ChangelogRelease(
      version: "0.2.41", build: "299", date: "2026-12-26", items: [])),
      "v0.2.41 · 299 · 2026-12-26")
    XCTAssertEqual(ChangelogLayout.head(for: ChangelogRelease(
      version: "0.2.41", build: "", date: "2026-12-26", items: [])),
      "v0.2.41 · 2026-12-26")
  }

  func testBlocksAreOneHeadThenItsBullets() {
    let blocks = ChangelogLayout.blocks(for: doc(), maxHeight: 4000)
    XCTAssertEqual(blocks.map(\.role), [.head, .item, .item, .head, .item, .head, .item])
    XCTAssertEqual(blocks[0].text, "v0.2.41 · 299 · 2026-12-26")
    XCTAssertEqual(blocks[1].text, "• timings window: WORKING/QUEUE rows carry the run mark")
    XCTAssertEqual(blocks[3].text, "v0.2.39 · 297 · 2026-12-26")
  }

  func testHeightCapDropsOlderReleasesAndSaysHowMany() {
    let all = ChangelogLayout.blocks(for: doc(), maxHeight: 4000)
    // room for the first release only (head + 2 items + a more line)
    let cap = ChangelogLayout.size(of: Array(all.prefix(3))).height + 4
    let blocks = ChangelogLayout.blocks(for: doc(), maxHeight: cap)
    XCTAssertEqual(blocks.last?.role, .more)
    XCTAssertEqual(blocks.last?.text, "… 2 older releases")
    XCTAssertEqual(blocks.filter { $0.role == .head }.count, 1)
  }

  // MARK: geometry

  func testPlacementHangsBelowTheLabelWithItsLeftEdge() {
    let screen = NSRect(x: 0, y: 45, width: 1800, height: 1085)
    let label = NSRect(x: 14, y: screen.maxY - 6 - 14, width: 80, height: 14)
    let size = NSSize(width: 460, height: 300)
    let f = ChangelogLayout.placement(labelFrame: label, size: size, screen: screen)
    XCTAssertEqual(f.minX, label.minX, accuracy: 0.5)
    XCTAssertEqual(f.maxY, label.minY - ChangelogLayout.gap, accuracy: 0.5)
    XCTAssertEqual(f.size, size)
  }

  func testPlacementStaysInsideTheScreen() {
    let screen = NSRect(x: 0, y: 45, width: 600, height: 500)
    let label = NSRect(x: 520, y: screen.maxY - 20, width: 80, height: 14)
    let size = NSSize(width: 460, height: 300)
    let f = ChangelogLayout.placement(labelFrame: label, size: size, screen: screen)
    XCTAssertLessThanOrEqual(f.maxX, screen.maxX - ChangelogLayout.screenInset + 0.5)
    XCTAssertGreaterThanOrEqual(f.minY, screen.minY + ChangelogLayout.screenInset - 0.5)
    XCTAssertLessThanOrEqual(f.maxY, screen.maxY - ChangelogLayout.screenInset + 0.5)
  }

  func testSizeCoversEveryBlockAndThePadding() {
    let blocks = ChangelogLayout.blocks(for: doc(), maxHeight: 4000)
    let size = ChangelogLayout.size(of: blocks)
    XCTAssertEqual(size.width, ChangelogLayout.width)
    let blocksHeight = blocks.reduce(CGFloat(0)) { $0 + $1.height + ChangelogLayout.blockGap }
    XCTAssertEqual(size.height, ceil(ChangelogLayout.padTop + ChangelogLayout.padBottom + blocksHeight), accuracy: 0.5)
    let placed = ChangelogLayout.place(blocks, in: size)
    XCTAssertEqual(placed.count, blocks.count)
    XCTAssertGreaterThanOrEqual(placed.last!.rect.minY, ChangelogLayout.padBottom - 0.5)
    XCTAssertLessThanOrEqual(placed.first!.rect.maxY, size.height - ChangelogLayout.padTop + 0.5)
  }

  // MARK: the hoverable label

  func testVersionLabelHoverShowsTheChangelogFloatyAndLeavingHidesIt() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-changelog-hover-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let json = """
      {"generatedAt":"2026-12-26T19:50:00Z","current":{"version":"0.2.41","build":"299"},
       "releases":[{"version":"0.2.41","build":"299","date":"2026-12-26",
                    "items":[{"date":"2026-12-26","text":"a change"}]}]}
      """
    try json.write(to: root.appendingPathComponent("CHANGELOG.json"), atomically: true, encoding: .utf8)
    let panel = VersionLabelPanel(root: root)
    XCTAssertFalse(panel.changelogVisible)
    panel.hoverChanged(true)
    XCTAssertTrue(panel.changelogVisible)
    panel.hoverChanged(false)
    XCTAssertFalse(panel.changelogVisible)
  }
}
