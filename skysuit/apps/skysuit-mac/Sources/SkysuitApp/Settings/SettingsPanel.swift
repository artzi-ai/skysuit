import AppKit
import Foundation
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable {
  case welcome
  case apiKeys
  case model
  case agents
  case skins
  case avatar
  case permissions
  case telemetry
  case echoTests
  case support
  case about

  var title: String {
    switch self {
    case .welcome: return "Welcome"
    case .apiKeys: return "API Keys"
    case .model: return "Model"
    case .agents: return "Agents"
    case .skins: return "Skins"
    case .avatar: return "Avatar"
    case .permissions: return "Permissions"
    case .telemetry: return "Telemetry"
    case .echoTests: return "Echo tests"
    case .support: return "Support"
    case .about: return "About"
    }
  }

  var symbolName: String {
    switch self {
    case .welcome: return "hand.wave"
    case .apiKeys: return "key"
    case .model: return "cpu"
    case .agents: return "person.2"
    case .skins: return "paintpalette"
    case .avatar: return "cursorarrow.click"
    case .permissions: return "lock.shield"
    case .telemetry: return "chart.bar"
    case .echoTests: return "waveform"
    case .support: return "bubble.left.and.bubble.right"
    case .about: return "info.circle"
    }
  }
}

enum ApiKeyKind: String, CaseIterable {
  case openRouter = "OPENROUTER_API_KEY"
  case gemini = "GEMINI_API_KEY"
  case openai = "OPENAI_API_KEY"
  case anthropic = "ANTHROPIC_API_KEY"

  var title: String {
    switch self {
    case .openRouter: return "OpenRouter API key"
    case .gemini: return "Google Gemini API key"
    case .openai: return "OpenAI API key"
    case .anthropic: return "Anthropic API key"
    }
  }

  var providerName: String {
    switch self {
    case .openRouter: return "OpenRouter"
    case .gemini: return "Google Gemini"
    case .openai: return "OpenAI"
    case .anthropic: return "Anthropic Claude"
    }
  }

  var detail: String {
    switch self {
    case .openRouter:
      return "Used when the model provider is OpenRouter. Get a key at openrouter.ai/keys."
    case .gemini:
      return "Used when the model provider is Google Gemini. Get a key at aistudio.google.com/apikey."
    case .openai:
      return "Used when the model provider is OpenAI. Get a key at platform.openai.com/api-keys."
    case .anthropic:
      return "Used when the model provider is Anthropic Claude. Get a key at console.anthropic.com/settings/keys."
    }
  }

  var keyURL: URL {
    switch self {
    case .openRouter: return URL(string: "https://openrouter.ai/keys")!
    case .gemini: return URL(string: "https://aistudio.google.com/apikey")!
    case .openai: return URL(string: "https://platform.openai.com/api-keys")!
    case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")!
    }
  }
}

enum ApiKeyState: Equatable {
  case missing
  case set(masked: String)
  case environment(masked: String)

  var isSet: Bool {
    switch self {
    case .missing: return false
    case .set, .environment: return true
    }
  }

  var badge: String {
    switch self {
    case .missing: return "Not set"
    case .set: return "Saved"
    case .environment: return "Set in environment"
    }
  }

  var masked: String? {
    switch self {
    case .missing: return nil
    case .set(let m), .environment(let m): return m
    }
  }
}

enum ApiKeyStore {
  static let fileName = "api-keys.json"

  static func fileURL(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func mask(_ key: String) -> String {
    let t = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return "" }
    guard t.count > 12 else { return String(repeating: "•", count: max(4, t.count)) }
    return "\(t.prefix(4))…\(t.suffix(4))"
  }

  static func load(in dir: URL) -> [String: String] {
    guard let data = try? Data(contentsOf: fileURL(in: dir)),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return [:] }
    var out: [String: String] = [:]
    for (k, v) in obj { if let s = v as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out[k] = s } }
    return out
  }

  static func state(
    of kind: ApiKeyKind, in dir: URL, env: [String: String] = ProcessInfo.processInfo.environment
  ) -> ApiKeyState {
    if let s = env[kind.rawValue], !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return .environment(masked: mask(s))
    }
    if let s = load(in: dir)[kind.rawValue], !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return .set(masked: mask(s))
    }
    return .missing
  }

  @discardableResult
  static func set(_ kind: ApiKeyKind, value: String, in dir: URL) -> Bool {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    var keys = load(in: dir)
    keys[kind.rawValue] = trimmed
    return write(keys, in: dir)
  }

  @discardableResult
  static func remove(_ kind: ApiKeyKind, in dir: URL) -> Bool {
    var keys = load(in: dir)
    keys.removeValue(forKey: kind.rawValue)
    return write(keys, in: dir)
  }

  private static func write(_ keys: [String: String], in dir: URL) -> Bool {
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let url = fileURL(in: dir)
      let data = try JSONSerialization.data(
        withJSONObject: keys, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      try data.write(to: url, options: .atomic)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
      return true
    } catch {
      return false
    }
  }
}

enum ModelProviderPreset: String, CaseIterable {
  case local
  case openrouter
  case gemini
  case openai
  case anthropic

  var title: String {
    switch self {
    case .local: return "Local"
    case .openrouter: return "OpenRouter"
    case .gemini: return "Google Gemini"
    case .openai: return "OpenAI"
    case .anthropic: return "Anthropic Claude"
    }
  }

  var defaultModel: String {
    switch self {
    case .local: return "qwen2.5:7b-instruct"
    case .openrouter: return "openrouter/auto"
    case .gemini: return "gemini-2.5-flash"
    case .openai: return "gpt-5.4"
    case .anthropic: return "claude-sonnet-5-5"
    }
  }

  var defaultBaseURL: String {
    switch self {
    case .local: return "http://127.0.0.1:11434/v1"
    case .openrouter, .gemini, .openai, .anthropic: return ""
    }
  }

  var apiKey: ApiKeyKind? {
    switch self {
    case .local: return nil
    case .openrouter: return .openRouter
    case .gemini: return .gemini
    case .openai: return .openai
    case .anthropic: return .anthropic
    }
  }
}

struct ModelSettings: Equatable {
  var provider: String = ModelProviderPreset.local.rawValue
  var model: String = ModelProviderPreset.local.defaultModel
  var baseUrl: String = ModelProviderPreset.local.defaultBaseURL

  var preset: ModelProviderPreset { ModelProviderPreset(rawValue: provider) ?? .local }

  var summary: String { "\(preset.title) · \(model)" }
}

enum SettingsConfigStore {
  static func writableConfigURL(root: URL) -> URL {
    if SkysuitPaths.isBundledRoot(root) {
      return SkysuitPaths.userConfigURL()
    }
    return root.appendingPathComponent("config/skysuit.config.json")
  }

  static func read(root: URL) -> ModelSettings {
    var settings = ModelSettings()
    for url in SkysuitPaths.configCandidates(root: root) {
      guard let data = try? Data(contentsOf: url),
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { continue }
      if let m = obj["model"] as? [String: Any] {
        if let p = m["provider"] as? String, !p.isEmpty { settings.provider = p }
        if let n = m["model"] as? String, !n.isEmpty { settings.model = n }
        if let b = m["baseUrl"] as? String, !b.isEmpty { settings.baseUrl = b }
      }
      break
    }
    return settings
  }

  /// a fresh DMG runs its agent host on the NULL driver —
  /// `driver.adapter` defaults to "null" (packages/config base() and the example config) and
  /// nothing in the app wrote it. The config names the adapter explicitly; the `screen-mac`
  /// plugin now rides in Contents/Resources/plugins (Scripts/build-app.sh). When that plugin is
  /// present (the bundle's or a checkout's plugins/), agent activation and the Computer-vision
  /// toggle call this to write `driver.adapter = "screen-mac"` and `model.vision = true`, so a
  /// fresh install needs no hand-edited skysuit.config.json. An adapter the user chose
  /// (anything but "null"/absent) is never overridden. Returns true when it wrote the file
  /// (the host's config watcher restarts the agent host).
  @discardableResult
  static func ensureLocalDriver(root: URL) -> Bool {
    let candidates = [
      root.appendingPathComponent("plugins/screen-mac/plugin.json"),
      SkysuitPaths.userHome().appendingPathComponent("plugins/screen-mac/plugin.json"),
    ]
    guard candidates.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return false }
    let url = writableConfigURL(root: root)
    var obj: [String: Any] = [:]
    for candidate in [url] + SkysuitPaths.configCandidates(root: root) {
      if let data = try? Data(contentsOf: candidate),
        let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        obj = existing
        break
      }
    }
    var changed = false
    var driver = (obj["driver"] as? [String: Any]) ?? [:]
    let adapter = (driver["adapter"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    if adapter.isEmpty || adapter == "null" {
      driver["adapter"] = "screen-mac"
      obj["driver"] = driver
      changed = true
    }
    var model = (obj["model"] as? [String: Any]) ?? [:]
    if (model["vision"] as? Bool) != true {
      model["vision"] = true
      obj["model"] = model
      changed = true
    }
    guard changed else { return false }
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try JSONSerialization.data(
        withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }

  @discardableResult
  static func write(
    provider: ModelProviderPreset, model: String, baseUrl: String, root: URL, identityName: String? = nil
  ) -> Bool {
    let url = writableConfigURL(root: root)
    var obj: [String: Any] = [:]
    for candidate in [url] + SkysuitPaths.configCandidates(root: root) {
      if let data = try? Data(contentsOf: candidate),
        let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      {
        obj = existing
        break
      }
    }
    let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
    obj["preset"] = provider.rawValue
    var m = (obj["model"] as? [String: Any]) ?? [:]
    m["provider"] = provider.rawValue
    m["model"] = trimmed.isEmpty ? provider.defaultModel : trimmed
    if provider == .local {
      let base = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
      m["baseUrl"] = base.isEmpty ? provider.defaultBaseURL : base
    } else {
      m.removeValue(forKey: "baseUrl")
    }
    obj["model"] = m
    // the agent's name IS its wake word — the listener's name addresser marks an
    // utterance only on `config.identity.name` (default "Skysuit"). Activation passes the
    // active record's name here so a wizard-named agent is woken by its own name. Other
    // identity fields (persona/skin/…) survive the merge.
    let trimmedName = (identityName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedName.isEmpty {
      var id = (obj["identity"] as? [String: Any]) ?? [:]
      id["name"] = trimmedName
      obj["identity"] = id
    }
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try JSONSerialization.data(
        withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }
}

enum SettingsFirstRun {
  static let fileName = "settings-intro-shown.json"

  static func path(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

  static func hasShown(in dir: URL) -> Bool {
    FileManager.default.fileExists(atPath: path(in: dir).path)
  }

  @discardableResult
  static func markShown(in dir: URL, at date: Date = Date()) -> Bool {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let body: [String: Any] = [
      "at": ISO8601DateFormatter().string(from: date),
      "version": BuildInfo.display(),
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
    else { return false }
    return (try? data.write(to: path(in: dir), options: .atomic)) != nil
  }
}

final class ClosureButton: NSButton {
  var handler: (() -> Void)?

  static func make(_ title: String, _ handler: @escaping () -> Void) -> ClosureButton {
    let b = ClosureButton(title: title, target: nil, action: nil)
    b.handler = handler
    b.target = b
    b.action = #selector(fire)
    b.bezelStyle = .rounded
    b.controlSize = .regular
    b.translatesAutoresizingMaskIntoConstraints = false
    return b
  }

  @objc private func fire() { handler?() }
}

/// A settings card whose fill + hairline re-resolve on every appearance change. A one-time
/// `NSColor.controlBackgroundColor.cgColor` bakes the colour of the appearance the pane was
/// built in — after a light/dark switch the labels and window flip but the card keeps the old
/// fill. `updateLayer` is called again when the
/// effective appearance changes, so the layer colours are assigned from there.
final class SettingsCardView: NSView {
  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    layer?.cornerRadius = 10
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.separatorColor.cgColor
  }
}

/// The 1 px divider between the sidebar and the detail pane — same dynamic-colour cure as
/// `SettingsCardView` (its `separatorColor.cgColor` was likewise baked once at window build).
final class SettingsSeparatorView: NSView {
  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = NSColor.separatorColor.cgColor
  }
}

func settingsCard(_ inner: NSView) -> NSView {
  let card = SettingsCardView()
  card.translatesAutoresizingMaskIntoConstraints = false
  card.wantsLayer = true
  inner.translatesAutoresizingMaskIntoConstraints = false
  card.addSubview(inner)
  NSLayoutConstraint.activate([
    inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
    inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
    inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
    inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
  ])
  return card
}

func settingsHeading(_ text: String) -> NSTextField {
  let l = NSTextField(labelWithString: text)
  l.font = NSFont.systemFont(ofSize: 22, weight: .bold)
  l.textColor = .labelColor
  return l
}

func settingsLead(_ text: String) -> NSTextField {
  let l = NSTextField(wrappingLabelWithString: text)
  l.font = NSFont.systemFont(ofSize: 13, weight: .regular)
  l.textColor = .secondaryLabelColor
  l.maximumNumberOfLines = 0
  l.lineBreakMode = .byWordWrapping
  l.translatesAutoresizingMaskIntoConstraints = false
  return l
}

func settingsSmall(_ text: String) -> NSTextField {
  let l = NSTextField(wrappingLabelWithString: text)
  l.font = NSFont.systemFont(ofSize: 11, weight: .regular)
  l.textColor = .secondaryLabelColor
  l.maximumNumberOfLines = 0
  l.lineBreakMode = .byWordWrapping
  l.isSelectable = true
  l.translatesAutoresizingMaskIntoConstraints = false
  return l
}

final class SettingsSidebarRow: NSView {
  let pane: SettingsPane
  private let iconView = NSImageView()
  private let label = NSTextField(labelWithString: "")
  var onClick: (() -> Void)?
  var isSelected = false { didSet { paint() } }

  init(pane: SettingsPane) {
    self.pane = pane
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerRadius = 6

    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.image = NSImage(systemSymbolName: pane.symbolName, accessibilityDescription: pane.title)
    iconView.imageScaling = .scaleProportionallyUpOrDown

    label.translatesAutoresizingMaskIntoConstraints = false
    label.stringValue = pane.title
    label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    label.textColor = .labelColor

    addSubview(iconView)
    addSubview(label)
    NSLayoutConstraint.activate([
      iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 18),
      iconView.heightAnchor.constraint(equalToConstant: 18),
      label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
    ])
    paint()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func mouseDown(with event: NSEvent) { onClick?() }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.cornerRadius = 6
    paint()
  }

  private func paint() {
    layer?.backgroundColor =
      isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.20).cgColor : NSColor.clear.cgColor
    label.font = NSFont.systemFont(ofSize: 13, weight: isSelected ? .semibold : .regular)
    iconView.contentTintColor = isSelected ? .controlAccentColor : .secondaryLabelColor
  }
}

final class ApiKeyRowView: NSView {
  let kind: ApiKeyKind
  private let dir: URL
  private let log: (String) -> Void

  private let titleLabel = NSTextField(labelWithString: "")
  private let badgeLabel = NSTextField(labelWithString: "")
  private let detailLabel = NSTextField(wrappingLabelWithString: "")
  private let field = NSSecureTextField(frame: .zero)
  private let saveButton = NSButton(title: "Save", target: nil, action: nil)
  private let removeButton = NSButton(title: "Remove", target: nil, action: nil)
  private var getButton: ClosureButton?
  private let noteLabel = NSTextField(wrappingLabelWithString: "")

  var onChanged: (() -> Void)?

  init(kind: ApiKeyKind, dir: URL, log: @escaping (String) -> Void) {
    self.kind = kind
    self.dir = dir
    self.log = log
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true

    titleLabel.stringValue = kind.title
    titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .labelColor
    titleLabel.translatesAutoresizingMaskIntoConstraints = false

    badgeLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
    badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    badgeLabel.translatesAutoresizingMaskIntoConstraints = false

    detailLabel.stringValue = kind.detail
    detailLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    detailLabel.textColor = .secondaryLabelColor
    detailLabel.maximumNumberOfLines = 0
    detailLabel.lineBreakMode = .byWordWrapping
    detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    detailLabel.translatesAutoresizingMaskIntoConstraints = false

    field.translatesAutoresizingMaskIntoConstraints = false
    field.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    field.widthAnchor.constraint(equalToConstant: 320).isActive = true
    field.target = self
    field.action = #selector(saveTapped)

    for b in [saveButton, removeButton] {
      b.translatesAutoresizingMaskIntoConstraints = false
      b.bezelStyle = .rounded
      b.controlSize = .regular
      b.target = self
      b.setContentHuggingPriority(.required, for: .horizontal)
      b.setContentCompressionResistancePriority(.required, for: .horizontal)
    }
    saveButton.action = #selector(saveTapped)
    removeButton.action = #selector(removeTapped)

    let get = ClosureButton.make("Get key…") { [weak self] in
      guard let self else { return }
      self.log("settings: open \(self.kind.rawValue) key page — \(self.kind.keyURL.absoluteString)")
      NSWorkspace.shared.open(self.kind.keyURL)
    }
    get.controlSize = .small
    get.font = NSFont.systemFont(ofSize: 11)
    getButton = get

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)

    let header = NSStackView(views: [titleLabel, badgeLabel, spacer, get])
    header.translatesAutoresizingMaskIntoConstraints = false
    header.orientation = .horizontal
    header.spacing = 8
    header.alignment = .centerY

    let fieldRow = NSStackView(views: [field, saveButton, removeButton])
    fieldRow.translatesAutoresizingMaskIntoConstraints = false
    fieldRow.orientation = .horizontal
    fieldRow.spacing = 8
    fieldRow.alignment = .centerY

    noteLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    noteLabel.textColor = .secondaryLabelColor
    noteLabel.maximumNumberOfLines = 0
    noteLabel.lineBreakMode = .byWordWrapping
    noteLabel.translatesAutoresizingMaskIntoConstraints = false

    let stack = NSStackView(views: [header, detailLabel, fieldRow, noteLabel])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.setCustomSpacing(10, after: detailLabel)

    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
      header.widthAnchor.constraint(equalTo: stack.widthAnchor),
      detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
      noteLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    refresh()
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    layer?.cornerRadius = 10
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.separatorColor.cgColor
  }

  func refresh() {
    let state = ApiKeyStore.state(of: kind, in: dir)
    badgeLabel.stringValue = state.badge
    switch state {
    case .missing:
      badgeLabel.textColor = .secondaryLabelColor
      field.placeholderString = "Paste the key"
    case .set(let masked):
      badgeLabel.textColor = .systemGreen
      field.placeholderString = "Saved · \(masked) — type a new key to replace"
    case .environment(let masked):
      badgeLabel.textColor = .systemGreen
      field.placeholderString = "Set in the environment · \(masked)"
    }
    removeButton.isHidden = (ApiKeyStore.load(in: dir)[kind.rawValue] == nil)
    if case .environment = state {
      noteLabel.stringValue = "This key comes from the environment — the environment wins over the saved file."
      noteLabel.isHidden = false
    } else {
      noteLabel.stringValue = ""
      noteLabel.isHidden = true
    }
  }

  @objc private func saveTapped() {
    let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else {
      field.placeholderString = "Paste the key first"
      NSSound.beep()
      return
    }
    let ok = ApiKeyStore.set(kind, value: value, in: dir)
    field.stringValue = ""
    refresh()
    log(ok
      ? "settings: \(kind.rawValue) saved — owner-only file \(ApiKeyStore.fileURL(in: dir).path)"
      : "settings: \(kind.rawValue) save FAILED — could not write \(ApiKeyStore.fileURL(in: dir).path)")
    onChanged?()
  }

  @objc private func removeTapped() {
    let ok = ApiKeyStore.remove(kind, in: dir)
    refresh()
    log(ok ? "settings: \(kind.rawValue) removed" : "settings: \(kind.rawValue) remove FAILED")
    onChanged?()
  }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
  static let contentWidth: CGFloat = 780
  /// Kept short.
  static let contentHeight: CGFloat = 500
  static let sidebarWidth: CGFloat = 190

  private let root: URL
  private let log: (String) -> Void
  private var window: NSWindow?
  private var echoTestsController: EchoTestsPaneController?
  private var agentsPane: AgentsPaneController?
  private var sidebarRows: [SettingsSidebarRow] = []
  private var detailContainer: NSView?
  private(set) var currentPane: SettingsPane = .welcome

  var onOpenPermissions: (() -> Void)?
  var onOpenAudioModels: (() -> Void)?
  /// Settings → About: the two doors to the people who make the app.
  var onSendFeedback: ((FeedbackKind) -> Void)?
  var agentStatusFeed: () -> AgentStatusFeed? = { nil }
  /// Settings → Agents → New Agent…: the app opens the establishment wizard.
  var onOpenAgentSetup: ((AgentRoster) -> Void)?
  /// Settings → Agents → Edit…: reopen the wizard prefilled from one record.
  var onEditAgent: ((AgentRoster, AgentRecord) -> Void)?
  /// A roster change written from the Agents pane (activate / stop / remove).
  var onAgentRosterChanged: ((AgentRoster) -> Void)?

  var skinPool: () -> [SkinManifest] = { [] }
  var telemetryEnabled: () -> Bool = { false }
  var onSetTelemetry: ((Bool) -> Void)?
  var activeSkinIds: () -> [String] = { [] }
  var onSelectSkin: (([String]) -> Void)?
  var onResetAvatarPosition: (() -> String?)?
  var menuBarIcon: () -> SkinMenuBarIcon = { .skin }
  var onSetMenuBarIcon: ((SkinMenuBarIcon) -> Void)?
  /// Skins studio: a skin folder's skin.json changed on disk — reload the app's skin pool.
  var onSkinFolderChanged: (() -> Void)?
  /// Skins studio → Submit to Skysuit: upload the exported .skysuit package to the Skysuit
  /// registry. Completion is called with (ok, message).
  var onSubmitSkin: ((URL, @escaping (Bool, String) -> Void) -> Void)?

  private var skinOptionsOpen = false
  private var skinOptionStatusLabel: NSTextField?

  // Skins studio 
  private var skinStudioOpen = false
  private var skinStudioDir: URL?
  private var skinStudioFields: [String: NSTextField] = [:]
  private var skinStudioFolderField: NSTextField?
  private var skinStudioPicker: NSPopUpButton?
  private var skinStudioStatusLabel: NSTextField?
  private var skinStudioExported: (url: URL, manifest: SkysuitPackageManifest)?

  // Skins registry: the reviewed list from
  // skysuit.artzi.ai, the typed-id door for unreviewed skins, .skysuit file/URL load, votes.
  /// Live network load on pane open. Off by default so tests never touch the network;
  /// AppController turns it on for the real settings window.
  var registryAutoLoad = false
  private var registryItems: [SkinRegistry.Skin]?
  private var registryQuery = ""
  private var registryTypedId: String?
  private var registryStatus: String?
  private var registryStatusOK = true
  private var registryLoading = false
  private var registrySearchField: NSTextField?
  private var registryTypedField: NSTextField?
  private var registryStatusLabel: NSTextField?
  private var registryVoter: String { SkinRegistry.voterId(dataDir: dataDir) }

  private var providerPopup: NSPopUpButton?
  private var modelField: NSTextField?
  // The Model field's autocomplete: AppKit holds the source/delegate weakly,
  // so the pane keeps them alive.
  private var modelSource: ModelComboSource?
  private var modelDelegate: ModelComboDelegate?
  private var baseField: NSTextField?
  private var modelHintLabel: NSTextField?
  private var modelSavedLabel: NSTextField?

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    super.init()
  }

  private var dataDir: URL { SkysuitPaths.dataDir(root: root) }

  var isVisible: Bool { window?.isVisible ?? false }

  private func buildWindow() {
    let width = SettingsWindowController.contentWidth
    let height = SettingsWindowController.contentHeight
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false)
    w.title = "Skysuit Settings"
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.center()
    w.minSize = NSSize(width: 720, height: 440)

    let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    w.contentView = content

    let sidebar = NSVisualEffectView()
    sidebar.translatesAutoresizingMaskIntoConstraints = false
    sidebar.material = .sidebar
    sidebar.blendingMode = .behindWindow
    sidebar.state = .followsWindowActiveState
    content.addSubview(sidebar)

    let sidebarStack = NSStackView()
    sidebarStack.translatesAutoresizingMaskIntoConstraints = false
    sidebarStack.orientation = .vertical
    sidebarStack.alignment = .leading
    sidebarStack.spacing = 2
    sidebar.addSubview(sidebarStack)

    NSLayoutConstraint.activate([
      sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      sidebar.topAnchor.constraint(equalTo: content.topAnchor),
      sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      sidebar.widthAnchor.constraint(equalToConstant: SettingsWindowController.sidebarWidth),
      sidebarStack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
      sidebarStack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
      sidebarStack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 16),
    ])

    for pane in SettingsPane.allCases {
      let row = SettingsSidebarRow(pane: pane)
      sidebarStack.addArrangedSubview(row)
      row.heightAnchor.constraint(equalToConstant: 32).isActive = true
      row.widthAnchor.constraint(equalTo: sidebarStack.widthAnchor).isActive = true
      row.onClick = { [weak self] in self?.select(pane) }
      sidebarRows.append(row)
    }

    let separator = SettingsSeparatorView()
    separator.translatesAutoresizingMaskIntoConstraints = false
    separator.wantsLayer = true
    content.addSubview(separator)

    let detail = NSView()
    detail.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(detail)
    detailContainer = detail

    NSLayoutConstraint.activate([
      separator.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
      separator.topAnchor.constraint(equalTo: content.topAnchor),
      separator.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      separator.widthAnchor.constraint(equalToConstant: 1),
      detail.leadingAnchor.constraint(equalTo: separator.trailingAnchor),
      detail.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      detail.topAnchor.constraint(equalTo: content.topAnchor),
      detail.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])

    window = w
  }

  func show(pane: SettingsPane? = nil) {
    if window == nil { buildWindow() }
    select(pane ?? currentPane)
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    log("settings: showing — pane \(currentPane.rawValue)")
  }

  func select(_ pane: SettingsPane) {
    currentPane = pane
    skinOptionsOpen = false
    skinStudioOpen = false
    for row in sidebarRows { row.isSelected = row.pane == pane }
    showPane(pane)
  }

  private func showPane(_ pane: SettingsPane) {
    guard let container = detailContainer else { return }
    if pane != .echoTests {
      echoTestsController?.stopAll()
      echoTestsController = nil
    }
    if pane != .agents { agentsPane = nil }
    container.subviews.forEach { $0.removeFromSuperview() }
    let view: NSView
    switch pane {
    case .welcome: view = buildWelcomePane()
    case .apiKeys: view = buildApiKeysPane()
    case .model: view = buildModelPane()
    case .agents:
      let controller = AgentsPaneController(root: root, log: log)
      controller.onOpenWizard = { [weak self] roster in self?.onOpenAgentSetup?(roster) }
      controller.onEditAgent = { [weak self] roster, record in self?.onEditAgent?(roster, record) }
      controller.onRosterChanged = { [weak self] roster in self?.onAgentRosterChanged?(roster) }
      agentsPane = controller
      view = controller.makeView()
    case .skins: view = buildSkinsPane()
    case .avatar: view = buildAvatarPane()
    case .permissions: view = buildPermissionsPane()
    case .telemetry: view = buildTelemetryPane()
    case .echoTests:
      let controller = EchoTestsPaneController(root: root, log: log)
      echoTestsController = controller
      view = controller.makeView()
    case .support: view = buildSupportPane()
    case .about: view = buildAboutPane()
    }
    view.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(view)
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 26),
      view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -26),
      view.topAnchor.constraint(equalTo: container.topAnchor, constant: 22),
      // the Welcome, Echo tests, Support and Skins panes scroll — fill the detail area instead of hugging their content
      pane == .welcome || pane == .echoTests || pane == .support || pane == .skins
        ? view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20)
        : view.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -20),
    ])
  }

  private func paneStack() -> NSStackView {
    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    return stack
  }

  private func buildWelcomePane() -> NSView {
    let stack = paneStack()
    let dir = dataDir
    stack.addArrangedSubview(settingsHeading("Welcome to Skysuit"))

    // The usage-statistics consent sits right under the main title so it is clear and visible
    // on first launch.
    let telCard = telemetryWelcomeCard()
    stack.addArrangedSubview(telCard)

    let lead = settingsLead(
      "Skysuit is a macOS app with a built-in agent that sees the screen, draws on it and speaks. This is where you set it up — everything can be changed later from the menu-bar icon → Settings….")
    stack.addArrangedSubview(lead)

    let grants = PermissionKind.allCases.map { PermissionsProbe.state(of: $0) }
    let granted = grants.filter(\.isGranted).count
    let allGrants = granted == PermissionKind.allCases.count
    let permCard = welcomeCard(
      title: "Permissions",
      status: allGrants ? "All four allowed" : "\(granted) of \(PermissionKind.allCases.count) allowed",
      ok: allGrants,
      detail: "Skysuit needs Microphone, Screen Recording, Camera and Accessibility to see, hear and act.",
      buttonTitle: "Open Permissions…"
    ) { [weak self] in self?.onOpenPermissions?() }
    stack.addArrangedSubview(permCard)

    let settings = SettingsConfigStore.read(root: root)
    let keyState = settings.preset.apiKey.map { ApiKeyStore.state(of: $0, in: dir) }
    let savedNames = ApiKeyKind.allCases.filter { ApiKeyStore.state(of: $0, in: dir).isSet }.map(\.providerName)
    let localAnswers: Bool = {
      guard settings.preset == .local, let hp = WelcomeReadiness.hostPort(settings.baseUrl) else { return false }
      return LocalPortProbe.isListening(host: hp.host, port: hp.port)
    }()
    let keysReady = WelcomeReadiness.keys(
      preset: settings.preset, keyState: keyState, savedNames: savedNames,
      localEndpointAnswers: localAnswers, baseUrl: settings.baseUrl)
    let keyCard = welcomeCard(
      title: "API keys",
      status: keysReady.status,
      ok: keysReady.ok,
      detail: keysReady.detail,
      buttonTitle: "Open API Keys…"
    ) { [weak self] in self?.select(.apiKeys) }
    stack.addArrangedSubview(keyCard)

    let modelReady = WelcomeReadiness.model(
      settings: settings, keySet: keyState?.isSet ?? false, localEndpointAnswers: localAnswers)
    let modelCard = welcomeCard(
      title: "Model",
      status: modelReady.status,
      ok: modelReady.ok,
      detail: modelReady.detail,
      buttonTitle: "Choose model…"
    ) { [weak self] in self?.select(.model) }
    stack.addArrangedSubview(modelCard)

    let asr = EchoAsrConfig.read(root: root)
    let asrProblem = asr.setupProblem()
    var asrAnswers = false
    if asr.engine == "endpoint", asrProblem == nil,
      let hp = WelcomeReadiness.hostPort(asr.url ?? "") {
      asrAnswers = LocalPortProbe.isListening(host: hp.host, port: hp.port)
    }
    let audioReady = WelcomeReadiness.audio(asr: asr, asrProblem: asrProblem, endpointAnswers: asrAnswers)
    let audioCard = welcomeCard(
      title: "Audio — voice to captions",
      status: audioReady.status,
      ok: audioReady.ok,
      detail: audioReady.detail,
      buttonTitle: onOpenAudioModels == nil ? nil : "Open Audio models…"
    ) { [weak self] in self?.onOpenAudioModels?() }
    stack.addArrangedSubview(audioCard)

    let agentReady = WelcomeReadiness.agent(feed: agentStatusFeed())
    let agentCard = welcomeCard(
      title: "Agent",
      status: agentReady.status,
      ok: agentReady.ok,
      detail: agentReady.detail,
      buttonTitle: nil
    ) {}
    stack.addArrangedSubview(agentCard)

    let foot = settingsSmall(
      "Re-open this window any time from the menu-bar icon → Settings… or by right-clicking the Skysuit icon in the Dock.")
    stack.addArrangedSubview(foot)
    stack.setCustomSpacing(16, after: telCard)
    stack.setCustomSpacing(16, after: lead)

    for v in [telCard, lead, permCard, keyCard, modelCard, audioCard, agentCard, foot] {
      v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    // The six cards are taller than the window — scroll them instead of clipping
    // the Agent card and the footer out of the bottom.
    return scrollWrap(stack)
  }

  private func telemetryWelcomeCard() -> NSView {
    let on = telemetryEnabled()
    let icon = NSImageView()
    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.image = NSImage(systemSymbolName: "chart.bar", accessibilityDescription: "Telemetry")?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
    icon.contentTintColor = on ? .systemGreen : .tertiaryLabelColor
    icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
    icon.heightAnchor.constraint(equalToConstant: 22).isActive = true

    let titleLabel = NSTextField(labelWithString: "Usage statistics")
    titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .labelColor

    let statusLabel = NSTextField(labelWithString: TelemetryConsent.status(on: on))
    statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    statusLabel.textColor = on ? .systemGreen : .secondaryLabelColor

    let header = NSStackView(views: [icon, titleLabel, statusLabel])
    header.orientation = .horizontal
    header.spacing = 8
    header.alignment = .centerY

    let checkbox = NSButton(
      checkboxWithTitle: TelemetryConsent.checkbox, target: self,
      action: #selector(telemetryToggled(_:)))
    checkbox.state = on ? .on : .off
    checkbox.font = NSFont.systemFont(ofSize: 13, weight: .regular)

    let detailLabel = NSTextField(
      wrappingLabelWithString: TelemetryConsent.promise + " " + TelemetryConsent.changeHint)
    detailLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    detailLabel.textColor = .secondaryLabelColor
    detailLabel.maximumNumberOfLines = 0
    detailLabel.lineBreakMode = .byWordWrapping

    let stack = NSStackView(views: [header, checkbox, detailLabel])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return settingsCard(stack)
  }

  @objc private func telemetryToggled(_ sender: NSButton) {
    let on = sender.state == .on
    onSetTelemetry?(on)
    log("settings: telemetry \(on ? "on" : "off")")
    select(currentPane)
  }

  private func buildTelemetryPane() -> NSView {
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("Telemetry"))
    let lead = settingsLead(TelemetryConsent.paneLead)
    stack.addArrangedSubview(lead)

    let state = TelemetryStore.read(in: dataDir)
    let on = telemetryEnabled()

    let checkbox = NSButton(
      checkboxWithTitle: TelemetryConsent.checkbox, target: self,
      action: #selector(telemetryToggled(_:)))
    checkbox.state = on ? .on : .off
    checkbox.font = NSFont.systemFont(ofSize: 14, weight: .semibold)

    let status = NSTextField(
      labelWithString: on
        ? "On — counts are sent to skysuit.artzi.ai"
        : "Off — usage counts stay off; only the install ping is sent")
    status.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    status.textColor = on ? .systemGreen : .secondaryLabelColor

    let counted = settingsSmall(
      "Counted: pixels traveled, clicks, drags, key presses, typed characters, agent turns, tool actions, screenshots observed, words heard (transcribed), words spoken, tokens in/out, models and providers used, sessions, listening time, app version + build, macOS version, skin, errors.")

    let installPing = settingsSmall(TelemetryConsent.installPing)

    var lines: [NSView] = [checkbox, status, counted, installPing]
    if !state.installId.isEmpty {
      let reported = state.installReported.map {
        "\($0) ✓ \(state.installReportedAt ?? "")"
      } ?? "not yet"
      let last = on
        ? "Last send: \(state.lastFlushAt ?? "not yet") \(state.lastFlushOk == true ? "✓" : (state.lastFlushOk == false ? "— \(state.lastFlushError ?? "failed")" : ""))"
        : "Usage counts off — no batches sent."
      let meta = settingsSmall(
        "Anonymous install id: \(state.installId)\nInstall report: \(reported)\n\(last)")
      lines.append(meta)
    }
    let file = settingsSmall("Stored locally in \(TelemetryStore.path(in: dataDir).path) — deletable any time.")
    lines.append(file)

    let inner = NSStackView(views: lines)
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = 8
    for v in lines { v.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true }
    stack.addArrangedSubview(settingsCard(inner))
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return stack
  }

  private func welcomeCard(
    title: String, status: String, ok: Bool, detail: String, buttonTitle: String?,
    action: @escaping () -> Void
  ) -> NSView {
    let icon = NSImageView()
    icon.translatesAutoresizingMaskIntoConstraints = false
    icon.image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "circle", accessibilityDescription: status)?
      .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
    icon.contentTintColor = ok ? .systemGreen : .tertiaryLabelColor
    icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
    icon.heightAnchor.constraint(equalToConstant: 22).isActive = true

    let titleLabel = NSTextField(labelWithString: title)
    titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .labelColor

    let statusLabel = NSTextField(labelWithString: status)
    statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    statusLabel.textColor = ok ? .systemGreen : .secondaryLabelColor

    let header = NSStackView(views: [icon, titleLabel, statusLabel])
    header.orientation = .horizontal
    header.spacing = 8
    header.alignment = .centerY

    let detailLabel = NSTextField(wrappingLabelWithString: detail)
    detailLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    detailLabel.textColor = .secondaryLabelColor
    detailLabel.maximumNumberOfLines = 0
    detailLabel.lineBreakMode = .byWordWrapping

    var views: [NSView] = [header, detailLabel]
    if let buttonTitle { views.append(ClosureButton.make(buttonTitle, action)) }

    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return settingsCard(stack)
  }

  private func buildApiKeysPane() -> NSView {
    let dir = dataDir
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("API Keys"))
    let lead = settingsLead(
      "Keys for the cloud model providers. They are stored locally in \(ApiKeyStore.fileURL(in: dir).path) — an owner-only file, never in skysuit.config.json — and read by the agent host when that provider is selected. A key already in the environment wins over the saved file.")
    stack.addArrangedSubview(lead)

    for kind in ApiKeyKind.allCases {
      let row = ApiKeyRowView(kind: kind, dir: dir, log: log)
      row.onChanged = { [weak self] in
        _ = self
      }
      stack.addArrangedSubview(row)
    }
    let foot = settingsSmall(
      "The codex and claude drivers use their own CLI accounts (codex login / claude auth) — they need no key here.")
    stack.addArrangedSubview(foot)
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    foot.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    for v in stack.arrangedSubviews where v is ApiKeyRowView {
      v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    return stack
  }

  private func buildModelPane() -> NSView {
    let settings = SettingsConfigStore.read(root: root)
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("Model"))
    let lead = settingsLead(
      "Which model provider the built-in agent thinks with. Cloud providers need the matching API key (see API Keys); Local talks to an OpenAI-compatible endpoint such as Ollama — no key needed.")
    stack.addArrangedSubview(lead)

    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.translatesAutoresizingMaskIntoConstraints = false
    for preset in ModelProviderPreset.allCases { popup.addItem(withTitle: preset.title) }
    popup.selectItem(at: ModelProviderPreset.allCases.firstIndex(of: settings.preset) ?? 0)
    popup.target = self
    popup.action = #selector(modelProviderChanged(_:))
    providerPopup = popup

    // The Model field is an editable auto-complete drop-down over the provider's own
    // catalogue.
    let source = ModelComboSource(all: ModelCatalogue.fallback(preset: settings.preset), query: settings.model)
    let comboDelegate = ModelComboDelegate(source: source)
    let modelField = ModelComboField.make(
      text: settings.model, placeholder: settings.preset.defaultModel,
      source: source, delegate: comboDelegate)
    self.modelSource = source
    self.modelDelegate = comboDelegate
    self.modelField = modelField
    loadModelCatalogue(into: modelField, source: source, preset: settings.preset, baseUrl: settings.baseUrl)

    let baseField = NSTextField(string: settings.baseUrl)
    baseField.translatesAutoresizingMaskIntoConstraints = false
    baseField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    self.baseField = baseField

    let hint = NSTextField(wrappingLabelWithString: "")
    hint.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    hint.textColor = .secondaryLabelColor
    hint.maximumNumberOfLines = 0
    hint.lineBreakMode = .byWordWrapping
    hint.translatesAutoresizingMaskIntoConstraints = false
    modelHintLabel = hint

    let saved = NSTextField(labelWithString: "")
    saved.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    saved.textColor = .systemGreen
    saved.translatesAutoresizingMaskIntoConstraints = false
    modelSavedLabel = saved

    let saveButton = ClosureButton.make("Save") { [weak self] in self?.saveModel() }
    saveButton.translatesAutoresizingMaskIntoConstraints = false

    let rows = NSStackView(views: [
      fieldRow("Provider", popup), fieldRow("Model", modelField), fieldRow("Base URL", baseField),
    ])
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 8
    for r in rows.arrangedSubviews { r.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true }

    let inner = NSStackView(views: [rows, hint, saveButton, saved])
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = 10
    hint.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true

    let card = settingsCard(inner)
    stack.addArrangedSubview(card)
    let path = settingsSmall("Config file: \(SettingsConfigStore.writableConfigURL(root: root).path)")
    stack.addArrangedSubview(path)
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    path.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    applyProviderUI()
    return stack
  }

  private func fieldRow(_ title: String, _ control: NSView) -> NSStackView {
    let label = NSTextField(labelWithString: title)
    label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    label.textColor = .labelColor
    label.alignment = .right
    label.translatesAutoresizingMaskIntoConstraints = false
    label.widthAnchor.constraint(equalToConstant: 90).isActive = true
    control.translatesAutoresizingMaskIntoConstraints = false
    control.widthAnchor.constraint(equalToConstant: 340).isActive = true
    let row = NSStackView(views: [label, control])
    row.translatesAutoresizingMaskIntoConstraints = false
    row.orientation = .horizontal
    row.spacing = 10
    row.alignment = .centerY
    return row
  }

  private func selectedPreset() -> ModelProviderPreset {
    guard let popup = providerPopup, popup.indexOfSelectedItem >= 0 else { return .local }
    let index = popup.indexOfSelectedItem
    return ModelProviderPreset.allCases.indices.contains(index) ? ModelProviderPreset.allCases[index] : .local
  }

  @objc private func modelProviderChanged(_ sender: Any?) {
    let preset = selectedPreset()
    let defaults = Set(ModelProviderPreset.allCases.map(\.defaultModel))
    if let f = modelField {
      let current = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if current.isEmpty || defaults.contains(current) { f.stringValue = preset.defaultModel }
    }
    modelSavedLabel?.stringValue = ""
    // The suggestions follow the provider: the fallback swaps in at once and the cached (or
    // freshly fetched) catalogue replaces it when it lands.
    if let box = modelField as? NSComboBox, let source = modelSource {
      source.setAll(ModelCatalogue.fallback(preset: preset), query: box.stringValue)
      box.reloadData()
      loadModelCatalogue(
        into: box, source: source, preset: preset,
        baseUrl: preset == .local ? (baseField?.stringValue ?? "") : "")
    }
    applyProviderUI()
  }

  /// Ask the provider for its model catalogue (cached per provider) and hand it to the Model
  /// field's suggestions. A pane rebuilt meanwhile is dropped (identity check).
  private func loadModelCatalogue(
    into box: NSComboBox, source: ModelComboSource, preset: ModelProviderPreset, baseUrl: String
  ) {
    let key = EchoModelPing.apiKey(for: preset, dataDir: dataDir)
    Task { @MainActor [weak self, weak box] in
      let ids = await ModelCatalogueCache.shared.load(preset: preset, baseUrl: baseUrl, key: key)
      guard let self, let box, self.modelField === box, !ids.isEmpty else { return }
      source.setAll(ids, query: box.stringValue)
      box.reloadData()
    }
  }

  private func applyProviderUI() {
    let preset = selectedPreset()
    if let b = baseField {
      let current = b.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if preset == .local && current.isEmpty { b.stringValue = preset.defaultBaseURL }
      b.isEnabled = (preset == .local)
      b.textColor = (preset == .local) ? .labelColor : .tertiaryLabelColor
    }
    guard let hint = modelHintLabel else { return }
    if let key = preset.apiKey {
      let state = ApiKeyStore.state(of: key, in: dataDir)
      if state.isSet {
        hint.stringValue = "\(preset.title) uses the \(key.title) — set (\(state.badge.lowercased()))."
        hint.textColor = .secondaryLabelColor
      } else {
        hint.stringValue = "\(preset.title) needs an API key — add it in the API Keys pane."
        hint.textColor = .systemOrange
      }
    } else {
      hint.stringValue = "Local talks to an OpenAI-compatible endpoint (Ollama by default) — no API key needed."
      hint.textColor = .secondaryLabelColor
    }
  }

  private func saveModel() {
    let preset = selectedPreset()
    let model = modelField?.stringValue ?? ""
    let base = baseField?.stringValue ?? ""
    let ok = SettingsConfigStore.write(provider: preset, model: model, baseUrl: base, root: root)
    if ok {
      let settings = SettingsConfigStore.read(root: root)
      modelSavedLabel?.stringValue = "Saved — \(settings.summary)"
      log("settings: model saved — \(settings.summary) → \(SettingsConfigStore.writableConfigURL(root: root).path)")
    } else {
      modelSavedLabel?.stringValue = "Could not write the config file"
      modelSavedLabel?.textColor = .systemRed
      log("settings: model save FAILED — \(SettingsConfigStore.writableConfigURL(root: root).path)")
    }
    applyProviderUI()
  }

  private func buildSkinsPane() -> NSView {
    if skinStudioOpen { return buildSkinStudioPane() }
    return skinOptionsOpen ? buildSkinOptionsPane() : buildSkinsOverviewPane()
  }

  private func activeSkinPool() -> [SkinManifest] {
    skinPool().sorted {
      let c = $0.name.localizedCaseInsensitiveCompare($1.name)
      return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending
    }
  }

  private func resolvedActiveSkin(from pool: [SkinManifest]) -> SkinManifest? {
    var byId: [String: SkinManifest] = [:]
    for skin in pool { byId[skin.id] = skin }
    return Skins.resolve(activeSkinIds(), pool: byId, log: log)
  }

  private func buildSkinsOverviewPane() -> NSView {
    let pool = activeSkinPool()
    let activeIds = activeSkinIds()
    let active = resolvedActiveSkin(from: pool)
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("Skins"))
    let lead = settingsLead(
      "Each skin gives Skysuit its face, palette and voice. Pick a skin here — or from the menu-bar Skin menu. Skin options opens the active skin's own options and actions.")
    stack.addArrangedSubview(lead)

    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    popup.translatesAutoresizingMaskIntoConstraints = false
    popup.identifier = NSUserInterfaceItemIdentifier("settings.skinPicker")
    if activeIds.count > 1 {
      popup.addItem(withTitle: "Mix: \(activeIds.joined(separator: " + "))")
      popup.lastItem?.representedObject = activeIds
    }
    for skin in pool {
      popup.addItem(withTitle: skin.name)
      popup.lastItem?.representedObject = [skin.id]
      popup.lastItem?.toolTip = skin.id
    }
    if activeIds.count > 1 {
      popup.selectItem(at: 0)
    } else if let idx = pool.firstIndex(where: { $0.id == activeIds.first }) {
      popup.selectItem(at: idx + (activeIds.count > 1 ? 1 : 0))
    } else if popup.numberOfItems > 0 {
      popup.selectItem(at: 0)
    }
    popup.target = self
    popup.action = #selector(skinPicked(_:))

    let rows = NSStackView()
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 10
    let pickRow = fieldRow("Active skin", popup)
    rows.addArrangedSubview(pickRow)
    pickRow.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true

    let desc = settingsSmall(
      active.map { "\($0.id) — \($0.description ?? "no description")" }
        ?? "No skins installed — check the skins directory.")
    desc.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    rows.addArrangedSubview(desc)
    desc.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true

    let optionsButton = ClosureButton.make("Skin options…") { [weak self] in self?.showSkinOptions() }
    let studioButton = ClosureButton.make("Skins studio…") { [weak self] in self?.showSkinStudio() }
    let buttonRow = NSStackView(views: [optionsButton, studioButton])
    buttonRow.translatesAutoresizingMaskIntoConstraints = false
    buttonRow.orientation = .horizontal
    buttonRow.spacing = 10
    rows.addArrangedSubview(buttonRow)

    let card = settingsCard(rows)
    stack.addArrangedSubview(card)
    let note = settingsSmall("\(pool.count) skin(s) installed · pick saved in <data>/skin-pick.json")
    stack.addArrangedSubview(note)
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    note.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let registry = buildSkinRegistrySection()
    stack.addArrangedSubview(registry)
    registry.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    stack.setCustomSpacing(22, after: note)

    registryKickoffIfNeeded()
    return scrollWrap(stack)
  }

  /// Wrap a pane stack in a vertical scroll view (the Skins panes scroll — the registry list
  /// makes the overview taller than the window).
  private func scrollWrap(_ content: NSView) -> NSView {
    // Flipped: in a window TALLER than the content the document pins to the TOP, not the bottom
    //.
    let doc = FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
      content.topAnchor.constraint(equalTo: doc.topAnchor),
      content.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
    ])
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = doc
    NSLayoutConstraint.activate([
      doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
    ])
    return scroll
  }

  // MARK: - Skins registry 

  private func buildSkinRegistrySection() -> NSView {
    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10

    stack.addArrangedSubview(settingsHeading("Skysuit skins registry"))
    let lead = settingsLead(
      "Skins published to skysuit.artzi.ai. Reviewed skins are listed here — an unreviewed skin loads only when you type its id or open its link. Install writes the skin into ~/.skysuit/skins/<id>/.")
    stack.addArrangedSubview(lead)
    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let search = NSTextField(string: registryQuery)
    search.placeholderString = "search skins (name, author, id)"
    search.identifier = NSUserInterfaceItemIdentifier("settings.registry.search")
    search.translatesAutoresizingMaskIntoConstraints = false
    search.widthAnchor.constraint(equalToConstant: 240).isActive = true
    search.target = self
    search.action = #selector(registrySearchSubmitted(_:))
    registrySearchField = search
    let searchButton = ClosureButton.make("Search") { [weak self] in self?.registrySearch() }
    let searchRow = NSStackView(views: [search, searchButton])
    searchRow.translatesAutoresizingMaskIntoConstraints = false
    searchRow.orientation = .horizontal
    searchRow.spacing = 6
    stack.addArrangedSubview(searchRow)

    let typed = NSTextField(string: "")
    typed.placeholderString = "skin id (8–10 chars) or a skysuit.artzi.ai/skins/<id> link"
    typed.identifier = NSUserInterfaceItemIdentifier("settings.registry.typed")
    typed.translatesAutoresizingMaskIntoConstraints = false
    typed.widthAnchor.constraint(equalToConstant: 360).isActive = true
    typed.target = self
    typed.action = #selector(registryTypedSubmitted(_:))
    registryTypedField = typed
    let typedButton = ClosureButton.make("Install by id or URL") { [weak self] in self?.registryInstallTyped() }
    let typedRow = NSStackView(views: [typed, typedButton])
    typedRow.translatesAutoresizingMaskIntoConstraints = false
    typedRow.orientation = .horizontal
    typedRow.spacing = 6
    stack.addArrangedSubview(typedRow)

    let fileButton = ClosureButton.make("Install .skysuit file…") { [weak self] in self?.registryChooseFile() }
    let drop = SkinDropView()
    drop.identifier = NSUserInterfaceItemIdentifier("settings.registry.drop")
    drop.translatesAutoresizingMaskIntoConstraints = false
    drop.heightAnchor.constraint(equalToConstant: 40).isActive = true
    drop.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
    drop.onDrop = { [weak self] target in self?.registryHandle(target) }
    let dropRow = NSStackView(views: [fileButton, drop])
    dropRow.translatesAutoresizingMaskIntoConstraints = false
    dropRow.orientation = .horizontal
    dropRow.spacing = 10
    dropRow.alignment = .centerY
    stack.addArrangedSubview(dropRow)

    let status = NSTextField(wrappingLabelWithString: registryStatus ?? "")
    status.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    status.textColor = registryStatusOK ? .systemGreen : .systemRed
    status.identifier = NSUserInterfaceItemIdentifier("settings.registry.status")
    status.translatesAutoresizingMaskIntoConstraints = false
    registryStatusLabel = status
    stack.addArrangedSubview(status)
    status.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let rows = NSStackView()
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 8
    stack.addArrangedSubview(rows)
    rows.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    if registryLoading {
      rows.addArrangedSubview(settingsSmall("Loading skins…"))
    } else if let items = registryItems {
      let shown = SkinRegistry.visible(items, typedId: registryTypedId)
      if shown.isEmpty {
        rows.addArrangedSubview(settingsSmall(
          items.isEmpty
            ? "No skins published yet — install a .skysuit file or type a skin id."
            : "No reviewed skins match — type a skin id to load an unreviewed one."))
      }
      for skin in shown { rows.addArrangedSubview(registryRow(skin)) }
    } else {
      rows.addArrangedSubview(settingsSmall("Search to list skins from the registry."))
    }
    return stack
  }

  private func registryMeta(_ skin: SkinRegistry.Skin) -> String {
    var parts: [String] = []
    if let author = skin.author, !author.isEmpty { parts.append("by \(author)") }
    let avg = skin.starAvg.map { String(format: "%.1f", $0) } ?? "—"
    parts.append("♥ \(skin.likes) · ★ \(avg) (\(skin.starCount))")
    if !skin.engineVersion.isEmpty { parts.append("engine \(skin.engineVersion)") }
    if skin.unreviewed { parts.append("UNREVIEWED") }
    return parts.joined(separator: " · ")
  }

  private func registryRow(_ skin: SkinRegistry.Skin) -> NSView {
    let row = NSStackView()
    row.translatesAutoresizingMaskIntoConstraints = false
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.identifier = NSUserInterfaceItemIdentifier("settings.registry.row.\(skin.id)")

    let title = NSTextField(labelWithString: "\(skin.name) (\(skin.id)) v\(skin.version)")
    title.font = NSFont.systemFont(ofSize: 13, weight: .medium)
    title.textColor = .labelColor
    let meta = NSTextField(labelWithString: registryMeta(skin))
    meta.font = NSFont.systemFont(ofSize: 11)
    meta.textColor = .secondaryLabelColor
    meta.lineBreakMode = .byTruncatingTail
    let text = NSStackView(views: [title, meta])
    text.translatesAutoresizingMaskIntoConstraints = false
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 1
    row.addArrangedSubview(text)

    let install = ClosureButton.make("Install") { [weak self] in self?.registryInstall(skin) }
    install.identifier = NSUserInterfaceItemIdentifier("settings.registry.install.\(skin.id)")
    row.addArrangedSubview(install)

    let like = ClosureButton.make("♥ \(skin.likes)") { [weak self] in self?.registryVote(skin, kind: "like", stars: nil) }
    like.identifier = NSUserInterfaceItemIdentifier("settings.registry.like.\(skin.id)")
    row.addArrangedSubview(like)

    let stars = NSPopUpButton(frame: .zero, pullsDown: false)
    stars.translatesAutoresizingMaskIntoConstraints = false
    stars.identifier = NSUserInterfaceItemIdentifier("settings.registry.star.\(skin.id)")
    stars.addItem(withTitle: "★ rate")
    stars.lastItem?.representedObject = skin.id
    for n in 1...5 {
      stars.addItem(withTitle: "★ \(n)")
      stars.lastItem?.representedObject = skin.id
    }
    stars.target = self
    stars.action = #selector(registryStarPicked(_:))
    stars.toolTip = "rate this skin 1–5 stars"
    row.addArrangedSubview(stars)
    return row
  }

  private func registryKickoffIfNeeded() {
    guard registryAutoLoad, registryItems == nil, !registryLoading else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.registryItems == nil, !self.registryLoading else { return }
      self.registryLoad(query: self.registryQuery)
    }
  }

  private func registryLoad(query: String) {
    guard registryAutoLoad else { return }
    registryQuery = query
    registryLoading = true
    registryStatus = nil
    registryStatusOK = true
    registryRepaint()
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result { try SkinRegistry.list(query: query) }
      DispatchQueue.main.async {
        guard let self else { return }
        self.registryLoading = false
        switch result {
        case .success(let page):
          self.registryItems = page.items
          self.registryStatus = "\(page.total) skin(s) — \(page.reviewed) reviewed, \(page.unreviewed) unreviewed"
          self.registryStatusOK = true
        case .failure(let error):
          self.registryStatus = "registry: \(error.localizedDescription)"
          self.registryStatusOK = false
        }
        self.registryRepaint()
      }
    }
  }

  private func registryRepaint() {
    if currentPane == .skins && !skinStudioOpen && !skinOptionsOpen { showPane(.skins) }
  }

  private func registryReport(_ message: String, ok: Bool) {
    registryStatus = message
    registryStatusOK = ok
    registryRepaint()
  }

  @objc private func registrySearchSubmitted(_ sender: NSTextField) { registrySearch() }
  @objc private func registryTypedSubmitted(_ sender: NSTextField) { registryInstallTyped() }

  private func registrySearch() {
    registryLoad(query: registrySearchField?.stringValue ?? "")
  }

  @objc private func registryStarPicked(_ sender: NSPopUpButton) {
    guard let id = sender.selectedItem?.representedObject as? String else { return }
    let n = sender.indexOfSelectedItem
    guard n >= 1, n <= 5, let skin = registryItems?.first(where: { $0.id == id }) else { return }
    registryVote(skin, kind: "star", stars: n)
  }

  private func registryVote(_ skin: SkinRegistry.Skin, kind: String, stars: Int?) {
    let voter = registryVoter
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result { try SkinRegistry.vote(id: skin.id, kind: kind, stars: stars, on: true, voter: voter) }
      DispatchQueue.main.async {
        guard let self else { return }
        switch result {
        case .success(let summary):
          if var items = self.registryItems, let idx = items.firstIndex(where: { $0.id == skin.id }) {
            items[idx].likes = summary.likes
            items[idx].starCount = summary.starCount
            items[idx].starAvg = summary.starAvg
            self.registryItems = items
          }
          let avg = summary.starAvg.map { String(format: "%.1f", $0) } ?? "—"
          let what = kind == "like"
            ? "Liked \(skin.id) — ♥ \(summary.likes)"
            : "Rated \(skin.id) \(stars ?? 0)★ — avg \(avg) (\(summary.starCount))"
          self.log("settings: skins registry — \(what)")
          self.registryReport(what, ok: true)
        case .failure(let error):
          self.log("settings: skins registry vote FAILED — \(error.localizedDescription)")
          self.registryReport(error.localizedDescription, ok: false)
        }
      }
    }
  }

  private func registryInstall(_ skin: SkinRegistry.Skin) {
    registryInstall(id: skin.id, version: nil)
  }

  private func registryInstall(id: String, version: String?) {
    let dir = SkysuitPaths.userSkinsDir()
    registryReport("Installing \(id)…", ok: true)
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result { try SkinRegistry.installFromRegistry(id: id, version: version, into: dir) }
      DispatchQueue.main.async { self?.registryInstalled(result) }
    }
  }

  private func registryInstalled(_ result: Result<SkinRegistry.Installed, Error>) {
    switch result {
    case .success(let installed):
      onSkinFolderChanged?()
      log("settings: skins registry — installed \(installed.id) v\(installed.version) → \(installed.dir.path)")
      registryReport("Installed \(installed.name) (\(installed.id)) v\(installed.version) → \(installed.dir.path)", ok: true)
    case .failure(let error):
      log("settings: skins registry install FAILED — \(error.localizedDescription)")
      registryReport(error.localizedDescription, ok: false)
    }
  }

  private func registryInstallTyped() {
    let text = registryTypedField?.stringValue ?? ""
    guard let target = SkinRegistry.parseTyped(text) else {
      registryReport("Not a skin id (8–10 lowercase chars) or a skysuit.artzi.ai/skins/<id> link.", ok: false)
      return
    }
    registryHandle(target)
  }

  private func registryHandle(_ target: SkinRegistry.Target) {
    switch target {
    case .file(let url):
      let dir = SkysuitPaths.userSkinsDir()
      registryReport("Installing \(url.lastPathComponent)…", ok: true)
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let result = Result { try SkinRegistry.install(fileURL: url, into: dir) }
        DispatchQueue.main.async { self?.registryInstalled(result) }
      }
    case .link(let url):
      let dir = SkysuitPaths.userSkinsDir()
      registryReport("Downloading \(url.lastPathComponent)…", ok: true)
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let result = Result { try SkinRegistry.install(packageData: SkinRegistry.download(url: url), into: dir) }
        DispatchQueue.main.async { self?.registryInstalled(result) }
      }
    case .id(let id):
      registryTypedId = id
      registryReport("Looking up \(id)…", ok: true)
      let dir = SkysuitPaths.userSkinsDir()
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let result: Result<(SkinRegistry.Skin, SkinRegistry.Installed), Error> = Result {
          let skin = try SkinRegistry.detail(id: id)
          let installed = try SkinRegistry.installFromRegistry(id: id, version: nil, into: dir)
          return (skin, installed)
        }
        DispatchQueue.main.async {
          guard let self else { return }
          switch result {
          case .success(let (skin, installed)):
            self.onSkinFolderChanged?()
            let badge = skin.unreviewed ? " (unreviewed — loaded by typed id)" : ""
            self.log("settings: skins registry — installed \(installed.id) v\(installed.version)\(badge) → \(installed.dir.path)")
            self.registryReport("Installed \(installed.name) (\(installed.id)) v\(installed.version)\(badge) → \(installed.dir.path)", ok: true)
          case .failure(let error):
            self.log("settings: skins registry install FAILED — \(error.localizedDescription)")
            self.registryReport(error.localizedDescription, ok: false)
          }
        }
      }
    }
  }

  private func registryChooseFile() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Install skin"
    if let type = UTType(filenameExtension: "skysuit") { panel.allowedContentTypes = [type] }
    if panel.runModal() == .OK, let url = panel.url { registryHandle(.file(url)) }
  }

  @objc private func skinPicked(_ sender: NSPopUpButton) {
    guard let ids = sender.selectedItem?.representedObject as? [String], !ids.isEmpty else { return }
    onSelectSkin?(ids)
    log("settings: skin pick — \(ids.joined(separator: "+"))")
    showPane(.skins)
  }

  private func showSkinOptions() {
    skinOptionsOpen = true
    showPane(.skins)
  }

  // MARK: - Skins studio 

  /// Test seam: build the window and open the Skins studio pane.
  func openSkinsStudio() {
    if window == nil { buildWindow() }
    showSkinStudio()
  }

  /// Test seam: seed the skins registry list without a network call.
  func setRegistryItems(_ items: [SkinRegistry.Skin], typedId: String? = nil) {
    registryItems = items
    registryTypedId = typedId
    registryLoading = false
  }

  /// Test seam: build the window (without activating the app) and open a pane.
  func openPane(_ pane: SettingsPane) {
    if window == nil { buildWindow() }
    select(pane)
  }

  /// Test seam: the settings window itself.
  var windowForTesting: NSWindow? { window }

  /// Test seam: the view of the pane currently shown in the detail area.
  var currentPaneView: NSView? { detailContainer?.subviews.first }

  /// Test seam: every identifier in the current detail pane (the studio's fields/buttons).
  func visibleIdentifiers() -> [String] {
    func walk(_ view: NSView) -> [String] {
      var out: [String] = []
      if let id = view.identifier?.rawValue { out.append(id) }
      for sub in view.subviews { out.append(contentsOf: walk(sub)) }
      return out
    }
    guard let container = detailContainer else { return [] }
    return walk(container)
  }

  private func showSkinStudio() {
    currentPane = .skins
    skinStudioOpen = true
    if skinStudioDir == nil { skinStudioDir = defaultStudioDir() }
    showPane(.skins)
  }

  /// The folder the studio opens on: the active skin's folder when it is on disk, else the
  /// user's own skins dir, else the repo skins dir.
  private func defaultStudioDir() -> URL? {
    let config = SkinController.readConfig(root: root)
    let activeIds = activeSkinIds()
    if let active = activeIds.first, let dir = skinStudioFolder(id: active, config: config) {
      return dir
    }
    let user = SkysuitPaths.userSkinsDir()
    if FileManager.default.fileExists(atPath: user.path) {
      let folders = SkinStudio.folders(root: root, config: config)
      if let own = folders.first(where: { $0.dir.standardizedFileURL.path.hasPrefix(user.standardizedFileURL.path) }) {
        return own.dir
      }
    }
    return SkinStudio.folders(root: root, config: config).first?.dir
  }

  private func skinStudioFolder(id: String, config: AppConfig) -> URL? {
    SkinStudio.folders(root: root, config: config).first(where: { $0.id == id })?.dir
  }

  private func buildSkinStudioPane() -> NSView {
    let stack = paneStack()
    let back = ClosureButton.make("‹ Skins") { [weak self] in
      self?.skinStudioOpen = false
      self?.showPane(.skins)
    }
    back.controlSize = .small
    back.font = NSFont.systemFont(ofSize: 12)
    stack.addArrangedSubview(back)
    stack.addArrangedSubview(settingsHeading("Skins studio"))
    let lead = settingsLead(
      "Edit a skin folder, preview each state and export it as a .skysuit package. Export bumps the patch version and writes it back to skin.json. Submit to Skysuit uploads the exported package to the Skysuit skins registry (skysuit.artzi.ai) — it stays unreviewed until approved. The in-app agent can also submit a skin with skins.submit.")
    stack.addArrangedSubview(lead)
    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let content = NSStackView()
    content.translatesAutoresizingMaskIntoConstraints = false
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = 10
    skinStudioFields = [:]

    let config = SkinController.readConfig(root: root)
    let folders = SkinStudio.folders(root: root, config: config)
    let picker = NSPopUpButton(frame: .zero, pullsDown: false)
    picker.translatesAutoresizingMaskIntoConstraints = false
    picker.identifier = NSUserInterfaceItemIdentifier("settings.studio.skinPicker")
    picker.addItem(withTitle: "Choose a skin…")
    picker.lastItem?.representedObject = nil as String?
    for folder in folders {
      picker.addItem(withTitle: "\(folder.name) (\(folder.id))")
      picker.lastItem?.representedObject = folder.dir.path
      picker.lastItem?.toolTip = folder.dir.path
    }
    if let dir = skinStudioDir, let idx = folders.firstIndex(where: { $0.dir.standardizedFileURL.path == dir.standardizedFileURL.path }) {
      picker.selectItem(at: idx + 1)
    }
    picker.target = self
    picker.action = #selector(skinStudioPicked(_:))
    skinStudioPicker = picker
    content.addArrangedSubview(studioRow("Skin", picker))

    let folderField = NSTextField(string: skinStudioDir?.path ?? "")
    folderField.placeholderString = "path to a skin folder (with skin.json)"
    folderField.identifier = NSUserInterfaceItemIdentifier("settings.studio.folder")
    skinStudioFolderField = folderField
    let choose = ClosureButton.make("Choose…") { [weak self] in self?.chooseSkinStudioFolder() }
    let openButton = ClosureButton.make("Open") { [weak self] in self?.loadSkinStudioFolder() }
    let folderRow = NSStackView(views: [folderField, choose, openButton])
    folderRow.translatesAutoresizingMaskIntoConstraints = false
    folderRow.orientation = .horizontal
    folderRow.spacing = 6
    folderField.widthAnchor.constraint(equalToConstant: 300).isActive = true
    content.addArrangedSubview(studioRow("Folder", folderRow))

    let draft = skinStudioDir.flatMap { try? SkinStudio.draft(from: $0) }
    func makeField(_ key: String, _ value: String, _ placeholder: String) -> NSTextField {
      let f = NSTextField(string: value)
      f.placeholderString = placeholder
      f.identifier = NSUserInterfaceItemIdentifier("settings.studio.\(key)")
      skinStudioFields[key] = f
      return f
    }
    content.addArrangedSubview(studioRow("Skin id", makeField("id", draft?.id ?? "", "8–10 lowercase letters, digits or -")))
    content.addArrangedSubview(studioRow("Name", makeField("name", draft?.name ?? "", "skin name")))
    content.addArrangedSubview(studioRow("Description", makeField("description", draft?.description ?? "", "one line about the skin")))
    content.addArrangedSubview(studioRow("Author", makeField("author", draft?.author ?? "", "your name")))
    content.addArrangedSubview(studioRow("Version", makeField("version", draft?.version ?? "", "X.Y.Z")))

    let previewTitle = NSTextField(labelWithString: "States")
    previewTitle.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    previewTitle.textColor = .labelColor
    content.addArrangedSubview(previewTitle)
    let previews = NSStackView()
    previews.translatesAutoresizingMaskIntoConstraints = false
    previews.orientation = .horizontal
    previews.alignment = .top
    previews.spacing = 14
    if let dir = skinStudioDir, let draft {
      if let skin = try? Skins.readSkin(dir: dir) {
        let look = SkinLook(skin: skin)
        if draft.states.isEmpty {
          previews.addArrangedSubview(settingsSmall("This skin declares no states."))
        }
        for state in draft.states {
          let block = NSStackView()
          block.orientation = .vertical
          block.alignment = .centerX
          block.spacing = 3
          let imageView = NSImageView()
          if let rep = SkinGlyph.render(look: look, state: state, size: 56) {
            let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
            image.addRepresentation(rep)
            imageView.image = image
          }
          imageView.imageScaling = .scaleProportionallyUpOrDown
          imageView.translatesAutoresizingMaskIntoConstraints = false
          imageView.widthAnchor.constraint(equalToConstant: 56).isActive = true
          imageView.heightAnchor.constraint(equalToConstant: 56).isActive = true
          let label = NSTextField(labelWithString: state)
          label.font = NSFont.systemFont(ofSize: 11)
          label.textColor = .secondaryLabelColor
          block.addArrangedSubview(imageView)
          block.addArrangedSubview(label)
          previews.addArrangedSubview(block)
        }
      }
    } else {
      previews.addArrangedSubview(settingsSmall("Open a skin folder to preview its states."))
    }
    content.addArrangedSubview(previews)

    let saveButton = ClosureButton.make("Save") { [weak self] in self?.skinStudioSave() }
    let exportButton = ClosureButton.make("Export .skysuit…") { [weak self] in self?.skinStudioExport() }
    let submitButton = ClosureButton.make("Submit to Skysuit") { [weak self] in self?.skinStudioSubmit() }
    let buttons = NSStackView(views: [saveButton, exportButton, submitButton])
    buttons.translatesAutoresizingMaskIntoConstraints = false
    buttons.orientation = .horizontal
    buttons.spacing = 10
    content.addArrangedSubview(buttons)

    if let exported = skinStudioExported {
      content.addArrangedSubview(settingsSmall("Exported: \(exported.url.path) — \(exported.manifest.id) v\(exported.manifest.version)"))
    }
    let status = NSTextField(wrappingLabelWithString: "")
    status.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    status.textColor = .systemGreen
    status.translatesAutoresizingMaskIntoConstraints = false
    skinStudioStatusLabel = status
    content.addArrangedSubview(status)
    status.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

    content.setCustomSpacing(14, after: previews)
    let doc = NSView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
      content.topAnchor.constraint(equalTo: doc.topAnchor),
      content.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
    ])
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = doc
    NSLayoutConstraint.activate([
      doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
    ])
    stack.addArrangedSubview(scroll)
    scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
    stack.setCustomSpacing(10, after: lead)
    return stack
  }

  private func studioRow(_ title: String, _ control: NSView) -> NSStackView {
    let label = NSTextField(labelWithString: title)
    label.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    label.textColor = .labelColor
    label.alignment = .right
    label.translatesAutoresizingMaskIntoConstraints = false
    label.widthAnchor.constraint(equalToConstant: 90).isActive = true
    control.translatesAutoresizingMaskIntoConstraints = false
    if !(control is NSStackView) {
      control.widthAnchor.constraint(equalToConstant: 380).isActive = true
    }
    let row = NSStackView(views: [label, control])
    row.translatesAutoresizingMaskIntoConstraints = false
    row.orientation = .horizontal
    row.spacing = 10
    row.alignment = .centerY
    return row
  }

  @objc private func skinStudioPicked(_ sender: NSPopUpButton) {
    guard let path = sender.selectedItem?.representedObject as? String else { return }
    skinStudioDir = URL(fileURLWithPath: path, isDirectory: true)
    skinStudioExported = nil
    showPane(.skins)
  }

  private func chooseSkinStudioFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "Open skin folder"
    let user = SkysuitPaths.userSkinsDir()
    if FileManager.default.fileExists(atPath: user.path) { panel.directoryURL = user }
    if panel.runModal() == .OK, let url = panel.url {
      skinStudioDir = url
      skinStudioExported = nil
      showPane(.skins)
    }
  }

  private func loadSkinStudioFolder() {
    let path = (skinStudioFolderField?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !path.isEmpty else { return }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    if (try? SkinStudio.draft(from: url)) != nil {
      skinStudioDir = url
      skinStudioExported = nil
      showPane(.skins)
    } else {
      skinStudioStatusLabel?.stringValue = "\(url.path): no valid skin.json"
    }
  }

  private func skinStudioDraftFromFields() -> SkinStudio.Draft? {
    guard var draft = skinStudioDir.flatMap({ try? SkinStudio.draft(from: $0) }) else { return nil }
    if let f = skinStudioFields["id"] { draft.id = f.stringValue }
    if let f = skinStudioFields["name"] { draft.name = f.stringValue }
    if let f = skinStudioFields["description"] { draft.description = f.stringValue }
    if let f = skinStudioFields["author"] { draft.author = f.stringValue }
    if let f = skinStudioFields["version"] { draft.version = f.stringValue }
    return draft
  }

  private func skinStudioReport(_ message: String, ok: Bool) {
    showPane(.skins)
    skinStudioStatusLabel?.stringValue = message
    skinStudioStatusLabel?.textColor = ok ? .systemGreen : .systemRed
  }

  private func skinStudioSave() {
    guard let draft = skinStudioDraftFromFields() else { return }
    do {
      let saved = try SkinStudio.save(draft)
      onSkinFolderChanged?()
      log("settings: skins studio — saved \(saved.id) v\(saved.version)")
      skinStudioReport("Saved \(saved.name) (\(saved.id)) v\(saved.version)", ok: true)
    } catch {
      log("settings: skins studio save FAILED — \(error.localizedDescription)")
      skinStudioReport(error.localizedDescription, ok: false)
    }
  }

  private func skinStudioExport() {
    guard let draft = skinStudioDraftFromFields() else { return }
    let id = draft.id.trimmingCharacters(in: .whitespacesAndNewlines)
    let suggested = (try? SkinPackage.nextPatchVersion(draft.version.trimmingCharacters(in: .whitespacesAndNewlines))) ?? draft.version
    let name = SkinPackage.isSkinId(id) ? SkinPackage.packageFileName(id: id, version: suggested) : "skin.skysuit"
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    panel.directoryURL = draft.dir
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      let result = try SkinStudio.export(draft, engineVersion: SkinStudio.engineVersion(root: root), outURL: url)
      skinStudioExported = (result.url, result.manifest)
      onSkinFolderChanged?()
      log("settings: skins studio — exported \(result.url.path) (\(result.bytes) bytes)")
      skinStudioReport("Exported \(result.url.lastPathComponent) — \(result.manifest.id) v\(result.manifest.version), \(result.bytes) bytes", ok: true)
    } catch {
      log("settings: skins studio export FAILED — \(error.localizedDescription)")
      skinStudioReport(error.localizedDescription, ok: false)
    }
  }

  private func skinStudioSubmit() {
    guard let exported = skinStudioExported else {
      skinStudioReport("Export the .skysuit package first — Submit to Skysuit uploads the exported file.", ok: false)
      return
    }
    guard let onSubmitSkin else {
      skinStudioReport("Submit is not wired up.", ok: false)
      return
    }
    log("settings: skins studio — submitting \(exported.url.path) to Skysuit")
    skinStudioReport("Submitting \(exported.url.lastPathComponent) to Skysuit…", ok: true)
    onSubmitSkin(exported.url) { [weak self] ok, message in
      DispatchQueue.main.async { self?.skinStudioReport(message, ok: ok) }
    }
  }

  private func buildSkinOptionsPane() -> NSView {
    let pool = activeSkinPool()
    let active = resolvedActiveSkin(from: pool)
    let actions = SkinOptions.actions(for: active)
    let stack = paneStack()

    let back = ClosureButton.make("‹ Skins") { [weak self] in
      self?.skinOptionsOpen = false
      self?.showPane(.skins)
    }
    back.controlSize = .small
    back.font = NSFont.systemFont(ofSize: 12)
    stack.addArrangedSubview(back)

    stack.addArrangedSubview(settingsHeading("Skin options"))
    let lead = settingsLead(
      active.map { "Options and actions for \($0.name) (\($0.id))." }
        ?? "Options and actions for the active skin.")
    stack.addArrangedSubview(lead)

    let rows = NSStackView()
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 14

    for choice in SkinOptions.choices {
      switch choice {
      case .menuBarIcon:
        let title = NSTextField(labelWithString: choice.title)
        title.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        title.textColor = .labelColor
        let detail = settingsSmall(choice.detail)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.translatesAutoresizingMaskIntoConstraints = false
        for icon in SkinMenuBarIcon.allCases {
          popup.addItem(withTitle: icon.title)
          popup.lastItem?.representedObject = icon.rawValue
          popup.lastItem?.toolTip = icon.detail
        }
        let current = menuBarIcon()
        popup.selectItem(at: SkinMenuBarIcon.allCases.firstIndex(of: current) ?? 0)
        popup.target = self
        popup.action = #selector(menuBarIconChanged(_:))
        popup.identifier = NSUserInterfaceItemIdentifier("settings.menuBarIcon")
        let block = NSStackView(views: [title, detail, popup])
        block.translatesAutoresizingMaskIntoConstraints = false
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 4
        rows.addArrangedSubview(block)
        block.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        detail.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
      }
    }

    if actions.isEmpty {
      let none = settingsSmall("This skin has no actions.")
      rows.addArrangedSubview(none)
    } else {
      for action in actions {
        let title = NSTextField(labelWithString: action.title)
        title.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        title.textColor = .labelColor
        let detail = settingsSmall(action.detail)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let button = ClosureButton.make(action.title) { [weak self] in self?.runSkinOption(action) }
        let block = NSStackView(views: [title, detail, button])
        block.translatesAutoresizingMaskIntoConstraints = false
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 4
        rows.addArrangedSubview(block)
        block.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        detail.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
      }
    }

    let status = NSTextField(labelWithString: "")
    status.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    status.textColor = .systemGreen
    status.translatesAutoresizingMaskIntoConstraints = false
    skinOptionStatusLabel = status
    rows.addArrangedSubview(status)

    let card = settingsCard(rows)
    stack.addArrangedSubview(card)
    stack.setCustomSpacing(16, after: lead)
    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    status.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    return stack
  }

  private func runSkinOption(_ action: SkinOptionAction) {
    switch action {
    case .resetAvatarPosition:
      let message = onResetAvatarPosition?() ?? "Avatar position reset"
      skinOptionStatusLabel?.stringValue = message
      log("settings: skin option \(action.id) — \(message)")
    }
  }

  @objc private func menuBarIconChanged(_ sender: NSPopUpButton) {
    let raw = (sender.selectedItem?.representedObject as? String) ?? ""
    let value = SkinMenuBarIcon(rawValue: raw) ?? .skin
    onSetMenuBarIcon?(value)
    skinOptionStatusLabel?.stringValue = "Menu bar icon: \(value.title)"
    log("settings: skin option menuBarIcon → \(value.rawValue)")
  }

  private func buildAvatarPane() -> NSView {
    let bindings = AvatarClickBindings.load(in: dataDir)
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("Avatar"))
    let lead = settingsLead(
      "What clicking the avatar does — by how many fingers touched the trackpad (1 to 5; the config file takes up to 16), and with ⌘, ⌃ or ⇧ held. A gesture can turn hearing / webcam on / off, mute / unmute, show / hide the HUD, pop open a text box sent to the agent, open Chat or Settings, stop the agent, or do nothing.")
    stack.addArrangedSubview(lead)

    let rows = NSStackView()
    rows.translatesAutoresizingMaskIntoConstraints = false
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 8
    for gesture in AvatarClickBindings.keys(for: bindings) {
      let popup = NSPopUpButton(frame: .zero, pullsDown: false)
      popup.translatesAutoresizingMaskIntoConstraints = false
      for action in AvatarClickAction.allCases {
        popup.addItem(withTitle: action.title)
        popup.lastItem?.representedObject = action.rawValue
      }
      let current = bindings[gesture] ?? AvatarClickBindings.defaults()[gesture] ?? .none
      popup.selectItem(at: AvatarClickAction.allCases.firstIndex(of: current) ?? 0)
      popup.target = self
      popup.action = #selector(avatarClickChanged(_:))
      popup.identifier = NSUserInterfaceItemIdentifier(gesture.rawValue)
      let row = fieldRow(gesture.title, popup)
      rows.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    }

    let card = settingsCard(rows)
    stack.addArrangedSubview(card)
    let path = settingsSmall("Saved in: \(AvatarClickBindings.path(in: dataDir).path)")
    stack.addArrangedSubview(path)
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    path.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return stack
  }

  @objc private func avatarClickChanged(_ sender: NSPopUpButton) {
    guard let raw = sender.identifier?.rawValue, let gesture = AvatarClickGesture.key(raw) else { return }
    let actionRaw = (sender.selectedItem?.representedObject as? String) ?? ""
    let action = AvatarClickAction(rawValue: actionRaw) ?? .none
    var map = AvatarClickBindings.load(in: dataDir)
    map[gesture] = action
    if AvatarClickBindings.save(map, in: dataDir) {
      log("settings: avatar \(gesture.rawValue) → \(action.rawValue)")
    } else {
      log("settings: avatar clicks save FAILED — \(AvatarClickBindings.path(in: dataDir).path)")
    }
  }

  private func buildPermissionsPane() -> NSView {
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("Permissions"))
    let lead = settingsLead(
      "Skysuit uses four macOS grants. The permissions screen walks through each switch in System Settings → Privacy & Security and ticks it off live.")
    stack.addArrangedSubview(lead)

    let rows = NSStackView()
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 8
    for kind in PermissionKind.allCases {
      let state = PermissionsProbe.state(of: kind)
      let icon = NSImageView()
      icon.translatesAutoresizingMaskIntoConstraints = false
      icon.image = NSImage(systemSymbolName: state.symbolName, accessibilityDescription: state.badge)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
      icon.contentTintColor = state.isGranted ? .systemGreen : .tertiaryLabelColor
      icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
      icon.heightAnchor.constraint(equalToConstant: 20).isActive = true
      let title = NSTextField(labelWithString: kind.title)
      title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
      let badge = NSTextField(labelWithString: state.badge)
      badge.font = NSFont.systemFont(ofSize: 12, weight: .regular)
      badge.textColor = state.isGranted ? .systemGreen : .secondaryLabelColor
      let row = NSStackView(views: [icon, title, badge])
      row.orientation = .horizontal
      row.spacing = 8
      row.alignment = .centerY
      rows.addArrangedSubview(row)
    }

    let card = settingsCard(rows)
    stack.addArrangedSubview(card)
    let button = ClosureButton.make("Open the Permissions screen…") { [weak self] in self?.onOpenPermissions?() }
    stack.addArrangedSubview(button)
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return stack
  }

  // MARK: — Support 

  /// The support requests this Mac has sent (FeedbackStore) — newest first, with a Clear
  /// that empties the local list.
  private func buildSupportPane() -> NSView {
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("Support requests"))
    let lead = settingsLead(
      "The feedback and bug reports this Mac has sent us. Clear empties this list — what was already sent stays with us.")
    stack.addArrangedSubview(lead)
    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    let items = FeedbackStore.load(dataDir: dataDir)
    if items.isEmpty {
      stack.addArrangedSubview(settingsSmall("Nothing sent yet."))
      return stack
    }

    let list = NSStackView()
    list.translatesAutoresizingMaskIntoConstraints = false
    list.orientation = .vertical
    list.alignment = .leading
    list.spacing = 8
    for item in items {
      let kind = item.kind == "bug" ? "Bug report" : "Feedback"
      let when = String(item.sentAt.prefix(16)).replacingOccurrences(of: "T", with: " ")
      let title = NSTextField(labelWithString: "\(kind) · \(when)")
      title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
      title.textColor = .labelColor
      let body = settingsSmall(FeedbackStore.excerpt(item.message))
      let meta = settingsSmall("To \(item.email)\(item.id.isEmpty ? "" : " · \(item.id)")")
      let inner = NSStackView(views: [title, body, meta])
      inner.orientation = .vertical
      inner.alignment = .leading
      inner.spacing = 3
      body.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
      meta.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
      let card = settingsCard(inner)
      list.addArrangedSubview(card)
      card.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
    }

    let doc = NSView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(list)
    NSLayoutConstraint.activate([
      list.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      list.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
      list.topAnchor.constraint(equalTo: doc.topAnchor),
      list.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
    ])
    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = doc
    NSLayoutConstraint.activate([
      doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
    ])
    stack.addArrangedSubview(scroll)
    scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true

    let clear = ClosureButton.make("Clear list") { [weak self] in
      guard let self else { return }
      FeedbackStore.clear(dataDir: self.dataDir)
      self.log("settings: cleared the support request list")
      self.showPane(.support)
    }
    stack.addArrangedSubview(clear)
    return stack
  }

  private func buildAboutPane() -> NSView {
    let stack = paneStack()
    stack.addArrangedSubview(settingsHeading("About Skysuit"))
    let version = NSTextField(labelWithString: "Skysuit \(BuildInfo.display())")
    version.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    version.textColor = .labelColor
    stack.addArrangedSubview(version)
    let lead = settingsLead(
      "A macOS app with a built-in agent that sees the screen, draws on it and speaks — a self-contained stack with plugin spots for drivers, models, skins and tools.")
    stack.addArrangedSubview(lead)

    let rows = NSStackView()
    rows.orientation = .vertical
    rows.alignment = .leading
    rows.spacing = 6
    let facts: [(String, String)] = [
      ("Version", BuildInfo.display()),
      ("Config file", SettingsConfigStore.writableConfigURL(root: root).path),
      ("Data folder", dataDir.path),
      ("API keys file", ApiKeyStore.fileURL(in: dataDir).path),
    ]
    for (name, value) in facts {
      let key = NSTextField(labelWithString: name)
      key.font = NSFont.systemFont(ofSize: 12, weight: .regular)
      key.textColor = .secondaryLabelColor
      key.alignment = .right
      key.translatesAutoresizingMaskIntoConstraints = false
      key.widthAnchor.constraint(equalToConstant: 96).isActive = true
      let val = NSTextField(labelWithString: value)
      val.font = SkysuitFont.monospaced(11, weight: .regular)
      val.textColor = .labelColor
      val.isSelectable = true
      val.lineBreakMode = .byTruncatingMiddle
      let row = NSStackView(views: [key, val])
      row.orientation = .horizontal
      row.spacing = 8
      row.alignment = .firstBaseline
      rows.addArrangedSubview(row)
    }
    let card = settingsCard(rows)
    stack.addArrangedSubview(card)

    let docs = ClosureButton.make("Open docs — skysuit.artzi.ai/docs") {
      if let url = URL(string: "https://skysuit.artzi.ai/docs") { NSWorkspace.shared.open(url) }
    }
    let feedback = ClosureButton.make(FeedbackKind.feedback.menuTitle) { [weak self] in
      self?.onSendFeedback?(.feedback)
    }
    let bug = ClosureButton.make(FeedbackKind.bug.menuTitle) { [weak self] in
      self?.onSendFeedback?(.bug)
    }
    let doors = NSStackView(views: [docs, feedback, bug])
    doors.translatesAutoresizingMaskIntoConstraints = false
    doors.orientation = .horizontal
    doors.spacing = 8
    doors.alignment = .centerY
    stack.addArrangedSubview(doors)
    stack.setCustomSpacing(16, after: lead)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return stack
  }

  func windowWillClose(_ notification: Notification) {
    echoTestsController?.stopAll()
    echoTestsController = nil
  }
}

enum SettingsCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.dropFirst().first == "--settings" else { return nil }
    let root = SkysuitPaths.root()
    let dir = SkysuitPaths.dataDir(root: root)
    let model = SettingsConfigStore.read(root: root)
    var keys: [String: String] = [:]
    for kind in ApiKeyKind.allCases {
      switch ApiKeyStore.state(of: kind, in: dir) {
      case .missing: keys[kind.rawValue] = "missing"
      case .set: keys[kind.rawValue] = "set"
      case .environment: keys[kind.rawValue] = "environment"
      }
    }
    let clicks = AvatarClickBindings.load(in: dir)
    var clickOut: [String: String] = [:]
    for gesture in AvatarClickBindings.keys(for: clicks) {
      clickOut[gesture.rawValue] = (clicks[gesture] ?? .none).rawValue
    }
    let skinController = SkinController(root: root)
    skinController.reload(initial: true)
    let resolvedSkin = skinController.resolved
    var anchorOut: Any = NSNull()
    if let anchor = PanelAnchor.read(dir: dir, fileName: MuteBubblePanel.anchorFileName) {
      anchorOut = ["x": anchor.x, "top": anchor.top]
    }
    let out: [String: Any] = [
      "root": root.path,
      "dataDir": dir.path,
      "configFile": SettingsConfigStore.writableConfigURL(root: root).path,
      "apiKeysFile": ApiKeyStore.fileURL(in: dir).path,
      "model": ["provider": model.provider, "model": model.model, "baseUrl": model.baseUrl],
      "apiKeys": keys,
      "avatarClicks": clickOut,
      "skin": resolvedSkin?.id ?? "default",
      "skins": skinController.pool.keys.sorted(),
      "skinOptions": SkinOptions.actions(for: resolvedSkin).map(\.id),
      "skinChoices": SkinOptions.choices.map(\.id),
      "menuBarIcon": SkinMenuBarIconStore.load(in: dir).rawValue,
      "avatarAnchor": anchorOut,
      "introShown": SettingsFirstRun.hasShown(in: dir),
      "telemetryEnabled": TelemetryStore.read(in: dir).enabled,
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
