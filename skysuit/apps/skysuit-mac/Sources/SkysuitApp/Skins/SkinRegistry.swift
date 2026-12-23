import Foundation

/// The Skysuit skins registry client:
/// list the skins published to skysuit.artzi.ai, look one up by id (the typed-id door —
/// unreviewed skins load only this way), download a `.skysuit` package, vote (like /
/// 1–5 stars) and install a package into the user's own skins dir (`~/.skysuit/skins/<id>/`).
///
/// The server is `artzi-stack/djots/artzi/apps/skysuit-web/server-index.mjs` § /api/skins:
///   GET  /api/skins?q=&sort=&limit=&offset=      list ALL skins (unreviewed marked)
///   GET  /api/skins/:id                          one skin (+ versions metadata)
///   GET  /api/skins/:id/package[?version=]       the latest .skysuit bytes
///   POST /api/skins/:id/vote {kind, stars?, on?} x-skysuit-voter header → summary
enum SkinRegistry {
  static let baseURL = URL(string: "https://skysuit.artzi.ai")!
  static let listEndpoint = baseURL.appendingPathComponent("api/skins")

  struct Skin: Equatable {
    var id: String
    var name: String
    var description: String?
    var author: String?
    var unreviewed: Bool
    var version: String
    var engineVersion: String
    var likes: Int
    var starCount: Int
    var starAvg: Double?
    var createdAt: String?
    var updatedAt: String?
  }

  struct ListPage: Equatable {
    var items: [Skin]
    var total: Int
    var unreviewed: Int
    var reviewed: Int
    var limit: Int
    var offset: Int
  }

  struct VoteSummary: Equatable {
    var likes: Int
    var starCount: Int
    var starAvg: Double?
  }

  struct Installed: Equatable {
    var id: String
    var version: String
    var name: String
    var dir: URL
  }

  enum RegistryError: Error, LocalizedError, Equatable {
    case invalid(String)
    var errorDescription: String? {
      switch self {
      case .invalid(let message): return message
      }
    }
  }

  /// What a typed id / pasted link / dropped item names.
  enum Target: Equatable {
    case id(String)
    case link(URL)
    case file(URL)
  }

  // MARK: - parsing

  static func skin(from obj: [String: Any]) -> Skin? {
    guard let id = obj["id"] as? String, !id.isEmpty else { return nil }
    var avg: Double? = nil
    if let n = obj["starAvg"] as? NSNumber { avg = n.doubleValue }
    return Skin(
      id: id,
      name: (obj["name"] as? String) ?? id,
      description: obj["description"] as? String,
      author: obj["author"] as? String,
      unreviewed: (obj["unreviewed"] as? Bool) ?? false,
      version: (obj["version"] as? String) ?? "",
      engineVersion: (obj["engineVersion"] as? String) ?? "",
      likes: (obj["likes"] as? NSNumber)?.intValue ?? 0,
      starCount: (obj["starCount"] as? NSNumber)?.intValue ?? 0,
      starAvg: avg,
      createdAt: obj["createdAt"] as? String,
      updatedAt: obj["updatedAt"] as? String)
  }

  /// The listing rule: reviewed skins are listed; an unreviewed skin
  /// appears only when its exact id was typed (or its link opened).
  static func visible(_ items: [Skin], typedId: String?) -> [Skin] {
    let typed = typedId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return items.filter { skin in
      if !skin.unreviewed { return true }
      guard let typed, !typed.isEmpty else { return false }
      return skin.id.lowercased() == typed
    }
  }

  /// Parse what the user typed or dropped: a skin id, a skysuit.artzi.ai skin link, or a
  /// direct `.skysuit` / package URL. Returns nil when it is none of those.
  static func parseTyped(_ text: String) -> Target? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    {
      let path = url.path
      let lower = path.lowercased()
      if lower.hasSuffix(".skysuit") { return .link(url) }
      let parts = path.split(separator: "/").map(String.init)
      // /api/skins/<id>/package → the package bytes
      if parts.count == 4, parts[0] == "api", parts[1] == "skins", parts[3] == "package" {
        return .link(url)
      }
      // /skins/<id> or /api/skins/<id> → the id
      if parts.count == 2, parts[0] == "skins", SkinPackage.isSkinId(parts[1].lowercased()) {
        return .id(parts[1].lowercased())
      }
      if parts.count == 3, parts[0] == "api", parts[1] == "skins", SkinPackage.isSkinId(parts[2].lowercased()) {
        return .id(parts[2].lowercased())
      }
      return nil
    }
    let id = trimmed.lowercased()
    return SkinPackage.isSkinId(id) ? .id(id) : nil
  }

  // MARK: - voter identity

  /// The stable voter id this Mac sends as `x-skysuit-voter` (so a like/star is one vote per
  /// Mac, not one per request). Stored in `<data>/skins-voter.txt`; created on first use.
  static func voterId(dataDir: URL) -> String {
    let file = dataDir.appendingPathComponent("skins-voter.txt")
    if let raw = try? String(contentsOf: file, encoding: .utf8) {
      let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if v.range(of: "^[A-Za-z0-9_-]{8,64}$", options: .regularExpression) != nil { return v }
    }
    let fresh = UUID().uuidString
    try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    try? fresh.write(to: file, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    return fresh
  }

  // MARK: - HTTP

  private static func send(
    _ url: URL, method: String = "GET", body: Data? = nil, headers: [String: String] = [:],
    session: URLSession, timeout: TimeInterval
  ) throws -> (Int, Data) {
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.httpBody = body
    request.timeoutInterval = timeout
    for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }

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
      throw RegistryError.invalid("timed out reaching \(url.host ?? "the registry")")
    }
    if let error = box.error {
      throw RegistryError.invalid("could not reach \(url.host ?? "the registry") (\(error.localizedDescription))")
    }
    guard let http = box.response as? HTTPURLResponse else {
      throw RegistryError.invalid("the registry answered something unexpected")
    }
    return (http.statusCode, box.data ?? Data())
  }

  private static func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
  }

  private static func reason(_ reply: [String: Any], _ status: Int) -> String {
    if let error = reply["error"] as? String, !error.isEmpty {
      switch error {
      case "store_unavailable": return "the registry store is unavailable (503)"
      case "not_found": return "not found (404)"
      case "rate": return "rate limited — try again in a few minutes"
      default: return error
      }
    }
    return "HTTP \(status)"
  }

  // MARK: - endpoints

  static func list(
    query: String = "", sort: String = "newest", limit: Int = 50, offset: Int = 0,
    endpoint: URL = listEndpoint, session: URLSession = .shared, timeout: TimeInterval = 20
  ) throws -> ListPage {
    var comps = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
    var items: [URLQueryItem] = [
      URLQueryItem(name: "sort", value: sort),
      URLQueryItem(name: "limit", value: String(limit)),
      URLQueryItem(name: "offset", value: String(offset)),
    ]
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if !q.isEmpty { items.insert(URLQueryItem(name: "q", value: q), at: 0) }
    comps.queryItems = items
    guard let url = comps.url else { throw RegistryError.invalid("bad registry URL") }
    let (status, data) = try send(url, session: session, timeout: timeout)
    let reply = json(data)
    if !(200..<300).contains(status) || (reply["ok"] as? Bool) != true {
      throw RegistryError.invalid("registry list failed — \(reason(reply, status))")
    }
    let rawItems = (reply["items"] as? [[String: Any]]) ?? []
    return ListPage(
      items: rawItems.compactMap(skin(from:)),
      total: (reply["total"] as? NSNumber)?.intValue ?? rawItems.count,
      unreviewed: (reply["unreviewed"] as? NSNumber)?.intValue ?? 0,
      reviewed: (reply["reviewed"] as? NSNumber)?.intValue ?? 0,
      limit: (reply["limit"] as? NSNumber)?.intValue ?? limit,
      offset: (reply["offset"] as? NSNumber)?.intValue ?? offset)
  }

  static func detail(
    id: String, endpoint: URL = listEndpoint, session: URLSession = .shared, timeout: TimeInterval = 20
  ) throws -> Skin {
    let url = endpoint.appendingPathComponent(id)
    let (status, data) = try send(url, session: session, timeout: timeout)
    let reply = json(data)
    if !(200..<300).contains(status) || (reply["ok"] as? Bool) != true {
      throw RegistryError.invalid("registry lookup failed for \(id) — \(reason(reply, status))")
    }
    guard let raw = reply["skin"] as? [String: Any], let skin = skin(from: raw) else {
      throw RegistryError.invalid("registry answered no skin for \(id)")
    }
    return skin
  }

  static func packageData(
    id: String, version: String? = nil, endpoint: URL = listEndpoint,
    session: URLSession = .shared, timeout: TimeInterval = 30
  ) throws -> Data {
    var comps = URLComponents(
      url: endpoint.appendingPathComponent(id).appendingPathComponent("package"),
      resolvingAgainstBaseURL: false)!
    if let version, !version.isEmpty { comps.queryItems = [URLQueryItem(name: "version", value: version)] }
    guard let url = comps.url else { throw RegistryError.invalid("bad registry URL") }
    let (status, data) = try send(url, session: session, timeout: timeout)
    if !(200..<300).contains(status) {
      throw RegistryError.invalid("download failed for \(id) — \(reason(json(data), status))")
    }
    return data
  }

  static func download(
    url: URL, session: URLSession = .shared, timeout: TimeInterval = 30
  ) throws -> Data {
    let (status, data) = try send(url, session: session, timeout: timeout)
    if !(200..<300).contains(status) {
      throw RegistryError.invalid("download failed — \(reason(json(data), status))")
    }
    return data
  }

  static func vote(
    id: String, kind: String, stars: Int? = nil, on: Bool = true, voter: String,
    endpoint: URL = listEndpoint, session: URLSession = .shared, timeout: TimeInterval = 20
  ) throws -> VoteSummary {
    var body: [String: Any] = ["kind": kind, "on": on]
    if kind == "star", let stars { body["stars"] = stars }
    let payload = try JSONSerialization.data(withJSONObject: body)
    let url = endpoint.appendingPathComponent(id).appendingPathComponent("vote")
    let (status, data) = try send(
      url, method: "POST", body: payload,
      headers: ["Content-Type": "application/json", "x-skysuit-voter": voter],
      session: session, timeout: timeout)
    let reply = json(data)
    if !(200..<300).contains(status) || (reply["ok"] as? Bool) != true {
      throw RegistryError.invalid("vote failed — \(reason(reply, status))")
    }
    var avg: Double? = nil
    if let n = reply["starAvg"] as? NSNumber { avg = n.doubleValue }
    return VoteSummary(
      likes: (reply["likes"] as? NSNumber)?.intValue ?? 0,
      starCount: (reply["starCount"] as? NSNumber)?.intValue ?? 0,
      starAvg: avg)
  }

  // MARK: - install

  /// Install a `.skysuit` package into `skinsDir/<id>/` (the user's own skins dir). The
  /// package is read through the same gate the server runs; the folder is written to a
  /// temp dir first and swapped in, so a failed install never leaves a half skin behind.
  static func install(packageData: Data, into skinsDir: URL) throws -> Installed {
    let pkg = try SkinPackage.read(packageData)
    let id = pkg.manifest.id
    let fm = FileManager.default
    try fm.createDirectory(at: skinsDir, withIntermediateDirectories: true)
    let target = skinsDir.appendingPathComponent(id, isDirectory: true)
    let temp = skinsDir.appendingPathComponent(".install-\(id)-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    do {
      try pkg.skinJSON.write(to: temp.appendingPathComponent("skin.json"), options: .atomic)
      for (name, bytes) in pkg.files where name != "manifest.json" && name != "skin.json" {
        let clean = try SkinPackage.validateEntryName(name)
        let dest = temp.appendingPathComponent(clean)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: dest, options: .atomic)
      }
      var backup: URL? = nil
      if fm.fileExists(atPath: target.path) {
        let old = skinsDir.appendingPathComponent(".old-\(id)-\(UUID().uuidString)", isDirectory: true)
        try fm.moveItem(at: target, to: old)
        backup = old
      }
      do {
        try fm.moveItem(at: temp, to: target)
      } catch {
        if let backup { try? fm.moveItem(at: backup, to: target) }
        throw error
      }
      if let backup { try? fm.removeItem(at: backup) }
    } catch {
      try? fm.removeItem(at: temp)
      throw error
    }
    return Installed(
      id: id, version: pkg.manifest.version, name: pkg.manifest.name, dir: target)
  }

  static func install(fileURL: URL, into skinsDir: URL) throws -> Installed {
    let data: Data
    do {
      data = try Data(contentsOf: fileURL)
    } catch {
      throw RegistryError.invalid("cannot read \(fileURL.path)")
    }
    return try install(packageData: data, into: skinsDir)
  }

  /// Download a skin's latest package from the registry and install it.
  static func installFromRegistry(
    id: String, version: String? = nil, into skinsDir: URL,
    endpoint: URL = listEndpoint, session: URLSession = .shared, timeout: TimeInterval = 30
  ) throws -> Installed {
    let data = try packageData(
      id: id, version: version, endpoint: endpoint, session: session, timeout: timeout)
    return try install(packageData: data, into: skinsDir)
  }
}
