import Foundation
import CoreServices

enum SkysuitPaths {
  static func root() -> URL {
    if let env = ProcessInfo.processInfo.environment["SKYSUIT_ROOT"], !env.isEmpty {
      return URL(fileURLWithPath: env, isDirectory: true)
    }
    var url = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
      .resolvingSymlinksInPath()
      .deletingLastPathComponent()
    for _ in 0..<8 {
      if FileManager.default.fileExists(atPath: url.appendingPathComponent("skysuit/packages").path) { return url }
      let parent = url.deletingLastPathComponent()
      if parent.path == url.path { break }
      url = parent
    }
    if let res = Bundle.main.resourceURL,
       FileManager.default.fileExists(atPath: res.appendingPathComponent("skysuit/packages").path) {
      return res
    }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
  }

  static func isBundledRoot(_ root: URL) -> Bool {
    guard let res = Bundle.main.resourceURL?.standardizedFileURL else { return false }
    return root.standardizedFileURL.path == res.path
  }

  /// The user's private Skysuit home — `~/.skysuit` (env SKYSUIT_HOME overrides):
  /// `config/skysuit.config.json`, `skins/`, `plugins/`, `data/`.
  static func userHome() -> URL {
    if let env = ProcessInfo.processInfo.environment["SKYSUIT_HOME"], !env.isEmpty {
      return URL(fileURLWithPath: env, isDirectory: true)
    }
    return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .appendingPathComponent(".skysuit", isDirectory: true)
  }

  static func userConfigURL() -> URL {
    userHome().appendingPathComponent("config/skysuit.config.json")
  }

  static func userSkinsDir() -> URL {
    userHome().appendingPathComponent("skins", isDirectory: true)
  }

  static func configCandidates(root: URL) -> [URL] {
    var out: [URL] = []
    if isBundledRoot(root) { out.append(userConfigURL()) }
    out.append(root.appendingPathComponent("config/skysuit.config.json"))
    if !isBundledRoot(root) { out.append(userConfigURL()) }
    out.append(root.appendingPathComponent("config/skysuit.config.example.json"))
    return out
  }

  static func dataDir(root: URL) -> URL {
    let cfg = SkinController.readConfig(root: root)
    return dataDir(root: root, configDataDir: cfg.dataDir)
  }

  static func dataDir(root: URL, configDataDir: String) -> URL {
    if configDataDir.hasPrefix("/") { return URL(fileURLWithPath: configDataDir, isDirectory: true) }
    var base = root
    if isBundledRoot(root) {
      base = userHome()
    }
    return base.appendingPathComponent(configDataDir, isDirectory: true).standardizedFileURL
  }
}

/// One TTS pronunciation alias: a written word spoken as another (config identity.pronunciations).
struct PronunciationAlias: Equatable {
  var written: String
  var spoken: String
}

struct AppConfig: Equatable {
  var skin: String = "default"
  var skinsDir: String = "./skins"
  var dataDir: String = "./data"
  var memoryFile: String? = nil
  /// The agent's display name (config identity.name, default "Skysuit").
  var agentName: String = "Skysuit"
  /// The agent's own skin id (config identity.agentSkin, default "default").
  var agentSkin: String = "default"
  /// TTS pronunciation aliases (config identity.pronunciations, default none).
  var pronunciations: [PronunciationAlias] = []

  func summary() -> String {
    "skin \(skin) · skins \(skinsDir) · data \(dataDir) · memory \(memoryFile ?? "(data dir)")"
  }
}

final class SkinController {
  let root: URL
  private let log: (String) -> Void
  private(set) var pool: [String: SkinManifest] = [:]
  private(set) var activeIds: [String] = []
  private(set) var resolved: SkinManifest?
  private(set) var config: AppConfig = AppConfig()
  private var lastConfigSkin: String?
  private var watcher: FSWatcher?
  var onChange: ((SkinManifest?) -> Void)?
  var onConfigChange: ((AppConfig, AppConfig) -> Void)?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
  }

  private var skinsDir: URL { root.appendingPathComponent(config.skinsDir) }
  private var examplesDir: URL { root.appendingPathComponent("skysuit/packages/skins/examples") }
  private var configDir: URL { root.appendingPathComponent("config") }

  static func configFilePath(root: URL) -> URL? {
    for rel in ["config/skysuit.config.json", "config/skysuit.config.example.json"] {
      let url = root.appendingPathComponent(rel)
      if FileManager.default.fileExists(atPath: url.path) { return url }
    }
    return nil
  }

  static func readConfig(root: URL) -> AppConfig {
    var cfg = AppConfig()
    for url in SkysuitPaths.configCandidates(root: root) {
      guard let data = try? Data(contentsOf: url),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
      if let identity = obj["identity"] as? [String: Any] {
        if let skin = identity["skin"] as? String, !skin.isEmpty { cfg.skin = skin }
        if let name = identity["name"] as? String, !name.isEmpty { cfg.agentName = name }
        if let agentSkin = identity["agentSkin"] as? String, !agentSkin.isEmpty { cfg.agentSkin = agentSkin }
        if let list = identity["pronunciations"] as? [[String: Any]] {
          cfg.pronunciations = list.compactMap { a in
            guard let w = a["written"] as? String, !w.isEmpty,
              let s = a["spoken"] as? String, !s.isEmpty else { return nil }
            return PronunciationAlias(written: w, spoken: s)
          }
        }
      }
      if let dirs = obj["directories"] as? [String: Any] {
        if let skins = dirs["skins"] as? String, !skins.isEmpty { cfg.skinsDir = skins }
        if let data = dirs["data"] as? String, !data.isEmpty { cfg.dataDir = data }
      }
      if let memory = obj["memory"] as? [String: Any], let file = memory["file"] as? String, !file.isEmpty {
        cfg.memoryFile = file
      }
      break
    }
    return cfg
  }

  private func loadPool() -> [String: SkinManifest] {
    var out: [String: SkinManifest] = [:]
    for (id, skin) in Skins.loadDir(examplesDir, log: log) { out[id] = skin }
    for (id, skin) in Skins.loadDir(skinsDir, log: log) { out[id] = skin }
    // the user's own skins (~/.skysuit/skins) load last, so they can add or override
    for (id, skin) in Skins.loadDir(SkysuitPaths.userSkinsDir(), log: log) { out[id] = skin }
    return out
  }

  private func emit(_ skin: SkinManifest?) {
    resolved = skin
    let callback = onChange
    if Thread.isMainThread { callback?(skin) } else { DispatchQueue.main.async { callback?(skin) } }
  }

  var pickFileURL: URL {
    return SkysuitPaths.dataDir(root: root, configDataDir: config.dataDir)
      .appendingPathComponent("skin-pick.json", isDirectory: false).standardizedFileURL
  }

  static func readPick(_ url: URL) -> String? {
    guard let data = try? Data(contentsOf: url),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let skin = obj["skin"] as? String, !skin.isEmpty else { return nil }
    return skin
  }

  private func writePick(_ ids: [String]) {
    let skin = ids.joined(separator: "+")
    guard !skin.isEmpty else { return }
    let url = pickFileURL
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let data = (try? JSONSerialization.data(withJSONObject: ["skin": skin], options: [.sortedKeys])) ?? Data()
    try? data.write(to: url, options: .atomic)
  }

  func reload(initial: Bool = false) {
    let previous = config
    let cfg = SkinController.readConfig(root: root)
    config = cfg
    pool = loadPool()
    if initial {
      activeIds = Skins.parseMix(cfg.skin)
      if let pick = SkinController.readPick(pickFileURL) {
        activeIds = Skins.parseMix(pick)
      }
    } else if cfg.skin != lastConfigSkin {
      activeIds = Skins.parseMix(cfg.skin)
      writePick(activeIds)
    }
    lastConfigSkin = cfg.skin
    if initial {
      let file = SkinController.configFilePath(root: root)?.path ?? "(none — example defaults)"
      log("config: \(file) — \(cfg.summary())")
    } else if cfg != previous {
      log("config: reloaded (no rebuild) — \(cfg.summary())")
      let callback = onConfigChange
      if Thread.isMainThread { callback?(previous, cfg) } else { DispatchQueue.main.async { callback?(previous, cfg) } }
    }
    emit(Skins.resolve(activeIds, pool: pool, log: log))
  }

  func activate(_ ids: [String]) {
    activeIds = ids
    writePick(ids)
    emit(Skins.resolve(ids, pool: pool, log: log))
  }

  @discardableResult
  func reloadNow() -> Bool {
    let before = config
    reload()
    return config != before
  }

  func startWatching() {
    let paths = [skinsDir.path, examplesDir.path, configDir.path, SkysuitPaths.userSkinsDir().path].filter { FileManager.default.fileExists(atPath: $0) }
    guard !paths.isEmpty else { return }
    watcher = FSWatcher(paths: paths) { [weak self] in
      self?.reload()
    }
  }

  func stopWatching() {
    watcher?.stop()
    watcher = nil
  }
}

final class FSWatcher {
  private var stream: FSEventStreamRef?
  private let onChange: () -> Void
  private var pending: DispatchWorkItem?
  private let queue = DispatchQueue(label: "app.skysuit.mac.fswatch")
  private let debounce: TimeInterval

  init(paths: [String], debounce: TimeInterval = 0.2, ignoreSelf: Bool = true, onChange: @escaping () -> Void) {
    self.onChange = onChange
    self.debounce = debounce
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil,
      release: nil,
      copyDescription: nil
    )
    let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
      guard let info = info else { return }
      Unmanaged<FSWatcher>.fromOpaque(info).takeUnretainedValue().fire()
    }
    var flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
    if ignoreSelf { flags |= UInt32(kFSEventStreamCreateFlagIgnoreSelf) }
    guard let stream = FSEventStreamCreate(
      kCFAllocatorDefault,
      callback,
      &context,
      paths as CFArray,
      FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
      0.1,
      flags
    ) else { return }
    self.stream = stream
    FSEventStreamSetDispatchQueue(stream, queue)
    FSEventStreamStart(stream)
  }

  private func fire() {
    pending?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.onChange() }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
  }

  func stop() {
    pending?.cancel()
    pending = nil
    if let stream = stream {
      FSEventStreamStop(stream)
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
    }
    stream = nil
  }
}

enum SkinCLI {
  static func run(_ args: [String]) -> Int32? {
    var listOnly = false
    var wanted: String?
    var i = 0
    while i < args.count {
      let a = args[i]
      if a == "--skins" { listOnly = true }
      else if a == "--skin" {
        if i + 1 < args.count, !args[i + 1].hasPrefix("--") { wanted = args[i + 1]; i += 1 } else { wanted = "" }
      } else if a.hasPrefix("--skin=") {
        wanted = String(a.dropFirst("--skin=".count))
      }
      i += 1
    }
    guard listOnly || wanted != nil else { return nil }

    let root = SkysuitPaths.root()
    let cfg = SkinController.readConfig(root: root)
    var pool: [String: SkinManifest] = [:]
    for (id, skin) in Skins.loadDir(root.appendingPathComponent("skysuit/packages/skins/examples")) { pool[id] = skin }
    for (id, skin) in Skins.loadDir(root.appendingPathComponent(cfg.skinsDir)) { pool[id] = skin }

    if listOnly {
      print("available: \(pool.keys.sorted().joined(separator: ", "))")
      let active = Skins.resolve(Skins.parseMix(cfg.skin), pool: pool)
      print("active: \(active?.id ?? "(none)")")
      return 0
    }

    let expr = (wanted?.isEmpty ?? true) ? cfg.skin : wanted!
    guard let skin = Skins.resolve(Skins.parseMix(expr), pool: pool, log: { FileHandle.standardError.write("\($0)\n".data(using: .utf8)!) }) else {
      print("no skins installed under \(root.path)")
      return 1
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(skin), let text = String(data: data, encoding: .utf8) {
      print(text)
    }
    return 0
  }
}
