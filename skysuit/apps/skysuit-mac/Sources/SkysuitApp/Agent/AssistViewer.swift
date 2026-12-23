import AppKit
import Foundation

/// THE ASSISTER'S SIDE: the ASSISTED SCREEN panel on the
/// ASSISTING Mac. The wearer enters the other Mac's assist id + the 6-char code shown on
/// its screen; the app links on the relay (`POST /api/assist/request/:id/link`), asks for
/// the `screen-view` category (the assisted machine answers its own card — Allow once ·
/// Allow for this session · Deny), then shows the frames it pushes (`GET …/frame`, ~2 s
/// poll) in a floating panel: the machine label + assist id + link state, and a
/// Disconnect control that ends the session on both ends (`POST …/end`, either key).

// MARK: — the pure state (no network, no UI)

enum AssistViewerPhase: Equatable {
  case idle
  case linked(id: String)
  case ended
}

final class AssistViewerModel {
  private(set) var phase: AssistViewerPhase = .idle
  private(set) var requestId: String?
  private(set) var machine: String?
  private(set) var sessionCategories: Set<String> = []
  private(set) var actions: [AssistAction] = []
  private(set) var frame: AssistFrame?
  private(set) var frameAt: Date?
  /// the screen-view category was asked this session (never re-ask a denied card)
  private(set) var askedScreen = false

  var isActive: Bool {
    if case .linked = phase { return true }
    return false
  }

  /// A NEW link starts a NEW session (R150 → R156): everything the previous session
  /// left behind — `askedScreen`, the actions, the session categories, the last frame —
  /// belongs to that session, not this one. Without the reset a SECOND link in the same
  /// app instance never sent the screen-view ask (the first session's `markAsked()` stuck)
  /// and showed the previous frame as if it were live.
  func linked(id: String, machine: String? = nil) {
    phase = .linked(id: id)
    requestId = id
    askedScreen = false
    actions = []
    sessionCategories = []
    frame = nil
    frameAt = nil
    let name = machine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    self.machine = name.isEmpty ? nil : name
  }

  func apply(_ poll: AssistPoll) {
    requestId = poll.request.id
    if let m = poll.request.machine, !m.isEmpty { machine = m }
    sessionCategories = Set(poll.request.sessionCategories ?? [])
    actions = poll.actions
    switch poll.request.status {
    case "ended", "expired": phase = .ended
    case "linked": phase = .linked(id: poll.request.id)
    default: break
    }
  }

  func applyFrame(_ frame: AssistFrame?) {
    guard let frame else { return }
    self.frame = frame
    frameAt = frame.at.flatMap { ISODate.parse($0) } ?? Date()
  }

  /// Ask for `screen-view` once, when linked and no screen action exists yet.
  var needsScreenAsk: Bool {
    guard case .linked = phase else { return false }
    if askedScreen { return false }
    return !actions.contains { AssistText.isScreenCategory($0.category) }
  }

  func markAsked() { askedScreen = true }

  /// Is the assisted machine showing the screen-view card right now?
  var screenCardPending: Bool {
    actions.contains { $0.status == "pending" && AssistText.isScreenCategory($0.category) }
  }

  func end() {
    phase = .ended
  }
}

enum AssistViewerText {
  static let title = "ASSISTED SCREEN"

  static func machineLine(machine: String?, id: String?) -> String {
    let name = machine?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let who = name.isEmpty ? "remote Mac" : name
    guard let id, !id.isEmpty else { return who }
    return "\(who) · assist \(id)"
  }

  static func status(phase: AssistViewerPhase, frameAge: Double?, asking: Bool) -> String {
    switch phase {
    case .idle: return "not connected"
    case .ended: return "ended"
    case .linked:
      if let frameAge { return "live · \(AgentViewText.age(frameAge))" }
      return asking ? "asking to see the screen…" : "waiting for screen…"
    }
  }

  /// The Link prompt's plain-English error for a relay failure.
  static func linkError(_ code: String, status: Int) -> String {
    switch code {
    case "bad_code": return "Wrong code — check the 6 characters on the other Mac."
    case "code_burned": return "Too many wrong codes — that request is burned. Raise a new one."
    case "expired": return "That request expired — raise a new one on the other Mac."
    case "not_open": return "That request is already linked or ended."
    case "not_found": return "No assist request with that id."
    case "rate": return "Too many attempts — wait a minute and try again."
    default: return "Could not link (\(code.isEmpty ? "http_\(status)" : code))."
    }
  }
}

// MARK: — the ASSISTED SCREEN panel

final class AssistScreenPanelController {
  private let log: (String) -> Void
  private var panel: NSPanel?
  private let titleLabel = NSTextField(labelWithString: AssistViewerText.title)
  private let machineLabel = NSTextField(labelWithString: "")
  private let statusLabel = NSTextField(labelWithString: "")
  private let imageView = NSImageView()
  var onDisconnect: (() -> Void)?

  init(log: @escaping (String) -> Void = { _ in }) { self.log = log }

  static let width: CGFloat = 660
  static let height: CGFloat = 500

  /// Refresh the header + the frame; opens the panel the first time.
  func update(machine: String?, id: String?, status: String, frame: AssistFrame?) {
    let panel = build()
    machineLabel.stringValue = AssistViewerText.machineLine(machine: machine, id: id)
    statusLabel.stringValue = status
    if let frame, let data = Data(base64Encoded: frame.jpegB64), let image = NSImage(data: data) {
      imageView.image = image
    }
    if !panel.isVisible {
      let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
      let bounds = screen ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
      panel.setFrame(
        NSRect(
          x: bounds.midX - Self.width / 2, y: bounds.maxY - Self.height - 80,
          width: Self.width, height: Self.height), display: true)
      panel.makeKeyAndOrderFront(nil)
      log("assist: ASSISTED SCREEN panel up")
    }
  }

  func hide() {
    panel?.orderOut(nil)
  }

  private func build() -> NSPanel {
    if let panel { return panel }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
      styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
    panel.title = AssistViewerText.title
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.minSize = NSSize(width: 420, height: 320)
    panel.backgroundColor = .windowBackgroundColor
    panel.hidesOnDeactivate = false

    let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
    panel.contentView = content

    titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .bold)
    titleLabel.textColor = .labelColor
    titleLabel.translatesAutoresizingMaskIntoConstraints = false

    machineLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    machineLabel.textColor = .secondaryLabelColor
    machineLabel.lineBreakMode = .byTruncatingMiddle
    machineLabel.translatesAutoresizingMaskIntoConstraints = false

    statusLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    statusLabel.textColor = .secondaryLabelColor
    statusLabel.alignment = .right
    statusLabel.translatesAutoresizingMaskIntoConstraints = false

    let disconnect = ClosureButton.make("Disconnect") { [weak self] in self?.onDisconnect?() }

    imageView.imageScaling = .scaleProportionallyDown
    imageView.imageAlignment = .alignCenter
    imageView.wantsLayer = true
    imageView.layer?.backgroundColor = NSColor(white: 0.06, alpha: 1.0).cgColor
    imageView.layer?.cornerRadius = 6
    imageView.layer?.masksToBounds = true
    imageView.translatesAutoresizingMaskIntoConstraints = false

    content.addSubview(titleLabel)
    content.addSubview(machineLabel)
    content.addSubview(statusLabel)
    content.addSubview(disconnect)
    content.addSubview(imageView)
    NSLayoutConstraint.activate([
      titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
      machineLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      machineLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
      machineLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -8),
      statusLabel.trailingAnchor.constraint(equalTo: disconnect.leadingAnchor, constant: -10),
      statusLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
      disconnect.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      disconnect.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
      imageView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
      imageView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
      imageView.topAnchor.constraint(equalTo: machineLabel.bottomAnchor, constant: 10),
      imageView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
    ])
    self.panel = panel
    return panel
  }
}

// MARK: — the link prompt (assist id + 6-char code)

final class AssistLinkPromptController: NSObject {
  private let log: (String) -> Void
  private var panel: NSPanel?
  private let idField = NSTextField()
  private let codeField = NSTextField()
  private let errorLabel = NSTextField(wrappingLabelWithString: "")
  var onLink: ((String, String) -> Void)?

  init(log: @escaping (String) -> Void = { _ in }) {
    self.log = log
    super.init()
  }

  static let width: CGFloat = 380

  func show() {
    let panel = build()
    idField.stringValue = ""
    codeField.stringValue = ""
    errorLabel.stringValue = ""
    let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    let bounds = screen ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    panel.setFrame(
      NSRect(x: bounds.midX - Self.width / 2, y: bounds.maxY - 240, width: Self.width, height: 180),
      display: true)
    NSApp.activate(ignoringOtherApps: true)
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(idField)
    log("assist: link prompt open")
  }

  func showError(_ text: String) {
    errorLabel.stringValue = text
  }

  func hide() {
    panel?.orderOut(nil)
  }

  @objc private func submit() {
    let id = idField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let code = codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty, !code.isEmpty else {
      errorLabel.stringValue = "Enter the assist id and the 6-char code."
      return
    }
    onLink?(id, code)
  }

  @objc private func cancel() {
    hide()
  }

  private func configure(_ f: NSTextField, placeholder: String, size: CGFloat) {
    f.placeholderString = placeholder
    f.font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    f.isEditable = true
    f.isSelectable = true
    f.isBordered = true
    f.usesSingleLineMode = true
    f.translatesAutoresizingMaskIntoConstraints = false
    f.target = self
    f.action = #selector(submit)
  }

  private func build() -> NSPanel {
    if let panel { return panel }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 180),
      styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
    panel.title = "Assist another Mac"
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.hidesOnDeactivate = false

    let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 180))
    panel.contentView = content

    let hint = NSTextField(
      wrappingLabelWithString:
        "Enter the assist id and the 6-char code shown on the other Mac. It will ask its owner to let you see the screen."
    )
    hint.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    hint.textColor = .secondaryLabelColor
    hint.translatesAutoresizingMaskIntoConstraints = false

    configure(idField, placeholder: "Assist id (10 hex)", size: 13)
    configure(codeField, placeholder: "6-char code", size: 16)

    errorLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    errorLabel.textColor = .systemRed
    errorLabel.translatesAutoresizingMaskIntoConstraints = false

    let link = ClosureButton.make("Link") { [weak self] in self?.submit() }
    let cancel = ClosureButton.make("Cancel") { [weak self] in self?.cancel() }
    let buttons = NSStackView(views: [cancel, link])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    buttons.translatesAutoresizingMaskIntoConstraints = false

    content.addSubview(hint)
    content.addSubview(idField)
    content.addSubview(codeField)
    content.addSubview(errorLabel)
    content.addSubview(buttons)
    NSLayoutConstraint.activate([
      hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      hint.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
      idField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      idField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      idField.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
      codeField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      codeField.topAnchor.constraint(equalTo: idField.bottomAnchor, constant: 8),
      codeField.widthAnchor.constraint(equalToConstant: 140),
      buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      buttons.centerYAnchor.constraint(equalTo: codeField.centerYAnchor),
      errorLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
      errorLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
      errorLabel.topAnchor.constraint(equalTo: codeField.bottomAnchor, constant: 6),
    ])
    self.panel = panel
    return panel
  }
}

// MARK: — the viewer controller (link → ask screen-view → poll frames → disconnect)

final class AssistViewerController {
  private let log: (String) -> Void
  private let relay: AssistRelay
  let model = AssistViewerModel()

  private var key: String?
  private var pollTimer: Timer?
  private var polling = false
  private var linking = false
  private var panel: AssistScreenPanelController?
  private var prompt: AssistLinkPromptController?

  init(relay: AssistRelay? = nil, log: @escaping (String) -> Void = { _ in }) {
    self.relay = relay ?? AssistRelayClient()
    self.log = log
  }

  var isActive: Bool { model.isActive }

  /// WHO is assisting, as the assisted Mac's indicator shows it: this Mac's name.
  func assisterName() -> String {
    let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return name.isEmpty ? "Skysuit" : name
  }

  /// The menu entry: ask for the assist id + the 6-char code.
  func promptLink() {
    linkPrompt().show()
  }

  private func linkPrompt() -> AssistLinkPromptController {
    if let prompt { return prompt }
    let controller = AssistLinkPromptController(log: log)
    controller.onLink = { [weak self] id, code in self?.link(id: id, code: code) }
    prompt = controller
    return controller
  }

  private func panelController() -> AssistScreenPanelController {
    if let panel { return panel }
    let controller = AssistScreenPanelController(log: log)
    controller.onDisconnect = { [weak self] in self?.disconnect() }
    panel = controller
    return controller
  }

  /// Link with the assisted Mac's id + the 6-char code it shows; then open the panel.
  func link(id rawId: String, code rawCode: String) {
    let id = rawId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty, !code.isEmpty, !linking else { return }
    linking = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.linking = false }
      do {
        let linked = try await self.relay.link(id: id, code: code, name: self.assisterName())
        self.key = linked.key
        self.model.linked(id: id, machine: nil)
        self.log("assist: linked as the assister to \(id) (as \(self.assisterName()))")
        self.prompt?.hide()
        self.refreshPanel()
        self.pollOnce()
        self.startPolling()
      } catch let error as AssistRelayError {
        self.log("assist: link failed — \(error.code)")
        self.linkPrompt().showError(AssistViewerText.linkError(error.code, status: error.status))
      } catch {
        self.log("assist: link failed — \(error.localizedDescription)")
        self.linkPrompt().showError(error.localizedDescription)
      }
    }
  }

  private func startPolling() {
    pollTimer?.invalidate()
    let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in self?.pollOnce() }
    RunLoop.main.add(t, forMode: .common)
    pollTimer = t
  }

  func pollOnce() {
    guard let key, let id = model.requestId, model.isActive, !polling else { return }
    polling = true
    Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.polling = false }
      do {
        let poll = try await self.relay.poll(id: id, key: key)
        self.model.apply(poll)
        if self.model.needsScreenAsk {
          self.model.markAsked()
          do {
            _ = try await self.relay.ask(id: id, key: key, category: "screen-view")
          } catch {
            self.log("assist: screen-view ask failed — \(error.localizedDescription)")
          }
        }
        if !self.model.isActive {
          self.finish()
          return
        }
        if let frame = try await self.relay.fetchFrame(id: id, key: key) {
          self.model.applyFrame(frame)
        }
        self.refreshPanel()
      } catch {
        self.log("assist: poll failed — \(error.localizedDescription)")
      }
    }
  }

  /// The Disconnect control: end the session on the relay (the assisted side sees ended too).
  func disconnect() {
    guard let key, let id = model.requestId, model.isActive else {
      finish()
      return
    }
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        try await self.relay.end(id: id, key: key)
        self.log("assist: session \(id) ended from the assister's panel")
      } catch {
        self.log("assist: disconnect failed — \(error.localizedDescription)")
      }
      self.finish()
    }
  }

  private func finish() {
    model.end()
    pollTimer?.invalidate()
    pollTimer = nil
    key = nil
    panel?.hide()
  }

  /// Hide everything (app termination).
  func stop() {
    pollTimer?.invalidate()
    pollTimer = nil
    panel?.hide()
    prompt?.hide()
  }

  private func refreshPanel() {
    guard model.requestId != nil || model.isActive else { return }
    let age = model.frameAt.map { Date().timeIntervalSince($0) }
    panelController().update(
      machine: model.machine, id: model.requestId,
      status: AssistViewerText.status(
        phase: model.phase, frameAge: age, asking: model.screenCardPending),
      frame: model.frame)
  }
}
