import AppKit

struct AudioModelRow: Decodable, Equatable {
  let id: String
  let kind: String
  let label: String
  let engine: String
  let state: String
  let bytes: Double
  let totalBytes: Double
  let missing: [String]
  let isDefault: Bool

  enum CodingKeys: String, CodingKey {
    case id, kind, label, engine, state, bytes, totalBytes, missing
    case isDefault = "default"
  }

  var isInstalled: Bool { state == "installed" }
  var isPartial: Bool { state == "partial" }

  var stateLabel: String {
    switch state {
    case "installed": return "Installed"
    case "partial": return "Partial"
    default: return "Not installed"
    }
  }

  var symbolName: String {
    switch state {
    case "installed": return "checkmark.circle.fill"
    case "partial": return "circle.lefthalf.filled"
    default: return "circle"
    }
  }
}

struct AudioEngineRow: Decodable, Equatable {
  let whisperCli: String?
  let piper: String?
}

struct AudioModelsStatus: Decodable, Equatable {
  let modelsDir: String
  let configPath: String
  let models: [AudioModelRow]
  let engines: AudioEngineRow?

  static func parse(_ text: String) -> AudioModelsStatus? {
    guard let data = text.data(using: .utf8) else { return nil }
    return try? JSONDecoder().decode(AudioModelsStatus.self, from: data)
  }
}

struct AudioInstallEvent: Equatable {
  enum Kind: String {
    case modelStart = "model-start"
    case fileStart = "file-start"
    case fileProgress = "file-progress"
    case fileSkip = "file-skip"
    case fileDone = "file-done"
    case modelDone = "model-done"
    case modelError = "model-error"
    case done
  }

  let kind: Kind
  let model: String?
  let file: String?
  let bytes: Double?
  let totalBytes: Double?
  let percent: Double?
  let error: String?
  let installed: [String]
  let configPath: String?
  let configChanged: Bool?

  static func parse(_ text: String) -> AudioInstallEvent? {
    guard let data = text.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let name = obj["event"] as? String, let kind = Kind(rawValue: name)
    else { return nil }
    return AudioInstallEvent(
      kind: kind,
      model: obj["model"] as? String,
      file: obj["file"] as? String,
      bytes: (obj["bytes"] as? NSNumber)?.doubleValue,
      totalBytes: (obj["totalBytes"] as? NSNumber)?.doubleValue,
      percent: (obj["percent"] as? NSNumber)?.doubleValue,
      error: obj["error"] as? String,
      installed: obj["installed"] as? [String] ?? [],
      configPath: obj["configPath"] as? String,
      configChanged: obj["configChanged"] as? Bool)
  }
}

enum AudioModelsCLI {
  static let searchDirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]

  static func cliURL(root: URL) -> URL {
    root.appendingPathComponent("skysuit/apps/skysuit-cli/dist/cli.js")
  }

  /// A node runtime inside the app bundle (`Contents/Resources/bin/node`), when there is one:
  /// the DMG does NOT bundle Node by default;
  /// build-app.sh copies one in only with SKYSUIT_BUNDLE_NODE=1/<path>.
  static func bundledNode(root: URL) -> String? {
    let candidate = root.appendingPathComponent("bin/node").path
    return FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil
  }

  /// The bundle's engine-binaries directory (`Contents/Resources/bin`: node, whisper-cli,
  /// piper) when the build put one there — build-app.sh copies the engines in so a fresh Mac
  /// needs no Homebrew or pip.
  static func bundledBin(root: URL) -> String? {
    var isDir: ObjCBool = false
    let candidate = root.appendingPathComponent("bin").path
    guard FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir), isDir.boolValue else {
      return nil
    }
    return candidate
  }

  static func nodeExecutable(
    env: [String: String] = ProcessInfo.processInfo.environment, root: URL? = nil
  ) -> String? {
    if let v = env["SKYSUIT_NODE"], !v.isEmpty, FileManager.default.isExecutableFile(atPath: v) {
      return v
    }
    // the node detected/chosen at first startup wins over a
    // fresh guess — the user confirmed it, or it was the only one on the Mac
    if let root, let saved = NodeChoiceStore.read(in: SkysuitPaths.dataDir(root: root)),
      FileManager.default.isExecutableFile(atPath: saved)
    {
      return saved
    }
    // a bundled app prefers its own Node over whatever happens to be on PATH
    if let root, let bundled = bundledNode(root: root) { return bundled }
    var dirs: [String] = []
    if let path = env["PATH"] { dirs += path.split(separator: ":").map(String.init) }
    dirs += searchDirs
    for d in dirs {
      let candidate = d + "/node"
      if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
    }
    return nil
  }

  static func arguments(
    _ subcommand: String, ids: [String] = [], force: Bool = false, root: URL
  ) -> [String] {
    var args = [cliURL(root: root).path, "audio", subcommand]
    args += ids
    if force { args.append("--force") }
    args += ["--json", "--root", root.path]
    return args
  }

  static func environment(
    adding dirs: [String] = searchDirs,
    base: [String: String] = ProcessInfo.processInfo.environment,
    root: URL? = nil
  ) -> [String: String] {
    var env = base
    var wanted: [String] = []
    // a bundled app puts its own engines (whisper-cli, piper) ahead of anything installed
    if let root, let bundled = bundledBin(root: root) { wanted.append(bundled) }
    wanted += dirs
    let path = env["PATH"] ?? "/usr/bin:/bin"
    let have = Set(path.split(separator: ":").map(String.init))
    var seen = have
    var extra: [String] = []
    for d in wanted where !seen.contains(d) {
      seen.insert(d)
      extra.append(d)
    }
    if !extra.isEmpty { env["PATH"] = (extra + [path]).joined(separator: ":") }
    return env
  }

  static func formatBytes(_ n: Double) -> String {
    if n >= 1e9 { return String(format: "%.2f GB", n / 1e9) }
    if n >= 1e6 { return String(format: "%.1f MB", n / 1e6) }
    if n >= 1e3 { return String(format: "%.0f kB", n / 1e3) }
    return "\(Int(n)) B"
  }
}

final class AudioCLIProcess {
  let process = Process()
  private let stdout = Pipe()
  private let stderr = Pipe()
  private let queue = DispatchQueue(label: "skysuit.audio.cli")
  private var outBuf = ""
  private var errBuf = ""
  private var errLineBuf = ""
  private var lineHandler: ((String) -> Void)?
  private var errLineHandler: ((String) -> Void)?
  private var exitHandler: ((Int32, String) -> Void)?
  private var finished = false

  static func start(
    root: URL,
    script: URL? = nil,
    arguments: [String],
    onLine: @escaping (String) -> Void,
    onErrLine: ((String) -> Void)? = nil,
    onExit: @escaping (Int32, String) -> Void
  ) -> AudioCLIProcess? {
    guard let node = AudioModelsCLI.nodeExecutable(root: root) else {
      let message = "node was not found — install Node 22.13+ or set SKYSUIT_NODE"
      DispatchQueue.main.async { onExit(127, message) }
      return nil
    }
    let cli = script ?? AudioModelsCLI.cliURL(root: root)
    guard FileManager.default.fileExists(atPath: cli.path) else {
      let message = script == nil
        ? "skysuit-cli dist is missing at \(cli.path) — run `yarn workspace @skysuit/cli build`"
        : "\(cli.lastPathComponent) is missing at \(cli.path) — run `yarn workspace @skysuit/cli build`"
      DispatchQueue.main.async { onExit(127, message) }
      return nil
    }
    let run = AudioCLIProcess()
    run.lineHandler = onLine
    run.errLineHandler = onErrLine
    run.exitHandler = onExit
    let p = run.process
    p.executableURL = URL(fileURLWithPath: node)
    p.arguments = arguments
    p.environment = AudioModelsCLI.environment(root: root)
    p.standardOutput = run.stdout
    p.standardError = run.stderr
    p.standardInput = FileHandle.nullDevice
    run.stdout.fileHandleForReading.readabilityHandler = { [weak run] h in run?.drain(h, isErr: false) }
    run.stderr.fileHandleForReading.readabilityHandler = { [weak run] h in run?.drain(h, isErr: true) }
    p.terminationHandler = { [weak run] proc in run?.finish(proc.terminationStatus) }
    do { try p.run() } catch {
      let message = "could not start node: \(error.localizedDescription)"
      DispatchQueue.main.async { onExit(-1, message) }
      return nil
    }
    return run
  }

  private func drain(_ h: FileHandle, isErr: Bool) {
    let data = h.availableData
    if data.isEmpty {
      h.readabilityHandler = nil
      return
    }
    guard let text = String(data: data, encoding: .utf8) else { return }
    queue.sync {
      if isErr {
        errBuf += text
        errLineBuf += text
        emitErrLines()
      } else {
        outBuf += text
        emitLines()
      }
    }
  }

  private func emitLines() {
    while let i = outBuf.firstIndex(of: "\n") {
      let line = String(outBuf[..<i])
      outBuf = String(outBuf[outBuf.index(after: i)...])
      if !line.isEmpty, let h = lineHandler { DispatchQueue.main.async { h(line) } }
    }
  }

  /// stderr lines reach `onErrLine` LIVE (a long-running child — the listener — otherwise hides
  /// its own errors until it exits: an ASR failure printed only to stderr was silent in the app log)
  private func emitErrLines() {
    while let i = errLineBuf.firstIndex(of: "\n") {
      let line = String(errLineBuf[..<i])
      errLineBuf = String(errLineBuf[errLineBuf.index(after: i)...])
      if !line.isEmpty, let h = errLineHandler { DispatchQueue.main.async { h(line) } }
    }
  }

  private func flushErrLine() {
    let line = errLineBuf
    errLineBuf = ""
    if !line.isEmpty, let h = errLineHandler { DispatchQueue.main.async { h(line) } }
  }

  private func finish(_ status: Int32) {
    let already: Bool = queue.sync {
      if finished { return true }
      finished = true
      if !outBuf.isEmpty { emitLines() }
      if !errLineBuf.isEmpty { flushErrLine() }
      return false
    }
    stdout.fileHandleForReading.readabilityHandler = nil
    stderr.fileHandleForReading.readabilityHandler = nil
    guard !already else { return }
    let err: String = queue.sync { errBuf.trimmingCharacters(in: .whitespacesAndNewlines) }
    let h = exitHandler
    DispatchQueue.main.async { h?(status, err) }
  }

  func terminate() { if process.isRunning { process.terminate() } }
}

final class AudioModelRowView: NSView {
  let modelId: String
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let badgeLabel = NSTextField(labelWithString: "")
  private let detailLabel = NSTextField(labelWithString: "")
  private let bytesLabel = NSTextField(labelWithString: "")
  private let progress = NSProgressIndicator()
  private let installButton = NSButton(title: "Install", target: nil, action: nil)

  var onInstall: ((String, Bool) -> Void)?
  private var force = false

  init(model: AudioModelRow) {
    self.modelId = model.id
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true

    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.imageScaling = .scaleProportionallyUpOrDown
    iconView.setContentHuggingPriority(.required, for: .horizontal)

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .labelColor

    badgeLabel.translatesAutoresizingMaskIntoConstraints = false
    badgeLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
    badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    detailLabel.translatesAutoresizingMaskIntoConstraints = false
    detailLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    detailLabel.textColor = .secondaryLabelColor

    bytesLabel.translatesAutoresizingMaskIntoConstraints = false
    bytesLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    bytesLabel.textColor = .secondaryLabelColor

    progress.translatesAutoresizingMaskIntoConstraints = false
    progress.style = .bar
    progress.isIndeterminate = false
    progress.minValue = 0
    progress.maxValue = 1
    progress.doubleValue = 0
    progress.isHidden = true
    progress.controlSize = .small

    installButton.translatesAutoresizingMaskIntoConstraints = false
    installButton.bezelStyle = .rounded
    installButton.controlSize = .regular
    installButton.target = self
    installButton.action = #selector(installTapped)
    installButton.setContentHuggingPriority(.required, for: .horizontal)
    installButton.setContentCompressionResistancePriority(.required, for: .horizontal)

    let header = NSStackView(views: [titleLabel, badgeLabel])
    header.orientation = .horizontal
    header.spacing = 10
    header.alignment = .firstBaseline

    let textStack = NSStackView(views: [header, detailLabel, bytesLabel, progress])
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.orientation = .vertical
    textStack.alignment = .leading
    textStack.spacing = 3

    addSubview(iconView)
    addSubview(textStack)
    addSubview(installButton)

    NSLayoutConstraint.activate([
      iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      iconView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      iconView.widthAnchor.constraint(equalToConstant: 20),
      iconView.heightAnchor.constraint(equalToConstant: 20),

      textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
      textStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
      textStack.trailingAnchor.constraint(lessThanOrEqualTo: installButton.leadingAnchor, constant: -12),

      installButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      installButton.centerYAnchor.constraint(equalTo: centerYAnchor),

      progress.widthAnchor.constraint(equalToConstant: 320),
    ])
    apply(model)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    layer?.cornerRadius = 10
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.separatorColor.cgColor
  }

  func apply(_ model: AudioModelRow) {
    force = model.isInstalled
    let symbol = NSImage(systemSymbolName: model.symbolName, accessibilityDescription: model.stateLabel)
    iconView.image = symbol?.withSymbolConfiguration(
      NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
    iconView.contentTintColor =
      model.isInstalled ? .systemGreen : (model.isPartial ? .systemOrange : .tertiaryLabelColor)
    iconView.toolTip = model.stateLabel

    titleLabel.stringValue = model.label
    detailLabel.stringValue = "\(model.id) · \(model.kind) · \(model.engine)"
    badgeLabel.stringValue = model.stateLabel
    badgeLabel.textColor =
      model.isInstalled ? .systemGreen : (model.isPartial ? .systemOrange : .secondaryLabelColor)
    bytesLabel.stringValue =
      "\(AudioModelsCLI.formatBytes(model.bytes)) / \(AudioModelsCLI.formatBytes(model.totalBytes))"
    installButton.title = model.isInstalled ? "Re-install" : (model.isPartial ? "Resume" : "Install")
    installButton.isEnabled = true
    progress.isHidden = true
  }

  func markInstalling() {
    progress.isHidden = false
    progress.doubleValue = 0
    badgeLabel.stringValue = "Installing…"
    badgeLabel.textColor = .labelColor
    installButton.isEnabled = false
  }

  func setProgress(_ percent: Double) {
    progress.isHidden = false
    progress.doubleValue = max(0, min(1, percent / 100))
    badgeLabel.stringValue = String(format: "Installing… %.0f%%", percent)
  }

  func markDone() {
    progress.doubleValue = 1
    progress.isHidden = true
    badgeLabel.stringValue = "Installed"
    badgeLabel.textColor = .systemGreen
    let symbol = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Installed")
    iconView.image = symbol?.withSymbolConfiguration(
      NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
    iconView.contentTintColor = .systemGreen
    installButton.title = "Re-install"
    installButton.isEnabled = true
    force = true
  }

  func markError(_ message: String) {
    progress.isHidden = true
    badgeLabel.stringValue = "Failed — \(message)"
    badgeLabel.textColor = .systemRed
    installButton.isEnabled = true
  }

  @objc private func installTapped() { onInstall?(modelId, force) }
}

final class AudioModelsWindowController: NSObject, NSWindowDelegate {
  static let contentWidth: CGFloat = 760
  static let margin: CGFloat = 22

  private let root: URL
  private let log: (String) -> Void
  private var window: NSWindow?
  private var stack: NSStackView?
  private var rows: [AudioModelRowView] = []
  private var enginesLabel: NSTextField?
  private var footerLabel: NSTextField?
  private var totalLabel: NSTextField?
  private var installAllButton: NSButton?
  private var running: AudioCLIProcess?
  private var installing: Set<String> = []

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    super.init()
  }

  var isVisible: Bool { window?.isVisible ?? false }

  private func buildWindow() {
    let width = AudioModelsWindowController.contentWidth
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: 560),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false)
    w.title = "Skysuit — Audio models"
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.center()
    w.minSize = NSSize(width: 640, height: 360)

    let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 560))
    w.contentView = content

    let heading = NSTextField(labelWithString: "Listen + speak models")
    heading.font = NSFont.systemFont(ofSize: 22, weight: .bold)
    heading.textColor = .labelColor

    let lead = NSTextField(
      wrappingLabelWithString:
        "Skysuit runs local models for hearing (Whisper) and speaking (Piper voices). Install one or all — this panel runs `skysuit audio` and follows its progress. Models download into the data dir and are checked by size and sha256."
    )
    lead.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    lead.textColor = .secondaryLabelColor
    lead.maximumNumberOfLines = 0
    lead.lineBreakMode = .byWordWrapping

    let total = NSTextField(labelWithString: "Reading status…")
    total.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    total.textColor = .secondaryLabelColor
    totalLabel = total

    let installAll = NSButton(title: "Install all", target: self, action: #selector(installAllTapped))
    installAll.bezelStyle = .rounded
    let refresh = NSButton(title: "Refresh", target: self, action: #selector(refreshTapped))
    refresh.bezelStyle = .rounded
    installAllButton = installAll
    let buttons = NSStackView(views: [installAll, refresh])
    buttons.orientation = .horizontal
    buttons.spacing = 8

    let engines = NSTextField(wrappingLabelWithString: "")
    engines.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    engines.textColor = .secondaryLabelColor
    engines.maximumNumberOfLines = 0
    engines.lineBreakMode = .byWordWrapping
    engines.isSelectable = true
    enginesLabel = engines

    let footer = NSTextField(wrappingLabelWithString: "")
    footer.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    footer.textColor = .secondaryLabelColor
    footer.maximumNumberOfLines = 0
    footer.lineBreakMode = .byWordWrapping
    footer.isSelectable = true
    footerLabel = footer

    let s = NSStackView(views: [heading, lead, total, buttons, engines, footer])
    s.translatesAutoresizingMaskIntoConstraints = false
    s.orientation = .vertical
    s.alignment = .leading
    s.spacing = 10
    s.setCustomSpacing(6, after: heading)
    s.setCustomSpacing(14, after: total)
    content.addSubview(s)
    stack = s

    let inner = width - AudioModelsWindowController.margin * 2
    NSLayoutConstraint.activate([
      s.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: AudioModelsWindowController.margin),
      s.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -AudioModelsWindowController.margin),
      s.topAnchor.constraint(equalTo: content.topAnchor, constant: AudioModelsWindowController.margin),
      s.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -AudioModelsWindowController.margin),
    ])
    lead.widthAnchor.constraint(equalToConstant: inner).isActive = true
    engines.widthAnchor.constraint(equalToConstant: inner).isActive = true
    footer.widthAnchor.constraint(equalToConstant: inner).isActive = true
    window = w
  }

  private func apply(status: AudioModelsStatus) {
    guard let stack, let totalLabel, let enginesLabel, let footerLabel else { return }
    let inner = AudioModelsWindowController.contentWidth - AudioModelsWindowController.margin * 2

    let ids = status.models.map(\.id)
    if ids != rows.map(\.modelId) {
      for row in rows {
        stack.removeArrangedSubview(row)
        row.removeFromSuperview()
      }
      rows = []
      var insertAt = (stack.arrangedSubviews.firstIndex(of: totalLabel) ?? 0) + 1
      for model in status.models {
        let row = AudioModelRowView(model: model)
        row.onInstall = { [weak self] id, force in self?.install(ids: [id], force: force) }
        stack.insertArrangedSubview(row, at: insertAt)
        row.widthAnchor.constraint(equalToConstant: inner).isActive = true
        insertAt += 1
        rows.append(row)
      }
    } else {
      for (row, model) in zip(rows, status.models) where !installing.contains(model.id) {
        row.apply(model)
      }
    }

    let installed = status.models.filter(\.isInstalled).count
    let totalBytes = status.models.reduce(0) { $0 + $1.totalBytes }
    totalLabel.stringValue =
      "\(installed) of \(status.models.count) installed · \(AudioModelsCLI.formatBytes(status.models.reduce(0) { $0 + $1.bytes })) of \(AudioModelsCLI.formatBytes(totalBytes)) on disk"

    if let e = status.engines {
      let whisper =
        e.whisperCli ?? "missing — install whisper.cpp (brew install whisper-cpp)"
      let piper = e.piper ?? "missing — install piper-tts (pip3 install piper-tts)"
      enginesLabel.stringValue = "Binaries — whisper-cli: \(whisper)\n                 piper: \(piper)"
    } else {
      enginesLabel.stringValue = ""
    }
    footerLabel.stringValue =
      "models dir: \(status.modelsDir)\nconfig: \(status.configPath)\nAfter installing the ASR model, restart `yarn listen` so the listener picks up the new audio.asr."
  }

  func show() {
    if window == nil { buildWindow() }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    log("audio models: showing the panel")
    refresh()
  }

  @objc private func refreshTapped() { refresh() }

  func refresh() {
    guard running == nil else { return }
    running = AudioCLIProcess.start(
      root: root,
      arguments: AudioModelsCLI.arguments("status", root: root),
      onLine: { [weak self] line in
        guard let self, let status = AudioModelsStatus.parse(line) else { return }
        self.apply(status: status)
      },
      onExit: { [weak self] status, err in
        self?.running = nil
        if status != 0 {
          self?.log("audio models: status failed (\(status)) — \(err)")
          self?.totalLabel?.stringValue = "Could not read status — \(err.isEmpty ? "exit \(status)" : err)"
        }
        self?.finishInstallIfIdle()
      })
  }

  @objc private func installAllTapped() { install(ids: [], force: false) }

  private func install(ids: [String], force: Bool) {
    guard running == nil else { return }
    installing = ids.isEmpty ? Set(rows.map(\.modelId)) : Set(ids)
    for row in rows where installing.contains(row.modelId) { row.markInstalling() }
    installAllButton?.isEnabled = false
    log("audio models: installing \(ids.isEmpty ? "all" : ids.joined(separator: ", "))\(force ? " (force)" : "")")
    running = AudioCLIProcess.start(
      root: root,
      arguments: AudioModelsCLI.arguments("install", ids: ids, force: force, root: root),
      onLine: { [weak self] line in self?.handle(eventLine: line) },
      onExit: { [weak self] status, err in
        guard let self else { return }
        self.running = nil
        if status != 0 {
          let message = err.isEmpty ? "exit \(status)" : err
          self.log("audio models: install failed (\(status)) — \(message)")
          for row in self.rows where self.installing.contains(row.modelId) {
            row.markError(message)
          }
        }
        self.installing = []
        self.installAllButton?.isEnabled = true
        self.refresh()
      })
  }

  private func handle(eventLine line: String) {
    guard let event = AudioInstallEvent.parse(line) else { return }
    let row = event.model.flatMap { id in rows.first(where: { $0.modelId == id }) }
    switch event.kind {
    case .modelStart:
      row?.markInstalling()
    case .fileStart:
      row?.setProgress(0)
    case .fileProgress:
      if let percent = event.percent { row?.setProgress(percent) }
    case .fileSkip, .fileDone:
      break
    case .modelDone:
      row?.markDone()
    case .modelError:
      row?.markError(event.error ?? "install error")
    case .done:
      log(
        "audio models: installed \(event.installed.joined(separator: ", "))\(event.configChanged == true ? " · config updated" : "")")
    }
  }

  private func finishInstallIfIdle() {
    if installing.isEmpty { installAllButton?.isEnabled = true }
  }

  func windowWillClose(_ notification: Notification) {
    running?.terminate()
    running = nil
    installing = []
    installAllButton?.isEnabled = true
  }
}
