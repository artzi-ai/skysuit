import Foundation
import XCTest
@testable import SkysuitApp

final class HostProcessTests: XCTestCase {
  func testArgumentsNameTheBundledHostAndTheRoot() {
    let root = URL(fileURLWithPath: "/tmp/skysuit-test", isDirectory: true)
    XCTAssertEqual(
      HostProcess.scriptURL(root: root).path,
      "/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/host.js")
    let args = HostProcess.arguments(root: root)
    XCTAssertEqual(Array(args.prefix(4)), [
      "/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/host.js", "--root", "/tmp/skysuit-test", "--quiet",
    ])
    // the config the app reads rides along when one exists (a machine may have ~/.skysuit/config)
    if let config = HostProcess.configFile(root: root) {
      XCTAssertEqual(Array(args.dropFirst(4)), ["--config", config.path])
    } else {
      XCTAssertEqual(args.count, 4)
    }
  }

  func testTheAppConfigFileIsPassedSoTheHostReadsTheSameModel() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-host-cfg-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let dir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = dir.appendingPathComponent("skysuit.config.json")
    try "{}".write(to: file, atomically: true, encoding: .utf8)
    // a source checkout's own config is the app's first candidate — it wins over ~/.skysuit
    XCTAssertEqual(HostProcess.configFile(root: root)?.path, file.path)
    XCTAssertEqual(HostProcess.configDir(root: root).path, dir.path)
    XCTAssertEqual(
      HostProcess.arguments(root: root),
      [
        root.appendingPathComponent("skysuit/apps/skysuit-cli/dist/host.js").path, "--root", root.path, "--quiet",
        "--config", file.path,
      ])
  }

  func testStartWithoutTheBundleLogsAndLeavesNoChildRunning() {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-host-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var lines: [String] = []
    let host = HostProcess { lines.append($0) }
    host.start(root: root)
    let exp = expectation(description: "exit on the main queue")
    DispatchQueue.main.async { exp.fulfill() }
    wait(for: [exp], timeout: 2)
    XCTAssertFalse(host.isRunning)
    XCTAssertTrue(
      lines.contains { $0.hasPrefix("host: ") },
      "expected a host: line naming the missing bundle or node, got: \(lines)")
  }
}
