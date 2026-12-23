import XCTest
@testable import SkysuitApp

final class VersionAndReloadTests: XCTestCase {
  private func tempRoot() -> URL {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-reload-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func writeSkin(root: URL, id: String) throws {
    let dir = root.appendingPathComponent("skins/\(id)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let json = """
    {"id":"\(id)","name":"\(id.capitalized)","version":"0.0.1","palette":{"ink":"#ffffff"},"states":{"idle":{"look":{"ink":"var:ink"}}}}
    """
    try json.write(to: dir.appendingPathComponent("skin.json"), atomically: true, encoding: .utf8)
  }

  private func writeConfig(root: URL, skin: String, data: String) throws {
    let dir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let json = """
    {"identity":{"skin":"\(skin)"},"directories":{"data":"\(data)","skins":"./skins"}}
    """
    try json.write(to: dir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
  }

  func testDisplayStrings() {
    XCTAssertEqual(BuildInfo.display(version: "0.0.1", build: "12"), "0.0.1 (build 12)")
    XCTAssertEqual(BuildInfo.short(version: "0.0.1", build: "12"), "v0.0.1 · 12")
  }

  func testVersionLabelSitsTopLeftUnderTheAppleIcon() {
    let vis = NSRect(x: 0, y: 45, width: 1800, height: 1085)
    let r = VersionLabelLayout.frame(
      text: BuildInfo.short(version: "0.0.1", build: "183"), visibleFrame: vis)
    XCTAssertEqual(r.minX, vis.minX + VersionLabelLayout.leading, accuracy: 0.5)
    XCTAssertEqual(r.maxY, vis.maxY - VersionLabelLayout.top, accuracy: 0.5)
    XCTAssertLessThan(r.maxX, vis.midX)
    XCTAssertGreaterThan(r.width, 40)
    XCTAssertGreaterThan(r.height, 8)
    XCTAssertEqual(VersionLabelLayout.label(), BuildInfo.short())
  }

  func testVersionLabelIsNeutralGrayWithADropShadow() throws {
    let attrs = VersionLabelLayout.attributes()
    let color = try XCTUnwrap(attrs[.foregroundColor] as? NSColor)
    let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
    XCTAssertEqual(rgb.redComponent, rgb.greenComponent, accuracy: 0.005)
    XCTAssertEqual(rgb.greenComponent, rgb.blueComponent, accuracy: 0.005)
    XCTAssertGreaterThan(rgb.redComponent, 0.5)
    XCTAssertLessThan(rgb.redComponent, 0.95)
    let shadow = try XCTUnwrap(attrs[.shadow] as? NSShadow)
    XCTAssertGreaterThan(shadow.shadowBlurRadius, 0)
    XCTAssertEqual(shadow.shadowOffset.height, -1)
    XCTAssertNotNil(shadow.shadowColor)
  }

  func testConfigValueChangeFiresOnConfigChangeAndAdoptsTheNewSkin() throws {
    let root = tempRoot()
    try writeSkin(root: root, id: "alpha")
    try writeSkin(root: root, id: "beta")
    try writeConfig(root: root, skin: "alpha", data: "./data-a")

    let controller = SkinController(root: root)
    var changes: [(AppConfig, AppConfig)] = []
    controller.onConfigChange = { changes.append(($0, $1)) }
    controller.reload(initial: true)
    XCTAssertEqual(controller.resolved?.id, "alpha")
    XCTAssertEqual(controller.config.dataDir, "./data-a")
    XCTAssertTrue(changes.isEmpty)

    try writeConfig(root: root, skin: "beta", data: "./data-b")
    controller.reload()
    XCTAssertEqual(changes.count, 1)
    XCTAssertEqual(changes.first?.0.dataDir, "./data-a")
    XCTAssertEqual(changes.first?.1.dataDir, "./data-b")
    XCTAssertEqual(controller.resolved?.id, "beta")
    XCTAssertEqual(controller.config.dataDir, "./data-b")

    controller.reload()
    XCTAssertEqual(changes.count, 1)
  }

  func testConfigFilePathNamesTheLocalFileFirst() throws {
    let root = tempRoot()
    let dir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let example = dir.appendingPathComponent("skysuit.config.example.json")
    try "{}".write(to: example, atomically: true, encoding: .utf8)
    XCTAssertEqual(SkinController.configFilePath(root: root)?.lastPathComponent, "skysuit.config.example.json")
    let local = dir.appendingPathComponent("skysuit.config.json")
    try "{}".write(to: local, atomically: true, encoding: .utf8)
    XCTAssertEqual(SkinController.configFilePath(root: root)?.lastPathComponent, "skysuit.config.json")
  }
}
