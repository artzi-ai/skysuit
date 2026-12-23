import XCTest
@testable import SkysuitApp

private let repoRoot = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()
  .deletingLastPathComponent()

private let tinyPNG = Data(base64Encoded:
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

/// Stubs the registry POST so `skins.submit` is tested without the network.
final class StubURLProtocol: URLProtocol {
  static var handler: ((URLRequest) -> (Int, Any))?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let code = StubURLProtocol.handler?(request).0 ?? 500
    let body = StubURLProtocol.handler?(request).1 ?? ["ok": false, "error": "no stub"]
    let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    let response = HTTPURLResponse(
      url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

final class SkinWireTests: XCTestCase {
  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("skin-wire-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func writeSkin(_ dir: URL, id: String = "demo-skin1", version: String = "1.0.0") throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let skin: [String: Any] = [
      "id": id, "name": "Demo skin", "version": version,
      "palette": ["ink": "#f5f7fa", "accent": "#4da3ff"],
      "states": ["idle": ["look": ["ink": "var:ink"]]],
      "face": ["image": "face.png"],
    ]
    try JSONSerialization.data(withJSONObject: skin, options: [.prettyPrinted, .sortedKeys])
      .write(to: dir.appendingPathComponent("skin.json"))
    try tinyPNG.write(to: dir.appendingPathComponent("face.png"))
  }

  private func stubSession() -> URLSession {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [StubURLProtocol.self]
    return URLSession(configuration: cfg)
  }

  func testListReturnsTheSkinnableFolders() throws {
    let result = SkinWire.handle(params: ["action": "list"], root: repoRoot, config: AppConfig(), lastExport: nil)
    XCTAssertEqual(result["ok"] as? Bool, true)
    let items = try XCTUnwrap(result["items"] as? [[String: Any]])
    let ids = Set(items.compactMap { $0["id"] as? String })
    XCTAssertTrue(ids.contains("b13"), "repo skins listed: \(ids)")
    XCTAssertTrue(ids.contains("default"), "shipped examples listed: \(ids)")
    let b13 = try XCTUnwrap(items.first { ($0["id"] as? String) == "b13" })
    XCTAssertEqual(b13["name"] as? String, "B13")
    XCTAssertTrue((b13["dir"] as? String ?? "").hasSuffix("/skins/b13"))
  }

  func testExportPacksTheFolderAndBumpsThePatch() throws {
    let dir = try makeTempDir()
    let skinDir = dir.appendingPathComponent("s")
    try writeSkin(skinDir)
    let result = SkinWire.handle(
      params: ["action": "export", "dir": skinDir.path, "author": "Skysuit"],
      root: repoRoot, config: AppConfig(), lastExport: nil)
    XCTAssertEqual(result["ok"] as? Bool, true, "\(result)")
    XCTAssertEqual(result["id"] as? String, "demo-skin1")
    XCTAssertEqual(result["version"] as? String, "1.0.1")
    XCTAssertEqual(result["engineVersion"] as? String, SkinStudio.engineVersion(root: repoRoot))
    let path = try XCTUnwrap(result["path"] as? String)
    XCTAssertTrue(path.hasSuffix("demo-skin1-1.0.1.skysuit"))
    XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    let pkg = try SkinPackage.read(try Data(contentsOf: URL(fileURLWithPath: path)))
    XCTAssertEqual(pkg.manifest.author, "Skysuit")
    XCTAssertEqual(pkg.manifest.contents, ["face.png", "skin.json"])
  }

  func testExportWithoutDirRefuses() {
    let result = SkinWire.handle(params: ["action": "export"], root: repoRoot, config: AppConfig(), lastExport: nil)
    XCTAssertEqual(result["ok"] as? Bool, false)
    XCTAssertTrue((result["error"] as? String ?? "").contains("needs a skin folder"), "\(result)")
  }

  func testUnknownActionRefusesByName() {
    let result = SkinWire.handle(params: ["action": "delete"], root: repoRoot, config: AppConfig(), lastExport: nil)
    XCTAssertEqual(result["ok"] as? Bool, false)
    XCTAssertTrue((result["error"] as? String ?? "").contains("must be list, export or submit"), "\(result)")
  }

  func testSubmitPostsThePackageAndReportsTheReply() throws {
    let dir = try makeTempDir()
    let skinDir = dir.appendingPathComponent("s")
    try writeSkin(skinDir)
    let export = try SkinStudio.export(try SkinStudio.draft(from: skinDir), engineVersion: "0.2.2")
    var seenMethod: String?
    var seenBody: Data?
    var seenContentType: String?
    StubURLProtocol.handler = { request in
      seenMethod = request.httpMethod
      seenContentType = request.value(forHTTPHeaderField: "Content-Type")
      seenBody = request.httpBody ?? request.httpBodyStream.flatMap { stream in
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
          let n = stream.read(&buf, maxLength: buf.count)
          if n <= 0 { break }
          data.append(buf, count: n)
        }
        return data
      }
      return (200, ["ok": true, "id": "demo-skin1", "version": "1.0.1", "unreviewed": true, "previews": ["idle"]])
    }
    let result = try SkinWire.submit(package: export.url, endpoint: SkinWire.submitEndpoint, session: stubSession())
    XCTAssertEqual(seenMethod, "POST")
    XCTAssertEqual(seenContentType, "application/octet-stream")
    XCTAssertEqual(seenBody?.count, try Data(contentsOf: export.url).count)
    XCTAssertEqual(result["ok"] as? Bool, true)
    XCTAssertEqual(result["id"] as? String, "demo-skin1")
    XCTAssertEqual(result["version"] as? String, "1.0.1")
    XCTAssertEqual(result["unreviewed"] as? Bool, true)
  }

  func testSubmitRefusesARegistryErrorAndABadPackage() throws {
    let dir = try makeTempDir()
    let skinDir = dir.appendingPathComponent("s")
    try writeSkin(skinDir)
    let export = try SkinStudio.export(try SkinStudio.draft(from: skinDir), engineVersion: "0.2.2")
    StubURLProtocol.handler = { _ in (409, ["ok": false, "error": "version_exists", "id": "demo-skin1", "version": "1.0.1"]) }
    XCTAssertThrowsError(
      try SkinWire.submit(package: export.url, endpoint: SkinWire.submitEndpoint, session: stubSession())
    ) { error in
      XCTAssertTrue("\(error)".contains("version_exists"), "\(error)")
    }
    // a file that is not a .skysuit is refused before any network call
    let notAPackage = dir.appendingPathComponent("x.skysuit")
    try Data("hello".utf8).write(to: notAPackage)
    var called = false
    StubURLProtocol.handler = { _ in
      called = true
      return (200, ["ok": true])
    }
    XCTAssertThrowsError(
      try SkinWire.submit(package: notAPackage, endpoint: SkinWire.submitEndpoint, session: stubSession())
    ) { error in
      XCTAssertTrue("\(error)".contains("not a zip archive"), "\(error)")
    }
    XCTAssertFalse(called, "no request goes out for a package the local gate refuses")
  }
}
