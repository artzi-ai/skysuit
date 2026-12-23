import Foundation
import XCTest
@testable import SkysuitApp

final class NodeDetectionTests: XCTestCase {
  private func makeTempDir(_ label: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skysuit-node-\(label)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func writeExecutable(_ path: String, _ body: String = "#!/bin/sh\nexit 0\n") throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try body.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
  }

  // MARK: - version parsing

  func testVersionParsesNodeOutput() {
    XCTAssertEqual(NodeVersion.parse("v22.23.2"), NodeVersion(major: 22, minor: 23, patch: 2))
    XCTAssertEqual(NodeVersion.parse("v20.20.2\n"), NodeVersion(major: 20, minor: 20, patch: 2))
    XCTAssertEqual(NodeVersion.parse("22.13"), NodeVersion(major: 22, minor: 13, patch: 0))
    XCTAssertEqual(NodeVersion.parse("v22.13.0-nightly"), NodeVersion(major: 22, minor: 13, patch: 0))
    XCTAssertNil(NodeVersion.parse("not a version"))
    XCTAssertNil(NodeVersion.parse(""))
  }

  func testFloorIsNode2213() {
    let works = NodeCandidate(
      path: "/n", source: "test", version: "v22.13.0", parsed: NodeVersion.parse("v22.13.0"))
    let toilet = NodeCandidate(
      path: "/n", source: "test", version: "v22.12.9", parsed: NodeVersion.parse("v22.12.9"))
    let old = NodeCandidate(
      path: "/n", source: "test", version: "v20.20.2", parsed: NodeVersion.parse("v20.20.2"))
    let unparsed = NodeCandidate(path: "/n", source: "test", version: nil, parsed: nil)
    XCTAssertTrue(works.works)
    XCTAssertFalse(toilet.works)
    XCTAssertFalse(old.works)
    XCTAssertFalse(unparsed.works)
  }

  func testVersionOfRunsTheBinary() throws {
    let dir = try makeTempDir("probe")
    defer { try? FileManager.default.removeItem(at: dir) }
    let fake = dir.appendingPathComponent("node").path
    try writeExecutable(fake, "#!/bin/sh\necho v22.23.2\n")
    XCTAssertEqual(NodeDetection.version(of: fake), "v22.23.2")
    // a binary that exits non-zero is not a working node
    let failing = dir.appendingPathComponent("bad-node").path
    try writeExecutable(failing, "#!/bin/sh\necho v22.23.2\nexit 3\n")
    XCTAssertNil(NodeDetection.version(of: failing))
    XCTAssertNil(NodeDetection.version(of: dir.appendingPathComponent("missing").path))
  }

  // MARK: - discovery

  func testSearchPathsCoverVersionManagers() throws {
    let home = try makeTempDir("home")
    defer { try? FileManager.default.removeItem(at: home) }
    try writeExecutable(home.appendingPathComponent(".nvm/versions/node/v22.23.2/bin/node").path)
    try writeExecutable(home.appendingPathComponent(".nvm/versions/node/v20.20.2/bin/node").path)
    try writeExecutable(home.appendingPathComponent(".fnm/node-versions/v22.9.0/installation/bin/node").path)
    try writeExecutable(home.appendingPathComponent(".asdf/installs/nodejs/22.14.0/bin/node").path)
    try writeExecutable(home.appendingPathComponent(".volta/bin/node").path)
    try writeExecutable(
      home.appendingPathComponent(".local/share/mise/installs/node/22.23.2/bin/node").path)
    let paths = NodeDetection.searchPaths(
      env: ["PATH": "/usr/bin:/bin"], root: nil, home: home, standardPaths: [])
    let sources = paths.map(\.source)
    XCTAssertTrue(sources.contains("nvm"))
    XCTAssertTrue(sources.contains("fnm"))
    XCTAssertTrue(sources.contains("asdf"))
    XCTAssertTrue(sources.contains("volta"))
    XCTAssertTrue(sources.contains("mise"))
    XCTAssertTrue(paths.contains { $0.dir.hasSuffix(".local/share/mise/installs/node/22.23.2/bin") })
    // newest nvm version is probed before the older one
    let nvmDirs = paths.filter { $0.source == "nvm" }.map(\.dir)
    XCTAssertEqual(nvmDirs.count, 2)
    XCTAssertTrue(nvmDirs[0].contains("v22.23.2"))
    XCTAssertTrue(nvmDirs[1].contains("v20.20.2"))
    // every search path is deduped
    XCTAssertEqual(Set(paths.map(\.dir)).count, paths.count)
  }

  func testCandidatesProbeEveryNodeOnceWithItsVersion() throws {
    let home = try makeTempDir("cands")
    defer { try? FileManager.default.removeItem(at: home) }
    let nvm22 = home.appendingPathComponent(".nvm/versions/node/v22.23.2/bin/node").path
    let nvm20 = home.appendingPathComponent(".nvm/versions/node/v20.20.2/bin/node").path
    try writeExecutable(nvm22)
    try writeExecutable(nvm20)
    let pathDir = home.appendingPathComponent("pathbin", isDirectory: true)
    let pathNode = pathDir.appendingPathComponent("node").path
    try writeExecutable(pathNode)
    let versions = [nvm22: "v22.23.2", nvm20: "v20.20.2", pathNode: "v20.20.2"]
    let found = NodeDetection.candidates(
      env: ["PATH": pathDir.path], root: nil, home: home, standardPaths: [], versionOf: { versions[$0] })
    XCTAssertEqual(found.map(\.path), [pathNode, nvm22, nvm20])
    XCTAssertEqual(found.map(\.source), ["PATH", "nvm", "nvm"])
    XCTAssertEqual(found.map(\.works), [false, true, false])
  }

  func testCandidatesFindTheBundledNodeAndDedupeSymlinks() throws {
    let root = try makeTempDir("root")
    let home = try makeTempDir("home2")
    defer {
      try? FileManager.default.removeItem(at: root)
      try? FileManager.default.removeItem(at: home)
    }
    let bundled = root.appendingPathComponent("bin/node").path
    try writeExecutable(bundled)
    // a PATH entry that points at the same binary through a symlink is not a second node
    let linkDir = home.appendingPathComponent("linkbin", isDirectory: true)
    try FileManager.default.createDirectory(at: linkDir, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: linkDir.appendingPathComponent("node"), withDestinationURL: URL(fileURLWithPath: bundled))
    let found = NodeDetection.candidates(
      env: ["PATH": linkDir.path], root: root, home: home, standardPaths: [],
      versionOf: { _ in "v22.23.2" })
    XCTAssertEqual(found.map(\.path), [bundled])
    XCTAssertEqual(found.first?.source, "bundle")
  }

  // MARK: - the decision

  private func cand(_ path: String, _ version: String?) -> NodeCandidate {
    NodeCandidate(
      path: path, source: "test", version: version, parsed: version.flatMap(NodeVersion.parse))
  }

  func testOneWorkingNodeIsUsedWithoutAsking() {
    let only = cand("/opt/homebrew/bin/node", "v22.23.2")
    XCTAssertEqual(NodeDetection.decide([only]), .use(only))
  }

  func testSeveralWorkingNodesAreConfirmedNewestFirst() {
    let old = cand("/usr/local/bin/node", "v22.23.2")
    let new = cand("/Users/x/.nvm/versions/node/v24.1.0/bin/node", "v24.1.0")
    let decision = NodeDetection.decide([old, new])
    guard case .confirm(let working) = decision else {
      return XCTFail("several working nodes must ask the user, got \(decision)")
    }
    XCTAssertEqual(working.map(\.path), [new.path, old.path])
  }

  func testSeveralNodesWithOneWorkingAsksForTheWorkingOne() {
    let old = cand("/usr/local/bin/node", "v20.20.2")
    let good = cand("/Users/x/.nvm/versions/node/v22.23.2/bin/node", "v22.23.2")
    let decision = NodeDetection.decide([old, good])
    XCTAssertEqual(decision, .confirm([good]))
  }

  func testOnlyOldNodesReportNone() {
    let old = cand("/usr/bin/node", "v20.20.2")
    XCTAssertEqual(NodeDetection.decide([old]), .none([old]))
    let other = cand("/opt/homebrew/bin/node", "v22.12.9")
    XCTAssertEqual(NodeDetection.decide([old, other]), .none([old, other]))
  }

  func testNoNodeAtAllReportsNone() {
    XCTAssertEqual(NodeDetection.decide([]), .none([]))
  }

  // MARK: - the saved choice

  func testChoiceStoreRoundTrips() throws {
    let dir = try makeTempDir("choice")
    defer { try? FileManager.default.removeItem(at: dir) }
    XCTAssertNil(NodeChoiceStore.read(in: dir))
    XCTAssertTrue(
      NodeChoiceStore.write(
        path: "/opt/homebrew/bin/node", version: "v22.23.2", source: "homebrew", in: dir))
    XCTAssertEqual(NodeChoiceStore.read(in: dir), "/opt/homebrew/bin/node")
    let obj = try JSONSerialization.jsonObject(
      with: Data(contentsOf: NodeChoiceStore.path(in: dir))) as? [String: Any]
    XCTAssertEqual(obj?["node"] as? String, "v22.23.2")
    XCTAssertEqual(obj?["source"] as? String, "homebrew")
    NodeChoiceStore.clear(in: dir)
    XCTAssertNil(NodeChoiceStore.read(in: dir))
  }

  func testNodeExecutablePrefersTheSavedChoice() throws {
    let root = try makeTempDir("saved")
    defer { try? FileManager.default.removeItem(at: root) }
    // pin the data dir to this temp root (a real ~/.skysuit config must not steer the test)
    let cfgDir = root.appendingPathComponent("config", isDirectory: true)
    try FileManager.default.createDirectory(at: cfgDir, withIntermediateDirectories: true)
    try #"{"directories":{"data":"./data"}}"#.write(
      to: cfgDir.appendingPathComponent("skysuit.config.json"), atomically: true, encoding: .utf8)
    let dataDir = SkysuitPaths.dataDir(root: root)
    XCTAssertEqual(dataDir.standardizedFileURL.path, root.appendingPathComponent("data").standardizedFileURL.path)
    // a bundled node exists, but the saved choice wins
    let bundled = root.appendingPathComponent("bin/node").path
    try writeExecutable(bundled)
    let picked = try makeTempDir("picked")
    defer { try? FileManager.default.removeItem(at: picked) }
    let chosen = picked.appendingPathComponent("node").path
    try writeExecutable(chosen)
    NodeChoiceStore.write(path: chosen, version: "v22.23.2", source: "nvm", in: dataDir)
    XCTAssertEqual(
      AudioModelsCLI.nodeExecutable(env: ["PATH": "/nowhere"], root: root), chosen)
    // an explicit SKYSUIT_NODE still outranks the saved choice
    XCTAssertEqual(
      AudioModelsCLI.nodeExecutable(env: ["SKYSUIT_NODE": "/bin/sh", "PATH": "/nowhere"], root: root),
      "/bin/sh")
    // a saved choice that no longer exists falls back to the bundle
    try FileManager.default.removeItem(atPath: chosen)
    XCTAssertEqual(
      AudioModelsCLI.nodeExecutable(env: ["PATH": "/nowhere"], root: root), bundled)
  }
}
