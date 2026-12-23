import AppKit
import Foundation

/// A push button that fires on press and on release — the push-to-talk hold.
/// A document view whose origin is the top-left, so an NSScrollView pins its content to
/// the TOP when the clip view is taller than the document (an unflipped NSView is pinned
/// to the bottom).
final class FlippedDocumentView: NSView {
  override var isFlipped: Bool { true }
}

final class HoldButton: NSButton {
  var onPress: (() -> Void)?
  var onRelease: (() -> Void)?
  private var holding = false

  init(title: String) {
    super.init(frame: .zero)
    self.title = title
    bezelStyle = .rounded
    controlSize = .regular
    translatesAutoresizingMaskIntoConstraints = false
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func mouseDown(with event: NSEvent) {
    guard isEnabled else { return }
    holding = true
    highlight(true)
    onPress?()
  }

  override func mouseUp(with event: NSEvent) {
    guard holding else { return }
    holding = false
    highlight(false)
    onRelease?()
  }
}

/// Live audio bars for the push-to-talk card: one bar per captured
/// chunk, newest on the right, height from the chunk's RMS level (MicLevelMath 0…1).
final class AudioBarsView: NSView {
  static let barCount = 48
  static let barHeight: CGFloat = 44

  private(set) var levels: [Double] = []
  var live = false { didSet { needsDisplay = true } }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    translatesAutoresizingMaskIntoConstraints = false
    wantsLayer = true
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: Self.barHeight)
  }

  func reset() {
    levels.removeAll()
    needsDisplay = true
  }

  /// Append one chunk's level (0…1); keeps the newest `barCount` bars.
  func push(_ level: Double) {
    levels.append(max(0, min(1, level)))
    if levels.count > Self.barCount { levels.removeFirst(levels.count - Self.barCount) }
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let baselineY = bounds.minY + 3
    ctx.setFillColor(NSColor.separatorColor.cgColor)
    ctx.fill(CGRect(x: 0, y: baselineY - 1, width: bounds.width, height: 1))

    let n = Self.barCount
    let gap: CGFloat = 2
    let usable = max(1, bounds.width - gap * CGFloat(n - 1))
    let barW = max(1, usable / CGFloat(n))
    let usableHeight = max(1, bounds.height - 8)
    ctx.setFillColor((live ? NSColor.controlAccentColor : NSColor.secondaryLabelColor).cgColor)
    for (i, lvl) in levels.enumerated() {
      let index = n - levels.count + i
      let x = CGFloat(index) * (barW + gap)
      let h = max(2, usableHeight * CGFloat(lvl))
      let rect = CGRect(x: x, y: baselineY, width: barW, height: h)
      ctx.addPath(
        CGPath(roundedRect: rect, cornerWidth: min(barW, 2), cornerHeight: min(barW, 2), transform: nil))
      ctx.fillPath()
    }
  }
}

/// Settings → Echo tests: three self-checks on one pane —
/// message the configured model, push-to-talk with live transcription, and an
/// open-mic echo that plays the recorded phrase back.
final class EchoTestsPaneController: NSObject {
  private let root: URL
  private let log: (String) -> Void
  private let audio = EchoTestAudio()
  private var transcriber: EchoTranscriber?

  // ASR readiness: the two audio tests stay disabled until the ASR can
  // actually transcribe, and Set up ASR installs the local Whisper model + wires the config.
  private let pttSetupButton = NSButton(title: "Set up ASR…", target: nil, action: nil)
  private let micSetupButton = NSButton(title: "Set up ASR…", target: nil, action: nil)
  private var asrSettings = EchoAsrSettings()
  private var asrProblem: String?
  private var asrChecked = false
  private var readinessTimer: Timer?
  private var setupRunning = false
  private var setupProcess: AudioCLIProcess?
  /// Test seam: is something listening on host:port?
  var portProbe: (String, Int) -> Bool = { LocalPortProbe.isListening(host: $0, port: $1) }

  // model message
  private let modelField = NSTextField(string: "Reply with one short sentence: the suit is alive.")
  private let modelStatus = NSTextField(wrappingLabelWithString: "")
  private var modelSending = false

  // push-to-talk
  private let pttButton = HoldButton(title: "Hold to talk")
  private let pttReplayButton = NSButton(title: "Replay recording", target: nil, action: nil)
  private let pttBars = AudioBarsView()
  private let pttLive = NSTextField(wrappingLabelWithString: "")
  private let pttStatus = NSTextField(wrappingLabelWithString: "")
  private var pttTimer: Timer?
  private var pttHolding = false
  private var pttActive = false
  private var pttPcm: [Int16] = []
  private var pttLastRecording: [Int16] = []
  private var pttReplaying = false
  private var pttSession = 0
  private var pttRequest = 0
  private var pttInFlight = false
  private var pttLastAsrCount = 0

  // open-mic echo
  private let openMicButton = NSButton(title: "Open mic", target: nil, action: nil)
  private let micLive = NSTextField(wrappingLabelWithString: "")
  private let micStatus = NSTextField(wrappingLabelWithString: "")
  private var openMicTimer: Timer?
  private var openMicActive = false
  private var openMicSession = 0
  private var openMicRequest = 0
  private var openMicInFlight = false
  private var openMicPcm: [Int16] = []
  private var openMicLastInterimCount = 0
  private var gate = EchoOpenMicGate()

  private static let sampleRate = EchoWav.sampleRate

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    super.init()
    audio.onPlaybackEnded = { [weak self] in
      guard let self else { return }
      _ = self.audio.drain()
      self.gate.reset()
      if self.openMicActive {
        self.micStatus.stringValue = "Listening — speak; pause and your phrase plays back."
        self.micStatus.textColor = .secondaryLabelColor
      }
      if self.pttReplaying {
        self.pttReplaying = false
        self.pttReplayButton.title = "Replay recording"
        self.pttStatus.stringValue = self.pttCapturedText()
        self.pttStatus.textColor = .secondaryLabelColor
      }
    }
  }

  private var dataDir: URL { SkysuitPaths.dataDir(root: root) }

  // MARK: building the pane

  func makeView() -> NSView {
    let asr = EchoAsrConfig.read(root: root)
    self.asrSettings = asr
    self.transcriber = EchoTranscriber(settings: asr, root: root, log: log)

    let stack = NSStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12

    stack.addArrangedSubview(settingsHeading("Echo tests"))
    let lead = settingsLead(
      "Three self-checks for the model and the ear: message the configured model directly, test push-to-talk with live transcription, and open the mic for a live echo that plays your words back.")
    stack.addArrangedSubview(lead)

    // 1 — message the model
    let modelTitle = sectionTitle("1 · Message the model")
    let modelLead = settingsSmall(
      "Sends your text to the configured model (Settings → Model) — a plain completion, no tools — and shows the raw reply.")
    modelField.translatesAutoresizingMaskIntoConstraints = false
    modelField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    modelField.placeholderString = "Message to the model"
    let sendButton = ClosureButton.make("Send") { [weak self] in self?.sendModelMessage() }
    let modelRow = NSStackView(views: [modelField, sendButton])
    modelRow.translatesAutoresizingMaskIntoConstraints = false
    modelRow.orientation = .horizontal
    modelRow.spacing = 8
    modelRow.alignment = .centerY
    modelField.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
    modelField.setContentHuggingPriority(.defaultLow, for: .horizontal)
    modelStatus.translatesAutoresizingMaskIntoConstraints = false
    modelStatus.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    modelStatus.textColor = .secondaryLabelColor
    modelStatus.maximumNumberOfLines = 0
    modelStatus.lineBreakMode = .byWordWrapping
    modelStatus.isSelectable = true
    modelStatus.stringValue = "No message sent yet."

    let modelInner = NSStackView(views: [modelTitle, modelLead, modelRow, modelStatus])
    modelInner.orientation = .vertical
    modelInner.alignment = .leading
    modelInner.spacing = 8
    modelLead.widthAnchor.constraint(equalTo: modelInner.widthAnchor).isActive = true
    modelStatus.widthAnchor.constraint(equalTo: modelInner.widthAnchor).isActive = true
    let modelCard = settingsCard(modelInner)
    stack.addArrangedSubview(modelCard)

    // 2 — push-to-talk
    let pttTitle = sectionTitle("2 · Push-to-talk")
    let pttLead = settingsSmall(
      "Hold the button while you speak — the audio bars move with your voice and the words appear live as you hold; release to close the utterance, then Replay plays your recording back.")
    pttButton.onPress = { [weak self] in self?.pttStart() }
    pttButton.onRelease = { [weak self] in self?.pttStop() }
    pttButton.widthAnchor.constraint(equalToConstant: 160).isActive = true
    pttReplayButton.translatesAutoresizingMaskIntoConstraints = false
    pttReplayButton.bezelStyle = .rounded
    pttReplayButton.controlSize = .regular
    pttReplayButton.target = self
    pttReplayButton.action = #selector(replayPtt)
    pttReplayButton.isEnabled = false
    pttBars.heightAnchor.constraint(equalToConstant: AudioBarsView.barHeight).isActive = true
    pttLive.translatesAutoresizingMaskIntoConstraints = false
    pttLive.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    pttLive.textColor = .labelColor
    pttLive.maximumNumberOfLines = 0
    pttLive.lineBreakMode = .byWordWrapping
    pttLive.isSelectable = true
    pttLive.stringValue = "—"
    pttStatus.translatesAutoresizingMaskIntoConstraints = false
    pttStatus.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    pttStatus.textColor = .secondaryLabelColor
    pttStatus.maximumNumberOfLines = 0
    pttStatus.lineBreakMode = .byWordWrapping
    pttStatus.stringValue = asrNote(asr, prefix: "ASR")
    styleSetupButton(pttSetupButton)
    let pttRow = NSStackView(views: [pttButton, pttReplayButton, pttSetupButton])
    pttRow.translatesAutoresizingMaskIntoConstraints = false
    pttRow.orientation = .horizontal
    pttRow.spacing = 8
    pttRow.alignment = .centerY

    let pttInner = NSStackView(views: [pttTitle, pttLead, pttRow, pttBars, pttLive, pttStatus])
    pttInner.orientation = .vertical
    pttInner.alignment = .leading
    pttInner.spacing = 8
    pttLead.widthAnchor.constraint(equalTo: pttInner.widthAnchor).isActive = true
    pttBars.widthAnchor.constraint(equalTo: pttInner.widthAnchor).isActive = true
    pttLive.widthAnchor.constraint(equalTo: pttInner.widthAnchor).isActive = true
    pttStatus.widthAnchor.constraint(equalTo: pttInner.widthAnchor).isActive = true
    let pttCard = settingsCard(pttInner)
    stack.addArrangedSubview(pttCard)

    // 3 — open-mic echo
    let micTitle = sectionTitle("3 · Open-mic echo")
    let micLead = settingsSmall(
      "The mic stays open. Speak — the words appear live, and when you pause the phrase is played back to you (your own recording).")
    openMicButton.translatesAutoresizingMaskIntoConstraints = false
    openMicButton.bezelStyle = .rounded
    openMicButton.target = self
    openMicButton.action = #selector(toggleOpenMic)
    openMicButton.widthAnchor.constraint(equalToConstant: 160).isActive = true
    micLive.translatesAutoresizingMaskIntoConstraints = false
    micLive.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    micLive.textColor = .labelColor
    micLive.maximumNumberOfLines = 0
    micLive.lineBreakMode = .byWordWrapping
    micLive.isSelectable = true
    micLive.stringValue = "—"
    micStatus.translatesAutoresizingMaskIntoConstraints = false
    micStatus.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    micStatus.textColor = .secondaryLabelColor
    micStatus.maximumNumberOfLines = 0
    micStatus.lineBreakMode = .byWordWrapping
    micStatus.stringValue = "Mic closed."
    styleSetupButton(micSetupButton)
    let micRow = NSStackView(views: [openMicButton, micSetupButton])
    micRow.translatesAutoresizingMaskIntoConstraints = false
    micRow.orientation = .horizontal
    micRow.spacing = 8
    micRow.alignment = .centerY

    let micInner = NSStackView(views: [micTitle, micLead, micRow, micLive, micStatus])
    micInner.orientation = .vertical
    micInner.alignment = .leading
    micInner.spacing = 8
    micLead.widthAnchor.constraint(equalTo: micInner.widthAnchor).isActive = true
    micLive.widthAnchor.constraint(equalTo: micInner.widthAnchor).isActive = true
    micStatus.widthAnchor.constraint(equalTo: micInner.widthAnchor).isActive = true
    let micCard = settingsCard(micInner)
    stack.addArrangedSubview(micCard)

    lead.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    modelCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    pttCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    micCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

    // the pane is taller than the window: scroll it. A FLIPPED document view (origin at
    // the top-left) — an unflipped NSView is pinned to the BOTTOM of the clip view whenever
    // the window is taller than the content, which left the whole pane floating under a
    // huge top gap.
    let doc = FlippedDocumentView()
    doc.translatesAutoresizingMaskIntoConstraints = false
    doc.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
      stack.topAnchor.constraint(equalTo: doc.topAnchor),
      stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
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
    applyAsrReadiness(settings: asr, problem: asr.readinessProblem(probe: portProbe), force: true)
    startReadinessTimer()
    return scroll
  }

  private func styleSetupButton(_ button: NSButton) {
    button.translatesAutoresizingMaskIntoConstraints = false
    button.bezelStyle = .rounded
    button.controlSize = .regular
    button.target = self
    button.action = #selector(setupAsrTapped)
    button.isHidden = true
  }

  // MARK: ASR readiness — the tests wait for the ASR, and Set up ASR installs it

  private func startReadinessTimer() {
    readinessTimer?.invalidate()
    let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
      guard let self else { return }
      guard !self.setupRunning, !self.pttActive, !self.openMicActive else { return }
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
    guard !setupRunning, !pttActive, !openMicActive else { return }
    let settings = EchoAsrConfig.read(root: root)
    applyAsrReadiness(
      settings: settings, problem: settings.readinessProblem(probe: portProbe), force: force)
  }

  /// Apply one readiness reading to the two ASR-dependent cards. Status lines are written
  /// only when the reading CHANGED (a test's own result must survive the poll) or forced.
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
    pttButton.isEnabled = ready
    openMicButton.isEnabled = ready
    pttSetupButton.isHidden = ready
    micSetupButton.isHidden = ready
    guard changed || force else { return }
    if ready {
      if !pttActive && !pttHolding {
        pttStatus.stringValue = asrNote(settings, prefix: "ASR")
        pttStatus.textColor = .secondaryLabelColor
      }
      if !openMicActive {
        micStatus.stringValue = "Mic closed."
        micStatus.textColor = .secondaryLabelColor
      }
    } else if let problem {
      let text = "ASR not ready — \(problem)"
      if !pttActive && !pttHolding {
        pttStatus.stringValue = text
        pttStatus.textColor = .systemOrange
      }
      if !openMicActive {
        micStatus.stringValue = text
        micStatus.textColor = .systemOrange
      }
    }
  }

  /// The refusal shown instead of running a test while the ASR is not up.
  private func asrBlocked() -> String? {
    guard let problem = asrSettings.readinessProblem(probe: portProbe) else { return nil }
    return "ASR not ready — \(problem)"
  }

  @objc private func setupAsrTapped() { setupAsr() }

  /// The automated audio-stack setup behind the Echo tests' Set up ASR button: runs `skysuit audio install whisper-small` — downloads + verifies the local
  /// Whisper model and wires `audio.asr` to whisper-cli, so no ASR server is needed.
  /// Progress rides the two status lines; the pane re-checks readiness when it exits.
  func setupAsr() {
    guard !setupRunning else { return }
    setupRunning = true
    pttSetupButton.isEnabled = false
    micSetupButton.isEnabled = false
    pttSetupButton.title = "Setting up ASR…"
    micSetupButton.title = "Setting up ASR…"
    setSetupStatus(
      "Setting up ASR — installing the local Whisper model (whisper-small)…",
      color: .secondaryLabelColor)
    log("echo test: setup ASR → audio install whisper-small")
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
      setSetupStatus("Setting up ASR — downloading Whisper small…", color: .secondaryLabelColor)
    case .fileProgress:
      let percent = event.percent ?? 0
      let got = AudioModelsCLI.formatBytes(event.bytes ?? 0)
      let total = AudioModelsCLI.formatBytes(event.totalBytes ?? 0)
      setSetupStatus(
        String(format: "Setting up ASR — downloading Whisper small · %.0f%% (%@ / %@)…", percent, got, total),
        color: .secondaryLabelColor)
    case .fileSkip:
      setSetupStatus("Setting up ASR — Whisper small already on disk, verifying…", color: .secondaryLabelColor)
    case .fileDone, .modelDone:
      setSetupStatus("Setting up ASR — model installed, wiring the audio config…", color: .secondaryLabelColor)
    case .modelError:
      setSetupStatus("Set up ASR failed — \(event.error ?? "install error")", color: .systemOrange)
    case .done:
      setSetupStatus("Setting up ASR — done, checking the audio config…", color: .secondaryLabelColor)
    }
  }

  private func finishSetup(status: Int32, error: String) {
    setupRunning = false
    setupProcess = nil
    pttSetupButton.title = "Set up ASR…"
    micSetupButton.title = "Set up ASR…"
    pttSetupButton.isEnabled = true
    micSetupButton.isEnabled = true
    if status != 0 {
      let message = error.isEmpty ? "exit \(status)" : error
      log("echo test: setup ASR failed (\(status)) — \(message)")
      setSetupStatus("Set up ASR failed — \(message)", color: .systemOrange)
      return
    }
    log("echo test: setup ASR finished")
    refreshAsrReadiness(force: true)
  }

  /// Write the setup progress / refusal into both ASR cards' status lines.
  private func setSetupStatus(_ text: String, color: NSColor) {
    if !pttActive && !pttHolding {
      pttStatus.stringValue = text
      pttStatus.textColor = color
    }
    if !openMicActive {
      micStatus.stringValue = text
      micStatus.textColor = color
    }
  }

  private func sectionTitle(_ text: String) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    l.textColor = .labelColor
    return l
  }

  private func asrNote(_ asr: EchoAsrSettings, prefix: String) -> String {
    if let problem = asr.setupProblem() { return "\(prefix): \(problem)" }
    switch asr.engine {
    case "whisper-cli":
      let model = (asr.modelPath as NSString?)?.lastPathComponent ?? "?"
      return "\(prefix): whisper-cli · \(model)"
    default:
      return "\(prefix): endpoint · \(asr.url ?? "?")"
    }
  }

  // MARK: 1 — message the model

  private func sendModelMessage() {
    guard !modelSending else { return }
    let settings = SettingsConfigStore.read(root: root)
    let key = EchoModelPing.apiKey(for: settings.preset, dataDir: dataDir)
    let message = modelField.stringValue
    switch EchoModelPing.call(settings: settings, key: key, message: message) {
    case .failure(let error):
      modelStatus.stringValue = error.description
      modelStatus.textColor = .systemOrange
    case .success(let call):
      modelSending = true
      modelStatus.stringValue = "Asking \(settings.summary)…"
      modelStatus.textColor = .secondaryLabelColor
      log("echo test: model ping → \(call.url.absoluteString)")
      EchoModelPing.send(message: message, settings: settings, key: key) { [weak self] result in
        guard let self else { return }
        self.modelSending = false
        switch result {
        case .success(let text):
          self.modelStatus.stringValue = text
          self.modelStatus.textColor = .labelColor
          self.log("echo test: model reply — \(text.count) chars")
        case .failure(let error):
          self.modelStatus.stringValue = error.description
          self.modelStatus.textColor = .systemRed
          self.log("echo test: model ping failed — \(error.description)")
        }
      }
    }
  }

  // MARK: 2 — push-to-talk

  private func pttStart() {
    pttHolding = true
    guard !pttActive else { return }
    if let blocked = asrBlocked() {
      pttStatus.stringValue = blocked
      pttStatus.textColor = .systemOrange
      return
    }
    if pttReplaying {
      pttReplaying = false
      pttReplayButton.title = "Replay recording"
      audio.stopPlayback()
    }
    pttActive = true
    pttSession += 1
    pttRequest += 1
    pttInFlight = false
    pttPcm.removeAll()
    pttLastAsrCount = 0
    pttBars.reset()
    pttBars.live = true
    pttLive.stringValue = "—"
    pttStatus.stringValue = "Listening — speak while you hold…"
    pttStatus.textColor = .secondaryLabelColor
    let session = pttSession
    audio.start { [weak self] ok, message in
      guard let self else { return }
      guard ok else {
        self.pttActive = false
        self.pttStatus.stringValue = message ?? "Microphone unavailable."
        self.pttStatus.textColor = .systemRed
        return
      }
      guard self.pttActive, session == self.pttSession else {
        if !self.pttActive { self.audio.stop() }
        return
      }
      if !self.pttHolding {
        // released while the permission prompt / engine start was pending
        self.pttActive = false
        self.audio.stop()
        return
      }
      let timer = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in
        self?.pttTick(session: session)
      }
      RunLoop.main.add(timer, forMode: .common)
      self.pttTimer = timer
    }
  }

  private func pttTick(session: Int) {
    guard pttActive, session == pttSession else { return }
    let chunk = audio.drain()
    if !chunk.isEmpty {
      pttPcm.append(contentsOf: chunk)
      let floats = chunk.map { Float($0) / 32768.0 }
      pttBars.push(MicLevelMath.level(fromMono: floats))
    }
    guard !pttInFlight else { return }
    guard pttPcm.count >= Self.sampleRate / 4 else { return }
    guard pttPcm.count > pttLastAsrCount else { return }
    pttLastAsrCount = pttPcm.count
    pttInFlight = true
    pttRequest += 1
    let request = pttRequest
    let snapshot = Array(pttPcm.suffix(Self.sampleRate * 20))
    transcriber?.transcribe(pcm: snapshot) { [weak self] result in
      guard let self else { return }
      guard session == self.pttSession, request == self.pttRequest else { return }
      self.pttInFlight = false
      switch result {
      case .success(let text):
        if !text.isEmpty { self.pttLive.stringValue = text + " …" }
      case .failure(let error):
        self.pttStatus.stringValue = error.description
        self.pttStatus.textColor = .systemRed
      }
    }
  }

  private func pttStop() {
    pttHolding = false
    guard pttActive else { return }
    pttActive = false
    pttTimer?.invalidate()
    pttTimer = nil
    pttBars.live = false
    let tail = audio.drain()
    if !tail.isEmpty {
      pttPcm.append(contentsOf: tail)
      let floats = tail.map { Float($0) / 32768.0 }
      pttBars.push(MicLevelMath.level(fromMono: floats))
    }
    audio.stop()
    pttRequest += 1
    let request = pttRequest
    let session = pttSession
    pttInFlight = false
    let pcm = pttPcm
    let seconds = Double(pcm.count) / Double(Self.sampleRate)
    guard pcm.count >= Self.sampleRate / 4 else {
      pttLive.stringValue = "—"
      pttStatus.stringValue = "Too short — hold the button while you speak."
      pttStatus.textColor = .systemOrange
      return
    }
    setLastRecording(pcm)
    pttStatus.stringValue = String(format: "Transcribing %.1f s…", seconds)
    pttStatus.textColor = .secondaryLabelColor
    pttLive.stringValue = pttLive.stringValue.replacingOccurrences(of: " …", with: "")
    pttInFlight = true
    transcriber?.transcribe(pcm: pcm) { [weak self] result in
      guard let self else { return }
      guard session == self.pttSession, request == self.pttRequest else { return }
      self.pttInFlight = false
      switch result {
      case .success(let text):
        self.pttLive.stringValue = text.isEmpty ? "(no words heard)" : text
        self.pttStatus.stringValue = String(format: "Done — %.1f s captured.", seconds)
        self.pttStatus.textColor = .secondaryLabelColor
        self.log("echo test: ptt done — \(text.count) chars, \(String(format: "%.1f", seconds)) s")
      case .failure(let error):
        self.pttStatus.stringValue = error.description
        self.pttStatus.textColor = .systemRed
      }
    }
  }

  /// Keep a finished capture so the Replay button can play it back.
  func setLastRecording(_ pcm: [Int16]) {
    pttLastRecording = pcm
    pttReplayButton.isEnabled = !pcm.isEmpty
  }

  /// The status line after a capture / replay finished.
  private func pttCapturedText() -> String {
    let seconds = Double(pttLastRecording.count) / Double(Self.sampleRate)
    return String(format: "Done — %.1f s captured.", seconds)
  }

  @objc private func replayPtt() {
    guard !pttActive else { return }
    if pttReplaying {
      pttReplaying = false
      audio.stopPlayback()
      pttReplayButton.title = "Replay recording"
      pttStatus.stringValue = pttCapturedText()
      pttStatus.textColor = .secondaryLabelColor
      return
    }
    guard !pttLastRecording.isEmpty else { return }
    if audio.play(pcm: pttLastRecording) {
      pttReplaying = true
      pttReplayButton.title = "Stop replay"
      pttStatus.stringValue = "Replaying your recording…"
      pttStatus.textColor = .secondaryLabelColor
      log("echo test: ptt replay — \(pttLastRecording.count) samples")
    } else {
      pttStatus.stringValue = "Could not play the recording back."
      pttStatus.textColor = .systemOrange
    }
  }

  // MARK: 3 — open-mic echo

  @objc private func toggleOpenMic() {
    if openMicActive {
      stopOpenMic()
      return
    }
    if let blocked = asrBlocked() {
      micStatus.stringValue = blocked
      micStatus.textColor = .systemOrange
      return
    }
    openMicActive = true
    openMicSession += 1
    openMicRequest += 1
    openMicInFlight = false
    openMicPcm.removeAll()
    openMicLastInterimCount = 0
    gate = EchoOpenMicGate()
    openMicButton.title = "Close mic"
    micLive.stringValue = "—"
    micStatus.stringValue = "Listening — speak; pause and your phrase plays back."
    micStatus.textColor = .secondaryLabelColor
    let session = openMicSession
    audio.start { [weak self] ok, message in
      guard let self else { return }
      guard ok else {
        self.openMicActive = false
        self.openMicButton.title = "Open mic"
        self.micStatus.stringValue = message ?? "Microphone unavailable."
        self.micStatus.textColor = .systemRed
        return
      }
      guard self.openMicActive, session == self.openMicSession else {
        self.audio.stop()
        return
      }
      let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
        self?.openMicTick(session: session)
      }
      RunLoop.main.add(timer, forMode: .common)
      self.openMicTimer = timer
    }
  }

  private func stopOpenMic() {
    guard openMicActive else { return }
    openMicActive = false
    openMicSession += 1
    openMicRequest += 1
    openMicTimer?.invalidate()
    openMicTimer = nil
    audio.stop()
    openMicPcm.removeAll()
    gate.reset()
    openMicButton.title = "Open mic"
    micStatus.stringValue = "Mic closed."
    micStatus.textColor = .secondaryLabelColor
  }

  private func openMicTick(session: Int) {
    guard openMicActive, session == openMicSession else { return }
    let chunk = audio.drain()
    if audio.isPlaying {
      // the mic is hearing our own echo — ignore it while the phrase plays back
      openMicPcm.removeAll(keepingCapacity: true)
      gate.reset()
      openMicLastInterimCount = 0
      return
    }
    guard !chunk.isEmpty else { return }
    let ms = Int(Double(chunk.count) * 1000.0 / Double(Self.sampleRate))
    let floats = chunk.map { Float($0) / 32768.0 }
    let level = MicLevelMath.level(fromMono: floats)
    switch gate.feed(level: level, ms: ms) {
    case .none:
      openMicPcm.removeAll(keepingCapacity: true)
    case .started:
      openMicPcm.removeAll(keepingCapacity: true)
      openMicLastInterimCount = 0
      openMicPcm.append(contentsOf: chunk)
    case .continued:
      openMicPcm.append(contentsOf: chunk)
      if openMicPcm.count >= Self.sampleRate * 15 {
        finishOpenMicUtterance(session: session, reason: "15 s cap")
        return
      }
      openMicInterim(session: session)
    case .ended(let keep):
      openMicPcm.append(contentsOf: chunk)
      if keep, openMicPcm.count >= Self.sampleRate / 5 {
        finishOpenMicUtterance(session: session, reason: nil)
      } else {
        openMicPcm.removeAll(keepingCapacity: true)
        openMicLastInterimCount = 0
        gate.reset()
        micLive.stringValue = "—"
      }
    }
  }

  private func openMicInterim(session: Int) {
    guard !openMicInFlight, openMicPcm.count > openMicLastInterimCount + Self.sampleRate / 5 else { return }
    openMicLastInterimCount = openMicPcm.count
    openMicRequest += 1
    let request = openMicRequest
    openMicInFlight = true
    let snapshot = Array(openMicPcm.suffix(Self.sampleRate * 15))
    transcriber?.transcribe(pcm: snapshot) { [weak self] result in
      guard let self else { return }
      guard session == self.openMicSession, request == self.openMicRequest else { return }
      self.openMicInFlight = false
      if case .success(let text) = result, !text.isEmpty {
        self.micLive.stringValue = text + " …"
      }
    }
  }

  private func finishOpenMicUtterance(session: Int, reason: String?) {
    let pcm = Array(openMicPcm.prefix(Self.sampleRate * 15))
    openMicPcm.removeAll(keepingCapacity: true)
    openMicLastInterimCount = 0
    gate.reset()
    let seconds = Double(pcm.count) / Double(Self.sampleRate)
    openMicRequest += 1
    let request = openMicRequest
    openMicInFlight = true
    micStatus.stringValue = String(format: "Transcribing %.1f s…", seconds)
    micStatus.textColor = .secondaryLabelColor
    transcriber?.transcribe(pcm: pcm) { [weak self] result in
      guard let self else { return }
      guard session == self.openMicSession, request == self.openMicRequest else { return }
      self.openMicInFlight = false
      switch result {
      case .success(let text):
        self.micLive.stringValue = text.isEmpty ? "(no words heard)" : text
        if self.audio.play(pcm: pcm) {
          self.micStatus.stringValue = "Echo — playing your words back…"
          self.micStatus.textColor = .secondaryLabelColor
        } else {
          self.micStatus.stringValue = "Could not play the echo back."
          self.micStatus.textColor = .systemOrange
        }
        self.log("echo test: open-mic echo — \(text.count) chars, \(String(format: "%.1f", seconds)) s")
      case .failure(let error):
        self.micStatus.stringValue = error.description
        self.micStatus.textColor = .systemRed
      }
    }
  }

  // MARK: cleanup

  deinit { readinessTimer?.invalidate() }

  /// Stop every capture, timer and playback (pane switch, window close).
  func stopAll() {
    readinessTimer?.invalidate()
    readinessTimer = nil
    if setupRunning {
      setupProcess?.terminate()
      setupProcess = nil
      setupRunning = false
      log("echo test: setup ASR stopped (pane left mid-install)")
    }
    if pttActive || pttHolding {
      pttActive = false
      pttHolding = false
      pttSession += 1
      pttRequest += 1
      pttTimer?.invalidate()
      pttTimer = nil
      pttBars.live = false
    }
    if pttReplaying {
      pttReplaying = false
      pttReplayButton.title = "Replay recording"
    }
    if openMicActive { stopOpenMic() }
    audio.stop()
  }
}
