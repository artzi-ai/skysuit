import Foundation

/// The Skins studio's wire door: the agent's
/// `skins.list` / `skins.export` / `skins.submit` tools reach the Mac app here.
///
///   list   → the skin folders the app can see (id, name, version, dir)
///   export → pack a skin folder into a `.skysuit` (auto patch bump) and return its path
///   submit → POST the exported `.skysuit` to the Skysuit skins registry (skysuit.artzi.ai)
enum SkinWire {
  static let submitEndpoint = URL(string: "https://skysuit.artzi.ai/api/skins")!

  static func handle(
    params: [String: Any], root: URL, config: AppConfig, lastExport: URL?
  ) -> [String: Any] {
    let action = (params["action"] as? String) ?? ""
    do {
      switch action {
      case "list":
        let items: [[String: Any]] = SkinStudio.folders(root: root, config: config).map { folder in
          let version = (try? SkinStudio.draft(from: folder.dir).version) ?? ""
          return ["id": folder.id, "name": folder.name, "version": version, "dir": folder.dir.path]
        }
        return ["ok": true, "items": items]
      case "export":
        let dirPath = (params["dir"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir: URL
        if let dirPath, !dirPath.isEmpty {
          dir = URL(fileURLWithPath: (dirPath as NSString).expandingTildeInPath, isDirectory: true)
        } else if let lastExport {
          dir = lastExport.deletingLastPathComponent()
        } else {
          throw SkinStudio.StudioError.invalid("skins.export needs a skin folder (dir)")
        }
        var draft = try SkinStudio.draft(from: dir)
        if let id = params["id"] as? String, !id.isEmpty { draft.id = id }
        if let version = params["version"] as? String, !version.isEmpty { draft.version = version }
        if let author = params["author"] as? String { draft.author = author }
        let bump = (params["bump"] as? Bool) ?? true
        let outPath = (params["out"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let out: URL? = (outPath?.isEmpty ?? true)
          ? nil
          : URL(fileURLWithPath: (outPath! as NSString).expandingTildeInPath)
        let result = try SkinStudio.export(
          draft, engineVersion: SkinStudio.engineVersion(root: root), bumpPatch: bump, outURL: out)
        return [
          "ok": true,
          "path": result.url.path,
          "id": result.manifest.id,
          "version": result.manifest.version,
          "engineVersion": result.manifest.engineVersion,
          "bytes": result.bytes,
        ]
      case "submit":
        let path = (params["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let path, !path.isEmpty else {
          throw SkinStudio.StudioError.invalid("skins.submit needs path (the .skysuit file skins.export wrote)")
        }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        return try submit(package: url)
      default:
        return ["ok": false, "error": "skins: action must be list, export or submit (got \"\(action)\")"]
      }
    } catch {
      return ["ok": false, "error": error.localizedDescription]
    }
  }

  /// Validate the package locally (the server's gate), then POST it (raw zip body) to the
  /// registry. The wire runs on a background queue, so the POST waits on a semaphore here.
  static func submit(
    package: URL, endpoint: URL = submitEndpoint, session: URLSession = .shared,
    timeout: TimeInterval = 25
  ) throws -> [String: Any] {
    let data: Data
    do {
      data = try Data(contentsOf: package)
    } catch {
      throw SkinStudio.StudioError.invalid("skins.submit: cannot read \(package.path)")
    }
    let pkg = try SkinPackage.read(data)
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
    request.httpBody = data
    request.timeoutInterval = timeout

    final class Box {
      var data: Data?
      var response: URLResponse?
      var error: Error?
    }
    let box = Box()
    let sem = DispatchSemaphore(value: 0)
    session.dataTask(with: request) { d, r, e in
      box.data = d
      box.response = r
      box.error = e
      sem.signal()
    }.resume()
    guard sem.wait(timeout: .now() + timeout + 5) == .success else {
      throw SkinStudio.StudioError.invalid("skins.submit: timed out reaching \(endpoint.host ?? "the registry")")
    }
    if let error = box.error {
      throw SkinStudio.StudioError.invalid(
        "skins.submit: could not reach \(endpoint.host ?? "the registry") (\(error.localizedDescription))")
    }
    guard let http = box.response as? HTTPURLResponse else {
      throw SkinStudio.StudioError.invalid("skins.submit: the registry answered something unexpected")
    }
    let reply = (box.data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    if !(200..<300).contains(http.statusCode) || (reply["ok"] as? Bool) != true {
      let reason = (reply["error"] as? String) ?? "HTTP \(http.statusCode)"
      throw SkinStudio.StudioError.invalid("skins.submit: the registry refused it — \(reason)")
    }
    return [
      "ok": true,
      "id": (reply["id"] as? String) ?? pkg.manifest.id,
      "version": (reply["version"] as? String) ?? pkg.manifest.version,
      "unreviewed": (reply["unreviewed"] as? Bool) ?? true,
    ]
  }
}
