import Foundation

/// One Node.js runtime found on this Mac.
struct NodeCandidate: Equatable {
  /// The binary the app would run (`/…/bin/node`).
  let path: String
  /// Where the path came from: SKYSUIT_NODE · bundle · PATH · homebrew · nvm · fnm · asdf · volta…
  let source: String
  /// The line `node -v` printed (e.g. "v22.23.2"), nil when the binary would not run.
  let version: String?
  /// `version` parsed, nil when it could not be parsed.
  let parsed: NodeVersion?

  /// Node 22.13+ — the floor the host, listener and audio CLI need.
  var works: Bool { parsed.map { $0 >= NodeDetection.minimum } ?? false }

  /// "v22.23.2 · /…/bin/node (nvm)" — one line for a dialog or the log.
  var summary: String {
    "\(version ?? "not runnable") · \(path) (\(source))"
  }
}

/// A semantic Node.js version (`node -v` prints "v22.23.2").
struct NodeVersion: Comparable, Equatable, CustomStringConvertible {
  let major: Int
  let minor: Int
  let patch: Int

  var description: String { "\(major).\(minor).\(patch)" }

  static func < (a: NodeVersion, b: NodeVersion) -> Bool {
    (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
  }

  /// Parse the output of `node -v`: "v22.23.2", "22.13", "v22.13.0-nightly…".
  static func parse(_ raw: String) -> NodeVersion? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
    let parts = s.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
    func lead(_ p: Substring) -> Int? {
      let digits = p.prefix(while: { $0.isNumber })
      return digits.isEmpty ? nil : Int(digits)
    }
    guard parts.count >= 2, let major = lead(parts[0]), let minor = lead(parts[1]) else { return nil }
    let patch = parts.count >= 3 ? (lead(parts[2]) ?? 0) : 0
    return NodeVersion(major: major, minor: minor, patch: patch)
  }
}

/// Node.js discovery for the app's first startup. The DMG does not bundle
/// Node — the app runs its host, listener and audio CLI on one the Mac already
/// has. A Finder-launched app sees only `/usr/bin:/bin`, so a node a terminal uses (nvm,
/// fnm, asdf, volta, Homebrew) is invisible unless it is looked for where those live.
enum NodeDetection {
  /// Node 22.13+ (NODE FLOOR): the host bundle imports WebSocket from `node:http` (22.4+)
  /// and the agent store needs `node:sqlite` (22.13+).
  static let minimum = NodeVersion(major: 22, minor: 13, patch: 0)

  /// One directory a node binary may live in, and what put it on the search list.
  struct SearchPath: Equatable {
    let dir: String
    let source: String
  }

  /// The fixed directories a node may live in besides PATH and the user's version managers.
  static let standardPaths: [SearchPath] = [
    SearchPath(dir: "/opt/homebrew/bin", source: "homebrew"),
    SearchPath(dir: "/usr/local/bin", source: "usr/local"),
    SearchPath(dir: "/usr/bin", source: "system"),
  ]

  /// Every directory a node binary may live in, in probe order, deduped by path.
  static func searchPaths(
    env: [String: String], root: URL?, home: URL,
    standardPaths: [SearchPath] = NodeDetection.standardPaths
  ) -> [SearchPath] {
    var out: [SearchPath] = []
    var seen = Set<String>()
    func add(_ dir: String, _ source: String) {
      let trimmed = dir.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      let key = URL(fileURLWithPath: trimmed).standardizedFileURL.path
      guard !seen.contains(key) else { return }
      seen.insert(key)
      out.append(SearchPath(dir: trimmed, source: source))
    }
    if let root { add(root.appendingPathComponent("bin").path, "bundle") }
    if let path = env["PATH"] {
      for d in path.split(separator: ":") { add(String(d), "PATH") }
    }
    for p in standardPaths { add(p.dir, p.source) }
    add(home.appendingPathComponent(".volta/bin").path, "volta")
    add(home.appendingPathComponent(".local/bin").path, "local")
    for p in versionManagerDirs(home: home) { add(p.dir, p.source) }
    return out
  }

  /// The version-manager trees under the user's home (not on a Finder-launched app's PATH):
  /// nvm · fnm · asdf · mise · nodenv · and Homebrew's keg-only node@NN formulae. Newest first.
  static func versionManagerDirs(home: URL) -> [SearchPath] {
    var out: [SearchPath] = []
    let fm = FileManager.default
    func children(_ dir: URL) -> [String] {
      (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
    }
    func byVersionDesc(_ names: [String]) -> [String] {
      names.sorted { a, b in
        let va = NodeVersion.parse(a)
        let vb = NodeVersion.parse(b)
        if let va, let vb, va != vb { return va > vb }
        return a > b
      }
    }
    // nvm: ~/.nvm/versions/node/v22.23.2/bin/node
    let nvm = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
    for v in byVersionDesc(children(nvm)) {
      out.append(SearchPath(dir: nvm.appendingPathComponent(v).appendingPathComponent("bin").path, source: "nvm"))
    }
    // fnm: ~/.fnm/node-versions/v22.23.2/installation/bin/node (older builds use XDG)
    for root in [
      home.appendingPathComponent(".fnm/node-versions", isDirectory: true),
      home.appendingPathComponent(".local/share/fnm/node-versions", isDirectory: true),
    ] {
      for v in byVersionDesc(children(root)) {
        out.append(
          SearchPath(
            dir: root.appendingPathComponent(v).appendingPathComponent("installation").appendingPathComponent("bin").path,
            source: "fnm"))
      }
    }
    // asdf: ~/.asdf/installs/nodejs/22.23.2/bin/node
    let asdf = home.appendingPathComponent(".asdf/installs/nodejs", isDirectory: true)
    for v in byVersionDesc(children(asdf)) {
      out.append(SearchPath(dir: asdf.appendingPathComponent(v).appendingPathComponent("bin").path, source: "asdf"))
    }
    // mise: ~/.local/share/mise/installs/node/22.23.2/bin/node (+ its shims dir)
    let mise = home.appendingPathComponent(".local/share/mise/installs/node", isDirectory: true)
    for v in byVersionDesc(children(mise)) {
      out.append(SearchPath(dir: mise.appendingPathComponent(v).appendingPathComponent("bin").path, source: "mise"))
    }
    out.append(
      SearchPath(dir: home.appendingPathComponent(".local/share/mise/shims").path, source: "mise"))
    // nodenv: ~/.nodenv/versions/22.23.2/bin/node
    let nodenv = home.appendingPathComponent(".nodenv/versions", isDirectory: true)
    for v in byVersionDesc(children(nodenv)) {
      out.append(
        SearchPath(dir: nodenv.appendingPathComponent(v).appendingPathComponent("bin").path, source: "nodenv"))
    }
    // Homebrew keg-only: /opt/homebrew/opt/node@22/bin/node · /usr/local/opt/node@22/bin/node
    for prefix in ["/opt/homebrew/opt", "/usr/local/opt"] {
      let opt = URL(fileURLWithPath: prefix, isDirectory: true)
      for name in byVersionDesc(children(opt)) where name.hasPrefix("node@") {
        out.append(SearchPath(dir: opt.appendingPathComponent(name).appendingPathComponent("bin").path, source: "homebrew"))
      }
    }
    return out
  }

  /// Every node binary this Mac has: SKYSUIT_NODE, the bundle, then one per searched dir —
  /// deduped by real path so a symlink chain is never counted twice.
  static func candidates(
    env: [String: String] = ProcessInfo.processInfo.environment,
    root: URL? = nil,
    home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
    standardPaths: [SearchPath] = NodeDetection.standardPaths,
    versionOf: (String) -> String? = { NodeDetection.version(of: $0) }
  ) -> [NodeCandidate] {
    var found: [NodeCandidate] = []
    var seen = Set<String>()
    func probe(_ path: String, _ source: String) {
      guard FileManager.default.isExecutableFile(atPath: path) else { return }
      let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
      guard !seen.contains(real) else { return }
      seen.insert(real)
      let raw = versionOf(path)
      found.append(
        NodeCandidate(
          path: path, source: source, version: raw,
          parsed: raw.flatMap(NodeVersion.parse)))
    }
    if let v = env["SKYSUIT_NODE"], !v.isEmpty { probe(v, "SKYSUIT_NODE") }
    for s in searchPaths(env: env, root: root, home: home, standardPaths: standardPaths) {
      probe((s.dir as NSString).appendingPathComponent("node"), s.source)
    }
    return found
  }

  /// What the first-startup detection should do with what it found:
  /// one node and it works ⇒ use it as usual; several nodes and at least one is new enough ⇒
  /// confirm with the user which one to use; none new enough ⇒ say so.
  enum Decision: Equatable {
    case use(NodeCandidate)
    case confirm([NodeCandidate])
    case none([NodeCandidate])
  }

  static func decide(_ found: [NodeCandidate]) -> Decision {
    let working = found.filter(\.works)
    if found.count == 1, let only = working.first { return .use(only) }
    if !working.isEmpty {
      // newest first — the dialog lists the newest runtime at the top
      let sorted = working.sorted { a, b in
        let va = a.parsed ?? NodeVersion(major: 0, minor: 0, patch: 0)
        let vb = b.parsed ?? NodeVersion(major: 0, minor: 0, patch: 0)
        if va != vb { return va > vb }
        return a.path < b.path
      }
      return .confirm(sorted)
    }
    return .none(found)
  }

  /// Run `<node> -v` and return the trimmed version line; nil when it cannot run, exits
  /// non-zero, or does not answer inside `timeout` seconds.
  static func version(of path: String, timeout: TimeInterval = 3) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = ["-v"]
    p.standardInput = FileHandle.nullDevice
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    let sem = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in sem.signal() }
    do { try p.run() } catch { return nil }
    if sem.wait(timeout: .now() + timeout) == .timedOut {
      p.terminate()
      return nil
    }
    guard p.terminationStatus == 0 else { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? nil : text
  }
}

/// The Node.js runtime settled on at first startup: `<data>/node.json`.
enum NodeChoiceStore {
  static let fileName = "node.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  /// The saved node path, nil when nothing was chosen yet.
  static func read(in dir: URL) -> String? {
    guard let data = try? Data(contentsOf: path(in: dir)),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let node = obj["path"] as? String, !node.isEmpty
    else { return nil }
    return node
  }

  @discardableResult
  static func write(
    path nodePath: String, version: String?, source: String, in dir: URL, at date: Date = Date()
  ) -> Bool {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var body: [String: Any] = [
      "path": nodePath,
      "source": source,
      "at": ISO8601DateFormatter().string(from: date),
      "app": BuildInfo.display(),
    ]
    if let version { body["node"] = version }
    guard
      let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
    else { return false }
    return (try? data.write(to: path(in: dir), options: .atomic)) != nil
  }

  static func clear(in dir: URL) {
    try? FileManager.default.removeItem(at: path(in: dir))
  }
}

/// `skysuit --nodes`: what the first-startup detection finds on this Mac (and what it would do).
enum NodeCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.dropFirst().first == "--nodes" else { return nil }
    let root = SkysuitPaths.root()
    let dir = SkysuitPaths.dataDir(root: root)
    let found = NodeDetection.candidates(root: root)
    let decision: String
    switch NodeDetection.decide(found) {
    case .use(let node): decision = "use \(node.path)"
    case .confirm(let working): decision = "confirm \(working.count) working — ask the user"
    case .none: decision = "none — no Node 22.13+"
    }
    let out: [String: Any] = [
      "minimum": NodeDetection.minimum.description,
      "saved": NodeChoiceStore.read(in: dir) ?? NSNull(),
      "file": NodeChoiceStore.path(in: dir).path,
      "decision": decision,
      "nodes": found.map { n in
        [
          "path": n.path, "source": n.source, "version": n.version ?? NSNull(), "works": n.works,
        ] as [String: Any]
      },
    ]
    if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
      let s = String(data: data, encoding: .utf8)
    {
      print(s)
    } else {
      print("{}")
    }
    return 0
  }
}
