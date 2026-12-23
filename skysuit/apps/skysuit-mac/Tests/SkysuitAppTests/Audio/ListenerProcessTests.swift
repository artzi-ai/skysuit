import Foundation
import XCTest
@testable import SkysuitApp

final class ListenerProcessTests: XCTestCase {
  func testArgumentsNameTheBundledListenerAndTheRoot() {
    let root = URL(fileURLWithPath: "/tmp/skysuit-test", isDirectory: true)
    XCTAssertEqual(
      ListenerProcess.scriptURL(root: root).path,
      "/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/listen.js")
    let args = ListenerProcess.arguments(root: root)
    XCTAssertEqual(Array(args.prefix(4)), [
      "/tmp/skysuit-test/skysuit/apps/skysuit-cli/dist/listen.js", "--root", "/tmp/skysuit-test", "--quiet",
    ])
    // the config the app reads rides along when one exists (a machine may have ~/.skysuit/config)
    if let config = ListenerProcess.configFile(root: root) {
      XCTAssertEqual(Array(args.dropFirst(4)), ["--config", config.path])
    } else {
      XCTAssertEqual(args.count, 4)
    }
  }

  func testTheAppConfigFileIsPassedSoTheListenerHearsTheSameAsr() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-listen-cfg-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let dir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = dir.appendingPathComponent("skysuit.config.json")
    try "{}".write(to: file, atomically: true, encoding: .utf8)
    // a source checkout's own config is the app's first candidate — it wins over ~/.skysuit
    XCTAssertEqual(ListenerProcess.configFile(root: root)?.path, file.path)
    XCTAssertEqual(ListenerProcess.configDir(root: root).path, dir.path)
    XCTAssertEqual(
      ListenerProcess.arguments(root: root),
      [
        root.appendingPathComponent("skysuit/apps/skysuit-cli/dist/listen.js").path, "--root", root.path, "--quiet",
        "--config", file.path,
      ])
  }

  func testStderrLogLineKeepsTheListenPrefixAndAddsItOnce() {
    XCTAssertEqual(
      ListenerProcess.stderrLogLine("listen: error in asr (mic): connect ECONNREFUSED 127.0.0.1:8001"),
      "listen: error in asr (mic): connect ECONNREFUSED 127.0.0.1:8001")
    XCTAssertEqual(ListenerProcess.stderrLogLine("Error: boom"), "listen: Error: boom")
  }

  /// The listener's ASR error is what made it goes to STDERR, and AudioCLIProcess used
  /// to keep stderr until the child EXITED, so a live listener's every failed utterance was silent
  /// in Skysuit.log. The app log must see the stderr line while the child is still running.
  func testTheListenersStderrReachesTheAppLogWhileTheChildIsStillRunning() throws {
    guard AudioModelsCLI.nodeExecutable(root: nil) != nil else {
      throw XCTSkip("node is not installed on this machine")
    }
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-listen-stderr-\(UUID().uuidString.prefix(8))", isDirectory: true)
    let dist = root.appendingPathComponent("skysuit/apps/skysuit-cli/dist", isDirectory: true)
    try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    // a stub listener: one stderr line (the real text listen-cli.ts prints), then it stays alive
    let stub = dist.appendingPathComponent("listen.js")
    try """
      console.error("listen: error in asr (mic): connect ECONNREFUSED 127.0.0.1:8001");
      setTimeout(() => {}, 30000);
      """.write(to: stub, atomically: true, encoding: .utf8)
    var lines: [String] = []
    let got = expectation(description: "stderr line logged live")
    let listener = ListenerProcess { line in
      lines.append(line)
      if line.contains("error in asr") { got.fulfill() }
    }
    listener.start(root: root)
    defer { listener.stop() }
    wait(for: [got], timeout: 10)
    XCTAssertTrue(listener.isRunning, "the line must arrive while the child is still alive")
    XCTAssertTrue(
      lines.contains("listen: error in asr (mic): connect ECONNREFUSED 127.0.0.1:8001"),
      "expected the stderr error line as-is (one `listen:` prefix), got: \(lines)")
  }

  func testStartWithoutTheBundleLogsAndLeavesNoChildRunning() {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-listen-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var lines: [String] = []
    let listener = ListenerProcess { lines.append($0) }
    listener.start(root: root)
    let exp = expectation(description: "exit on the main queue")
    DispatchQueue.main.async { exp.fulfill() }
    wait(for: [exp], timeout: 2)
    XCTAssertFalse(listener.isRunning)
    XCTAssertTrue(
      lines.contains { $0.hasPrefix("listen: ") },
      "expected a listen: line naming the missing bundle or node, got: \(lines)")
  }
}
