import XCTest
@testable import SkysuitApp

/// The over-the-air update pieces: manifest validation + build comparison, the
/// sha256 digest, and the controller's check path (stubbed transport) feeding the
/// menubar version line + the update row.
final class UpdateTests: XCTestCase {
  private let sha = String(repeating: "a", count: 64)
  private var validJSON: String {
    """
    {"version":"0.2.33","build":288,"dmg":"/media/app/Skysuit-0.2.33.dmg","sha256":"\(sha)","size":102400000,"publishedAt":"2026-12-26T14:00:00Z","notes":"OTA update"}
    """
  }

  private func parse(_ json: String) throws -> UpdateManifest {
    try UpdateCheck.parse(json.data(using: .utf8)!)
  }

  func testManifestParsesAndResolvesTheDmgPath() throws {
    let m = try parse(validJSON)
    XCTAssertEqual(m.version, "0.2.33")
    XCTAssertEqual(m.build, 288)
    XCTAssertEqual(m.display, "0.2.33 (288)")
    XCTAssertEqual(m.dmgURL()?.absoluteString, "https://skysuit.artzi.ai/media/app/Skysuit-0.2.33.dmg")
    XCTAssertEqual(m.notes, "OTA update")
  }

  func testManifestAcceptsAnAbsoluteDmgUrl() throws {
    let json = validJSON.replacingOccurrences(
      of: "/media/app/Skysuit-0.2.33.dmg", with: "https://example.test/Skysuit-0.2.33.dmg")
    let m = try parse(json)
    XCTAssertEqual(m.dmgURL()?.absoluteString, "https://example.test/Skysuit-0.2.33.dmg")
  }

  func testManifestRejectsBadFields() {
    XCTAssertThrowsError(try parse("not json"))
    XCTAssertThrowsError(try parse(validJSON.replacingOccurrences(of: "\"build\":288", with: "\"build\":\"x\"")))
    XCTAssertThrowsError(try parse(validJSON.replacingOccurrences(of: "\"build\":288", with: "\"build\":0")))
    XCTAssertThrowsError(try parse(validJSON.replacingOccurrences(of: sha, with: "zz")))
    XCTAssertThrowsError(try parse(validJSON.replacingOccurrences(of: "\"version\":\"0.2.33\"", with: "\"version\":\"\"")))
  }

  func testNewerComparesBuildNumbersNotVersionStrings() throws {
    let m = try parse(validJSON)
    XCTAssertTrue(UpdateCheck.isNewer(m, thanBuild: "287"))
    XCTAssertFalse(UpdateCheck.isNewer(m, thanBuild: "288"))
    XCTAssertFalse(UpdateCheck.isNewer(m, thanBuild: "289"))
    XCTAssertFalse(UpdateCheck.isNewer(m, thanBuild: "dev"))
  }

  func testManifestURLHonoursTheEnvOverride() {
    XCTAssertEqual(
      UpdateCheck.manifestURL(environment: [:]).absoluteString,
      "https://skysuit.artzi.ai/media/app/latest.json")
    XCTAssertEqual(
      UpdateCheck.manifestURL(environment: ["SKYSUIT_UPDATE_URL": "http://127.0.0.1:9/latest.json"])
        .absoluteString,
      "http://127.0.0.1:9/latest.json")
  }

  func testSha256HexMatchesTheKnownDigest() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "skysuit-sha-\(UUID().uuidString).txt")
    try "abc".write(to: url, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: url) }
    XCTAssertEqual(
      try UpdateInstaller.sha256Hex(ofFileAt: url),
      "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  }

  func testSnapshotReportsCurrentVersionAndNoUpdateYet() {
    let updates = UpdateController(
      manifestURL: URL(string: "http://stub/latest.json")!, currentVersion: "0.2.32",
      currentBuild: "287")
    let snap = updates.snapshot()
    XCTAssertEqual(snap["ok"] as? Bool, true)
    XCTAssertEqual(snap["state"] as? String, "idle")
    let current = snap["current"] as? [String: Any]
    XCTAssertEqual(current?["version"] as? String, "0.2.32")
    XCTAssertEqual(current?["build"] as? String, "287")
    XCTAssertNil(snap["available"])
  }

  // MARK: stubbed transport

  private func stubbedSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [UpdateStubProtocol.self]
    return URLSession(configuration: config)
  }

  func testCheckFindsANewerManifestAndFeedsTheMenu() {
    UpdateStubProtocol.status = 200
    UpdateStubProtocol.body = validJSON
    let updates = UpdateController(
      manifestURL: URL(string: "http://stub/latest.json")!, currentVersion: "0.2.32",
      currentBuild: "287", session: stubbedSession())
    var seen: UpdateManifest?
    let done = expectation(description: "check")
    updates.check { manifest, error in
      XCTAssertNil(error)
      seen = manifest
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
    XCTAssertEqual(seen?.build, 288)
    XCTAssertEqual(updates.stateName, "available")
    XCTAssertEqual(updates.available?.version, "0.2.33")

    // the menu: the version line announces the update and the row sits directly below it
    let menu = NSMenu()
    let controller = AppController()
    controller.updateController = updates
    let built = controller.buildStatusMenu()
    XCTAssertEqual(
      built.items.first?.title, "Skysuit \(BuildInfo.display()) — update 0.2.33 (288) available")
    XCTAssertEqual(built.items.first?.isEnabled, false)
    XCTAssertEqual(built.items[1].title, "Download & Update to 0.2.33 (288)…")
    XCTAssertNotNil(built.items[1].action)
    withExtendedLifetime(menu) {}
  }

  func testCheckReportsUpToDateWhenTheManifestIsNotNewer() {
    UpdateStubProtocol.status = 200
    UpdateStubProtocol.body = validJSON
    let updates = UpdateController(
      manifestURL: URL(string: "http://stub/latest.json")!, currentVersion: "0.2.33",
      currentBuild: "288", session: stubbedSession())
    let done = expectation(description: "check")
    updates.check { manifest, error in
      XCTAssertNil(manifest)
      XCTAssertNil(error)
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
    XCTAssertEqual(updates.stateName, "upToDate")
    XCTAssertNil(updates.available)
  }

  func testCheckReportsAFailedManifestByName() {
    UpdateStubProtocol.status = 404
    UpdateStubProtocol.body = "not found"
    let updates = UpdateController(
      manifestURL: URL(string: "http://stub/latest.json")!, currentVersion: "0.2.32",
      currentBuild: "287", session: stubbedSession())
    let done = expectation(description: "check")
    updates.check { manifest, error in
      XCTAssertNil(manifest)
      XCTAssertEqual(error, "the update server answered HTTP 404")
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
    XCTAssertEqual(updates.stateName, "failed")
  }

  func testTheSwapHelperCarriesItsRollback() {
    let script = UpdateInstaller.applyScript
    XCTAssertTrue(script.contains("restoring the old one"))
    XCTAssertTrue(script.contains("xattr -dr com.apple.quarantine"))
    XCTAssertTrue(script.contains("pgrep -f"))
    XCTAssertTrue(script.hasPrefix("#!/bin/sh"))
  }
}

/// Answers every request with the static status/body set on it.
final class UpdateStubProtocol: URLProtocol {
  static var body = ""
  static var status = 200

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Self.body.data(using: .utf8)!)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
