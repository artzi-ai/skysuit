import AppKit
import AVFoundation
import ApplicationServices
import CoreGraphics

enum PermissionGrant: String, Equatable {
  case granted
  case notDetermined
  case denied
  case restricted

  var isGranted: Bool { self == .granted }

  var badge: String {
    switch self {
    case .granted: return "Allowed"
    case .notDetermined: return "Not asked yet"
    case .denied: return "Not allowed yet"
    case .restricted: return "Restricted by policy"
    }
  }

  var symbolName: String { isGranted ? "checkmark.circle.fill" : "circle" }
}

enum PermissionKind: String, CaseIterable {
  case microphone
  case screenRecording
  case camera
  case accessibility

  var title: String {
    switch self {
    case .microphone: return "Microphone"
    case .screenRecording: return "Screen Recording"
    case .camera: return "Camera"
    case .accessibility: return "Accessibility"
    }
  }

  var pane: String {
    switch self {
    case .microphone: return "Microphone"
    case .screenRecording: return "Screen Recording"
    case .camera: return "Camera"
    case .accessibility: return "Accessibility"
    }
  }

  var why: String {
    switch self {
    case .microphone:
      return "Hear your voice and the room — the capture spool, the live captions and the level under the lens."
    case .screenRecording:
      return "See the screen (WHAT I SEE) and capture the computer's own audio."
    case .camera:
      return "Look at the room with the webcam and its depth map (the camera stays off while Skysuit is muted)."
    case .accessibility:
      return "STOP with Escape twice, and let the agent click and type on the screen."
    }
  }

  var instruction: String {
    "System Settings → Privacy & Security → \(pane) → turn on Skysuit"
  }

  var settingsAnchor: String {
    switch self {
    case .microphone: return "Privacy_Microphone"
    case .screenRecording: return "Privacy_ScreenCapture"
    case .camera: return "Privacy_Camera"
    case .accessibility: return "Privacy_Accessibility"
    }
  }

  var settingsURL: URL {
    URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsAnchor)")!
  }

  var relaunchNote: String? {
    switch self {
    case .screenRecording:
      return "macOS applies this one after a quit and reopen — quit Skysuit and open it again."
    default:
      return nil
    }
  }

  func canAsk(in state: PermissionGrant) -> Bool {
    guard !state.isGranted else { return false }
    switch self {
    case .microphone, .camera: return state == .notDetermined
    case .screenRecording, .accessibility: return true
    }
  }
}

enum PermissionsProbe {
  static func map(_ status: AVAuthorizationStatus) -> PermissionGrant {
    switch status {
    case .authorized: return .granted
    case .notDetermined: return .notDetermined
    case .denied: return .denied
    case .restricted: return .restricted
    @unknown default: return .denied
    }
  }

  static func state(of kind: PermissionKind) -> PermissionGrant {
    switch kind {
    case .microphone:
      return map(AVCaptureDevice.authorizationStatus(for: .audio))
    case .camera:
      return map(AVCaptureDevice.authorizationStatus(for: .video))
    case .screenRecording:
      return CGPreflightScreenCaptureAccess() ? .granted : .denied
    case .accessibility:
      return AXIsProcessTrusted() ? .granted : .denied
    }
  }

  static func snapshot() -> [String: String] {
    var out: [String: String] = [:]
    for kind in PermissionKind.allCases {
      out[kind.rawValue] = state(of: kind).rawValue
    }
    return out
  }

  @discardableResult
  static func request(_ kind: PermissionKind) -> Bool {
    switch kind {
    case .microphone:
      guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { return false }
      AVCaptureDevice.requestAccess(for: .audio) { _ in }
      return true
    case .camera:
      guard AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else { return false }
      AVCaptureDevice.requestAccess(for: .video) { _ in }
      return true
    case .screenRecording:
      return CGRequestScreenCaptureAccess()
    case .accessibility:
      let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
      return AXIsProcessTrustedWithOptions(options)
    }
  }
}

enum PermissionsFirstRun {
  static let fileName = "permissions-shown.json"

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

final class PermissionRowView: NSView {
  let kind: PermissionKind
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private let badgeLabel = NSTextField(labelWithString: "")
  private let whyLabel = NSTextField(wrappingLabelWithString: "")
  private let instructionLabel = NSTextField(wrappingLabelWithString: "")
  private let noteLabel = NSTextField(wrappingLabelWithString: "")
  private let askButton = NSButton(title: "Ask macOS", target: nil, action: nil)
  private let openButton = NSButton(title: "Open Settings", target: nil, action: nil)

  var onOpenSettings: (() -> Void)?
  var onAsk: (() -> Void)?

  init(kind: PermissionKind) {
    self.kind = kind
    super.init(frame: .zero)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.imageScaling = .scaleProportionallyUpOrDown
    iconView.setContentHuggingPriority(.required, for: .horizontal)

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.stringValue = kind.title
    titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    titleLabel.textColor = .labelColor

    badgeLabel.translatesAutoresizingMaskIntoConstraints = false
    badgeLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
    badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

    whyLabel.translatesAutoresizingMaskIntoConstraints = false
    whyLabel.stringValue = kind.why
    whyLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    whyLabel.textColor = .secondaryLabelColor
    whyLabel.maximumNumberOfLines = 0
    whyLabel.lineBreakMode = .byWordWrapping
    whyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    instructionLabel.translatesAutoresizingMaskIntoConstraints = false
    instructionLabel.stringValue = kind.instruction
    instructionLabel.font = SkysuitFont.monospaced(12, weight: .semibold)
    instructionLabel.textColor = .labelColor
    instructionLabel.maximumNumberOfLines = 0
    instructionLabel.lineBreakMode = .byWordWrapping
    instructionLabel.isSelectable = true
    instructionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    noteLabel.translatesAutoresizingMaskIntoConstraints = false
    noteLabel.stringValue = kind.relaunchNote ?? ""
    noteLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    noteLabel.textColor = .secondaryLabelColor
    noteLabel.maximumNumberOfLines = 0
    noteLabel.lineBreakMode = .byWordWrapping
    noteLabel.isHidden = kind.relaunchNote == nil
    noteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    for b in [askButton, openButton] {
      b.translatesAutoresizingMaskIntoConstraints = false
      b.bezelStyle = .rounded
      b.controlSize = .regular
      b.target = self
    }
    askButton.action = #selector(askTapped)
    openButton.action = #selector(openTapped)

    let buttons = NSStackView(views: [askButton, openButton])
    buttons.translatesAutoresizingMaskIntoConstraints = false
    buttons.orientation = .horizontal
    buttons.spacing = 8
    buttons.alignment = .centerY

    let header = NSStackView(views: [titleLabel, badgeLabel])
    header.translatesAutoresizingMaskIntoConstraints = false
    header.orientation = .horizontal
    header.spacing = 10
    header.alignment = .firstBaseline

    let textStack = NSStackView(views: [header, whyLabel, instructionLabel, noteLabel])
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.orientation = .vertical
    textStack.alignment = .leading
    textStack.spacing = 4
    textStack.setCustomSpacing(8, after: whyLabel)

    addSubview(iconView)
    addSubview(textStack)
    addSubview(buttons)

    NSLayoutConstraint.activate([
      iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      iconView.topAnchor.constraint(equalTo: topAnchor, constant: 14),
      iconView.widthAnchor.constraint(equalToConstant: 22),
      iconView.heightAnchor.constraint(equalToConstant: 22),

      textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
      textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      textStack.topAnchor.constraint(equalTo: topAnchor, constant: 12),

      buttons.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.leadingAnchor),
      buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      buttons.topAnchor.constraint(equalTo: textStack.bottomAnchor, constant: 10),
      buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
    ])
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var wantsUpdateLayer: Bool { true }

  override func updateLayer() {
    layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    layer?.cornerRadius = 10
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.separatorColor.cgColor
  }

  @objc private func askTapped() { onAsk?() }
  @objc private func openTapped() { onOpenSettings?() }

  func apply(_ state: PermissionGrant) {
    let symbol = NSImage(systemSymbolName: state.symbolName, accessibilityDescription: state.badge)
    iconView.image = symbol?.withSymbolConfiguration(
      NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
    iconView.contentTintColor = state.isGranted ? .systemGreen : .tertiaryLabelColor
    iconView.toolTip = state.badge

    badgeLabel.stringValue = state.badge
    badgeLabel.textColor = state.isGranted ? .systemGreen : .secondaryLabelColor
    instructionLabel.textColor = state.isGranted ? .secondaryLabelColor : .labelColor
    askButton.isHidden = !kind.canAsk(in: state)
  }
}

final class PermissionsWindowController: NSObject, NSWindowDelegate {
  static let contentWidth: CGFloat = 700
  static let margin: CGFloat = 22

  private let log: (String) -> Void
  private let dir: URL
  private var window: NSWindow?
  private var rows: [PermissionRowView] = []
  private var timer: Timer?
  private var lastStates: [PermissionKind: PermissionGrant] = [:]
  private var activationObserver: NSObjectProtocol?
  var onClose: (() -> Void)?

  init(dir: URL, log: @escaping (String) -> Void = { _ in }) {
    self.dir = dir
    self.log = log
    super.init()
    activationObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.refresh()
    }
  }

  deinit {
    timer?.invalidate()
    if let o = activationObserver { NotificationCenter.default.removeObserver(o) }
  }

  var isVisible: Bool { window?.isVisible ?? false }

  /// Test seam: builds the window (if needed) and returns it without showing it or
  /// activating the app.
  func windowForTesting() -> NSWindow? {
    if window == nil { buildWindow() }
    return window
  }

  private func buildWindow() {
    let width = PermissionsWindowController.contentWidth
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: 640),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false
    )
    w.title = "Skysuit — Allow access"
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.center()

    let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 640))
    root.translatesAutoresizingMaskIntoConstraints = false
    w.contentView = root

    let heading = NSTextField(labelWithString: "Allow Skysuit to reach macOS")
    heading.font = NSFont.systemFont(ofSize: 22, weight: .bold)
    heading.textColor = .labelColor
    heading.translatesAutoresizingMaskIntoConstraints = false

    let lead = NSTextField(
      wrappingLabelWithString:
        "Skysuit uses four switches under System Settings → Privacy & Security. Turn each one on for Skysuit — this screen re-checks itself and a green ✓ appears beside a switch as soon as it is allowed. If Skysuit is not in the list yet, click Ask macOS to add it."
    )
    lead.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    lead.textColor = .secondaryLabelColor
    lead.maximumNumberOfLines = 0
    lead.lineBreakMode = .byWordWrapping
    lead.translatesAutoresizingMaskIntoConstraints = false

    let foot = NSTextField(
      wrappingLabelWithString:
        "Re-open this screen any time by clicking the Skysuit icon in the Dock (or the menu-bar icon → Permissions…)."
    )
    foot.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    foot.textColor = .secondaryLabelColor
    foot.maximumNumberOfLines = 0
    foot.lineBreakMode = .byWordWrapping
    foot.translatesAutoresizingMaskIntoConstraints = false

    rows = PermissionKind.allCases.map { kind in
      let row = PermissionRowView(kind: kind)
      row.onOpenSettings = { [weak self] in
        self?.log("permissions: open settings — \(kind.settingsAnchor)")
        NSWorkspace.shared.open(kind.settingsURL)
      }
      row.onAsk = { [weak self] in
        let asked = PermissionsProbe.request(kind)
        self?.log("permissions: ask macOS for \(kind.rawValue) — requested=\(asked)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.refresh() }
      }
      return row
    }

    // the title-bar X was not enough to tell how to get rid of this
    // first-run screen — a plain Done button at the bottom closes it (Return too).
    let done = ClosureButton.make("Done") { [weak self] in self?.window?.close() }
    done.identifier = NSUserInterfaceItemIdentifier("permissions.done")
    done.keyEquivalent = "\r"
    done.setContentHuggingPriority(.required, for: .horizontal)
    done.setContentCompressionResistancePriority(.required, for: .horizontal)

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let footer = NSStackView(views: [spacer, done])
    footer.translatesAutoresizingMaskIntoConstraints = false
    footer.orientation = .horizontal
    footer.alignment = .centerY

    let stack = NSStackView(views: [heading, lead] + rows + [foot, footer])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.setCustomSpacing(6, after: heading)
    stack.setCustomSpacing(16, after: lead)
    stack.setCustomSpacing(14, after: rows.last ?? lead)
    stack.setCustomSpacing(14, after: foot)
    root.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: PermissionsWindowController.margin),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -PermissionsWindowController.margin),
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: PermissionsWindowController.margin),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -PermissionsWindowController.margin),
      root.widthAnchor.constraint(equalToConstant: width),
    ])
    for row in rows {
      row.widthAnchor.constraint(equalToConstant: width - PermissionsWindowController.margin * 2).isActive = true
    }
    heading.setContentHuggingPriority(.required, for: .vertical)
    lead.widthAnchor.constraint(equalToConstant: width - PermissionsWindowController.margin * 2).isActive = true
    foot.widthAnchor.constraint(equalToConstant: width - PermissionsWindowController.margin * 2).isActive = true
    footer.widthAnchor.constraint(equalToConstant: width - PermissionsWindowController.margin * 2).isActive = true

    root.layoutSubtreeIfNeeded()
    let fit = stack.fittingSize
    w.setContentSize(NSSize(width: width, height: fit.height + PermissionsWindowController.margin * 2))
    w.center()
    window = w
  }

  func show() {
    if window == nil { buildWindow() }
    refresh()
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    startPolling()
    log("permissions: showing the access screen")
  }

  private func startPolling() {
    guard timer == nil else { return }
    let t = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in self?.refresh() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  private func stopPolling() {
    timer?.invalidate()
    timer = nil
  }

  func refresh() {
    for row in rows {
      let state = PermissionsProbe.state(of: row.kind)
      if lastStates[row.kind] != state {
        if let old = lastStates[row.kind], !old.isGranted, state.isGranted {
          log("permissions: \(row.kind.rawValue) allowed — tick shown")
        } else {
          log("permissions: \(row.kind.rawValue) — \(state.rawValue)")
        }
        lastStates[row.kind] = state
        row.apply(state)
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    stopPolling()
    onClose?()
  }

  func windowDidBecomeKey(_ notification: Notification) {
    refresh()
  }
}

enum PermissionsCLI {
  static func run(_ args: [String]) -> Int32? {
    guard args.dropFirst().first == "--permissions" else { return nil }
    let snap = PermissionsProbe.snapshot()
    if let data = try? JSONSerialization.data(withJSONObject: snap, options: [.sortedKeys]),
      let s = String(data: data, encoding: .utf8)
    {
      print(s)
    } else {
      print("{}")
    }
    return 0
  }
}
