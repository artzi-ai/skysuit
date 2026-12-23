import Foundation

/// The in-app listener (`skysuit-listen`): the single-file bundle beside the CLI
/// (`<root>/skysuit/apps/skysuit-cli/dist/listen.js`) run with Node while the suit is unmuted. It reads the app's audio spool (`<data>/audio/spool`), transcribes each
/// utterance with `audio.asr` (the bundled whisper-cli rides the PATH the process gets from
/// `AudioModelsCLI.environment`) and writes the dated transcript + the live feed the bubble
/// paints. Started/stopped with the capture (mute), and restarted when the config file changes
/// (e.g. audio models installed → `audio.asr` rewritten).
final class ListenerProcess {
  static func scriptURL(root: URL) -> URL {
    root.appendingPathComponent("skysuit/apps/skysuit-cli/dist/listen.js")
  }

  /// The config file the app itself reads (first existing candidate — the user's
  /// `~/.skysuit/config` first for a bundle, `<root>/config` for a checkout), so the listener
  /// hears the same `audio.asr` the app shows. nil when none exists (the listener falls back
  /// to the preset).
  static func configFile(root: URL) -> URL? {
    for url in SkysuitPaths.configCandidates(root: root) where FileManager.default.fileExists(atPath: url.path) {
      return url
    }
    return nil
  }

  /// The arguments the app runs the listener with: the bundle, the root (a bundled Resources
  /// root resolves to ~/.skysuit inside the listener, like the audio CLI), the config file the
  /// app reads when there is one, and `--quiet` (startup + errors only — the words land in
  /// live.json, not stdout).
  static func arguments(root: URL) -> [String] {
    var args = [scriptURL(root: root).path, "--root", root.path, "--quiet"]
    if let config = configFile(root: root) { args += ["--config", config.path] }
    return args
  }

  /// What a stderr line from the listener becomes in the app log: the listener's own error lines
  /// already start with `listen:` (`listen: error in asr (mic): …`), so they are logged as-is and
  /// anything else (a Node warning, a crash trace) gets the same prefix stdout lines have.
  static func stderrLogLine(_ line: String) -> String {
    line.hasPrefix("listen:") ? line : "listen: \(line)"
  }

  /// The config directory the listener reads from: beside the config file the app reads, else
  /// the user's `~/.skysuit/config` for a bundle and `<root>/config` for a source checkout.
  static func configDir(root: URL) -> URL {
    if let file = configFile(root: root) { return file.deletingLastPathComponent() }
    if SkysuitPaths.isBundledRoot(root) { return SkysuitPaths.userConfigURL().deletingLastPathComponent() }
    return root.appendingPathComponent("config")
  }

  private let log: (String) -> Void
  private var child: AudioCLIProcess?
  private var root: URL?
  private var configWatcher: FSWatcher?
  /// the suit is unmuted — the listener is wanted (a child may be starting or restarting)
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
    let dir = ListenerProcess.configDir(root: root)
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
      script: ListenerProcess.scriptURL(root: root),
      arguments: ListenerProcess.arguments(root: root),
      onLine: { [weak self] line in self?.log("listen: \(line)") },
      onErrLine: { [weak self] line in self?.log(ListenerProcess.stderrLogLine(line)) },
      onExit: { [weak self] code, err in
        guard let self else { return }
        self.child = nil
        if self.pendingRestart, self.wanted {
          self.log("listen: config changed — restarting the listener")
          self.launch()
          return
        }
        if self.stopping || !self.wanted { return }
        self.wanted = false
        let tail = err.trimmingCharacters(in: .whitespacesAndNewlines)
        self.log("listen: exited \(code)\(tail.isEmpty ? "" : " — \(tail)")")
      }
    )
  }
}
