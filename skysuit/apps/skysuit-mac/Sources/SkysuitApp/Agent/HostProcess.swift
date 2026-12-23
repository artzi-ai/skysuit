import Foundation

/// The in-app agent host: the single-file bundle
/// beside the CLI (`<root>/skysuit/apps/skysuit-cli/dist/host.js`) run with Node
/// while the
/// agent is on — the menu-bar Agent item, or the
/// roster's Activate.
///
/// It watches the live transcript (`<data>/transcript/live.json`) for the
/// utterance the wearer addressed to the agent — the name addresser's `mark.act`,
/// not yet acknowledged — and runs ONE host turn for it: the host writes the
/// status file the bubble paints (`<data>/status.json`), the journal, the memory
/// and the reply, and acknowledges the row in the ring. Address-only (an
/// unmarked utterance is never acted on), one turn at a time; restarted when the
/// config file changes (a new model or API key).
final class HostProcess {
  static func scriptURL(root: URL) -> URL {
    root.appendingPathComponent("skysuit/apps/skysuit-cli/dist/host.js")
  }

  /// The config file the app itself reads (first existing candidate — the user's
  /// `~/.skysuit/config` first for a bundle, `<root>/config` for a checkout), so
  /// the host reads the same `model` and `agent` settings the app shows.
  static func configFile(root: URL) -> URL? {
    for url in SkysuitPaths.configCandidates(root: root) where FileManager.default.fileExists(atPath: url.path) {
      return url
    }
    return nil
  }

  /// The arguments the app runs the host with: the bundle, the root (a bundled
  /// Resources root resolves to ~/.skysuit inside the daemon, like the listener),
  /// the config file the app reads when there is one, and `--quiet`.
  static func arguments(root: URL) -> [String] {
    var args = [scriptURL(root: root).path, "--root", root.path, "--quiet"]
    if let config = configFile(root: root) { args += ["--config", config.path] }
    return args
  }

  /// The config directory the host watches for changes: beside the config file the
  /// app reads, else the user's `~/.skysuit/config` for a bundle and `<root>/config`
  /// for a source checkout.
  static func configDir(root: URL) -> URL {
    if let file = configFile(root: root) { return file.deletingLastPathComponent() }
    if SkysuitPaths.isBundledRoot(root) { return SkysuitPaths.userConfigURL().deletingLastPathComponent() }
    return root.appendingPathComponent("config")
  }

  private let log: (String) -> Void
  private var child: AudioCLIProcess?
  private var root: URL?
  private var configWatcher: FSWatcher?
  /// the agent is on — the host is wanted (a child may be starting or restarting)
  private var wanted = false
  private var pendingRestart = false
  private var stopping = false

  init(log: @escaping (String) -> Void = { _ in }) { self.log = log }

  var isRunning: Bool { child != nil }

  func start(root: URL) {
    self.root = root
    wanted = true
    stopping = false
    startConfigWatch(root: root)
    launch()
  }

  func stop() {
    wanted = false
    pendingRestart = false
    stopping = true
    child?.terminate()
    child = nil
  }

  private func startConfigWatch(root: URL) {
    configWatcher?.stop()
    let dir = HostProcess.configDir(root: root)
    // the dir may not exist yet on a fresh install — create it so the watch has a path to hold
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    configWatcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.configChanged() }
  }

  private func configChanged() {
    guard wanted, child != nil else { return }
    pendingRestart = true
    child?.terminate()
  }

  private func launch() {
    guard let root, wanted, child == nil else { return }
    pendingRestart = false
    stopping = false
    child = AudioCLIProcess.start(
      root: root,
      script: HostProcess.scriptURL(root: root),
      arguments: HostProcess.arguments(root: root),
      onLine: { [weak self] line in self?.log("host: \(line)") },
      onExit: { [weak self] code, err in
        guard let self else { return }
        self.child = nil
        if self.pendingRestart, self.wanted {
          self.log("host: config changed — restarting the agent host")
          self.launch()
          return
        }
        if self.stopping || !self.wanted { return }
        self.wanted = false
        let tail = err.trimmingCharacters(in: .whitespacesAndNewlines)
        self.log("host: exited \(code)\(tail.isEmpty ? "" : " — \(tail)")")
      }
    )
  }
}
