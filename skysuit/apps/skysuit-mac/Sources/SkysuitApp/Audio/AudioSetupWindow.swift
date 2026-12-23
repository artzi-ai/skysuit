import AppKit

/// the Audio stack setup + test wizard.
///
/// One non-modal window of its own — the New agent wizard stays usable beside it — opened
/// from the New agent page's "Set up audio stack…" button and from the menu bar
/// (Windows → Audio stack…). Same TilePalette style as the New agent page: numbered stage
/// cards, hairline borders, one accent — and each stage carries its own Operate and Verify
/// buttons:
///
///   1 Speech in — Whisper: install whisper-small · Verify the ASR is ready
///   2 Echo test — Hold to say a phrase: transcribed, then played back
///   3 Voice out — Piper: install the voices · Say a test line
final class AudioSetupWindowController: NSObject, NSWindowDelegate {
  static let width: CGFloat = 760
  private static let margin: CGFloat = 24
  private static let cardInnerWidth = width - margin * 2 - 16 * 2

  private enum InstallKind { case speechIn, voiceOut }

  private let root: URL
  private let log: (String) -> Void
  private var window: NSWindow?

  private var status: AudioModelsStatus?
  private var statusProcess: AudioCLIProcess?
  private var installProcess: AudioCLIProcess?
  private var installKind: InstallKind?

  // Stage 1 — speech in (Whisper)
  private let asrStatus = NSTextField(wrappingLabelWithString: "")
  private var asrInstallButton: TileButton?
  private var asrVerifyButton: TileButton?
  /// The spoken languages the picker offers: ticked ⇒ the
  /// listener accepts only those (`audio.asr.languages`); none ticked ⇒ auto-detect.
  static let languageChoices: [(code: String, label: String)] = [("en", "English"), ("he", "Hebrew")]
  private var languageChecks: [(code: String, button: NSButton)] = []
  private let languageStatus = NSTextField(wrappingLabelWithString: "")

  // Stage 2 — echo test (hold to say a phrase → transcribe → play back)
  private let audio = EchoTestAudio()
  private var transcriber: EchoTranscriber?
  private var echoTimer: Timer?
  private let echoHold = HoldButton(title: "Hold to say a phrase")
  private let echoStatus = NSTextField(wrappingLabelWithString: "")
  private var echoHolding = false
  private var echoCapturing = false
  private var echoPcm: [Int16] = []
  private var echoSession = 0
  private var echoRequest = 0
  private var echoInFlight = false
  private var echoPassed = false

  // Stage 3 — voice out (Piper)
  private let voiceStatus = NSTextField(wrappingLabelWithString: "")
  private var voiceInstallButton: TileButton?
  private var voiceTestButton: TileButton?

  // Stage 4 — callout word: the wake word + a no-turn test
  private let calloutField = NSTextField()
  private let calloutHold = HoldButton(title: "Hold to say the callout word")
  private let calloutStatus = NSTextField(wrappingLabelWithString: "")
  private let calloutNamesLabel = NSTextField(wrappingLabelWithString: "")
  private var calloutSaveButton: TileButton?
  private var calloutHolding = false
  private var calloutCapturing = false
  private var calloutPcm: [Int16] = []
  private var calloutSession = 0
  private var calloutRequest = 0
  private var calloutTimer: Timer?

  private let enginesLabel = NSTextField(wrappingLabelWithString: "")

  /// Test seam: is something listening on host:port?
  var portProbe: (String, Int) -> Bool = { LocalPortProbe.isListening(host: $0, port: $1) }

  init(root: URL, log: @escaping (String) -> Void = { _ in }) {
    self.root = root
    self.log = log
    super.init()
    audio.onPlaybackEnded = { [weak self] in
      guard let self else { return }
      _ = self.audio.drain()
      self.echoStatus.stringValue = "Heard and echoed back through your speakers."
      self.echoStatus.textColor = .systemGreen
    }
  }

  var isVisible: Bool { window?.isVisible ?? false }

  func show() {
    if window == nil { buildWindow() }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    log("audio stack: showing the setup window")
    refreshStatus()
    refreshAsrReadiness()
  }

  /// Test seam — build the window offscreen without showing or activating the app.
  func windowForTesting() -> NSWindow? {
    if window == nil { buildWindow() }
    refreshAsrReadiness()
    return window
  }

  func windowWillClose(_ notification: Notification) {
    stopEcho()
    stopCallout()
    statusProcess?.terminate()
    statusProcess = nil
    installProcess?.terminate()
    installProcess = nil
    installKind = nil
  }

  deinit {
    echoTimer?.invalidate()
    calloutTimer?.invalidate()
  }

  // MARK: — building the window

  private func buildWindow() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 860),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: false)
    w.title = "Skysuit — Audio stack"
    w.isReleasedWhenClosed = false
    w.backgroundColor = TilePalette.page
    w.delegate = self
    w.center()
    window = w

    let content = NSView()
    w.contentView = content

    let heading = NSTextField(labelWithString: "Audio stack")
    heading.font = NSFont.systemFont(ofSize: 22, weight: .bold)
    heading.textColor = TilePalette.ink

    let lead = NSTextField(wrappingLabelWithString:
      "Set up and test the local audio stack one stage at a time — speech in (Whisper), the echo test, and voice out (Piper). Each stage has its own buttons: install what is missing, then verify it works.")
    lead.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    lead.textColor = TilePalette.inkSoft
    lead.maximumNumberOfLines = 0
    lead.lineBreakMode = .byWordWrapping
    lead.widthAnchor.constraint(equalToConstant: Self.width - Self.margin * 2).isActive = true

    let stack = NSStackView(views: [
      heading, lead,
      speechInCard(), echoCard(), voiceOutCard(), calloutCard(),
      enginesLabel,
    ])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.setCustomSpacing(6, after: heading)
    stack.setCustomSpacing(18, after: lead)
    stack.setCustomSpacing(18, after: stack.arrangedSubviews[2])
    stack.setCustomSpacing(18, after: stack.arrangedSubviews[3])
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.margin),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.margin),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
    ])

    enginesLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    enginesLabel.textColor = TilePalette.inkSoft
    enginesLabel.maximumNumberOfLines = 0
    enginesLabel.lineBreakMode = .byWordWrapping
    enginesLabel.isSelectable = true
    enginesLabel.widthAnchor.constraint(equalToConstant: Self.width - Self.margin * 2).isActive =
      true

    applyInstallButtons()
    refreshCalloutNames()
  }

  // MARK: — stage cards

  private func stageTitle(_ text: String) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
    l.textColor = TilePalette.ink
    return l
  }

  private func stageCaption(_ text: String) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: text)
    l.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    l.textColor = TilePalette.inkSoft
    l.maximumNumberOfLines = 0
    l.lineBreakMode = .byWordWrapping
    l.widthAnchor.constraint(equalToConstant: Self.cardInnerWidth).isActive = true
    return l
  }

  private func styleStatus(_ field: NSTextField) {
    field.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    field.textColor = TilePalette.inkSoft
    field.maximumNumberOfLines = 0
    field.lineBreakMode = .byWordWrapping
    field.widthAnchor.constraint(lessThanOrEqualToConstant: Self.cardInnerWidth).isActive = true
  }

  private func buttonRow(_ views: [NSView]) -> NSStackView {
    let row = NSStackView(views: views)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 8
    return row
  }

  private func stageCard(_ inner: NSView) -> NSView {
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
    card.widthAnchor.constraint(equalToConstant: Self.width - Self.margin * 2).isActive = true
    return card
  }

  private func speechInCard() -> NSView {
    let install = TileButton(title: "Install Whisper small", kind: .primary) { [weak self] in
      self?.install(ids: ["whisper-small"], kind: .speechIn)
    }
    let verify = TileButton(title: "Verify ASR", kind: .secondary) { [weak self] in
      self?.refreshAsrReadiness(spoken: true)
    }
    asrInstallButton = install
    asrVerifyButton = verify
    styleStatus(asrStatus)
    styleStatus(languageStatus)
    let inner = NSStackView(views: [
      stageTitle("1 · Speech in — Whisper"),
      stageCaption("The local speech-to-text model. Install whisper-small, then verify the ASR is ready."),
      buttonRow([install, verify]),
      asrStatus,
      stageCaption("Spoken languages — the listener accepts only the ticked languages; none ticked = auto-detect (whisper guesses, which can mis-read short clips)."),
      languageRow(),
      languageStatus,
    ])
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = 8
    return stageCard(inner)
  }

  /// The spoken-language checkboxes (`audio.asr.languages`).
  private func languageRow() -> NSView {
    var buttons: [NSButton] = []
    for choice in Self.languageChoices {
      let box = NSButton(
        checkboxWithTitle: choice.label, target: self, action: #selector(languageToggled(_:)))
      box.font = NSFont.systemFont(ofSize: 12, weight: .regular)
      box.state = .off
      languageChecks.append((choice.code, box))
      buttons.append(box)
    }
    return buttonRow(buttons)
  }

  @objc private func languageToggled(_ sender: NSButton) {
    let codes = languageChecks.filter { $0.button.state == .on }.map(\.code)
    let saved = EchoAsrConfig.writeLanguages(codes, root: root)
    log("audio stack: spoken languages → \(codes.isEmpty ? "auto-detect" : codes.joined(separator: ", ")) (saved=\(saved))")
    refreshAsrReadiness()
    applyLanguageSelection(codes, saved: saved)
  }

  /// Tick the boxes from a saved config and report the state plainly.
  private func applyLanguageSelection(_ codes: [String], saved: Bool? = nil) {
    for (code, box) in languageChecks { box.state = codes.contains(code) ? .on : .off }
    let ticked = languageChecks.filter { $0.button.state == .on }.map(\.code)
    if ticked.isEmpty {
      languageStatus.stringValue = "Auto-detect — any language is accepted."
      languageStatus.textColor = TilePalette.inkSoft
      return
    }
    let names = Self.languageChoices.filter { ticked.contains($0.code) }.map(\.label).joined(separator: ", ")
    var line = "Accepting: \(names)"
    if saved == false { line += " — could not write skysuit.config.json" }
    else if saved == true { line += " — saved; the listener picks it up when the config changes." }
    languageStatus.stringValue = line
    languageStatus.textColor = saved == false ? .systemOrange : TilePalette.inkSoft
  }

  private func echoCard() -> NSView {
    echoHold.onPress = { [weak self] in self?.echoPress() }
    echoHold.onRelease = { [weak self] in self?.echoRelease() }
    styleStatus(echoStatus)
    echoStatus.stringValue = "The ASR must be ready before the echo test unlocks."
    let inner = NSStackView(views: [
      stageTitle("2 · Echo test"),
      stageCaption("Hold the button while you speak a phrase — it is transcribed and then played back through your speakers."),
      buttonRow([echoHold]),
      echoStatus,
    ])
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = 8
    return stageCard(inner)
  }

  private func voiceOutCard() -> NSView {
    let install = TileButton(title: "Install voices", kind: .primary) { [weak self] in
      self?.install(ids: self?.voiceIds() ?? [], kind: .voiceOut)
    }
    let test = TileButton(title: "Say a test line", kind: .secondary) { [weak self] in
      self?.sayTestLine()
    }
    voiceInstallButton = install
    voiceTestButton = test
    styleStatus(voiceStatus)
    voiceStatus.stringValue = "Reading audio stack status…"
    let inner = NSStackView(views: [
      stageTitle("3 · Voice out — Piper"),
      stageCaption("The local voices the suit speaks with. Install them, then say a test line."),
      buttonRow([install, test]),
      voiceStatus,
    ])
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = 8
    return stageCard(inner)
  }

  // MARK: — status (audio status --json)

  func refreshStatus() {
    refreshCalloutNames()
    guard statusProcess == nil else { return }
    statusProcess = AudioCLIProcess.start(
      root: root,
      arguments: AudioModelsCLI.arguments("status", root: root),
      onLine: { [weak self] line in
        guard let self, let status = AudioModelsStatus.parse(line) else { return }
        self.apply(status: status)
      },
      onExit: { [weak self] code, err in
        guard let self else { return }
        self.statusProcess = nil
        if code != 0, self.status == nil {
          let message = err.isEmpty ? "exit \(code)" : err
          self.voiceStatus.stringValue = "Could not read the audio stack status — \(message)"
          self.voiceStatus.textColor = .systemOrange
        }
      })
  }

  private func apply(status: AudioModelsStatus) {
    self.status = status
    let asr = status.models.first { $0.kind == "asr" }
    let voices = status.models.filter { $0.kind == "tts" }
    let installedVoices = voices.filter(\.isInstalled)
    if voices.isEmpty {
      voiceStatus.stringValue = "No voices in the catalogue."
      voiceStatus.textColor = .systemOrange
    } else if installedVoices.count == voices.count {
      let names = installedVoices.map(\.label).joined(separator: ", ")
      voiceStatus.stringValue = "✓ Voices installed — \(names)."
      voiceStatus.textColor = .systemGreen
    } else {
      let missing = voices.filter { !$0.isInstalled }.map(\.label).joined(separator: ", ")
      voiceStatus.stringValue =
        "\(installedVoices.count) of \(voices.count) voices installed — missing: \(missing)."
      voiceStatus.textColor = .secondaryLabelColor
    }
    var lines: [String] = []
    if let e = status.engines {
      let whisper = e.whisperCli ?? "missing — install whisper.cpp (brew install whisper-cpp)"
      let piper = e.piper ?? "missing — install piper-tts (pip3 install piper-tts)"
      lines.append("whisper-cli: \(whisper)")
      lines.append("piper: \(piper)")
    }
    lines.append("models dir: \(status.modelsDir)")
    lines.append("config: \(status.configPath)")
    enginesLabel.stringValue = lines.joined(separator: "\n")
    if let asr {
      asrModelNote = asr.isInstalled ? "whisper-small installed" : "whisper-small \(asr.stateLabel.lowercased())"
    }
    refreshAsrReadiness()
  }

  private var asrModelNote: String?

  // MARK: — stage 1: speech in

  /// Re-read the ASR settings and check whether the ASR can transcribe now. `spoken` writes
  /// the answer into the stage's status line (the Verify button); the poll only applies state.
  func refreshAsrReadiness(spoken: Bool = false) {
    let settings = EchoAsrConfig.read(root: root)
    let problem = settings.readinessProblem(probe: portProbe)
    transcriber = EchoTranscriber(settings: settings, root: root, log: log)
    asrSettings = settings
    applyLanguageSelection(settings.languages)
    if let problem {
      echoHold.isEnabled = false
      asrStatus.stringValue = "ASR not ready — \(problem)"
      asrStatus.textColor = .systemOrange
      if spoken { log("audio stack: verify ASR — not ready (\(problem))") }
    } else {
      echoHold.isEnabled = true
      asrStatus.stringValue = "✓ Speech in — ready (\(settings.engine))"
      asrStatus.textColor = .systemGreen
      if spoken { log("audio stack: verify ASR — ready (\(settings.engine))") }
    }
    calloutHold.isEnabled = problem == nil
    _ = asrSettings
  }

  private var asrSettings = EchoAsrSettings()

  // MARK: — stage 2: echo test

  private func echoPress() {
    stopEcho()
    let settings = EchoAsrConfig.read(root: root)
    if let problem = settings.readinessProblem(probe: portProbe) {
      echoStatus.stringValue = "ASR not ready — \(problem)"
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
    let settings = EchoAsrConfig.read(root: root)
    if let problem = settings.readinessProblem(probe: portProbe) {
      echoInFlight = false
      echoStatus.stringValue = "ASR not ready — \(problem)"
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
        self.echoPassed = played
        self.echoStatus.stringValue =
          "Heard: “\(trimmed)” — \(played ? "echoed back through your speakers." : "could not play it back.")"
        self.echoStatus.textColor = played ? .systemGreen : .systemOrange
        self.log("audio stack: echo test passed — \(trimmed.count) chars")
      case .failure(let error):
        self.echoStatus.stringValue = error.description
        self.echoStatus.textColor = .systemRed
      }
    }
  }

  // MARK: — stage 3: voice out

  private func voiceIds() -> [String] {
    let fromStatus = status?.models.filter { $0.kind == "tts" }.map(\.id) ?? []
    return fromStatus.isEmpty ? ["piper-en-amy", "piper-he-noa"] : fromStatus
  }

  /// The voice "Say a test line" speaks with — the installed local Piper voice.
  /// The stage is named "Voice out — Piper": a nil voice would speak the Mac's
  /// `say` default and verify nothing.
  static let sayTestVoice = SuitVoice.defaultPiperVoice

  private func sayTestLine() {
    let line = "Skysuit audio ready."
    let voice = Self.sayTestVoice
    let ok = SuitVoice.speak(line, voice: voice, root: root) != nil
    let described = SuitVoice.describeVoice(line, voice: voice, root: root)
    if ok {
      voiceStatus.stringValue = "✓ Spoken — “\(line)”. \(described)"
      voiceStatus.textColor = .systemGreen
      log("audio stack: say a test line — spoke \(line.count) chars · \(described)")
    } else {
      voiceStatus.stringValue = "Could not speak — check the voice settings."
      voiceStatus.textColor = .systemOrange
      log("audio stack: say a test line — failed")
    }
  }

  // MARK: — stage 4: callout word 

  private func calloutCard() -> NSView {
    calloutHold.onPress = { [weak self] in self?.calloutPress() }
    calloutHold.onRelease = { [weak self] in self?.calloutRelease() }
    styleStatus(calloutStatus)
    styleStatus(calloutNamesLabel)
    calloutStatus.stringValue =
      "Hold the button and say “<callout word>, …” — the card shows what Whisper heard and whether the listener would address it. No agent turn is run."
    calloutField.placeholderString = CalloutWord.defaultName
    calloutField.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    calloutField.widthAnchor.constraint(equalToConstant: 200).isActive = true
    let save = TileButton(title: "Save callout word", kind: .secondary) { [weak self] in
      self?.saveCalloutWord()
    }
    calloutSaveButton = save
    let fieldLabel = NSTextField(labelWithString: "Callout word")
    fieldLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    let inner = NSStackView(views: [
      stageTitle("4 · Callout word"),
      stageCaption("The name the listener answers to — config identity.name plus the active agent's name. Set the callout word here, then hold the button and say it to test it without waking an agent."),
      buttonRow([fieldLabel, calloutField, save]),
      calloutNamesLabel,
      buttonRow([calloutHold]),
      calloutStatus,
    ])
    inner.orientation = .vertical
    inner.alignment = .leading
    inner.spacing = 8
    return stageCard(inner)
  }

  /// The configured callout word (config identity.name) and every name the listener addresses.
  func refreshCalloutNames() {
    let names = CalloutWord.addressedNames(root: root)
    calloutField.stringValue = SkinController.readConfig(root: root).agentName
    if names.isEmpty {
      calloutNamesLabel.stringValue = "The listener answers to: “\(CalloutWord.defaultName)” (the default)"
    } else {
      let list = names.map { "“\($0)”" }.joined(separator: ", ")
      calloutNamesLabel.stringValue = "The listener answers to: \(list)"
    }
    calloutNamesLabel.textColor = TilePalette.inkSoft
  }

  private func saveCalloutWord() {
    let name = calloutField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let saved = CalloutWord.writeName(name, root: root)
    refreshCalloutNames()
    if saved {
      let effective = name.isEmpty ? CalloutWord.defaultName : name
      calloutStatus.stringValue =
        "Saved — the callout word is “\(effective)”. The listener picks it up when the config changes."
      calloutStatus.textColor = TilePalette.inkSoft
      log("audio stack: callout word saved") 
    } else {
      calloutStatus.stringValue = "Could not write skysuit.config.json."
      calloutStatus.textColor = .systemOrange
    }
  }

  private func calloutPress() {
    stopCallout()
    let settings = EchoAsrConfig.read(root: root)
    if let problem = settings.readinessProblem(probe: portProbe) {
      calloutStatus.stringValue = "ASR not ready — \(problem)"
      calloutStatus.textColor = .systemOrange
      return
    }
    calloutHolding = true
    calloutCapturing = true
    calloutPcm = []
    calloutSession += 1
    calloutRequest += 1
    calloutStatus.stringValue = "Listening — say “\(calloutField.stringValue), …” while you hold…"
    calloutStatus.textColor = .secondaryLabelColor
    let session = calloutSession
    audio.start { [weak self] ok, message in
      guard let self else { return }
      guard ok else {
        self.calloutHolding = false
        self.calloutCapturing = false
        self.calloutStatus.stringValue = message ?? "Microphone unavailable."
        self.calloutStatus.textColor = .systemRed
        return
      }
      guard self.calloutHolding, session == self.calloutSession else {
        if !self.calloutHolding { self.audio.stop() }
        return
      }
      let timer = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in
        self?.calloutTick(session: session)
      }
      RunLoop.main.add(timer, forMode: .common)
      self.calloutTimer = timer
    }
  }

  private func calloutTick(session: Int) {
    guard calloutHolding, session == calloutSession else { return }
    let chunk = audio.drain()
    if !chunk.isEmpty { calloutPcm.append(contentsOf: chunk) }
  }

  private func stopCallout() {
    calloutHolding = false
    calloutCapturing = false
    calloutTimer?.invalidate()
    calloutTimer = nil
    audio.stop()
  }

  private func calloutRelease() {
    calloutHolding = false
    guard calloutCapturing else { return }
    calloutCapturing = false
    calloutTimer?.invalidate()
    calloutTimer = nil
    let tail = audio.drain()
    if !tail.isEmpty { calloutPcm.append(contentsOf: tail) }
    audio.stop()
    calloutRequest += 1
    let request = calloutRequest
    let session = calloutSession
    let pcm = calloutPcm
    guard pcm.count >= EchoWav.sampleRate / 4 else {
      calloutStatus.stringValue = "Too short — hold the button while you say the callout word."
      calloutStatus.textColor = .systemOrange
      return
    }
    let settings = EchoAsrConfig.read(root: root)
    if let problem = settings.readinessProblem(probe: portProbe) {
      calloutStatus.stringValue = "ASR not ready — \(problem)"
      calloutStatus.textColor = .systemOrange
      return
    }
    let seconds = Double(pcm.count) / Double(EchoWav.sampleRate)
    calloutStatus.stringValue = String(format: "Captured %.1f s — transcribing…", seconds)
    calloutStatus.textColor = .secondaryLabelColor
    let names = CalloutWord.addressedNames(root: root)
    transcriber?.transcribe(pcm: pcm) { [weak self] result in
      guard let self else { return }
      guard session == self.calloutSession, request == self.calloutRequest else { return }
      switch result {
      case .success(let text):
        let verdict = CalloutWord.verdict(heard: text, names: names)
        self.calloutStatus.stringValue = CalloutWord.describe(verdict, names: names)
        self.calloutStatus.textColor = verdict.addressed ? .systemGreen : .systemOrange
        self.log("audio stack: callout test — addressed=\(verdict.addressed)")
      case .failure(let error):
        self.calloutStatus.stringValue = error.description
        self.calloutStatus.textColor = .systemRed
      }
    }
  }

  // MARK: — install (shared CLI plumbing)

  private func install(ids: [String], kind: InstallKind) {
    guard installProcess == nil else { return }
    guard !ids.isEmpty else { return }
    installKind = kind
    installProcess = AudioCLIProcess.start(
      root: root,
      arguments: AudioModelsCLI.arguments("install", ids: ids, root: root),
      onLine: { [weak self] line in self?.handleInstallLine(line) },
      onExit: { [weak self] code, err in self?.finishInstall(code: code, error: err) })
    if installProcess != nil {
      log("audio stack: installing \(ids.joined(separator: ", "))")
      applyInstallButtons()
      if kind == .speechIn {
        asrStatus.stringValue = "Installing whisper-small…"
        asrStatus.textColor = .secondaryLabelColor
      } else {
        voiceStatus.stringValue = "Installing the voices…"
        voiceStatus.textColor = .secondaryLabelColor
      }
    }
  }

  private func handleInstallLine(_ line: String) {
    guard let event = AudioInstallEvent.parse(line) else { return }
    let target = installKind == .speechIn ? asrStatus : voiceStatus
    switch event.kind {
    case .modelStart:
      target.stringValue = "Installing \(event.model ?? "model")…"
      target.textColor = .secondaryLabelColor
    case .fileStart:
      target.stringValue = "Installing \(event.model ?? "model")…"
      target.textColor = .secondaryLabelColor
    case .fileProgress:
      let percent = event.percent ?? 0
      let got = AudioModelsCLI.formatBytes(event.bytes ?? 0)
      let total = AudioModelsCLI.formatBytes(event.totalBytes ?? 0)
      target.stringValue = String(
        format: "Installing %@ · %.0f%% (%@ / %@)…", event.model ?? "model", percent, got, total)
      target.textColor = .secondaryLabelColor
    case .fileSkip:
      target.stringValue = "\(event.model ?? "model") already on disk — verifying…"
      target.textColor = .secondaryLabelColor
    case .fileDone, .modelDone:
      target.stringValue = "\(event.model ?? "model") installed — wiring the audio config…"
      target.textColor = .secondaryLabelColor
    case .modelError:
      target.stringValue = "Install failed — \(event.error ?? "install error")"
      target.textColor = .systemOrange
    case .done:
      target.stringValue = "Done — checking the audio config…"
      target.textColor = .secondaryLabelColor
    }
  }

  private func finishInstall(code: Int32, error: String) {
    let kind = installKind
    installProcess = nil
    installKind = nil
    applyInstallButtons()
    if code != 0 {
      let message = error.isEmpty ? "exit \(code)" : error
      log("audio stack: install failed (\(code)) — \(message)")
      let target = kind == .speechIn ? asrStatus : voiceStatus
      target.stringValue = "Install failed — \(message)"
      target.textColor = .systemOrange
      return
    }
    log("audio stack: install finished")
    refreshAsrReadiness()
    refreshStatus()
  }

  private func applyInstallButtons() {
    let busy = installProcess != nil
    asrInstallButton?.isEnabled = !busy
    voiceInstallButton?.isEnabled = !busy
    asrVerifyButton?.isEnabled = !busy
    voiceTestButton?.isEnabled = !busy
  }
}
