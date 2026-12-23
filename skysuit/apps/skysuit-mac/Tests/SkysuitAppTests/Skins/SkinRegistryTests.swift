import XCTest
@testable import SkysuitApp

private let tinyPNG = Data(base64Encoded:
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

/// Stubs the registry HTTP so list / detail / package / vote are tested without the network.
final class RegistryStubURLProtocol: URLProtocol {
  static var handler: ((URLRequest) -> (Int, Data))?
  static var requests: [URLRequest] = []

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    RegistryStubURLProtocol.requests.append(request)
    let (code, data) = RegistryStubURLProtocol.handler?(request) ?? (500, Data())
    let response = HTTPURLResponse(
      url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

private func jsonData(_ obj: Any) -> Data {
  (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
}

final class SkinRegistryTests: XCTestCase {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skin-registry-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func stubSession() -> URLSession {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [RegistryStubURLProtocol.self]
    return URLSession(configuration: cfg)
  }

  override func setUp() {
    super.setUp()
    RegistryStubURLProtocol.handler = nil
    RegistryStubURLProtocol.requests = []
  }

  private func skinJSON(id: String = "b13-crt-01", version: String = "1.0.0") -> [String: Any] {
    [
      "id": id, "name": "B13 CRT", "version": version,
      "palette": ["ink": "#f5f7fa", "accent": "#4da3ff"],
      "states": ["idle": ["look": ["ink": "var:ink"]]],
      "face": ["image": "face.png"],
    ]
  }

  /// A real `.skysuit` package built by the app's own packer.
  private func packSkin(id: String = "b13-crt-01", version: String = "1.0.0") throws -> Data {
    let dir = try makeTempDir().appendingPathComponent("s", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try jsonData(skinJSON(id: id, version: version)).write(to: dir.appendingPathComponent("skin.json"))
    try tinyPNG.write(to: dir.appendingPathComponent("face.png"))
    return try SkinPackage.pack(
      dir: dir, options: .init(engineVersion: "0.2.2", author: "Skysuit", description: "a demo skin"))
  }

  // MARK: - list

  func testListParsesItemsCountsAndQuery() throws {
    RegistryStubURLProtocol.handler = { _ in
      (200, jsonData([
        "ok": true,
        "items": [
          [
            "id": "b13-crt-01", "name": "B13 CRT", "description": "green crt", "author": "Skysuit",
            "unreviewed": false, "version": "1.0.0", "engineVersion": "0.2.2",
            "likes": 3, "starCount": 2, "starAvg": 4.5,
          ],
          [
            "id": "smoketest", "name": "Smoke", "description": NSNull(), "author": NSNull(),
            "unreviewed": true, "version": "1.0.0", "engineVersion": "0.2.2",
            "likes": 0, "starCount": 0, "starAvg": NSNull(),
          ],
        ],
        "total": 2, "unreviewed": 1, "reviewed": 1, "limit": 50, "offset": 0,
      ]))
    }
    let page = try SkinRegistry.list(query: "cylon", session: stubSession())
    XCTAssertEqual(page.total, 2)
    XCTAssertEqual(page.reviewed, 1)
    XCTAssertEqual(page.unreviewed, 1)
    XCTAssertEqual(page.items.count, 2)
    let first = page.items[0]
    XCTAssertEqual(first.id, "b13-crt-01")
    XCTAssertEqual(first.name, "B13 CRT")
    XCTAssertEqual(first.author, "Skysuit")
    XCTAssertEqual(first.likes, 3)
    XCTAssertEqual(first.starCount, 2)
    XCTAssertEqual(first.starAvg, 4.5)
    XCTAssertFalse(first.unreviewed)
    let second = page.items[1]
    XCTAssertTrue(second.unreviewed)
    XCTAssertNil(second.starAvg)
    XCTAssertNil(second.description)
    let url = try XCTUnwrap(RegistryStubURLProtocol.requests.first?.url)
    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
    let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    XCTAssertEqual(q["q"], "cylon")
    XCTAssertEqual(q["sort"], "newest")
    XCTAssertEqual(q["limit"], "50")
    XCTAssertEqual(q["offset"], "0")
  }

  func testListErrorSurfacesTheReason() {
    RegistryStubURLProtocol.handler = { _ in
      (503, jsonData(["ok": false, "error": "store_unavailable"]))
    }
    XCTAssertThrowsError(try SkinRegistry.list(session: stubSession())) { error in
      XCTAssertTrue("\(error)".contains("unavailable"), "\(error)")
    }
  }

  // MARK: - the listing rule

  func testVisibleHidesUnreviewedUnlessItsIdWasTyped() {
    let reviewed = SkinRegistry.Skin(
      id: "b13-crt-01", name: "B13", description: nil, author: nil, unreviewed: false,
      version: "1.0.0", engineVersion: "0.2.2", likes: 0, starCount: 0, starAvg: nil,
      createdAt: nil, updatedAt: nil)
    let unreviewed = SkinRegistry.Skin(
      id: "smoketest", name: "Smoke", description: nil, author: nil, unreviewed: true,
      version: "1.0.0", engineVersion: "0.2.2", likes: 0, starCount: 0, starAvg: nil,
      createdAt: nil, updatedAt: nil)
    let items = [reviewed, unreviewed]
    XCTAssertEqual(SkinRegistry.visible(items, typedId: nil).map(\.id), ["b13-crt-01"])
    XCTAssertEqual(SkinRegistry.visible(items, typedId: "other-id1").map(\.id), ["b13-crt-01"])
    XCTAssertEqual(SkinRegistry.visible(items, typedId: "smoketest").map(\.id), ["b13-crt-01", "smoketest"])
    XCTAssertEqual(SkinRegistry.visible(items, typedId: " Smoketest ").map(\.id), ["b13-crt-01", "smoketest"])
  }

  func testParseTypedIdAndLinks() {
    XCTAssertEqual(SkinRegistry.parseTyped("b13-crt-01"), .id("b13-crt-01"))
    XCTAssertEqual(SkinRegistry.parseTyped("  B13-CRT-01 "), .id("b13-crt-01"))
    XCTAssertEqual(SkinRegistry.parseTyped("https://skysuit.artzi.ai/skins/b13-crt-01"), .id("b13-crt-01"))
    XCTAssertEqual(SkinRegistry.parseTyped("https://skysuit.artzi.ai/api/skins/b13-crt-01"), .id("b13-crt-01"))
    XCTAssertEqual(
      SkinRegistry.parseTyped("https://skysuit.artzi.ai/api/skins/b13-crt-01/package"),
      .link(URL(string: "https://skysuit.artzi.ai/api/skins/b13-crt-01/package")!))
    XCTAssertEqual(
      SkinRegistry.parseTyped("https://skysuit.artzi.ai/skins/b13-crt-01/b13-crt-01-1.0.0.skysuit"),
      .link(URL(string: "https://skysuit.artzi.ai/skins/b13-crt-01/b13-crt-01-1.0.0.skysuit")!))
    XCTAssertNil(SkinRegistry.parseTyped(""))
    XCTAssertNil(SkinRegistry.parseTyped("not a skin"))
    XCTAssertNil(SkinRegistry.parseTyped("https://example.com/foo"))
  }

  // MARK: - detail / package / install

  func testDetailReturnsTheSkinIncludingUnreviewed() throws {
    RegistryStubURLProtocol.handler = { _ in
      (200, jsonData([
        "ok": true,
        "skin": [
          "id": "smoketest", "name": "Smoke", "unreviewed": true, "version": "1.0.0",
          "engineVersion": "0.2.2", "likes": 1, "starCount": 1, "starAvg": 4.0,
        ],
      ]))
    }
    let skin = try SkinRegistry.detail(id: "smoketest", session: stubSession())
    XCTAssertEqual(skin.id, "smoketest")
    XCTAssertTrue(skin.unreviewed)
    XCTAssertEqual(skin.starAvg, 4.0)
    XCTAssertTrue(RegistryStubURLProtocol.requests.first?.url?.path.hasSuffix("/api/skins/smoketest") == true)
  }

  func testDetail404ThrowsNotFound() {
    RegistryStubURLProtocol.handler = { _ in (404, jsonData(["ok": false, "error": "not_found"])) }
    XCTAssertThrowsError(try SkinRegistry.detail(id: "nosuchskin", session: stubSession())) { error in
      XCTAssertTrue("\(error)".contains("not found"), "\(error)")
    }
  }

  func testInstallFromRegistryWritesTheSkinFolder() throws {
    let pkg = try packSkin()
    RegistryStubURLProtocol.handler = { _ in (200, pkg) }
    let skinsDir = try makeTempDir().appendingPathComponent("skins", isDirectory: true)
    let installed = try SkinRegistry.installFromRegistry(id: "b13-crt-01", into: skinsDir, session: stubSession())
    XCTAssertEqual(installed.id, "b13-crt-01")
    XCTAssertEqual(installed.version, "1.0.0")
    XCTAssertEqual(installed.dir.lastPathComponent, "b13-crt-01")
    XCTAssertTrue(FileManager.default.fileExists(atPath: installed.dir.appendingPathComponent("skin.json").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: installed.dir.appendingPathComponent("face.png").path))
    let draft = try SkinStudio.draft(from: installed.dir)
    XCTAssertEqual(draft.id, "b13-crt-01")
    XCTAssertEqual(draft.version, "1.0.0")
    XCTAssertEqual(draft.faceImage, "face.png")
    // no temp/backup leftovers beside the installed folder
    let entries = try FileManager.default.contentsOfDirectory(atPath: skinsDir.path)
    XCTAssertEqual(entries, ["b13-crt-01"])
  }

  func testInstallReplacesAnOlderVersion() throws {
    let skinsDir = try makeTempDir().appendingPathComponent("skins", isDirectory: true)
    _ = try SkinRegistry.install(packageData: try packSkin(version: "1.0.0"), into: skinsDir)
    let installed = try SkinRegistry.install(packageData: try packSkin(version: "1.0.1"), into: skinsDir)
    XCTAssertEqual(installed.version, "1.0.1")
    let draft = try SkinStudio.draft(from: installed.dir)
    XCTAssertEqual(draft.version, "1.0.1")
    let entries = try FileManager.default.contentsOfDirectory(atPath: skinsDir.path)
    XCTAssertEqual(entries, ["b13-crt-01"])
  }

  func testInstallRefusesAnInvalidPackage() throws {
    let skinsDir = try makeTempDir().appendingPathComponent("skins", isDirectory: true)
    XCTAssertThrowsError(try SkinRegistry.install(packageData: Data("not a zip".utf8), into: skinsDir))
    XCTAssertFalse(FileManager.default.fileExists(atPath: skinsDir.appendingPathComponent("b13-crt-01").path))
  }

  func testInstallFromFile() throws {
    let dir = try makeTempDir()
    let file = dir.appendingPathComponent("b13-crt-01-1.0.0.skysuit")
    try packSkin().write(to: file)
    let skinsDir = dir.appendingPathComponent("skins", isDirectory: true)
    let installed = try SkinRegistry.install(fileURL: file, into: skinsDir)
    XCTAssertEqual(installed.id, "b13-crt-01")
    XCTAssertTrue(FileManager.default.fileExists(atPath: installed.dir.appendingPathComponent("skin.json").path))
  }

  // MARK: - votes

  func testVoteSendsTheVoterHeaderAndParsesTheSummary() throws {
    RegistryStubURLProtocol.handler = { _ in
      (200, jsonData(["ok": true, "likes": 4, "starCount": 3, "starAvg": 4.33]))
    }
    let summary = try SkinRegistry.vote(
      id: "b13-crt-01", kind: "star", stars: 5, on: true, voter: "voter-abc-123",
      session: stubSession())
    XCTAssertEqual(summary.likes, 4)
    XCTAssertEqual(summary.starCount, 3)
    XCTAssertEqual(summary.starAvg, 4.33)
    let request = try XCTUnwrap(RegistryStubURLProtocol.requests.first)
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.value(forHTTPHeaderField: "x-skysuit-voter"), "voter-abc-123")
    XCTAssertTrue(request.url?.path.hasSuffix("/api/skins/b13-crt-01/vote") == true)
    // URLProtocol strips httpBody into httpBodyStream on some paths — read whichever is set
    let bodyData: Data? = request.httpBody ?? {
      guard let stream = request.httpBodyStream else { return nil }
      stream.open()
      defer { stream.close() }
      var data = Data()
      var buf = [UInt8](repeating: 0, count: 1024)
      while stream.hasBytesAvailable {
        let n = stream.read(&buf, maxLength: buf.count)
        if n <= 0 { break }
        data.append(buf, count: n)
      }
      return data
    }()
    let body = try XCTUnwrap(bodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])
    XCTAssertEqual(body["kind"] as? String, "star")
    XCTAssertEqual(body["stars"] as? Int, 5)
    XCTAssertEqual(body["on"] as? Bool, true)
  }

  func testVoterIdIsStableAndCreatedOnce() throws {
    let dir = try makeTempDir()
    let first = SkinRegistry.voterId(dataDir: dir)
    let second = SkinRegistry.voterId(dataDir: dir)
    XCTAssertEqual(first, second)
    XCTAssertNotNil(first.range(of: "^[A-Za-z0-9_-]{8,64}$", options: .regularExpression))
    let file = dir.appendingPathComponent("skins-voter.txt")
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
    XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
  }
}
