import AppKit
import Foundation

/// The palette of the picked design tile as
/// A near-white #F8F8F8 window, a
/// #F7F7F7 sidebar, #FEFEFE cards with a 1 px #E1E2E3 hairline and ONE vivid #0665F2 blue —
/// not the muddy #ECECEC system window grey with washed-out control tints. Light values are
/// the tile's own; dark mode gets a near-black twin so the page still reads on a dark Mac.
enum TilePalette {
  static func rgb(_ hex: UInt32) -> NSColor {
    NSColor(
      srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }

  static func dual(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    }
  }

  static let page = dual(rgb(0xF8F8F8), rgb(0x1E1E20))
  static let sidebar = dual(rgb(0xF7F7F7), rgb(0x232326))
  static let card = dual(rgb(0xFEFEFE), rgb(0x2A2A2D))
  static let cardBorder = dual(rgb(0xE1E2E3), rgb(0x3A3A3E))
  static let divider = dual(rgb(0xE1E2E2), rgb(0x3A3A3E))
  static let accent = dual(rgb(0x0665F2), rgb(0x3B8BFF))
  static let accentTint = dual(rgb(0xEAF1FE), rgb(0x1B2A44))
  static let badgeIdle = dual(rgb(0x9FA1A6), rgb(0x6E6E73))
  static let tray = dual(rgb(0xF6F7F9), rgb(0x333338))
  static let field = dual(rgb(0xFFFFFF), rgb(0x1E1E20))
  static let green = dual(rgb(0x2FB344), rgb(0x30D158))
  static let ink = dual(rgb(0x1C1C1E), .labelColor)
  static let inkSoft = dual(rgb(0x6E6E73), .secondaryLabelColor)
}

/// The provider picker of the design tile: the selected provider is a solid
/// blue rounded segment with white text, the rest are quiet labels on the card. macOS's
/// NSSegmentedControl draws only a grey pill for the selection on this macOS (in every
/// segment style, and `selectedSegmentBezelColor` is ignored), which is not the tile's look —
/// so the page carries its own segmented row.
final class TileSegmentedControl: NSControl {
  private(set) var labels: [String]
  var segmentCount: Int { labels.count }
  var selectedSegment: Int {
    didSet { paint() }
  }

  private var wrappers: [NSView] = []
  private var fields: [NSTextField] = []
  private var dividers: [NSView] = []

  init(labels: [String], selected: Int, target: AnyObject?, action: Selector?) {
    self.labels = labels
    self.selectedSegment = max(0, min(selected, labels.count - 1))
    super.init(frame: .zero)
    self.target = target
    self.action = action
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.borderWidth = 1
    layer?.borderColor = TilePalette.cardBorder.cgColor
    layer?.backgroundColor = TilePalette.field.cgColor
    layer?.masksToBounds = true

    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = 0
    for title in labels {
      let wrap = NSView()
      wrap.translatesAutoresizingMaskIntoConstraints = false
      wrap.wantsLayer = true
      let field = NSTextField(labelWithString: title)
      field.translatesAutoresizingMaskIntoConstraints = false
      field.alignment = .center
      wrap.addSubview(field)
      let divider = NSView()
      divider.translatesAutoresizingMaskIntoConstraints = false
      divider.wantsLayer = true
      divider.layer?.backgroundColor = TilePalette.cardBorder.cgColor
      wrap.addSubview(divider)
      NSLayoutConstraint.activate([
        field.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 8),
        field.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -8),
        field.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 6),
        field.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -6),
        divider.leadingAnchor.constraint(equalTo: wrap.leadingAnchor),
        divider.topAnchor.constraint(equalTo: wrap.topAnchor),
        divider.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
        divider.widthAnchor.constraint(equalToConstant: 1),
      ])
      wrappers.append(wrap)
      fields.append(field)
      dividers.append(divider)
      stack.addArrangedSubview(wrap)
    }
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    paint()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  private func paint() {
    for (index, wrap) in wrappers.enumerated() {
      let chosen = index == selectedSegment
      wrap.layer?.backgroundColor = (chosen ? TilePalette.accent : NSColor.clear).cgColor
      fields[index].font = NSFont.systemFont(ofSize: 12, weight: chosen ? .semibold : .medium)
      fields[index].textColor = chosen ? .white : TilePalette.ink
      dividers[index].isHidden =
        index == 0 || chosen || index - 1 == selectedSegment
    }
  }

  /// Select a segment and fire the action, exactly as a click does.
  func choose(_ index: Int) {
    guard index >= 0, index < labels.count else { return }
    selectedSegment = index
    if let action { NSApp.sendAction(action, to: target, from: self) }
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    for (index, wrap) in wrappers.enumerated() where wrap.frame.contains(point) {
      choose(index)
      return
    }
  }
}

/// The tile's buttons: a solid #0665F2 primary with white semibold text and
/// a white secondary with a hairline border. AppKit's `bezelColor` only paints while the app
/// is the active application — the offscreen render (and any inactive window) drew the
/// primary washed-out grey instead of the tile's blue — so the page paints its own.
final class TileButton: NSButton {
  enum Kind { case primary, secondary }

  var handler: (() -> Void)?
  private let kind: Kind

  init(title: String, kind: Kind, handler: @escaping () -> Void) {
    self.kind = kind
    self.handler = handler
    super.init(frame: .zero)
    self.title = title
    target = self
    action = #selector(fire)
    isBordered = false
    setButtonType(.momentaryPushIn)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.borderWidth = kind == .secondary ? 1 : 0
    layer?.borderColor = TilePalette.cardBorder.cgColor
    paint()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var isEnabled: Bool {
    didSet { paint() }
  }

  override var intrinsicContentSize: NSSize {
    let size = attributedTitle.size()
    let pad: CGFloat = kind == .primary ? 34 : 26
    return NSSize(width: ceil(size.width) + pad, height: 30)
  }

  private func paint() {
    let enabled = isEnabled
    switch kind {
    case .primary:
      layer?.backgroundColor =
        (enabled ? TilePalette.accent : TilePalette.accent.withAlphaComponent(0.35)).cgColor
    case .secondary:
      layer?.backgroundColor = TilePalette.field.cgColor
    }
    let color: NSColor
    switch kind {
    case .primary: color = NSColor.white.withAlphaComponent(enabled ? 1 : 0.8)
    case .secondary: color = enabled ? TilePalette.ink : TilePalette.inkSoft
    }
    attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: kind == .primary ? .semibold : .regular),
        .foregroundColor: color,
      ])
    invalidateIntrinsicContentSize()
  }

  @objc private func fire() { handler?() }
}

final class AgentSetupWindowController: NSObject, NSWindowDelegate {
  static let width: CGFloat = 880
  static let height: CGFloat = 700
  /// The step sidebar's width.
  private static let sidebarWidth: CGFloat = 210

  private let root: URL
  private let log: (String) -> Void
  private let skinPool: () -> [SkinManifest]
  private let modelSetup: AgentSetupModel
  private var window: NSWindow?
  private var primaryButton: NSButton?

  /// The line above the footer that names what still stands between the user and Activate
  /// (empty = hidden).
  private let footerHint = NSTextField(wrappingLabelWithString: "")

  /// whether creating the agent also makes it the active one (on by default).
  private let activateCheckbox = NSButton(
    checkboxWithTitle: "Activate the agent right away", target: nil, action: nil)

  /// The (provider, model, name, key choice, key) tuple the isolated request passed for — a
  /// later change to any of them makes that pass stale, so Activate asks for a re-test.
  private var passedSignature: String?

  // Audio echo (its own mic tap, like Settings → Echo tests).
  private let audio = EchoTestAudio()
  private var transcriber: EchoTranscriber?
  private var echoTimer: Timer?
  private var echoHolding = false
  private var echoCapturing = false
  private var echoPcm: [Int16] = []
  private var echoSession = 0
  private var echoRequest = 0
  private var echoInFlight = false
  private let echoStatus = NSTextField(wrappingLabelWithString: "")
  private let echoHold = HoldButton(title: "Hold to say a phrase")
  private let echoSetupButton = NSButton(title: "Set up audio stack…", target: nil, action: nil)
  private let echoNoteLabel = settingsSmall("")

  // ASR readiness: the audio echo stays gated until the ASR can actually
  // transcribe, and Set up audio stack installs the local Whisper model + wires the config.
  private var asrSettings = EchoAsrSettings()
  private var asrProblem: String?
  private var asrChecked = false
  private var readinessTimer: Timer?
  private var setupRunning = false
  private var setupProcess: AudioCLIProcess?
  /// Test seam: is something listening on host:port?
  var portProbe: (String, Int) -> Bool = { LocalPortProbe.isListening(host: $0, port: $1) }

  // Isolated request (the basic prompt test).
  private let requestField = NSTextField(string: "Reply with one short sentence: you are ready.")
  private let requestReply = NSTextField(wrappingLabelWithString: "")
  private let requestStatus = NSTextField(wrappingLabelWithString: "")
  private var requestInFlight = false

  // Optional: spoken reply.
  private let spokenStatus = NSTextField(wrappingLabelWithString: "")

  // Optional: vision — one screenshot → the draft's model → its reply.
  private let visionStatus = NSTextField(wrappingLabelWithString: "")
  private let visionReply = NSTextField(wrappingLabelWithString: "")
  private var visionInFlight = false

  // Model autocomplete: the combo box's source and delegate (both held
  // weakly by AppKit, so the page keeps them alive while the field is on screen).
  private var modelSource: ModelComboSource?
  private var modelDelegate: ModelComboDelegate?

  /// Called once the roster was written with the new agent (active or saved inactive).
  var onSaved: ((AgentRecord, AgentRoster) -> Void)?

  /// the "Set up audio stack…" button opens the Audio stack window
  /// (an independent, non-modal wizard) instead of installing inline.
  var onOpenAudioSetup: (() -> Void)?

  init(
    root: URL, roster: AgentRoster, skinPool: @escaping () -> [SkinManifest],
    log: @escaping (String) -> Void = { _ in }, editing: AgentRecord? = nil
  ) {
    self.root = root
    self.log = log
    self.skinPool = skinPool
    // Edit: reopen the page prefilled from the record — name, provider, model and
    // effective skin. A custom key saved for this agent (and this provider's kind) selects
    // "Use a key for this agent"; otherwise the saved system key stands.
    let draft: AgentSetupDraft
    if let editing {
      let dir = SkysuitPaths.dataDir(root: root)
      let kind = editing.preset.apiKey
      let entry = AgentKeyStore.entry(for: editing.id, in: dir)
      let custom = kind != nil && entry?.kind == kind?.rawValue
      draft = AgentSetupModel.draft(for: editing, keyChoice: custom ? .custom : .system)
    } else {
      draft = AgentSetupDraft()
    }
    self.modelSetup = AgentSetupModel(roster: roster, draft: draft, editing: editing)
    super.init()
    if editing != nil {
      // The saved record already passed its connection test when it was created: the gate
      // starts open, and primaryPressed asks for a re-test only when the connection fields
      // (provider, model, key) actually changed.
      modelSetup.markRequest(passed: true)
      passedSignature = requestSignature()
    }
    audio.onPlaybackEnded = { [weak self] in
      guard let self else { return }
      _ = self.audio.drain()
      self.echoStatus.stringValue = "Heard and echoed back through your speakers."
      self.echoStatus.textColor = .systemGreen
    }
  }

  private var dataDir: URL { SkysuitPaths.dataDir(root: root) }
  private var setup: AgentSetupModel { modelSetup }

  func show() {
    if window == nil { buildWindow() }
    rebuild()
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    log("agent setup: showing the New agent page")
  }

  /// Test seam (the same shape `PermissionsWindowController.windowForTesting` uses): build the
  /// page offscreen without showing or activating the app.
  func windowForTesting() -> NSWindow? {
    if window == nil { buildWindow() }
    rebuild()
    return window
  }

  private func buildWindow() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false)
    w.title = setup.isEditing ? "Edit Agent" : "New Agent"
    w.isReleasedWhenClosed = false
    w.backgroundColor = TilePalette.page
    w.delegate = self
    // Fixed width: the card column scrolls inside the pane, so the window may
    // be dragged taller or shorter but never wider than the form grid.
    w.contentMinSize = NSSize(width: Self.width, height: 520)
    w.contentMaxSize = NSSize(width: Self.width, height: 2400)
    w.center()
    window = w
  }

  func windowWillClose(_ notification: Notification) {
    stopEcho()
    readinessTimer?.invalidate()
    readinessTimer = nil
    if setupRunning {
      setupProcess?.terminate()
      setupProcess = nil
      setupRunning = false
      log("agent setup: setup audio stack stopped (page closed mid-install)")
    }
  }

  deinit {
    readinessTimer?.invalidate()
  }

  // MARK: — the one page

  /// The fixed main pane width: the window minus the 210 pt step sidebar.
  private static let paneWidth = width - sidebarWidth
  /// The main pane's usable width: the window minus the 210 pt step sidebar and the pane's
  /// 24 pt margins either side.
  private static let pageWidth = paneWidth - 24 - 24
  /// A card's inner content width: page width minus the card's 16 pt insets either side.
  private static let cardInnerWidth = pageWidth - 16 - 16

  /// Wrap the card column in a vertical scroll view whose document is top-pinned. Same shape as SettingsPanel's `scrollWrap`.
  private func scrollWrap(_ content: NSView) -> NSScrollView {
    let doc = FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(content)
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      content.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
      content.topAnchor.constraint(equalTo: doc.topAnchor),
      content.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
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

  private func rebuild() {
    guard let window else { return }
    let content = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
    content.wantsLayer = true
    content.layer?.backgroundColor = TilePalette.page.cgColor
    window.contentView = content

    let sidebar = buildStepSidebar()
    sidebar.translatesAutoresizingMaskIntoConstraints = false
    sidebar.wantsLayer = true
    sidebar.layer?.backgroundColor = TilePalette.sidebar.cgColor

    let main = NSStackView()
    main.translatesAutoresizingMaskIntoConstraints = false
    main.orientation = .vertical
    main.alignment = .leading
    main.spacing = 14
    main.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 20, right: 24)

    let page = buildCompactPage()
    main.addArrangedSubview(page)
    page.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true

    let scroll = scrollWrap(main)

    // What still stands between the user and Create, right above the footer.
    footerHint.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    footerHint.textColor = .secondaryLabelColor
    footerHint.maximumNumberOfLines = 0
    footerHint.lineBreakMode = .byWordWrapping
    footerHint.isHidden = true
    footerHint.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true

    // The action bar stays pinned at the bottom of the pane while the cards scroll above it.
    let footer = buildFooter()
    footer.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true
    let bottomBar = NSStackView(views: [footerHint, footer])
    bottomBar.translatesAutoresizingMaskIntoConstraints = false
    bottomBar.orientation = .vertical
    bottomBar.alignment = .leading
    bottomBar.spacing = 10
    bottomBar.edgeInsets = NSEdgeInsets(top: 8, left: 24, bottom: 20, right: 24)

    let mainPane = NSView()
    mainPane.translatesAutoresizingMaskIntoConstraints = false
    mainPane.addSubview(scroll)
    mainPane.addSubview(bottomBar)
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: mainPane.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
      bottomBar.leadingAnchor.constraint(equalTo: mainPane.leadingAnchor),
      bottomBar.trailingAnchor.constraint(equalTo: mainPane.trailingAnchor),
      bottomBar.bottomAnchor.constraint(equalTo: mainPane.bottomAnchor),
    ])

    let root = NSStackView(views: [sidebar, mainPane])
    root.translatesAutoresizingMaskIntoConstraints = false
    root.orientation = .horizontal
    root.alignment = .top
    root.spacing = 0
    content.addSubview(root)
    NSLayoutConstraint.activate([
      root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      root.topAnchor.constraint(equalTo: content.topAnchor),
      root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      sidebar.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),
      mainPane.widthAnchor.constraint(equalToConstant: Self.paneWidth),
      mainPane.heightAnchor.constraint(equalTo: content.heightAnchor),
    ])

    // The 1 pt rule between the step sidebar and the main pane.
    let rule = NSView()
    rule.translatesAutoresizingMaskIntoConstraints = false
    rule.wantsLayer = true
    rule.layer?.backgroundColor = TilePalette.divider.cgColor
    content.addSubview(rule)
    NSLayoutConstraint.activate([
      rule.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.sidebarWidth),
      rule.topAnchor.constraint(equalTo: content.topAnchor),
      rule.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      rule.widthAnchor.constraint(equalToConstant: 1),
    ])

    refreshFooter()
    fitWindowToScreen()
  }

  /// The card column scrolls, so the window no longer grows to the page's own
  /// height — keep the opening size inside the screen it opens on.
  private func fitWindowToScreen() {
    guard let window else { return }
    let visible = window.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? Self.height
    let target = min(Self.height, max(520, visible - 80))
    if abs(window.contentRect(forFrameRect: window.frame).height - target) > 1 {
      window.setContentSize(NSSize(width: Self.width, height: target))
    }
  }

  // MARK: — the compact page's single card

  // MARK: — the step sidebar 

  /// One row of the step sidebar: a numbered badge, the step's name, and — when the step is
  /// done — a green check; the active step carries the accent tint and a left accent bar.
  private final class SetupStepRow: NSView {
    enum State { case done, active, inactive }

    init(number: Int, title: String, state: State) {
      super.init(frame: .zero)
      translatesAutoresizingMaskIntoConstraints = false
      wantsLayer = true
      layer?.cornerRadius = 8
      layer?.masksToBounds = true
      layer?.borderWidth = 1
      switch state {
      case .done:
        // The tile: a white row with a crisp 1 px blue border, a blue number badge and a green
        // ring check on the right.
        layer?.backgroundColor = TilePalette.card.cgColor
        layer?.borderColor = TilePalette.accent.cgColor
      case .active:
        // The step being worked on: the blue tint, no outline, and the 3 pt blue bar on the
        // left edge (it is the row's own layer border, drawn in the accent colour).
        layer?.backgroundColor = TilePalette.accentTint.cgColor
        layer?.borderWidth = 0
      case .inactive:
        layer?.backgroundColor = TilePalette.card.cgColor
        layer?.borderColor = TilePalette.cardBorder.cgColor
      }

      let badge = NSView()
      badge.translatesAutoresizingMaskIntoConstraints = false
      badge.wantsLayer = true
      badge.layer?.cornerRadius = 12
      badge.layer?.backgroundColor =
        (state == .inactive ? TilePalette.badgeIdle : TilePalette.accent).cgColor
      let numberLabel = NSTextField(labelWithString: "\(number)")
      numberLabel.font = NSFont.systemFont(ofSize: 12, weight: .bold)
      numberLabel.textColor = .white
      numberLabel.alignment = .center
      numberLabel.translatesAutoresizingMaskIntoConstraints = false
      badge.addSubview(numberLabel)
      NSLayoutConstraint.activate([
        badge.widthAnchor.constraint(equalToConstant: 24),
        badge.heightAnchor.constraint(equalToConstant: 24),
        numberLabel.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
        numberLabel.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
      ])

      let label = NSTextField(labelWithString: title)
      label.font = NSFont.systemFont(ofSize: 13, weight: state == .inactive ? .regular : .semibold)
      label.textColor = state == .inactive ? TilePalette.inkSoft : TilePalette.ink

      let stack = NSStackView(views: [badge, label])
      stack.translatesAutoresizingMaskIntoConstraints = false
      stack.orientation = .horizontal
      stack.alignment = .centerY
      stack.spacing = 10
      addSubview(stack)
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
        stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      ])

      if state == .done {
        // The tile's done mark is a green ring with a check inside it, not a bare tick.
        let ring = NSView()
        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.wantsLayer = true
        ring.layer?.cornerRadius = 9
        ring.layer?.borderWidth = 1.5
        ring.layer?.borderColor = TilePalette.green.cgColor
        let check = NSTextField(labelWithString: "✓")
        check.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        check.textColor = TilePalette.green
        check.alignment = .center
        check.translatesAutoresizingMaskIntoConstraints = false
        ring.addSubview(check)
        addSubview(ring)
        NSLayoutConstraint.activate([
          ring.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
          ring.centerYAnchor.constraint(equalTo: centerYAnchor),
          ring.widthAnchor.constraint(equalToConstant: 18),
          ring.heightAnchor.constraint(equalToConstant: 18),
          check.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
          check.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
        ])
      }
      if state == .active {
        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.wantsLayer = true
        bar.layer?.backgroundColor = TilePalette.accent.cgColor
        bar.layer?.cornerRadius = 1.5
        addSubview(bar)
        NSLayoutConstraint.activate([
          bar.leadingAnchor.constraint(equalTo: leadingAnchor),
          bar.topAnchor.constraint(equalTo: topAnchor),
          bar.bottomAnchor.constraint(equalTo: bottomAnchor),
          bar.widthAnchor.constraint(equalToConstant: 3),
        ])
      }

      heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
  }

  /// Which of the five steps is the one still being worked on: the first unsatisfied step.
  /// 0 Provider · 1 API key · 2 Model · 3 Test · 4 Create.
  private func activeStepIndex() -> Int {
    var keyReady = true
    if let kind = setup.draft.keyKind {
      switch setup.draft.keyChoice {
      case .custom:
        // Edit: a custom key saved for this agent stands while the field is empty.
        let saved =
          setup.isEditing
          && AgentKeyStore.entry(for: setup.draftAgentId, in: dataDir)?.kind == kind.rawValue
        keyReady = !setup.draft.apiKey.isEmpty || saved
      case .system:
        if case .missing = ApiKeyStore.state(of: kind, in: dataDir) { keyReady = false }
      }
    }
    let satisfied = [true, keyReady, true, setup.establishment.requestPassed, false]
    return satisfied.firstIndex(of: false) ?? satisfied.count - 1
  }

  private func buildStepSidebar() -> NSView {
    let titles = ["Provider", "API Key", "Model", "Test", setup.isEditing ? "Save" : "Create"]
    let active = activeStepIndex()
    var rows: [NSView] = []
    for (index, title) in titles.enumerated() {
      let state: SetupStepRow.State =
        index < active ? .done : (index == active ? .active : .inactive)
      let row = SetupStepRow(number: index + 1, title: title, state: state)
      row.widthAnchor.constraint(equalToConstant: Self.sidebarWidth - 28).isActive = true
      rows.append(row)
    }
    let stack = NSStackView(views: rows)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10

    let wrap = NSView()
    wrap.translatesAutoresizingMaskIntoConstraints = false
    wrap.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 14),
      stack.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -14),
      stack.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 20),
    ])
    return wrap
  }

  private func providerSegmentTitle(_ preset: ModelProviderPreset) -> String {
    switch preset {
    case .local: return "Local"
    case .openrouter: return "OpenRouter"
    case .gemini: return "Gemini"
    case .openai: return "OpenAI"
    case .anthropic: return "Anthropic"
    }
  }

  /// The card shell of the picked tile: #FEFEFE on the #F8F8F8 page, a 1 px #E1E2E3 hairline,
  /// 10 pt corners and 16 pt insets (setting `cardInnerWidth`).
  private func sectionCard(_ inner: NSView) -> NSView {
    let card = NSView()
    card.translatesAutoresizingMaskIntoConstraints = false
    card.wantsLayer = true
    card.layer?.backgroundColor = TilePalette.card.cgColor
    card.layer?.cornerRadius = 10
    card.layer?.borderWidth = 1
    card.layer?.borderColor = TilePalette.cardBorder.cgColor
    inner.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(inner)
    NSLayoutConstraint.activate([
      inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
      inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
      inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
      inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
    ])
    card.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true
    return card
  }

  /// A section head on the New agent page.
  private func sectionTitle(_ text: String) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
    l.textColor = TilePalette.ink
    return l
  }

  /// A quiet caption under a section's control.
  private func sectionCaption(_ text: String) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: text)
    l.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    l.textColor = TilePalette.inkSoft
    l.maximumNumberOfLines = 0
    l.lineBreakMode = .byWordWrapping
    l.translatesAutoresizingMaskIntoConstraints = false
    l.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    return l
  }

  /// A field's own label above it ("Agent Name").
  private func fieldLabel(_ text: String) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = NSFont.systemFont(ofSize: 13, weight: .medium)
    l.textColor = TilePalette.ink
    return l
  }

  /// A quiet inset panel (the API key box): a rounded, bordered tray inside a card.
  private func insetBox(_ inner: NSView) -> NSView {
    let box = NSView()
    box.translatesAutoresizingMaskIntoConstraints = false
    box.wantsLayer = true
    box.layer?.cornerRadius = 8
    box.layer?.borderWidth = 1
    box.layer?.borderColor = TilePalette.cardBorder.cgColor
    box.layer?.backgroundColor = TilePalette.tray.cgColor
    inner.translatesAutoresizingMaskIntoConstraints = false
    box.addSubview(inner)
    NSLayoutConstraint.activate([
      inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
      inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
      inner.topAnchor.constraint(equalTo: box.topAnchor, constant: 10),
      inner.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
    ])
    return box
  }

  /// The Provider card: the section label + caption on the left, the provider segments on the
  /// right (design: gpt-5.4-image-2 · direction 3).
  private func providerCardContent(control: NSView) -> NSView {
    let title = sectionTitle("Provider")
    let caption = NSTextField(labelWithString: "Choose where this agent sends requests.")
    caption.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    caption.textColor = TilePalette.inkSoft
    let left = NSStackView(views: [title, caption])
    left.orientation = .vertical
    left.alignment = .leading
    left.spacing = 3

    let spacer = NSView()
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let row = NSStackView(views: [left, spacer, control])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 0
    row.setCustomSpacing(10, after: left)
    row.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    return row
  }

  private func buildCompactPage() -> NSView {
    let lead = settingsLead(
      setup.isEditing
        ? "Change the agent's name, provider, model or skin, test it, and save."
        : "Set up a provider, test it, and create the agent.")
    let header = NSStackView(views: [
      settingsHeading(setup.isEditing ? "Edit Agent" : "New Agent"), lead,
    ])
    header.orientation = .vertical
    header.alignment = .leading
    header.spacing = 4
    lead.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true

    var rows: [NSView] = [header]

    // The order asked for: name, provider → provider key → model → test →
    // create (with the 'activate right away' checkbox beside the button).
    let nameField = NSTextField(string: setup.draft.name)
    nameField.placeholderString = "Skysuit"
    nameField.translatesAutoresizingMaskIntoConstraints = false
    nameField.controlSize = .large
    nameField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    nameField.widthAnchor.constraint(equalToConstant: 380).isActive = true
    let nameBlock = NSStackView(views: [fieldLabel("Agent Name"), nameField])
    nameBlock.orientation = .vertical
    nameBlock.alignment = .leading
    nameBlock.spacing = 6
    rows.append(nameBlock)

    // 1. Provider — the segmented row drives the key kind and the model default.
    let providerSeg = TileSegmentedControl(
      labels: ModelProviderPreset.allCases.map(providerSegmentTitle),
      selected: ModelProviderPreset.allCases.firstIndex(of: setup.draft.provider) ?? 0,
      target: self, action: #selector(providerPicked(_:)))
    rows.append(sectionCard(providerCardContent(control: providerSeg)))

    // 2. API key — the system key OR a custom key for this agent (AgentKeyStore).
    var keyField: NSSecureTextField? = nil
    if let kind = setup.draft.keyKind {
      let section = buildKeySection(kind: kind)
      keyField = section.field
      rows.append(section.view)
    } else {
      let local = settingsSmall("Local — no API key needed (the model runs on this Mac).")
      local.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
      rows.append(sectionCard(local))
    }

    // 3. Model — the editable auto-complete drop-down over the provider's own catalogue
    //: typing narrows the list and completes the match; a hand-typed id still
    // wins. It sits after the provider + key so the catalogue is fetched with the key the
    // user just typed.
    let source = ModelComboSource(
      all: ModelCatalogue.fallback(preset: setup.draft.provider), query: setup.draft.model)
    let comboDelegate = ModelComboDelegate(source: source)
    let modelField = ModelComboField.make(
      text: setup.draft.model, placeholder: setup.draft.provider.defaultModel,
      source: source, delegate: comboDelegate)
    self.modelSource = source
    self.modelDelegate = comboDelegate
    loadModelCatalogue(into: modelField, source: source)
    modelField.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    let modelStack = NSStackView(views: [
      sectionTitle("Model"), modelField,
      sectionCaption("Use a default router, or pick a specific model."),
    ])
    modelStack.orientation = .vertical
    modelStack.alignment = .leading
    modelStack.spacing = 6
    rows.append(sectionCard(modelStack))

    rows.append(sectionCard(buildPromptTestBlock()))
    rows.append(sectionCard(buildAudioEchoBlock()))
    rows.append(sectionCard(buildOptionalChecksBlock()))
    rows.append(sectionCard(buildSkinRow()))

    let switchLine = settingsSmall(
      "Switch between agents from the Skysuit menu-bar icon.")
    switchLine.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true
    rows.append(switchLine)

    let page = NSStackView(views: rows)
    page.orientation = .vertical
    page.alignment = .leading
    page.spacing = 14
    page.widthAnchor.constraint(equalToConstant: Self.pageWidth).isActive = true

    // The footer's buttons read these fields when they are pressed.
    self.createFields = DraftFields(
      name: nameField, provider: providerSeg, model: modelField, key: keyField)
    return page
  }

  /// Ask the provider for its model catalogue (cached per provider) and hand the ids to the
  /// field's suggestions. A field that was rebuilt meanwhile is dropped (identity check), so a
  /// late answer never lands on the wrong page.
  private func loadModelCatalogue(into box: NSComboBox, source: ModelComboSource) {
    let preset = setup.draft.provider
    let baseUrl = preset == .local ? SettingsConfigStore.read(root: root).baseUrl : ""
    let key: String?
    if setup.draft.keyChoice == .custom, !setup.draft.apiKey.isEmpty {
      key = setup.draft.apiKey
    } else {
      key = EchoModelPing.apiKey(for: preset, dataDir: dataDir)
    }
    Task { @MainActor [weak self, weak box] in
      let ids = await ModelCatalogueCache.shared.load(preset: preset, baseUrl: baseUrl, key: key)
      guard let self, let box, self.createFields?.model === box, !ids.isEmpty else { return }
      source.setAll(ids, query: box.stringValue)
      box.reloadData()
    }
  }

  /// The API key card: head, the inset
  /// key box (secure field + Paste from Clipboard button bottom-right), the radio pair "Use the
  /// system key" / "Use a key for this agent", and the same-key note. The card is outlined in
  /// the accent colour while the API Key step is the active step.
  private func buildKeySection(kind: ApiKeyKind) -> (view: NSView, field: NSSecureTextField) {
    let head = sectionTitle("API Key")

    let state = ApiKeyStore.state(of: kind, in: dataDir)
    let systemTitle: String
    switch state {
    case .set(let masked): systemTitle = "Use the system key (\(masked))"
    case .environment(let masked):
      systemTitle = "Use the system key (\(masked), from the environment)"
    case .missing: systemTitle = "Use the system key (none saved yet)"
    }
    let systemRadio = NSButton(
      radioButtonWithTitle: systemTitle, target: self, action: #selector(keyChoicePicked(_:)))
    systemRadio.tag = 0
    systemRadio.state = setup.draft.keyChoice == .system ? .on : .off
    // Edit: name the key already saved for this agent so the record's key shows.
    let customTitle: String
    if setup.isEditing,
      let entry = AgentKeyStore.entry(for: setup.draftAgentId, in: dataDir),
      entry.kind == kind.rawValue
    {
      customTitle = "Use a key for this agent (saved, \(ApiKeyStore.mask(entry.key)))"
    } else {
      customTitle = "Use a key for this agent"
    }
    let customRadio = NSButton(
      radioButtonWithTitle: customTitle, target: self,
      action: #selector(keyChoicePicked(_:)))
    customRadio.tag = 1
    customRadio.state = setup.draft.keyChoice == .custom ? .on : .off

    let keyField = NSSecureTextField(string: setup.draft.apiKey)
    keyField.placeholderString = "Paste \(kind.providerName) API key"
    keyField.isEnabled = setup.draft.keyChoice == .custom
    keyField.translatesAutoresizingMaskIntoConstraints = false
    keyField.controlSize = .large
    keyField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    keyField.wantsLayer = true
    keyField.backgroundColor = TilePalette.field
    keyField.drawsBackground = true

    // The Paste button in the key box: one click puts the clipboard's key in
    // the field and selects "a key for this agent" — it does not depend on ⌘V (which also
    // works now, MainMenu).
    let paste = TileButton(title: "Paste from Clipboard", kind: .secondary) { [weak self] in
      self?.pasteKeyTapped()
    }
    paste.toolTip = "Paste the key from the clipboard into this field (kept for this agent only)."
    let pasteSpacer = NSView()
    pasteSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    pasteSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let pasteRow = NSStackView(views: [pasteSpacer, paste])
    pasteRow.orientation = .horizontal
    pasteRow.alignment = .centerY
    pasteRow.spacing = 0

    let boxWidth = Self.cardInnerWidth - 24
    keyField.widthAnchor.constraint(equalToConstant: boxWidth).isActive = true
    pasteRow.widthAnchor.constraint(equalToConstant: boxWidth).isActive = true
    let boxInner = NSStackView(views: [keyField, pasteRow])
    boxInner.orientation = .vertical
    boxInner.alignment = .leading
    boxInner.spacing = 8
    let keyBox = insetBox(boxInner)

    let noteText: String
    switch setup.draft.keyChoice {
    case .custom:
      noteText =
        "Stored securely on this Mac. Never added to config files. Kept in agent-keys.json under this agent's id — the system key is never overwritten. Leave the field empty to fall back to the system key."
    case .system:
      if case .missing = state {
        noteText =
          "\(kind.title) needed — paste a key for this agent, or save the system key in Settings → API keys (get one at \(kind.keyURL.host ?? "the provider")). Saved on this Mac only, owner-only, never in skysuit.config.json."
      } else {
        noteText =
          "Stored securely on this Mac. Never added to config files. Uses the saved system key."
      }
    }
    let note = settingsSmall(noteText)
    note.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true

    let radios = NSStackView(views: [systemRadio, customRadio])
    radios.orientation = .vertical
    radios.alignment = .leading
    radios.spacing = 4

    let stack = NSStackView(views: [head, keyBox, radios, note])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true

    let card = sectionCard(stack)
    if activeStepIndex() == 1 {
      card.layer?.borderWidth = 1.5
      card.layer?.borderColor = TilePalette.accent.cgColor
    }
    return (card, keyField)
  }

  /// The Paste button beside the API key field: puts the clipboard's text in
  /// the key field and selects the "key for this agent" choice, so the pasted key is saved.
  @objc private func pasteKeyTapped() {
    readCreateFields()
    guard let raw = NSPasteboard.general.string(forType: .string) else { return }
    let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { return }
    setup.draft.apiKey = key
    setup.draft.keyChoice = .custom
    rebuild()
  }

  /// The connection test — the required isolated request (design: Connection Test card).
  private func buildPromptTestBlock() -> NSView {
    let head = sectionTitle("Connection Test")

    requestField.translatesAutoresizingMaskIntoConstraints = false
    requestField.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth - 110).isActive = true
    let testButton = TileButton(title: "Run Test", kind: .primary) { [weak self] in
      self?.sendIsolatedRequest()
    }
    requestField.controlSize = .large
    requestField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    let row = NSStackView(views: [requestField, testButton])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    row.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true

    if setup.establishment.requestPassed {
      requestStatus.stringValue = setup.isEditing
        ? "✓ Saved configuration — run the test again after changing the provider, model or key."
        : "✓ Connection successful — the isolated request passed."
      requestStatus.textColor = .systemGreen
    } else if requestStatus.stringValue.isEmpty {
      requestStatus.stringValue =
        "One message to \(setup.draft.provider.title) · \(setup.draft.resolvedModel) — a plain completion, no tools."
      requestStatus.textColor = .secondaryLabelColor
    }
    requestStatus.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    requestStatus.maximumNumberOfLines = 0
    requestStatus.lineBreakMode = .byWordWrapping
    requestStatus.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cardInnerWidth).isActive =
      true
    requestReply.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    requestReply.textColor = .labelColor
    requestReply.maximumNumberOfLines = 0
    requestReply.lineBreakMode = .byWordWrapping
    requestReply.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cardInnerWidth).isActive =
      true

    let stack = NSStackView(views: [head, row, requestStatus, requestReply])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    return stack
  }

  /// The audio echo — an optional check (it no longer gates Create; it needs the
  /// local audio stack / ASR to be set up, so a fresh Mac can't pass it yet).
  private func buildAudioEchoBlock() -> NSView {
    let asr = EchoAsrConfig.read(root: root)
    self.asrSettings = asr
    let transcriber = EchoTranscriber(settings: asr, root: root, log: log)
    self.transcriber = transcriber

    let head = sectionTitle("Audio echo — optional")

    echoHold.onPress = { [weak self] in self?.echoPress() }
    echoHold.onRelease = { [weak self] in self?.echoRelease() }
    styleEchoSetupButton()
    let holdRow = NSStackView(views: [echoHold, echoSetupButton])
    holdRow.orientation = .horizontal
    holdRow.alignment = .centerY
    holdRow.spacing = 8

    echoStatus.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    echoStatus.maximumNumberOfLines = 0
    echoStatus.lineBreakMode = .byWordWrapping
    echoStatus.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cardInnerWidth).isActive =
      true
    if setup.establishment.audioEchoPassed {
      echoStatus.stringValue = "✓ Audio echo — passed."
      echoStatus.textColor = .systemGreen
    }
    echoNoteLabel.stringValue = echoNote(transcriber: transcriber)
    echoNoteLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cardInnerWidth)
      .isActive = true

    let stack = NSStackView(views: [head, holdRow, echoStatus, echoNoteLabel])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    applyAsrReadiness(settings: asr, problem: asr.readinessProblem(probe: portProbe), force: true)
    startReadinessTimer()
    return stack
  }

  // MARK: ASR readiness — the audio echo waits for the ASR, and Set up audio stack installs it

  private func styleEchoSetupButton() {
    echoSetupButton.translatesAutoresizingMaskIntoConstraints = false
    echoSetupButton.bezelStyle = .rounded
    echoSetupButton.controlSize = .regular
    echoSetupButton.target = self
    echoSetupButton.action = #selector(setupAudioStackTapped)
    // Always offered: the button opens the Audio stack wizard, which is
    // also where the audio stack is verified once it is installed.
    echoSetupButton.isHidden = false
  }

  private func startReadinessTimer() {
    readinessTimer?.invalidate()
    let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
      guard let self else { return }
      guard !self.setupRunning, !self.echoHolding, !self.echoInFlight else { return }
      let root = self.root
      let probe = self.portProbe
      DispatchQueue.global(qos: .utility).async { [weak self] in
        let settings = EchoAsrConfig.read(root: root)
        let problem = settings.readinessProblem(probe: probe)
        DispatchQueue.main.async { self?.applyAsrReadiness(settings: settings, problem: problem) }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    readinessTimer = timer
  }

  /// Re-read the ASR settings and re-check whether it can transcribe now.
  private func refreshAsrReadiness(force: Bool = false) {
    guard !setupRunning, !echoHolding else { return }
    let settings = EchoAsrConfig.read(root: root)
    applyAsrReadiness(
      settings: settings, problem: settings.readinessProblem(probe: portProbe), force: force)
  }

  /// Apply one readiness reading to the audio echo block. Status lines are written only when
  /// the reading CHANGED (a test's own result must survive the poll) or forced.
  private func applyAsrReadiness(
    settings: EchoAsrSettings, problem: String?, force: Bool = false
  ) {
    let changed = !asrChecked || problem != asrProblem || settings != asrSettings
    if !asrChecked || settings != asrSettings {
      transcriber = EchoTranscriber(settings: settings, root: root, log: log)
    }
    asrChecked = true
    asrSettings = settings
    asrProblem = problem
    let ready = problem == nil
    echoHold.isEnabled = ready
    guard changed || force else { return }
    guard !echoHolding, !echoInFlight, !setupRunning else { return }
    if ready {
      if setup.establishment.audioEchoPassed {
        echoStatus.stringValue = "✓ Audio echo — passed."
        echoStatus.textColor = .systemGreen
      } else {
        echoStatus.stringValue = ""
        echoStatus.textColor = .secondaryLabelColor
      }
    } else if let problem {
      echoStatus.stringValue = "ASR not ready — \(problem)"
      echoStatus.textColor = .systemOrange
    }
  }

  /// The refusal shown instead of running the echo test while the ASR is not up.
  private func asrBlocked() -> String? {
    guard let problem = asrSettings.readinessProblem(probe: portProbe) else { return nil }
    return "ASR not ready — \(problem)"
  }

  @objc private func setupAudioStackTapped() {
    // the button opens the Audio stack wizard — its own window, so the
    // agent wizard stays usable while the audio stack installs/tests.
    if let onOpenAudioSetup { onOpenAudioSetup(); return }
    setupAudioStack()
  }

  /// The automated audio-stack setup behind the New agent page's Set up audio stack button
  ///: runs `skysuit audio install whisper-small` — downloads + verifies the
  /// local Whisper model and wires `audio.asr` to whisper-cli, so the audio echo can transcribe.
  /// Progress rides the echo status line; the page re-checks readiness when it exits.
  /// Kept as the fallback when no Audio stack window is wired (tests / command-line hosts).
  func setupAudioStack() {
    guard !setupRunning else { return }
    setupRunning = true
    echoSetupButton.isEnabled = false
    echoSetupButton.title = "Setting up audio stack…"
    echoStatus.stringValue =
      "Setting up the audio stack — installing the local Whisper model (whisper-small)…"
    echoStatus.textColor = .secondaryLabelColor
    log("agent setup: setup audio stack → audio install whisper-small")
    setupProcess = AudioCLIProcess.start(
      root: root,
      arguments: AudioModelsCLI.arguments("install", ids: ["whisper-small"], root: root),
      onLine: { [weak self] line in self?.handleSetupLine(line) },
      onExit: { [weak self] status, err in self?.finishSetup(status: status, error: err) })
  }

  private func handleSetupLine(_ line: String) {
    guard let event = AudioInstallEvent.parse(line) else { return }
    switch event.kind {
    case .modelStart, .fileStart:
      echoStatus.stringValue = "Setting up the audio stack — downloading Whisper small…"
      echoStatus.textColor = .secondaryLabelColor
    case .fileProgress:
      let percent = event.percent ?? 0
      let got = AudioModelsCLI.formatBytes(event.bytes ?? 0)
      let total = AudioModelsCLI.formatBytes(event.totalBytes ?? 0)
      echoStatus.stringValue = String(
        format: "Setting up the audio stack — downloading Whisper small · %.0f%% (%@ / %@)…",
        percent, got, total)
      echoStatus.textColor = .secondaryLabelColor
    case .fileSkip:
      echoStatus.stringValue =
        "Setting up the audio stack — Whisper small already on disk, verifying…"
      echoStatus.textColor = .secondaryLabelColor
    case .fileDone, .modelDone:
      echoStatus.stringValue =
        "Setting up the audio stack — model installed, wiring the audio config…"
      echoStatus.textColor = .secondaryLabelColor
    case .modelError:
      echoStatus.stringValue = "Set up audio stack failed — \(event.error ?? "install error")"
      echoStatus.textColor = .systemOrange
    case .done:
      echoStatus.stringValue =
        "Setting up the audio stack — done, checking the audio config…"
      echoStatus.textColor = .secondaryLabelColor
    }
  }

  private func finishSetup(status: Int32, error: String) {
    setupRunning = false
    setupProcess = nil
    echoSetupButton.title = "Set up audio stack…"
    echoSetupButton.isEnabled = true
    if status != 0 {
      let message = error.isEmpty ? "exit \(status)" : error
      log("agent setup: setup audio stack failed (\(status)) — \(message)")
      echoStatus.stringValue = "Set up audio stack failed — \(message)"
      echoStatus.textColor = .systemOrange
      return
    }
    log("agent setup: setup audio stack finished")
    refreshAsrReadiness(force: true)
  }

  /// The two optional checks — a spoken reply and a look at the screen. They inform, never lock.
  private func buildOptionalChecksBlock() -> NSView {
    let head = sectionTitle("Optional checks")

    let speakButton = TileButton(title: "Say a test line", kind: .secondary) { [weak self] in
      self?.speakTestLine()
    }
    if setup.establishment.spokenReplyPassed {
      spokenStatus.stringValue = "✓ Spoken reply — passed."
      spokenStatus.textColor = .systemGreen
    } else if spokenStatus.stringValue.isEmpty {
      spokenStatus.stringValue = "The suit speaks a line in this agent's skin voice."
      spokenStatus.textColor = .secondaryLabelColor
    }
    spokenStatus.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    spokenStatus.maximumNumberOfLines = 0
    spokenStatus.lineBreakMode = .byWordWrapping
    spokenStatus.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true

    let lookButton = TileButton(title: "Look at the screen", kind: .secondary) { [weak self] in
      self?.runVisionCheck()
    }
    if setup.establishment.visionPassed {
      visionStatus.stringValue = "✓ Vision — passed."
      visionStatus.textColor = .systemGreen
    } else if visionStatus.stringValue.isEmpty {
      visionStatus.stringValue =
        "Takes one screenshot and asks \(setup.draft.provider.title) · \(setup.draft.resolvedModel) what it sees (Screen Recording permission in Settings → Permissions)."
      visionStatus.textColor = .secondaryLabelColor
    }
    visionStatus.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    visionStatus.maximumNumberOfLines = 0
    visionStatus.lineBreakMode = .byWordWrapping
    visionStatus.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    visionReply.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    visionReply.textColor = .labelColor
    visionReply.maximumNumberOfLines = 0
    visionReply.lineBreakMode = .byWordWrapping
    visionReply.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cardInnerWidth).isActive =
      true

    // Card layout (design: gpt-5.4-image-2 · direction 3): each check is its own block — the
    // button, then its caption/status beneath it, wrapped to the card's inner width.
    let speakBlock = NSStackView(views: [speakButton, spokenStatus])
    speakBlock.orientation = .vertical
    speakBlock.alignment = .leading
    speakBlock.spacing = 4
    let lookBlock = NSStackView(views: [lookButton, visionStatus])
    lookBlock.orientation = .vertical
    lookBlock.alignment = .leading
    lookBlock.spacing = 4

    let stack = NSStackView(views: [head, speakBlock, lookBlock, visionReply])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    return stack
  }

  /// The skin row: one small tile per skin showing the skin's own menubar
  /// icon/avatar glyph — not a colour swatch — the chosen one ringed, its name beside the row.
  private func buildSkinRow() -> NSView {
    let label = NSTextField(labelWithString: "Skin")
    label.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    label.textColor = .secondaryLabelColor

    let skins = availableSkins()
    let tiles = skins.map { skin -> NSView in
      SkinGlyphButton(skin: skin, selected: skin.id == setup.draft.skin) { [weak self] in
        guard let self else { return }
        self.readCreateFields()
        self.setup.draft.skin = skin.id
        self.rebuild()
      }
    }
    let row = NSStackView(views: tiles)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 4

    let current = skins.first { $0.id == setup.draft.skin }
    let nameLabel = NSTextField(labelWithString: current?.name ?? setup.draft.skin)
    nameLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    nameLabel.textColor = .labelColor

    let line = NSStackView(views: [label, row, nameLabel])
    line.orientation = .horizontal
    line.alignment = .centerY
    line.spacing = 10
    return line
  }

  /// Changing the provider re-builds the page so the API-key block follows it (Local needs no
  /// key field; a cloud provider does). The already-typed fields are read back first; the key
  /// typed for the previous provider is dropped so it can never be saved under the new one, and
  /// the request test is reset (it ran against the previous provider/model).
  @objc private func providerPicked(_ sender: TileSegmentedControl) {
    let previous = setup.draft.provider
    readCreateFields()
    setup.draft.provider = ModelProviderPreset.allCases[
      max(0, min(sender.selectedSegment, ModelProviderPreset.allCases.count - 1))]
    if setup.draft.provider != previous {
      setup.draft.apiKey = ""
      resetRequestGate()
    }
    rebuild()
  }

  /// The API key radio pair was clicked.
  @objc private func keyChoicePicked(_ sender: NSButton) {
    readCreateFields()
    setup.draft.keyChoice = sender.tag == 1 ? .custom : .system
    rebuild()
  }

  private struct DraftFields {
    let name: NSTextField
    let provider: TileSegmentedControl
    let model: NSTextField
    let key: NSSecureTextField?
  }

  private var createFields: DraftFields?

  private func availableSkins() -> [SkinManifest] {
    let pool = skinPool().sorted {
      $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
    }
    return pool
  }

  private func readCreateFields() {
    guard let f = createFields else { return }
    setup.draft.name = f.name.stringValue
    let index = max(0, min(f.provider.selectedSegment, ModelProviderPreset.allCases.count - 1))
    setup.draft.provider = ModelProviderPreset.allCases[index]
    setup.draft.model = f.model.stringValue
    if let key = f.key { setup.draft.apiKey = key.stringValue }
  }

  private func echoNote(transcriber: EchoTranscriber) -> String {
    if let problem = transcriber.setupProblem {
      return "Audio setup problem: \(problem)"
    }
    return "Hold the button while you speak a few words — the phrase is transcribed and then played back through your speakers."
  }

  // MARK: — footer

  /// macOS dialog order: the checkbox on the left, then Cancel, the primary action rightmost.
  /// Escape cancels, Return presses "Create Agent". the primary is "Create"/"Save"
  /// and the "Make this my active agent now" checkbox (design: gpt-5.4-image-2 · direction 3)
  /// decides whether the new agent also becomes the active one (on = today's behaviour:
  /// created, activated, suit switches).
  private func buildFooter() -> NSView {
    let cancel = TileButton(title: "Cancel", kind: .secondary) { [weak self] in self?.window?.close() }
    cancel.keyEquivalent = "\u{1b}"

    activateCheckbox.title = "Make this my active agent now"
    activateCheckbox.state = .on
    activateCheckbox.toolTip =
      "On: the new agent is created, made active and the suit switches to it. Off: the agent is added to the roster, inactive."
    // Edit saves the record in place — it is already on the roster (active or not),
    // so there is nothing to activate; the checkbox belongs to creating a new agent.
    activateCheckbox.isHidden = setup.isEditing

    let primary = TileButton(
      title: setup.isEditing ? "Save Changes" : "Create Agent", kind: .primary
    ) { [weak self] in
      self?.primaryPressed()
    }
    primary.keyEquivalent = "\r"
    primaryButton = primary

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let row = NSStackView(views: [activateCheckbox, spacer, cancel, primary])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 10
    row.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    return sectionCard(row)
  }

  private func refreshFooter() {
    guard let primary = primaryButton else { return }
    primary.title = setup.isEditing ? "Save Changes" : "Create Agent"
    primary.isEnabled = setup.canActivate
    if !setup.canActivate {
      let needed = setup.checklist.filter { $0.required && !$0.passed }.map(\.title)
      footerHint.stringValue = "Still needed: " + needed.joined(separator: " · ")
      footerHint.isHidden = needed.isEmpty
    } else {
      footerHint.stringValue = ""
      footerHint.isHidden = true
    }
  }

  /// Everything the isolated request reads — a change after it passed makes that pass stale.
  /// In edit mode the record's id is fixed, so the name does not move the custom-key lookup and
  /// a name or skin edit never asks for a pointless re-test.
  private func requestSignature() -> String {
    var parts = [setup.draft.provider.rawValue, setup.draft.resolvedModel]
    if !setup.isEditing { parts.append(setup.draft.resolvedName) }
    parts.append(setup.draft.keyChoice.rawValue)
    parts.append(setup.draft.apiKey)
    return parts.joined(separator: "|")
  }

  /// A field the request test depended on changed: drop the request pass (the vision and spoken
  /// checks ran against the same config) so Activate locks until the test is run again.
  private func resetRequestGate() {
    setup.markRequest(passed: false)
    setup.markVision(passed: false)
    setup.markSpokenReply(passed: false)
    passedSignature = nil
    // The old status/reply named the previous provider · model — clear them so the rebuilt
    // rows describe the config that is actually on the page now.
    requestStatus.stringValue = ""
    requestReply.stringValue = ""
    visionStatus.stringValue = ""
    visionReply.stringValue = ""
  }

  private func primaryPressed() {
    readCreateFields()
    if setup.establishment.requestPassed, passedSignature != requestSignature() {
      // A field the isolated request read changed after it passed — re-test before activating.
      resetRequestGate()
      rebuild()
      return
    }
    if setup.saveDraftKey(in: dataDir) {
      log(
        "agent setup: saved \(setup.draft.keyKind?.providerName ?? "") key — \(setup.keyFileURL(in: dataDir).path)"
      )
    }
    create(activateRightAway: !setup.isEditing && activateCheckbox.state == .on)
  }

  private func create(activateRightAway: Bool) {
    guard let record = setup.create(activate: activateRightAway) else { return }
    guard setup.commit(in: dataDir) else {
      log("agent setup: could not write \(AgentRosterStore.path(in: dataDir).path)")
      return
    }
    if setup.isEditing {
      log("agent setup: saved \(record.name) (\(record.id)) — \(record.rosterDetail)")
    } else {
      log(
        "agent setup: created \(record.name) (\(record.id)) — \(record.rosterDetail)"
          + (activateRightAway ? " · active" : " · saved inactive"))
    }
    onSaved?(record, setup.roster)
    window?.close()
  }

  // MARK: — audio echo (hold to talk → transcribe → play back)

  private func echoPress() {
    stopEcho()
    if let blocked = asrBlocked() {
      echoStatus.stringValue = blocked
      echoStatus.textColor = .systemOrange
      return
    }
    echoHolding = true
    echoCapturing = true
    echoPcm = []
    echoSession += 1
    echoRequest += 1
    echoInFlight = false
    echoStatus.stringValue = "Listening — speak while you hold…"
    echoStatus.textColor = .secondaryLabelColor
    let session = echoSession
    audio.start { [weak self] ok, message in
      guard let self else { return }
      guard ok else {
        self.echoHolding = false
        self.echoCapturing = false
        self.echoStatus.stringValue = message ?? "Microphone unavailable."
        self.echoStatus.textColor = .systemRed
        return
      }
      guard self.echoHolding, session == self.echoSession else {
        if !self.echoHolding { self.audio.stop() }
        return
      }
      let timer = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in
        self?.echoTick(session: session)
      }
      RunLoop.main.add(timer, forMode: .common)
      self.echoTimer = timer
    }
  }

  private func echoTick(session: Int) {
    guard echoHolding, session == echoSession else { return }
    let chunk = audio.drain()
    if !chunk.isEmpty { echoPcm.append(contentsOf: chunk) }
  }

  private func stopEcho() {
    echoHolding = false
    echoCapturing = false
    echoTimer?.invalidate()
    echoTimer = nil
    audio.stop()
  }

  private func echoRelease() {
    echoHolding = false
    guard echoCapturing else { return }
    echoCapturing = false
    echoTimer?.invalidate()
    echoTimer = nil
    let tail = audio.drain()
    if !tail.isEmpty { echoPcm.append(contentsOf: tail) }
    audio.stop()
    echoRequest += 1
    let request = echoRequest
    let session = echoSession
    echoInFlight = true
    let pcm = echoPcm
    let seconds = Double(pcm.count) / Double(EchoWav.sampleRate)
    guard pcm.count >= EchoWav.sampleRate / 4 else {
      echoInFlight = false
      echoStatus.stringValue = "Too short — hold the button while you speak."
      echoStatus.textColor = .systemOrange
      return
    }
    if let blocked = asrBlocked() {
      echoInFlight = false
      echoStatus.stringValue = blocked
      echoStatus.textColor = .systemOrange
      return
    }
    echoStatus.stringValue = String(format: "Captured %.1f s — transcribing…", seconds)
    echoStatus.textColor = .secondaryLabelColor
    transcriber?.transcribe(pcm: pcm) { [weak self] result in
      guard let self else { return }
      guard session == self.echoSession, request == self.echoRequest else { return }
      self.echoInFlight = false
      switch result {
      case .success(let text):
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
          self.echoStatus.stringValue = "No words heard — try again, a little closer to the mic."
          self.echoStatus.textColor = .systemOrange
          return
        }
        let played = self.audio.play(pcm: pcm)
        self.setup.markAudioEcho(passed: played)
        self.echoStatus.stringValue =
          "Heard: “\(trimmed)” — \(played ? "echoed back through your speakers." : "could not play it back.")"
        self.echoStatus.textColor = played ? .systemGreen : .systemOrange
        self.log("agent setup: audio echo passed — \(trimmed.count) chars")
        self.refreshFooter()
      case .failure(let error):
        self.echoStatus.stringValue = error.description
        self.echoStatus.textColor = .systemRed
      }
    }
  }

  // MARK: — isolated request (one plain message to the draft's provider + model)

  private func draftSettings() -> ModelSettings {
    let base = SettingsConfigStore.read(root: root).baseUrl
    return ModelSettings(
      provider: setup.draft.provider.rawValue,
      model: setup.draft.resolvedModel,
      baseUrl: base.isEmpty ? setup.draft.provider.defaultBaseURL : base)
  }

  private func sendIsolatedRequest() {
    guard !requestInFlight else { return }
    readCreateFields()
    if setup.saveDraftKey(in: dataDir) {
      log(
        "agent setup: saved \(setup.draft.keyKind?.providerName ?? "") key — \(setup.keyFileURL(in: dataDir).path)"
      )
    }
    resetRequestGate()
    refreshFooter()
    let settings = draftSettings()
    let key = EchoModelPing.apiKey(for: settings.preset, dataDir: dataDir, agentId: setup.draftAgentId)
    requestInFlight = true
    requestReply.stringValue = ""
    requestStatus.stringValue = "Sending one message to \(settings.summary)…"
    requestStatus.textColor = .secondaryLabelColor
    EchoModelPing.send(message: requestField.stringValue, settings: settings, key: key) {
      [weak self] result in
      guard let self else { return }
      self.requestInFlight = false
      switch result {
      case .success(let text):
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.requestReply.stringValue = text
        let ok = !trimmed.isEmpty && trimmed != "(empty reply)"
        if ok {
          self.setup.markRequest(passed: true)
          self.passedSignature = self.requestSignature()
          self.requestStatus.stringValue = "✓ Responded — the isolated request passed."
          self.requestStatus.textColor = .systemGreen
        } else {
          self.requestStatus.stringValue = "The model answered with no text — try again."
          self.requestStatus.textColor = .systemOrange
        }
        self.refreshFooter()
      case .failure(let error):
        self.requestStatus.stringValue = error.description
        self.requestStatus.textColor = .systemRed
      }
    }
  }

  // MARK: — optional spoken reply

  private func speakTestLine() {
    readCreateFields()
    let skins = availableSkins()
    let skin = skins.first { $0.id == setup.draft.skin } ?? skins.first { $0.id == AgentIdentity.skinId }
    let line = "\(setup.draft.resolvedName) ready."
    let ok = SuitVoice.speak(line, voice: skin?.voice, root: root) != nil
    setup.markSpokenReply(passed: ok)
    spokenStatus.stringValue =
      ok ? "✓ Spoken reply — the suit said “\(line)”." : "Could not speak — check the voice settings."
    spokenStatus.textColor = ok ? .systemGreen : .systemOrange
    refreshFooter()
  }

  // MARK: — optional vision check (one screenshot → the draft's model → its reply)

  private func runVisionCheck() {
    guard !visionInFlight else { return }
    readCreateFields()
    if setup.saveDraftKey(in: dataDir) {
      log(
        "agent setup: saved \(setup.draft.keyKind?.providerName ?? "") key — \(setup.keyFileURL(in: dataDir).path)"
      )
    }
    visionInFlight = true
    visionReply.stringValue = ""
    visionStatus.stringValue = "Taking a screenshot…"
    visionStatus.textColor = .secondaryLabelColor
    let settings = draftSettings()
    let key = EchoModelPing.apiKey(for: settings.preset, dataDir: dataDir, agentId: setup.draftAgentId)
    Task { @MainActor [weak self] in
      guard let self else { return }
      switch await AgentVisionCapture.captureMainDisplay() {
      case .failure(let error):
        self.visionInFlight = false
        self.setup.markVision(passed: false)
        self.visionStatus.stringValue = error.description
        self.visionStatus.textColor = .systemRed
        self.refreshFooter()
      case .success(let image):
        guard let jpeg = AgentVisionPing.encodeJPEG(image) else {
          self.visionInFlight = false
          self.visionStatus.stringValue = "Could not encode the screenshot."
          self.visionStatus.textColor = .systemRed
          return
        }
        self.visionStatus.stringValue = "Sending the screenshot to \(settings.summary)…"
        AgentVisionPing.send(imageJPEG: jpeg, settings: settings, key: key) { [weak self] result in
          guard let self else { return }
          self.visionInFlight = false
          switch result {
          case .success(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.visionReply.stringValue = text
            let ok = !trimmed.isEmpty && trimmed != "(empty reply)"
            self.setup.markVision(passed: ok)
            self.visionStatus.stringValue =
              ok ? "✓ Vision — passed." : "The model answered with no text — try again."
            self.visionStatus.textColor = ok ? .systemGreen : .systemOrange
            if ok { self.log("agent setup: vision check passed — \(trimmed.count) chars") }
          case .failure(let error):
            self.setup.markVision(passed: false)
            self.visionStatus.stringValue = error.description
            self.visionStatus.textColor = .systemRed
          }
          self.refreshFooter()
        }
      }
    }
  }
}

/// One skin tile on the compact agent page: the skin's own menubar icon/avatar
/// glyph — the same art the menu-bar icon draws — in a 28 pt tile, ringed when it is the chosen
/// skin, the skin's name as tooltip + accessibility label.
final class SkinGlyphButton: NSButton {
  private let chosen: Bool
  private var onPick: (() -> Void)?

  /// The tile's own size; the glyph bitmap inside it is 22 px (12 skins × 34 pt + the label
  /// and name still fit the 580 pt card).
  static let tile: CGFloat = 30
  static let glyph: Int = 22

  init(skin: SkinManifest, selected: Bool, onPick: @escaping () -> Void) {
    self.chosen = selected
    self.onPick = onPick
    super.init(frame: NSRect(x: 0, y: 0, width: Self.tile, height: Self.tile))
    title = ""
    isBordered = false
    bezelStyle = .regularSquare
    setButtonType(.momentaryChange)
    target = self
    action = #selector(pick)
    toolTip = skin.name
    setAccessibilityLabel("Skin \(skin.name)")
    let look = SkinLook(skin: skin)
    if let rep = SkinGlyph.render(look: look, state: "idle", size: Self.glyph) {
      let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
      image.addRepresentation(rep)
      self.image = image
    }
    imagePosition = .imageOnly
    imageScaling = .scaleProportionallyUpOrDown
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.borderWidth = selected ? 2 : 1
    layer?.borderColor = (selected ? TilePalette.accent : TilePalette.cardBorder).cgColor
    layer?.backgroundColor = (selected
      ? TilePalette.accentTint : NSColor.clear).cgColor
    translatesAutoresizingMaskIntoConstraints = false
    widthAnchor.constraint(equalToConstant: Self.tile).isActive = true
    heightAnchor.constraint(equalToConstant: Self.tile).isActive = true
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func pick() { onPick?() }
}
