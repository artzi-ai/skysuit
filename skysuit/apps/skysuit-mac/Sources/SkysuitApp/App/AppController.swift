import AppKit

struct CleanSavedState {
  let timings: Bool
  let agentView: Bool
  let cameraView: Bool
  let drawing: Bool
  let debug: Bool
  let overlay: Bool
  let audioLayer: Bool
  let liveCaption: Bool
}

struct DisableSavedState {
  let timings: Bool
  let agentView: Bool
  let cameraView: Bool
  let drawing: Bool
  let debug: Bool
  let overlay: Bool
  let audioLayer: Bool
  let liveCaption: Bool
  let cleanMode: Bool
  let avatarHidden: Bool
  var muted: Bool
}

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private var statusItem: NSStatusItem?
  private var menuPreview: MenuPreviewOverlay?
  private var overlay: OverlayPanelController?
  private var overlayDemoItem: NSMenuItem?
  private var drawingLayerItem: NSMenuItem?
  private var debugViewItem: NSMenuItem?
  private var bubble: MuteBubblePanel?
  private var muteItem: NSMenuItem?
  private var skinMenu: NSMenu?
  private var skinOptionsMenu: NSMenu?
  private let mute = MuteState.shared
  private var telemetry: TelemetryController?
  private var muteGateWatcher: FSWatcher?
  private var skinPickWatcher: FSWatcher?
  var skins: SkinController?
  private var transcript: TranscriptController?
  private var transcriptPanel: TranscriptPanel?
  private var timingsPanel: TimingsPanel?
  private var workboardPanel: WorkboardPanel?
  private var timingsController: TimingsController?
  private var timingsDebugItem: NSMenuItem?
  private var agentViewPanel: AgentViewPanel?
  private var agentViewController: AgentViewController?
  private var liveScreenController: LiveScreenController?
  private var agentViewTimer: Timer?
  private var agentViewItem: NSMenuItem?
  private var cameraViewPanel: CameraViewPanel?
  private var cameraViewController: CameraViewController?
  private var cameraWatch: CameraWatchController?
  private var cameraViewItem: NSMenuItem?
  private var cameraDepthItem: NSMenuItem?
  private var cameraMenu: NSMenu?
  private var cameraDevices: [CameraDeviceInfo] = []
  private var cameraDevicesRefreshedAt = Date.distantPast
  private var cameraSelected: String?
  private var workbar: WorkbarController?
  private var workbarItem: NSMenuItem?
  private var lastSkinLogged: String?
  private var levelController: LevelController?
  private var lensFocusController: LensFocusController?
  private var lensFocusTarget: Double = SkinGlyph.defaultFocus
  private var lensFocusShown: Double = SkinGlyph.defaultFocus
  private var lensFocusGliding = false
  private var lastAnimAt = Date.distantPast
  private var micLevel: Double = 0
  private var animTimer: Timer?
  private var phase: Double = 0
  private var level: Double = 0
  private var lastLevelLog = Date.distantPast
  private var drawingLayer: DrawingLayerPanelController?
  private var drawingController: DrawingLayerController?
  private var drawingDrawer: DrawingUIDrawer?
  private var drawingInteractiveItem: NSMenuItem?
  private var audioCapture: AudioCaptureController?
  private var audioListener: ListenerProcess?
  private var agentHost: HostProcess?
  private var assistSession: AssistSessionController?
  private var assistViewer: AssistViewerController?
  private var debugPanel: DebugPanel?
  private var debugController: DebugController?
  private var agentStatusController: AgentStatusController?
  private var approvalController: CommandApprovalController?
  private var stopController: StopController?
  private var wireServer: WireServer?
  private var hotkeyBindings: [String: HotkeyBinding] = HotkeyBindings.defaults()
  private var hotkeyObjects: [String: GlobalHotKey] = [:]
  private var cleanItem: NSMenuItem?
  private var cleanMode = false
  private var cleanSaved: CleanSavedState?
  private var avatarItem: NSMenuItem?
  private var avatarHidden = false
  private var disableItem: NSMenuItem?
  private var disabled = false
  private var disableSaved: DisableSavedState?
  private var hotkeyListPanel: HotkeyListPanel?
  private var hotkeyHover = false
  private var hotkeyHoverState = HotkeyListHoverState()
  private var workingChip: WorkingChipPanel?
  private var versionLabel: VersionLabelPanel?
  private var audioLayer: AudioLayerPanel?
  private var audioLayerItem: NSMenuItem?
  private var liveCaptionPanel: LiveCaptionPanel?
  private var liveCaptionItem: NSMenuItem?
  private var agentStatus: AgentStatusFeed?
  private var lastAgentStatusState: String?
  private var agentPresence: AgentPresenceController?
  private var agentAvatar: AgentAvatarPanel?
  private var agentItem: NSMenuItem?
  private var switchAgentMenu: NSMenu?
  private var agentSpeaking = false
  private var permissionsWindow: PermissionsWindowController?
  private var chatWindow: ChatWindowController?
  private var audioModelsWindow: AudioModelsWindowController?
  private var audioSetupWindow: AudioSetupWindowController?
  private var settingsWindow: SettingsWindowController?
  private var feedbackWindow: FeedbackWindowController?
  var updateController: UpdateController?
  private var updateItem: NSMenuItem?
  private var agentSetupWindow: AgentSetupWindowController?
  private var avatarPrompt: AvatarTextPromptController?
  private let root = SkysuitPaths.root()

  func applicationWillTerminate(_ notification: Notification) {
    telemetry?.flushOnQuit()
    cameraWatch?.stop(reason: "quit — camera off")
    audioListener?.stop()
    agentHost?.stop()
    assistSession?.stop()
    assistViewer?.stop()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    // the avatar's finger-count gestures read the trackpad's contact frames.
    TrackpadTouches.shared.start()
    // ⌘V paste in text fields needs an Edit menu (main-menu key equivalents).
    SkysuitMainMenu.install()

    let restoredMuted = MuteGate.restoredMuted(in: AgentStatusFile.dataDir(root: root))
    mute.restore(restoredMuted)
    // ACTIVE LISTENING: one master toggle (the avatar press / mute.json). Off ⇒
    // all three senses stop; on ⇒ each streams iff its own preference is on. The master is set on
    // the gates BEFORE any listener is registered, so a restored mute never starts a capture.
    WebcamGate.shared.setListening(!restoredMuted)
    VisionGate.shared.setListening(!restoredMuted)
    MicGate.shared.setListening(!restoredMuted)
    // the workbar's computer-use gate: both halves on unless saved off
    let savedComputerUse =
      ComputerUseState.read(in: AgentStatusFile.dataDir(root: root))
      ?? ComputerUseState(mouse: true, keyboard: true, at: nil)
    ComputerUseGate.shared.set(mouse: savedComputerUse.mouse, keyboard: savedComputerUse.keyboard)
    ComputerUseState.write(
      in: AgentStatusFile.dataDir(root: root), mouse: savedComputerUse.mouse,
      keyboard: savedComputerUse.keyboard)
    // the workbar's speaking gate: the agent's voice on unless saved off
    let savedSpeaking =
      SpeakingState.read(in: AgentStatusFile.dataDir(root: root))
      ?? SpeakingState(enabled: true, at: nil)
    SpeakingGate.shared.setEnabled(savedSpeaking.enabled)
    SpeakingState.write(in: AgentStatusFile.dataDir(root: root), enabled: savedSpeaking.enabled)
    // the mic preference: on unless saved off
    let savedMic =
      MicToggleState.read(in: AgentStatusFile.dataDir(root: root))
      ?? MicToggleState(enabled: true, at: nil)
    MicGate.shared.setEnabled(savedMic.enabled)
    MicToggleState.write(in: AgentStatusFile.dataDir(root: root), enabled: savedMic.enabled)

    let telemetryController = TelemetryController(
      root: root,
      isListening: { MicGate.shared.active },
      skin: { [weak self] in self?.skins?.resolved?.id ?? "default" },
      log: { [weak self] line in self?.writeStatus(line) }
    )
    telemetry = telemetryController
    telemetryController.start()

    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    if let button = item.button {
      button.image = MenuBarIcon.image()
      button.toolTip = "Skysuit \(BuildInfo.display()) — muted"
    }

    let menu = buildStatusMenu()
    menu.delegate = self
    item.menu = menu
    statusItem = item

    let panel = MuteBubblePanel(root: root)
    panel.onToggle = { [weak self] in self?.toggleMute() }
    panel.onGesture = { [weak self] gesture in self?.handleAvatarClick(gesture) }
    panel.onProbe = { [weak self] line in self?.writeStatus(line) }
    panel.onMoved = { [weak self] in self?.avatarMoved() }
    bubble = panel
    panel.show()

    let versionPanel = VersionLabelPanel { [weak self] line in self?.writeStatus(line) }
    versionLabel = versionPanel
    versionPanel.show()

    workingChip = WorkingChipPanel(lensFrame: panel.visibleFaceFrame)
    panel.onFaceChanged = { [weak self] in self?.renderWorkingChip(self?.timingsPanel?.feed) }

    let hotkeys = HotkeyListPanel(rows: HotkeyListContent.rows(bindings: hotkeyBindings))
    hotkeys.onPickAction = { [weak self] action in self?.beginRecordingHotkey(action) }
    hotkeys.onNewChord = { [weak self] action, keyCode, modifiers in
      self?.recordHotkey(action, keyCode: keyCode, modifiers: modifiers)
    }
    hotkeys.onCancelRecording = { [weak self] in
      self?.hotkeyListPanel?.endRecording(notice: nil)
    }
    hotkeys.onClose = { [weak self] in
      self?.closeHotkeyList()
    }
    hotkeyListPanel = hotkeys

    let audio = AudioLayerPanel(root: root)
    audioLayer = audio
    audio.setMuted(mute.isMuted)
    audio.show()

    let liveCaption = LiveCaptionPanel(root: root)
    liveCaptionPanel = liveCaption
    liveCaption.setMuted(mute.isMuted)
    liveCaption.log = { [weak self] line in self?.writeStatus(line) }
    liveCaption.show()

    mute.onChange { [weak self] in self?.paintMuteState() }
    startMuteGateWatch()

    let controller = SkinController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    skins = controller
    controller.onChange = { [weak self] skin in self?.applySkin(skin) }
    controller.onConfigChange = { [weak self] before, after in
      self?.applyConfigChange(before: before, after: after)
    }
    controller.reload(initial: true)
    controller.startWatching()
    startSkinPickWatch()

    let presence = AgentPresenceController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    agentPresence = presence
    presence.onChange = { [weak self] on in self?.applyAgentPresence(on) }
    presence.startWatching()
    if let bubblePanel = bubble {
      let lensD = MuteBubblePanel.lensDiameter(for: NSScreen.main ?? NSScreen.screens.first)
      let avatar = AgentAvatarPanel(lensFrame: bubblePanel.lensFrame, lens: lensD)
      avatar.apply(look: SkinLook(skin: skins?.pool[agentSkinId()]))
      agentAvatar = avatar
    }
    // pick the Mac's Node.js runtime before the host or the listener starts on it
    resolveNodeAtStartup()
    applyAgentPresence(presence.enabled)

    let capture = AudioCaptureController(root: root) { [weak self] line in self?.writeStatus(line) }
    capture.announce()
    audioCapture = capture
    let listener = ListenerProcess { [weak self] line in self?.writeStatus(line) }
    audioListener = listener
    if MicGate.shared.active {
      capture.start()
      listener.start(root: root)
    }

    let levels = LevelController(root: root) { [weak self] line in self?.writeStatus(line) }
    levelController = levels
    levels.startWatching()
    capture.onLevel = { [weak self] lvl in self?.micLevel = lvl }
    startAnimating()

    let lensFocus = LensFocusController(root: root) { [weak self] line in self?.writeStatus(line) }
    lensFocusController = lensFocus
    lensFocus.onChange = { [weak self] focus in self?.lensFocusTarget = focus }
    lensFocus.startWatching()

    let transcriptBubble = TranscriptPanel(root: root)
    transcriptPanel = transcriptBubble
    transcriptBubble.apply(look: SkinLook(skin: skins?.resolved))
    transcriptBubble.onReplay = { [weak self] entry in self?.replayEntry(entry) }
    transcriptBubble.onAcknowledge = { [weak self] entry in self?.acknowledgeEntry(entry) }
    transcriptBubble.onClearAcknowledged = { [weak self] entry in self?.clearAcknowledgedEntry(entry) }
    transcriptBubble.onTogglePause = { [weak self] in
      _ = self?.wireServer?.toggleSpeechPause()
    }
    transcriptBubble.log = { [weak self] line in self?.writeStatus(line) }
    let tc = TranscriptController(root: SkysuitPaths.root()) { [weak self] line in
      self?.writeStatus(line)
    }
    transcript = tc
    tc.onChange = { [weak self] entries, history, reactions, relations in
      self?.transcriptPanel?.render(
        entries, history: history, reactions: reactions, relations: relations)
      self?.liveCaptionPanel?.render(entries)
    }
    tc.startWatching()

    // the workboard panel: the workbar's `workboard` button toggles it —
    // its data is <data>/workboard.json (the board's own logic, not a suit toggle)
    workboardPanel = WorkboardPanel(root: root) { [weak self] line in self?.writeStatus(line) }

    let tp = TimingsPanel(root: root) { [weak self] line in self?.writeStatus(line) }
    timingsPanel = tp
    // hovering (or pinning) a WORKING ON row on the workboard marks that run's
    // WORKING row in the timings window 
    workboardPanel?.onMarkRun = { [weak self] mark in self?.timingsPanel?.setHighlight(mark) }
    // the reverse: hovering a WORKING (run) or QUEUE row in the
    // timings window highlights the workboard items it belongs to
    tp.onHoverItem = { [weak self] item in self?.workboardPanel?.setTimingsHighlight(item) }
    // the board comes back the way he left it: a restart hid it every
    // time — the shown/hidden state is persisted in workboard-visible.json (absent ⇒
    // hidden: the card is closed until the workbar's workboard button opens it)
    let workboardShown =
      PanelVisibility.read(
        in: AgentStatusFile.dataDir(root: root), fileName: PanelVisibility.workboardFileName
      )?.visible ?? false
    if workboardShown { workboardPanel?.show() }
    tp.apply(look: SkinLook(skin: skins?.resolved))
    let timc = TimingsController(root: root) { [weak self] line in self?.writeStatus(line) }
    timingsController = timc
    timc.onChange = { [weak self] feed in
      self?.timingsPanel?.render(feed)
      self?.renderWorkingChip(feed)
    }
    timc.startWatching()
    let timingsShown =
      PanelVisibility.read(
        in: AgentStatusFile.dataDir(root: root), fileName: PanelVisibility.timingsFileName
      )?.visible ?? true
    if timingsShown { tp.show() } else { tp.hide() }
    timingsDebugItem?.state = timingsShown ? .on : .off

    let avp = AgentViewPanel(root: root)
    agentViewPanel = avp
    avp.apply(look: SkinLook(skin: skins?.resolved))
    let visionOn = VisionToggleState.read(in: AgentStatusFile.dataDir(root: root))?.enabled ?? true
    VisionGate.shared.setEnabled(visionOn)
    avp.setVisionEnabled(visionOn)
    avp.onToggleVision = { [weak self] in self?.toggleVisionEnabled() }
    let avc = AgentViewController(root: root) { [weak self] line in self?.writeStatus(line) }
    agentViewController = avc
    avc.onChange = { [weak self] shot, at, blobs in self?.agentViewPanel?.render(shot: shot, shotAt: at, blobs: blobs) }
    avc.startWatching()
    let avShown =
      PanelVisibility.read(
        in: AgentStatusFile.dataDir(root: root), fileName: PanelVisibility.agentViewFileName
      )?.visible ?? true
    if avShown { avp.show() } else { avp.hide() }
    agentViewItem?.state = avShown ? .on : .off

    let cvp = CameraViewPanel(root: root)
    cameraViewPanel = cvp
    cvp.setMuted(mute.isMuted)
    cvp.apply(look: SkinLook(skin: skins?.resolved))
    cvp.onToggleDepth = { [weak self] in self?.toggleCameraDepth() }
    let cameraOn = CameraToggleState.read(in: cameraDir)?.enabled ?? true
    WebcamGate.shared.setEnabled(cameraOn)
    // persist the effective consent state from the first launch: the camera gate
    // (CameraConsent · the camera-mac plugin) FAILS CLOSED, so the enabled state
    // must exist on disk before any tool asks to look
    CameraToggleState.write(in: cameraDir, enabled: cameraOn)
    cvp.setEnabled(cameraOn)
    cvp.onToggleEnabled = { [weak self] in self?.toggleCameraEnabled() }
    let cvc = CameraViewController(root: root) { [weak self] line in self?.writeStatus(line) }
    cameraViewController = cvc
    cvc.onChange = { [weak self] frame, at, presence in self?.cameraViewPanel?.render(frame: frame, frameAt: at, presence: presence) }
    cvc.onDepth = { [weak self] depth, at, reading in
      self?.cameraViewPanel?.renderDepth(depth: depth, depthAt: at, reading: reading)
    }
    cvc.startWatching()
    let cvShown =
      PanelVisibility.read(
        in: AgentStatusFile.dataDir(root: root), fileName: PanelVisibility.cameraViewFileName
      )?.visible ?? true
    if cvShown { cvp.show() } else { cvp.hide() }
    cameraViewItem?.state = cvShown ? .on : .off
    let depthOn = CameraDepthView.read(in: cameraDir)?.showsDepth ?? true
    cvp.setShowsDepth(depthOn)
    cameraDepthItem?.state = depthOn ? .on : .off

    let cw = CameraWatchController(root: root) { [weak self] line in self?.writeStatus(line) }
    cameraWatch = cw
    cw.setListening(!mute.isMuted)
    cw.setEnabled(WebcamGate.shared.enabled)
    cw.setVisible(WebcamGate.shared.visible)
    WebcamGate.shared.onChange { [weak self] in
      guard let self else { return }
      let gate = WebcamGate.shared
      // the webcam PiP's shown state on disk — the camera-mac plugin's consent gate reads it
      CameraVisibleState.write(cameraDir: self.cameraDir, visible: gate.visible)
      self.cameraWatch?.setListening(gate.listening)
      self.cameraWatch?.setEnabled(gate.enabled)
      self.cameraWatch?.setVisible(gate.visible)
    }

    let live = LiveScreenController(root: root) { [weak self] line in self?.writeStatus(line) }
    liveScreenController = live
    live.excludedWindowNumbers = { [weak self] in
      [self?.agentViewPanel?.windowNumber, self?.cameraViewPanel?.windowNumber].compactMap { $0 }
    }
    live.onFrame = { [weak self] image, at in self?.agentViewController?.acceptLiveScreen(image, at: at) }
    VisionGate.shared.onChange { [weak self] in
      guard let self else { return }
      if VisionGate.shared.active {
        self.liveScreenController?.start()
        self.agentViewPanel?.startCursorTracking()
      } else {
        self.liveScreenController?.stop()
        self.agentViewPanel?.stopCursorTracking()
        ScreenLiveStatus.writeOff(dir: AgentStatusFile.dataDir(root: root))
      }
    }

    // THE WORKBAR: the app's own menubar strip under the mac menubar.
    let wb = WorkbarController(
      root: root,
      skinPalette: { [weak self] in self?.skins?.resolved?.palette },
      skinStyle: { [weak self] in self?.skins?.resolved?.workbar },
      stateFor: { [weak self] action in
        self?.workbarState(for: action) ?? WorkbarItemState(on: false)
      },
      onActivate: { [weak self] item in self?.workbarRun(item.action ?? "") },
      onOption: { [weak self] item, option in
        self?.workbarRun(WorkbarSpec.optionAction(item, option))
      },
      onHud: { [weak self] _, hud in self?.workbarToggleHud(hud) },
      log: { [weak self] line in self?.writeStatus(line) }
    )
    workbar = wb
    wb.start()
    workbarItem?.state = wb.visible ? .on : .off

    let avt = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
      self?.agentViewPanel?.tick(now: Date())
      self?.agentViewController?.reload()
      self?.cameraViewPanel?.tick(now: Date())
      self?.cameraViewController?.reload()
      self?.cameraWatch?.ensure()
    }
    RunLoop.main.add(avt, forMode: .common)
    agentViewTimer = avt

    let dl = DrawingLayerPanelController()
    dl.apply(look: SkinLook(skin: skins?.resolved))
    dl.onLog = { [weak self] line in self?.writeStatus(line) }
    dl.onDrawPath = { [weak self] points in self?.addFreehand(points) }
    dl.onUI = { [weak self] annotation in
      guard let self else { return }
      let drawer = self.drawingDrawer ?? DrawingUIDrawer()
      self.drawingDrawer = drawer
      let at = annotation.rect.map { AnnotationPoint(x: $0.x, y: $0.y) } ?? AnnotationPoint(x: 200, y: 200)
      drawer.show(for: annotation, look: SkinLook(skin: self.skins?.resolved), at: at)
    }
    dl.onInteractiveChange = { [weak self] on in
      self?.drawingInteractiveItem?.state = on ? .on : .off
    }
    drawingLayer = dl
    let dc = DrawingLayerController(root: root) { [weak self] line in self?.writeStatus(line) }
    drawingController = dc
    dc.onChange = { [weak self] annotations in self?.drawingLayer?.render(annotations) }
    dc.startWatching()
    dl.show()
    drawingLayerItem?.state = .on
    writeStatus("drawing layer up — click-through (menu: Draw freehand)")

    let dp = DebugPanel { [weak self] line in self?.writeStatus(line) }
    dp.apply(look: SkinLook(skin: skins?.resolved))
    debugPanel = dp
    let dbg = DebugController(root: root) { [weak self] line in self?.writeStatus(line) }
    debugController = dbg
    dbg.onChange = { [weak self] reading in self?.debugPanel?.render(reading) }
    dbg.startWatching()

    let statusController = AgentStatusController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    agentStatusController = statusController
    statusController.onChange = { [weak self] feed in self?.applyAgentStatus(feed) }
    statusController.startWatching()

    // THE APPROVAL CARD: the host mirrors a pending permission card to
    // <data>/approvals.json — show it, answer it (Allow once · Allow always · Deny).
    let approvals = CommandApprovalController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    approvalController = approvals
    approvals.startWatching()

    let stop = StopController(root: root) { [weak self] line in self?.writeStatus(line) }
    stopController = stop
    stop.onStop = { [weak self] _, _ in
      let now = ISO8601DateFormatter().string(from: Date())
      self?.applyAgentStatus(
        AgentStatusFeed(at: now, state: "stopped", since: now, turn: nil, utterance: nil, tool: nil, note: "stop requested")
      )
    }
    stop.start()

    hotkeyBindings = HotkeyBindings.load(in: AgentStatusFile.dataDir(root: root))
    installHotkeys()
    refreshHotkeyUI()

    let wire = WireServer(
      root: root,
      voice: { [weak self] in self?.skins?.resolved?.voice },
      agentSkin: { [weak self] in self?.agentSkinForWire() },
      setAgentEnabled: { [weak self] on in self?.setAgentEnabledFromWire(on) ?? on },
      cleanState: { [weak self] in self?.cleanModeFromWire() ?? false },
      setClean: { [weak self] on in self?.setCleanModeFromWire(on) ?? on },
      avatarVisible: { [weak self] in self?.avatarVisibleFromWire() ?? true },
      setAvatarVisible: { [weak self] on in self?.setAvatarVisibleFromWire(on) ?? on },
      disableState: { [weak self] in self?.disabledFromWire() ?? false },
      setDisabled: { [weak self] on in self?.setDisabledFromWire(on) ?? on },
      depthState: { [weak self] in self?.cameraDepthFromWire() ?? true },
      setDepth: { [weak self] on in self?.setCameraDepthFromWire(on) ?? on },
      visionState: { [weak self] in self?.visionEnabledFromWire() ?? true },
      setVision: { [weak self] on in self?.setVisionEnabledFromWire(on) ?? on },
      webcamState: { [weak self] in self?.cameraEnabledFromWire() ?? true },
      setWebcam: { [weak self] on in self?.setCameraEnabledFromWire(on) ?? on },
      timingsState: { [weak self] in self?.timingsVisibleFromWire() ?? false },
      setTimings: { [weak self] on in self?.setTimingsVisibleFromWire(on) ?? on },
      hotkeys: { [weak self] in self?.hotkeyLabels() ?? [:] },
      setHotkey: { [weak self] action, keyCode, modifiers in
        self?.setHotkeyChord(action: action, keyCode: keyCode, modifiers: modifiers)
      },
      resetHotkeys: { [weak self] in self?.resetHotkeys() },
      onSpeaking: { [weak self] speaking in self?.setAgentSpeaking(speaking) },
      onReact: { [weak self] emoji in self?.agentReactedInAvatar(emoji) },
      onChat: { [weak self] in self?.showChat() },
      onAudioModels: { [weak self] in self?.showAudioModels() },
      onKaraoke: { [weak self] key, timing in self?.transcriptPanel?.setKaraoke(key: key, timing: timing) },
      onSpeechState: { [weak self] key, paused in
        self?.transcriptPanel?.setSpeechState(key: key, paused: paused)
      },
      micLevel: { [weak self] in self?.micLevel ?? 0 },
      onAct: { [weak self] kind, params in self?.telemetry?.recordAct(kind: kind, params: params) },
      onObserve: { [weak self] kind in self?.telemetry?.recordObserve(kind: kind) },
      onUsage: { [weak self] provider, model, input, output in
        self?.telemetry?.recordUsage(
          provider: provider, model: model, inputTokens: input, outputTokens: output)
      },
      onFeedback: { [weak self] kind, params in
        self?.feedbackFromWire(kind: kind, params: params) ?? ["ok": false, "error": "the app is going away"]
      },
      onSkins: { [weak self] params in
        self?.skinsFromWire(params: params) ?? ["ok": false, "error": "the app is going away"]
      },
      onUpdate: { [weak self] params in
        self?.updateFromWire(params: params) ?? ["ok": false, "error": "the app is going away"]
      },
      onWireError: { [weak self] in self?.telemetry?.recordError() },
      log: { [weak self] line in self?.writeStatus(line) }
    )
    wireServer = wire
    wire.start()

    writeStatus("menu-bar item up — \(BuildInfo.display())")
    let updates = UpdateController(log: { [weak self] line in self?.writeStatus(line) })
    updates.onChange = { [weak self] in self?.paintUpdateState() }
    updateController = updates
    updates.startAutoChecks()
    let lensScreen = NSScreen.main ?? NSScreen.screens.first
    let lensD = MuteBubblePanel.lensDiameter(for: lensScreen)
    let notchW = MuteBubblePanel.notchWidth(for: lensScreen)
    writeStatus(
      "lens up — \(Int(lensD))×\(Int(lensD)) · notch \(notchW.map { String(format: "%.0f pt", $0) } ?? "none") · focus \(String(format: "%.2f", lensFocus.focus))"
    )
    writeStatus(
      mute.isMuted
        ? "started with active listening off (last state) — mic, webcam and vision stopped; press the avatar to listen"
        : "started with active listening on (last state) — each sense follows its preference")
    announceStartup()
    runFirstRunScreens()
  }

  /// First startup node detection. The app does not bundle Node —
  /// it runs the host, listener and audio CLI on one the Mac has. A saved choice (node.json)
  /// is reused as-is; otherwise scan the Mac: one node and it works ⇒ use it as usual; several
  /// and at least one is Node 22.13+ ⇒ ask the user which one; none new enough ⇒ say so.
  private func resolveNodeAtStartup() {
    let dir = SkysuitPaths.dataDir(root: root)
    if let saved = NodeChoiceStore.read(in: dir), FileManager.default.isExecutableFile(atPath: saved) {
      writeStatus("node: using the saved choice \(saved)")
      return
    }
    // an explicit SKYSUIT_NODE is the owner's word — never ask
    let env = ProcessInfo.processInfo.environment
    if let forced = env["SKYSUIT_NODE"], !forced.isEmpty, FileManager.default.isExecutableFile(atPath: forced) {
      writeStatus("node: using SKYSUIT_NODE=\(forced)")
      return
    }
    let found = NodeDetection.candidates(env: env, root: root)
    switch NodeDetection.decide(found) {
    case .use(let node):
      NodeChoiceStore.write(path: node.path, version: node.version, source: node.source, in: dir)
      writeStatus("node: detected \(node.summary) — the only Node.js on this Mac")
    case .confirm(let working):
      guard let picked = promptNodeChoice(working) else {
        writeStatus(
          "node: \(working.count) usable Node.js runtime(s) found — no choice made yet, using the default resolution")
        return
      }
      NodeChoiceStore.write(
        path: picked.path, version: picked.version, source: picked.source + " (picked)", in: dir)
      writeStatus("node: user picked \(picked.summary)")
    case .none(let others):
      writeStatus(
        "node: no Node 22.13+ found — \(others.isEmpty ? "no node on this Mac" : others.map(\.summary).joined(separator: "; "))")
      informNoUsableNode(others)
    }
  }

  /// Ask which of the working Node.js runtimes to use (newest listed first). nil when the user
  /// declined to pick now — nothing is saved and the next launch asks again.
  private func promptNodeChoice(_ working: [NodeCandidate]) -> NodeCandidate? {
    let alert = NSAlert()
    alert.messageText = "Which Node.js should Skysuit use?"
    alert.informativeText =
      "Skysuit found \(working.count) Node.js runtimes that work (22.13+). Its agent host, listener and audio tools run on the one you pick."
    alert.alertStyle = .informational
    let popup = NSPopUpButton(
      frame: NSRect(x: 0, y: 0, width: 460, height: 26), pullsDown: false)
    for c in working { popup.addItem(withTitle: "\(c.version ?? "?") — \(c.path)") }
    popup.sizeToFit()
    alert.accessoryView = popup
    alert.addButton(withTitle: "Use This Node")
    alert.addButton(withTitle: "Not Now")
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let idx = popup.indexOfSelectedItem
    return (idx >= 0 && idx < working.count) ? working[idx] : working.first
  }

  /// No Node 22.13+ on this Mac — tell the user what was found and how to fix it.
  private func informNoUsableNode(_ found: [NodeCandidate]) {
    let alert = NSAlert()
    alert.messageText = "Node.js 22.13 or newer is needed"
    if found.isEmpty {
      alert.informativeText =
        "No Node.js was found on this Mac. Skysuit's agent host, listener and audio tools need Node 22.13+ — install it from nodejs.org (or `brew install node`), then reopen Skysuit."
    } else {
      let list = found.map { "• \($0.summary)" }.joined(separator: "\n")
      alert.informativeText =
        "Skysuit found these Node.js runtimes and none is 22.13 or newer:\n\n\(list)\n\nInstall Node 22.13+ from nodejs.org (or `brew install node`), or set SKYSUIT_NODE, then reopen Skysuit."
    }
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
  }

  private func permissionsController() -> PermissionsWindowController {
    if let existing = permissionsWindow { return existing }
    let controller = PermissionsWindowController(dir: AgentStatusFile.dataDir(root: root)) { [weak self] line in
      self?.writeStatus(line)
    }
    permissionsWindow = controller
    return controller
  }

  @objc private func showPermissions() {
    permissionsController().show()
  }

  private func settingsController() -> SettingsWindowController {
    if let existing = settingsWindow { return existing }
    let controller = SettingsWindowController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    controller.onOpenPermissions = { [weak self] in self?.showPermissions() }
    controller.onOpenAudioModels = { [weak self] in self?.showAudioModels() }
    controller.onSendFeedback = { [weak self] kind in self?.showFeedback(kind) }
    controller.onOpenAgentSetup = { [weak self] roster in self?.showAgentSetup(roster: roster) }
    controller.onEditAgent = { [weak self] roster, record in
      self?.showAgentSetup(roster: roster, editing: record)
    }
    controller.onAgentRosterChanged = { [weak self] roster in self?.applyAgentRoster(roster) }
    // Skins studio: a saved skin.json reloads the pool;
    // Submit to Skysuit uploads the exported .skysuit package from the app —
    // the same registry gate the agent's `skins.submit` tool posts to.
    controller.onSkinFolderChanged = { [weak self] in self?.skins?.reload() }
    // Skins registry: the Skins pane lists skysuit.artzi.ai skins.
    controller.registryAutoLoad = true
    controller.onSubmitSkin = { [weak self] url, completion in
      self?.submitSkinPackage(url, completion: completion)
    }
    controller.agentStatusFeed = { [weak self] in self?.agentStatus }
    controller.skinPool = { [weak self] in
      guard let self, let skins = self.skins else { return [] }
      return Array(skins.pool.values)
    }
    controller.activeSkinIds = { [weak self] in self?.skins?.activeIds ?? [] }
    controller.onSelectSkin = { [weak self] ids in
      guard let self, !ids.isEmpty else { return }
      self.skins?.activate(ids)
      self.writeStatus("skin: settings pick — \(ids.joined(separator: "+"))")
    }
    controller.onResetAvatarPosition = { [weak self] in
      guard let self, let message = self.doResetAvatarPosition() else { return nil }
      self.writeStatus("avatar: \(message)")
      return "Avatar \(message)"
    }
    controller.telemetryEnabled = { [weak self] in self?.telemetry?.isEnabled ?? false }
    controller.onSetTelemetry = { [weak self] on in self?.telemetry?.setEnabled(on) }
    controller.menuBarIcon = { [weak self] in self?.menuBarIconChoice ?? .skin }
    controller.onSetMenuBarIcon = { [weak self] value in
      guard let self else { return }
      if SkinMenuBarIconStore.save(value, in: AgentStatusFile.dataDir(root: self.root)) {
        self.writeStatus("menubar icon: \(value.rawValue) (\(value.title))")
      } else {
        self.writeStatus("menubar icon: save FAILED")
      }
      self.paintMenuIcon()
      self.rebuildSkinMenu()
    }
    settingsWindow = controller
    return controller
  }

  @objc private func resetAvatarPosition() {
    guard let message = doResetAvatarPosition() else { return }
    writeStatus("avatar: \(message)")
  }

  private func doResetAvatarPosition() -> String? {
    guard let bubble, let frame = bubble.resetAnchor() else { return nil }
    let x = Int(frame.midX.rounded())
    let top = Int(frame.maxY.rounded())
    return "position reset — back under the notch (\(x),\(top))"
  }

  @objc private func showSettings() {
    settingsController().show()
  }

  // MARK: — Send feedback / Report a bug 

  private func feedbackController() -> FeedbackWindowController {
    if let existing = feedbackWindow { return existing }
    let controller = FeedbackWindowController(
      diagnostics: { [weak self] in self?.feedbackDiagnostics() ?? FeedbackDiagnostics.current() },
      log: { [weak self] line in self?.writeStatus(line) },
      dataDir: AgentStatusFile.dataDir(root: root))
    feedbackWindow = controller
    return controller
  }

  // MARK: — the agent's feedback tool 

  /// The Mac half of `feedback.send`: `form` pops a prefilled feedback/bug form for the user
  /// to confirm or change (nothing sent yet), `send` posts the message straight away with no
  /// form, and `send-open` posts the form that is open exactly as the user left it — the
  /// voice-confirm path.
  private func feedbackFromWire(kind rawKind: String, params: [String: Any]) -> [String: Any] {
    let kind: FeedbackKind = rawKind == "bug" ? .bug : .feedback
    let mode = (params["mode"] as? String) ?? "form"
    let message = (params["message"] as? String) ?? ""
    let email = (params["email"] as? String) ?? ""
    let dataDir = AgentStatusFile.dataDir(root: root)
    switch mode {
    case "form":
      let prefillEmail = email.isEmpty ? FeedbackStore.lastEmail(dataDir: dataDir) : email
      DispatchQueue.main.sync {
        self.feedbackController().prefill(kind, email: prefillEmail, message: message)
      }
      writeStatus("feedback: agent opened a prefilled \(kind.rawValue) form")
      return ["ok": true, "opened": true, "mode": "form", "kind": kind.rawValue]
    case "send-open":
      let draft: FeedbackWindowController.Draft? = DispatchQueue.main.sync {
        self.feedbackController().currentDraft()
      }
      guard let draft else {
        return ["ok": false, "error": "no feedback form is open — open one with mode 'form' first, or use mode 'send'"]
      }
      let result = submitFeedback(
        kind: draft.kind, email: draft.email, message: draft.message, images: draft.images,
        dataDir: dataDir)
      if (result["sent"] as? Bool) == true {
        DispatchQueue.main.sync { self.feedbackController().closeAfterExternalSend() }
      }
      return result
    case "send":
      return submitFeedback(kind: kind, email: email, message: message, images: [], dataDir: dataDir)
    default:
      return ["ok": false, "error": "unknown feedback mode \(mode)"]
    }
  }

  private func submitFeedback(
    kind: FeedbackKind, email: String, message: String, images: [FeedbackImage], dataDir: URL
  ) -> [String: Any] {
    guard
      let payload = FeedbackClient.payload(
        kind: kind, email: email, message: message, diagnostics: feedbackDiagnostics(), images: images)
    else {
      return ["ok": false, "error": "the report needs a valid email address and a non-empty message"]
    }
    var outcome: Result<String, Error>?
    let done = DispatchSemaphore(value: 0)
    Task {
      do { outcome = .success(try await FeedbackClient.send(payload)) }
      catch { outcome = .failure(error) }
      done.signal()
    }
    _ = done.wait(timeout: .now() + 30)
    switch outcome {
    case .success(let id):
      FeedbackStore.record(id: id, kind: kind, email: payload.email, message: payload.message, dataDir: dataDir)
      writeStatus("feedback: agent sent \(kind.rawValue) \(id)")
      return ["ok": true, "sent": true, "id": id, "kind": kind.rawValue, "mode": "send"]
    case .failure(let error):
      let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      writeStatus("feedback: agent send failed — \(detail)")
      return ["ok": false, "error": detail]
    case .none:
      return ["ok": false, "error": "the feedback send timed out"]
    }
  }

  /// The facts every feedback / bug report carries: this build, this Mac, the active agent
  ///.
  private func feedbackDiagnostics() -> FeedbackDiagnostics {
    let active = activeAgentRecord()
    return FeedbackDiagnostics.current(
      agent: active.map { .init(name: $0.name, provider: $0.provider, model: $0.model) })
  }

  private func showFeedback(_ kind: FeedbackKind) {
    feedbackController().show(kind)
  }

  @objc private func sendFeedback() { showFeedback(.feedback) }

  @objc private func reportBug() { showFeedback(.bug) }

  /// THE ASSIST SESSION: raise a request on the relay, show the 6-char code, and
  /// carry the cards, the live indicator and the hostd bridge while an agent is linked.
  private func assistController() -> AssistSessionController {
    if let assistSession { return assistSession }
    let controller = AssistSessionController(root: root) { [weak self] line in self?.writeStatus(line) }
    assistSession = controller
    return controller
  }

  @objc private func requestAssistance() {
    assistController().startRequest()
  }

  /// THE ASSISTER'S SIDE: enter the other Mac's assist id + code, then
  /// the ASSISTED SCREEN panel shows its screen and a Disconnect control ends the session.
  private func assistViewerController() -> AssistViewerController {
    if let assistViewer { return assistViewer }
    let controller = AssistViewerController { [weak self] line in self?.writeStatus(line) }
    assistViewer = controller
    return controller
  }

  @objc private func assistAnotherMac() {
    assistViewerController().promptLink()
  }

  @objc private func showAgents() {
    settingsController().show(pane: .agents)
  }

  // MARK: — the agent roster 

  /// The roster's active record — the agent the suit runs. nil = no agent active.
  private func activeAgentRecord() -> AgentRecord? {
    AgentRosterStore.read(in: AgentStatusFile.dataDir(root: root)).active
  }

  private func agentDisplayName() -> String {
    activeAgentRecord()?.name ?? AgentIdentity.defaultName
  }

  private func agentSkinId() -> String {
    activeAgentRecord()?.effectiveSkin ?? AgentIdentity.skinId
  }

  /// The small guest-agent badge draws only when the guest agent is on and no roster agent is
  /// active: an active roster agent IS the main avatar (the suit wears its skin), so drawing
  /// the badge beside it would show the same agent twice.
  private var showsGuestAgentBadge: Bool {
    AgentBadgePolicy.showsGuestBadge(
      presenceEnabled: agentPresence?.enabled == true,
      hasActiveRosterAgent: activeAgentRecord() != nil)
  }

  // MARK: — Switch to (the menu-bar agent picker)

  /// The "Switch to" submenu: one item per agent on the roster, the active one checked, and a
  /// New Agent… door to Settings → Agents. The roster is re-read on every open (NSMenuDelegate
  /// menuNeedsUpdate) — the same `<data>/agents.json` the Agents pane and the wizard write.
  private func rebuildSwitchAgentMenu() {
    guard let menu = switchAgentMenu else { return }
    menu.removeAllItems()
    let roster = AgentRosterStore.read(in: AgentStatusFile.dataDir(root: root))
    if roster.agents.isEmpty {
      let empty = NSMenuItem(title: "No agent yet", action: nil, keyEquivalent: "")
      empty.isEnabled = false
      menu.addItem(empty)
    }
    for record in roster.agents {
      let item = NSMenuItem(title: record.name, action: #selector(switchAgent(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = record.id
      item.state = roster.activeId == record.id ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let create = NSMenuItem(title: "New Agent…", action: #selector(showAgents), keyEquivalent: "")
    create.target = self
    menu.addItem(create)
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    if menu === switchAgentMenu { rebuildSwitchAgentMenu() }
    if menu === cameraMenu {
      if Date().timeIntervalSince(cameraDevicesRefreshedAt) > 4 { refreshCameraDevices() }
      rebuildCameraMenu()
    }
  }

  // MARK: — Camera picker (Webcam ▸ Camera)

  /// The Camera submenu: "Auto (built-in)" then every device, the active pick checked. The
  /// list is this Mac's own cameras (`AVCaptureDevice` discovery) or, when `<data>/camera/
  /// relay.json` names a relay, the HOST's cameras over `/cameras.json`.
  private func rebuildCameraMenu() {
    guard let menu = cameraMenu else { return }
    menu.removeAllItems()
    let relay = RelayCameraSource.read(cameraDir: cameraDir)
    let selected = relay == nil ? CameraDevicePref.read(cameraDir: cameraDir)?.camera : cameraSelected
    for row in CameraPicker.rows(devices: cameraDevices, selected: selected) {
      let item = NSMenuItem(
        title: row.title, action: #selector(selectCameraDevice(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = row.camera
      item.state = row.checked ? .on : .off
      menu.addItem(item)
    }
    if cameraDevices.isEmpty {
      menu.addItem(.separator())
      let none = NSMenuItem(
        title: relay == nil ? "No cameras found" : "Host camera list unavailable",
        action: nil, keyEquivalent: "")
      none.isEnabled = false
      menu.addItem(none)
    }
  }

  /// Refresh the cached device list. Local discovery is synchronous; a relay fetch is async
  /// and rebuilds the menu when its answer lands.
  private func refreshCameraDevices() {
    cameraDevicesRefreshedAt = Date()
    let dir = cameraDir
    if let relay = RelayCameraSource.read(cameraDir: dir) {
      RelayCameraClient.fetchDevices(url: relay.url) { [weak self] list in
        guard let self, let list else { return }
        self.cameraDevices = list.devices
        self.cameraSelected = list.selected
        self.rebuildCameraMenu()
      }
      return
    }
    cameraDevices = CameraPicker.localDevices()
    cameraSelected = CameraDevicePref.read(cameraDir: dir)?.camera
  }

  /// A camera picked from the Camera submenu: write the device pref the watch helper reads
  /// (the 1 s tick restarts it with the new `--camera`), or POST `/select` on a relay host.
  @objc func selectCameraDevice(_ sender: NSMenuItem) {
    guard let camera = sender.representedObject as? String else { return }
    let label = camera == CameraPicker.autoName ? "camera: auto — the built-in is preferred" : "camera: \(camera)"
    let dir = cameraDir
    if let relay = RelayCameraSource.read(cameraDir: dir) {
      RelayCameraClient.select(url: relay.url, camera: camera) { [weak self] ok in
        guard let self else { return }
        self.writeStatus(ok ? label : "camera: relay select failed — \(camera)")
        if ok {
          self.cameraSelected = camera
          self.cameraDevicesRefreshedAt = Date.distantPast
        }
        self.rebuildCameraMenu()
      }
      return
    }
    CameraPicker.writePref(cameraDir: dir, camera: camera)
    cameraSelected = camera
    writeStatus(label)
    cameraWatch?.ensure()
    rebuildCameraMenu()
  }

  // MARK: — menubar icon hover preview 

  /// Hovering a toggle in the menubar icon menu previews the on-screen element it controls:
  /// a highlight ring around a visible element (a click will hide it), or a ghosted dashed
  /// outline where a hidden one will appear (`MenuPreview.swift` / `MenuPreviewOverlay.swift`).
  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
    guard menu === statusItem?.menu || menu.delegate === self else { return }
    guard let item, let target = item.representedObject as? MenuPreviewTarget else {
      hideMenuPreview()
      return
    }
    let boxes = MenuPreviewModel.boxes(for: target, in: menuPreviewElements())
    guard !boxes.isEmpty else {
      hideMenuPreview()
      return
    }
    if menuPreview == nil { menuPreview = MenuPreviewOverlay() }
    menuPreview?.show(boxes)
  }

  func menuDidClose(_ menu: NSMenu) {
    if menu === statusItem?.menu { hideMenuPreview() }
  }

  private func hideMenuPreview() {
    menuPreview?.clear()
  }

  /// The on-screen elements the menubar menu can toggle, with their current state and frame
  /// (a hidden panel still has its anchored frame, so its ghost lands where it will appear).
  func menuPreviewElements() -> [MenuPreviewElement] {
    var elements: [MenuPreviewElement] = []
    if let panel = timingsPanel {
      elements.append(
        MenuPreviewElement(
          target: .timings, title: "Timings (debug)", frame: panel.frame, isOn: panel.debugShown))
    }
    if let panel = debugPanel {
      elements.append(
        MenuPreviewElement(
          target: .debugView, title: "Debug view", frame: panel.frame, isOn: panel.isVisible))
    }
    if let panel = overlay {
      elements.append(
        MenuPreviewElement(
          target: .overlayDemo, title: "Overlay demo", frame: panel.exampleFrame,
          isOn: panel.isVisible))
    }
    if let panel = drawingLayer {
      elements.append(
        MenuPreviewElement(
          target: .drawingLayer, title: "Drawing layer", frame: panel.frame,
          isOn: panel.isVisible))
    }
    if let panel = agentViewPanel {
      elements.append(
        MenuPreviewElement(
          target: .agentView, title: "Agent view", frame: panel.frame, isOn: panel.isVisible))
    }
    if let panel = cameraViewPanel {
      elements.append(
        MenuPreviewElement(
          target: .webcam, title: "Webcam", frame: panel.frame, isOn: panel.isVisible))
      elements.append(
        MenuPreviewElement(
          target: .webcamDepth, title: "Webcam depth map", frame: panel.frame,
          isOn: panel.isVisible && panel.showsDepth))
    }
    if let panel = audioLayer {
      elements.append(
        MenuPreviewElement(
          target: .audioLayer, title: "Audio layer", frame: panel.frame,
          isOn: panel.isVisible))
    }
    if let panel = liveCaptionPanel {
      elements.append(
        MenuPreviewElement(
          target: .liveCaption, title: "Live caption layer", frame: panel.frame,
          isOn: panel.isVisible))
    }
    if let panel = bubble {
      elements.append(
        MenuPreviewElement(
          target: .avatar, title: "Avatar", frame: panel.frame, isOn: !avatarHidden))
    }
    if let avatar = agentAvatar {
      // With a roster agent active the agent IS the main avatar — the preview highlights it.
      let frame = showsGuestAgentBadge ? avatar.frame : (bubble?.frame ?? avatar.frame)
      elements.append(
        MenuPreviewElement(
          target: .agent, title: "Agent", frame: frame,
          isOn: agentPresence?.enabled == true))
    }
    return elements
  }

  /// Switch the suit to another agent on the roster: the clicked record becomes the ONE active
  /// agent (the same write the Agents pane's Activate makes) and the app applies it.
  @objc private func switchAgent(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    let dir = AgentStatusFile.dataDir(root: root)
    var roster = AgentRosterStore.read(in: dir)
    guard roster.activate(id) else { return }
    guard AgentRosterStore.write(roster, in: dir) else {
      writeStatus("agent: switch to \(id) FAILED — could not write \(AgentRosterStore.path(in: dir).path)")
      return
    }
    applyAgentRoster(roster)
    rebuildSwitchAgentMenu()
  }

  /// A roster change from the Agents pane or the establishment wizard: the active record names
  /// the menu-bar Agent item, switches the agent presence on, and the suit wears its effective skin.
  private func applyAgentRoster(_ roster: AgentRoster) {
    rebuildSwitchAgentMenu()
    if let active = roster.active {
      agentItem?.title = "\(active.name) agent"
      agentPresence?.setEnabled(true)
      if skins?.pool[active.effectiveSkin] != nil {
        skins?.activate([active.effectiveSkin])
      }
      // setEnabled is a no-op when presence was already on — re-apply so the guest badge
      // hides now that the roster agent is the main avatar.
      applyAgentPresence(agentPresence?.enabled ?? true)
      let synced = AgentModelBinding.applyActive(roster, root: root)
      writeStatus(
        "agent: active — \(active.name) (\(active.rosterDetail))"
          + (synced ? " · model config → \(active.provider)" : " · model config NOT written")
          + " · wake word \"\(active.name)\"")
            } else {
      agentItem?.title = "\(AgentIdentity.defaultName) agent"
      agentPresence?.setEnabled(false)
      writeStatus("agent: stopped — no active agent")
    }
    if settingsWindow?.isVisible == true { settingsWindow?.select(.agents) }
  }

  /// Open the establishment wizard (Create → Test → Activate) on the current roster — or, with
  /// `editing`, the same page prefilled from an existing record.
  private func showAgentSetup(roster: AgentRoster, editing: AgentRecord? = nil) {
    let controller = AgentSetupWindowController(
      root: root, roster: roster,
      skinPool: { [weak self] in
        guard let self, let skins = self.skins else { return [] }
        return Array(skins.pool.values)
      },
      log: { [weak self] line in self?.writeStatus(line) }, editing: editing)
    controller.onSaved = { [weak self] _, roster in self?.applyAgentRoster(roster) }
    // the New agent page's Set up audio stack… button opens the Audio
    // stack window — independent of the agent wizard, so both can be worked in at once.
    controller.onOpenAudioSetup = { [weak self] in self?.showAudioSetup() }
    agentSetupWindow = controller
    controller.show()
  }

  private func handleAvatarClick(_ gesture: AvatarClickGesture) {
    let dir = AgentStatusFile.dataDir(root: root)
    let action = AvatarClickBindings.action(for: gesture, in: dir)
    writeStatus("avatar: \(gesture.title) → \(action.rawValue)")
    switch action {
    case .toggleHearing: toggleListening()
    case .toggleMute: toggleMute()
    case .toggleHud: toggleCleanMode()
    case .typeMessage: showAvatarTextPrompt()
    case .openChat: showChat()
    case .openSettings: showSettings()
    case .stopAgent: stopAgent()
    case .none: break
    }
  }

  /// ACTIVE LISTENING: the `toggleHearing` action (the avatar press) is the ONE
  /// master switch. ON ⇒ each sense streams iff its own preference is on (and its window shown);
  /// OFF ⇒ all three stop regardless of the preferences (the preferences are kept).
  private func toggleListening() {
    toggleMute()
  }

  private func avatarTextPrompt() -> AvatarTextPromptController {
    if let existing = avatarPrompt { return existing }
    let controller = AvatarTextPromptController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    avatarPrompt = controller
    return controller
  }

  private func showAvatarTextPrompt() {
    avatarTextPrompt().show(under: bubble?.visibleFaceFrame)
  }

  private func chatController() -> ChatWindowController {
    if let existing = chatWindow { return existing }
    let controller = ChatWindowController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    chatWindow = controller
    return controller
  }

  private var lastSkinExport: URL?

  /// The agent's `skins.*` tools: list / export / submit .skysuit packages.
  private func skinsFromWire(params: [String: Any]) -> [String: Any] {
    let result = SkinWire.handle(
      params: params, root: root, config: SkinController.readConfig(root: root),
      lastExport: lastSkinExport)
    if let path = result["path"] as? String {
      lastSkinExport = URL(fileURLWithPath: path)
      skins?.reload()
    }
    if (result["ok"] as? Bool) == true {
      writeStatus("skins: \(params["action"] as? String ?? "?") ok")
    }
    return result
  }

  @objc private func showChat() {
    chatController().show()
  }

  /// Skins studio → Submit to Skysuit: upload the exported `.skysuit` package
  /// directly to the Skysuit skins registry — the same gate the agent's `skins.submit` tool
  /// uses. Runs off the main thread; completion lands on the main thread with (ok, message).
  private func submitSkinPackage(_ url: URL, completion: @escaping (Bool, String) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      do {
        let result = try SkinWire.submit(package: url)
        let id = (result["id"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let version = (result["version"] as? String) ?? ""
        let unreviewed = (result["unreviewed"] as? Bool) ?? true
        let message = unreviewed
          ? "Submitted \(id) v\(version) to Skysuit — unreviewed until approved."
          : "Submitted \(id) v\(version) to Skysuit."
        DispatchQueue.main.async {
          self?.writeStatus("skins: submitted \(id) v\(version) to Skysuit\(unreviewed ? " (unreviewed)" : "")")
          completion(true, message)
        }
      } catch {
        let reason = error.localizedDescription
        DispatchQueue.main.async {
          self?.writeStatus("skins: submit FAILED — \(reason)")
          completion(false, reason)
        }
      }
    }
  }

  private func audioModelsController() -> AudioModelsWindowController {
    if let existing = audioModelsWindow { return existing }
    let controller = AudioModelsWindowController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    audioModelsWindow = controller
    return controller
  }

  @objc private func showAudioModels() {
    audioModelsController().show()
  }

  /// the Audio stack setup + test wizard — one window, one instance.
  private func audioSetupController() -> AudioSetupWindowController {
    if let existing = audioSetupWindow { return existing }
    let controller = AudioSetupWindowController(root: root) { [weak self] line in
      self?.writeStatus(line)
    }
    audioSetupWindow = controller
    return controller
  }

  @objc private func showAudioSetup() {
    audioSetupController().show()
  }

  private func runFirstRunScreens() {
    let dir = AgentStatusFile.dataDir(root: root)
    guard !PermissionsFirstRun.hasShown(in: dir) else {
      showFirstRunSettingsIfNeeded()
      return
    }
    PermissionsFirstRun.markShown(in: dir)
    writeStatus("permissions: first run — showing the access screen")
    let controller = permissionsController()
    controller.onClose = { [weak self] in
      self?.permissionsWindow?.onClose = nil
      self?.showFirstRunSettingsIfNeeded()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      self?.showPermissions()
    }
  }

  private func showFirstRunSettingsIfNeeded() {
    let dir = AgentStatusFile.dataDir(root: root)
    guard !SettingsFirstRun.hasShown(in: dir) else {
      showFirstRunAgentSetupIfNeeded()
      return
    }
    writeStatus("settings: intro — showing the welcome screen")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
      self?.settingsController().show(pane: .welcome)
      SettingsFirstRun.markShown(in: dir)
      self?.showFirstRunAgentSetupIfNeeded()
    }
  }

  /// First run with no agent on the roster: the establishment wizard opens itself. Once an agent exists it never opens on its own again.
  private func showFirstRunAgentSetupIfNeeded() {
    let roster = AgentRosterStore.read(in: AgentStatusFile.dataDir(root: root))
    guard roster.needsFirstAgent, agentSetupWindow == nil else { return }
    writeStatus("agent: first run — no agent yet, opening the setup wizard")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
      guard let self else { return }
      self.showAgentSetup(roster: roster)
    }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    showPermissions()
    return true
  }

  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    let chat = NSMenuItem(title: "Chat…", action: #selector(showChat), keyEquivalent: "")
    chat.target = self
    menu.addItem(chat)
    let assist = NSMenuItem(title: "Request assistance…", action: #selector(requestAssistance), keyEquivalent: "")
    assist.target = self
    menu.addItem(assist)
    let assistOther = NSMenuItem(
      title: "Assist another Mac…", action: #selector(assistAnotherMac), keyEquivalent: "")
    assistOther.target = self
    menu.addItem(assistOther)
    let audio = NSMenuItem(title: "Audio models…", action: #selector(showAudioModels), keyEquivalent: "")
    audio.target = self
    menu.addItem(audio)
    let audioStack = NSMenuItem(title: "Audio stack…", action: #selector(showAudioSetup), keyEquivalent: "")
    audioStack.target = self
    menu.addItem(audioStack)
    let item = NSMenuItem(title: "Permissions…", action: #selector(showPermissions), keyEquivalent: "")
    item.target = self
    menu.addItem(item)
    let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: "")
    settings.target = self
    menu.addItem(settings)
    let feedback = NSMenuItem(title: FeedbackKind.feedback.menuTitle, action: #selector(sendFeedback), keyEquivalent: "")
    feedback.target = self
    menu.addItem(feedback)
    let bug = NSMenuItem(title: FeedbackKind.bug.menuTitle, action: #selector(reportBug), keyEquivalent: "")
    bug.target = self
    menu.addItem(bug)
    return menu
  }

  private func announceStartup() {
    let chime = SuitSound.play(.startup)
    let voice = skins?.resolved?.voice
    let line = SuitVoice.startupLine
    let described = SuitVoice.describeVoice(line, voice: voice)
    let delay = SuitSound.duration(.startup) + 0.08
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      let started = SuitVoice.speak(line, voice: voice) != nil
      let state = started ? "say" : "say failed to start"
      let chimeState = chime ? "chime played" : "chime refused"
      self?.writeStatus("voice: startup — \(chimeState) · \(state) \(described)")
    }
  }

  /// Build the menubar icon's popup menu by walking `MenuBarLayout.topLevel` — the ONE
  /// place the top-level order lives.
  func buildStatusMenu() -> NSMenu {
    let menu = NSMenu()
    for section in MenuBarLayout.topLevel {
      switch section {
      case .version:
        let versionItem = menu.addItem(
          withTitle: versionMenuTitle(), action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        updateItem = nil
        if let manifest = updateController?.available {
          updateItem = add(
            menu, title: "Download & Update to \(manifest.display)…", action: #selector(installUpdate))
        }
      case .separator:
        menu.addItem(.separator())

      // AGENT — the agent on/off toggle, then who the suit is switched to.
      case .agent:
        agentItem = add(
          menu, title: "\(agentDisplayName()) agent", action: #selector(toggleAgent), key: "",
          preview: .agent)
        agentItem?.state = agentPresence?.enabled == true ? .on : .off
      case .switchAgent:
        // The agents this Mac has been given, one click from the menu bar. Rebuilt on
        // every open, so a roster change from the Agents pane, the wizard or the CLI is never
        // stale.
        let switchItem = NSMenuItem(title: "Switch to", action: nil, keyEquivalent: "")
        let switchMenu = NSMenu(title: "Switch to")
        switchMenu.delegate = self
        switchItem.submenu = switchMenu
        menu.addItem(switchItem)
        switchAgentMenu = switchMenu
        rebuildSwitchAgentMenu()

      // CONTROL — the three hot rows.
      case .mute:
        muteItem = add(menu, title: "Active listening", action: #selector(toggleMute), key: "m")
        muteItem?.state = mute.isMuted ? .off : .on
      case .stop:
        let stopItem = add(menu, title: "STOP", action: #selector(stopAgent), key: "\u{1b}")
        stopItem.toolTip = "Stop the agent now (Escape twice)"
      case .disable:
        disableItem = add(
          menu, title: "Disable skysuit (\(hotkeyLabel(HotkeyAction.disable)))",
          action: #selector(toggleDisabled), key: "", preview: .disableSkysuit)
        disableItem?.state = disabled ? .on : .off

      // SKIN — the skins list, then the skin's own options right below it.
      case .skin:
        let skinItem = NSMenuItem(title: "Skin", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Skin")
        skinItem.submenu = submenu
        menu.addItem(skinItem)
        skinMenu = submenu
      case .skinOptions:
        let optionsItem = NSMenuItem(
          title: MenuBarLayout.skinOptionsTitle, action: nil, keyEquivalent: "")
        let optionsMenu = NSMenu(title: MenuBarLayout.skinOptionsTitle)
        optionsItem.submenu = optionsMenu
        menu.addItem(optionsItem)
        skinOptionsMenu = optionsMenu

      // VIEW — what the suit shows: avatar, clean view, the agent's view, the webcam, the
      // layers, the workbar.
      case .avatar:
        avatarItem = add(
          menu, title: "Avatar (\(hotkeyLabel(HotkeyAction.avatar)))", action: #selector(toggleAvatar),
          key: "", preview: .avatar)
        avatarItem?.state = avatarHidden ? .off : .on
      case .cleanMode:
        cleanItem = add(
          menu, title: "Hide all but the avatar (\(hotkeyLabel(HotkeyAction.clean)))",
          action: #selector(toggleCleanMode), key: "", preview: .cleanMode)
        cleanItem?.state = cleanMode ? .on : .off
      case .agentView:
        agentViewItem = add(
          menu, title: "What the agent sees", action: #selector(toggleAgentView), key: "v",
          preview: .agentView)
        agentViewItem?.state = agentViewPanel?.isVisible == true ? .on : .off
      case .webcam:
        let webcamItem = NSMenuItem(title: MenuBarLayout.webcamTitle, action: nil, keyEquivalent: "")
        let webcamMenu = submenu(webcamItem)
        menu.addItem(webcamItem)
        cameraViewItem = add(
          webcamMenu, title: "Webcam", action: #selector(toggleCameraView), key: "w", preview: .webcam)
        cameraViewItem?.state = cameraViewPanel?.isVisible == true ? .on : .off
        cameraDepthItem = add(
          webcamMenu, title: "Webcam depth map", action: #selector(toggleCameraDepth), key: "",
          preview: .webcamDepth)
        cameraDepthItem?.state = cameraViewPanel?.showsDepth ?? true ? .on : .off
        // The Camera picker: Auto (built-in) + every camera
        // this Mac sees (or the relay host's, on a guest). Rebuilt on open from the cached list.
        let cameraItem = NSMenuItem(title: "Camera", action: nil, keyEquivalent: "")
        let camMenu = submenu(cameraItem)
        webcamMenu.addItem(cameraItem)
        cameraMenu = camMenu
        rebuildCameraMenu()
      case .layers:
        let layersItem = NSMenuItem(title: MenuBarLayout.layersTitle, action: nil, keyEquivalent: "")
        let layersMenu = submenu(layersItem)
        menu.addItem(layersItem)
        overlayDemoItem = add(
          layersMenu, title: "Overlay demo", action: #selector(toggleOverlayDemo),
          preview: .overlayDemo)
        overlayDemoItem?.state = overlay?.isVisible == true ? .on : .off
        drawingLayerItem = add(
          layersMenu, title: "Drawing layer", action: #selector(toggleDrawingLayer),
          preview: .drawingLayer)
        drawingLayerItem?.state = drawingLayer?.isVisible == true ? .on : .off
        drawingInteractiveItem = add(
          layersMenu, title: "Draw freehand (interactive)",
          action: #selector(toggleDrawingInteractive), key: "d", preview: .drawingLayer)
        drawingInteractiveItem?.state = drawingLayer?.interactive == true ? .on : .off
        audioLayerItem = add(
          layersMenu, title: "Audio layer", action: #selector(toggleAudioLayer),
          preview: .audioLayer)
        audioLayerItem?.state = audioLayer?.isVisible == true ? .on : .off
        liveCaptionItem = add(
          layersMenu, title: "Live caption layer", action: #selector(toggleLiveCaptionLayer),
          preview: .liveCaption)
        liveCaptionItem?.state = liveCaptionPanel?.isVisible == true ? .on : .off
      case .workbar:
        workbarItem = add(menu, title: "Workbar", action: #selector(toggleWorkbar), key: "")
        workbarItem?.state = workbar?.visible == true ? .on : .off

      // DEBUG — the debug panel and the timings HUD.
      case .debugView:
        debugViewItem = add(
          menu, title: "Debug view", action: #selector(toggleDebugView), preview: .debugView)
        debugViewItem?.state = debugPanel?.isVisible == true ? .on : .off
      case .timings:
        timingsDebugItem = add(
          menu, title: "Timings (debug)", action: #selector(toggleTimingsDebug), key: "",
          preview: .timings)
        timingsDebugItem?.state = timingsPanel?.debugShown ?? true ? .on : .off

      // WINDOWS / SETTINGS — the windows and every settings door under one submenu.
      case .chat:
        add(menu, title: "Chat…", action: #selector(showChat))
      case .settings:
        let settingsItem = NSMenuItem(
          title: MenuBarLayout.settingsTitle, action: nil, keyEquivalent: "")
        let settingsMenu = submenu(settingsItem)
        menu.addItem(settingsItem)
        add(settingsMenu, title: "Settings…", action: #selector(showSettings), key: ",")
        add(settingsMenu, title: "Permissions…", action: #selector(showPermissions))
        add(settingsMenu, title: "Agents…", action: #selector(showAgents))
        add(settingsMenu, title: "Check for Updates…", action: #selector(checkForUpdates))
        let audioItem = NSMenuItem(title: MenuBarLayout.audioTitle, action: nil, keyEquivalent: "")
        let audioMenu = submenu(audioItem)
        settingsMenu.addItem(audioItem)
        add(audioMenu, title: "Audio models…", action: #selector(showAudioModels))
        add(audioMenu, title: "Audio stack…", action: #selector(showAudioSetup))

      // ABOUT & FEEDBACK — feedback, the assistance pair, about, quit.
      case .feedback:
        let feedbackItem = NSMenuItem(
          title: MenuBarLayout.feedbackTitle, action: nil, keyEquivalent: "")
        let feedbackMenu = submenu(feedbackItem)
        menu.addItem(feedbackItem)
        add(feedbackMenu, title: FeedbackKind.feedback.menuTitle, action: #selector(sendFeedback))
        add(feedbackMenu, title: FeedbackKind.bug.menuTitle, action: #selector(reportBug))
      case .assistRequest:
        add(menu, title: "Request assistance…", action: #selector(requestAssistance))
      case .assistAnother:
        add(menu, title: "Assist another Mac…", action: #selector(assistAnotherMac))
      case .about:
        add(menu, title: "About Skysuit", action: #selector(about))
      case .quit:
        add(menu, title: "Quit", action: #selector(quit), key: "q")
      }
    }
    return menu
  }

  /// A submenu wired to this controller as its delegate, so hovering a row inside it also
  /// drives the hover preview (`menu(_:willHighlight:)`).
  private func submenu(_ item: NSMenuItem) -> NSMenu {
    let sub = NSMenu(title: item.title)
    sub.delegate = self
    item.submenu = sub
    return sub
  }

  @discardableResult
  private func add(
    _ menu: NSMenu, title: String, action: Selector, key: String = "",
    preview: MenuPreviewTarget? = nil
  ) -> NSMenuItem {
    let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
    entry.target = self
    if let preview { entry.representedObject = preview }
    return entry
  }

  private func paintMuteState() {
    let muted = mute.isMuted
    muteItem?.state = muted ? .off : .on
    let suffix = muted ? "muted" : "listening"
    statusItem?.button?.toolTip = "Skysuit \(BuildInfo.display()) — \(suffix)"
    bubble?.setMuted(muted)
    paintMenuIcon()
    MuteGate.write(dir: AgentStatusFile.dataDir(root: root), muted: muted)
    // the master gates all three senses — the preferences are kept as they are
    WebcamGate.shared.setListening(!muted)
    VisionGate.shared.setListening(!muted)
    MicGate.shared.setListening(!muted)
    cameraViewPanel?.setMuted(muted)
    workbar?.refresh()
    applyMicCapture()
  }

  /// The mic's effective capture = the active-listening master && the mic preference.
  private func applyMicCapture() {
    let on = MicGate.shared.active
    audioLayer?.setMuted(!on)
    liveCaptionPanel?.setMuted(!on)
    if on {
      audioCapture?.start()
      audioListener?.start(root: root)
    } else {
      audioCapture?.stop()
      audioListener?.stop()
      micLevel = 0
    }
  }

  private var menuBarIconChoice: SkinMenuBarIcon {
    SkinMenuBarIconStore.load(in: AgentStatusFile.dataDir(root: root))
  }

  @objc private func setMenuBarIcon(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let value = SkinMenuBarIcon(rawValue: raw) else { return }
    if SkinMenuBarIconStore.save(value, in: AgentStatusFile.dataDir(root: root)) {
      writeStatus("menubar icon: \(value.rawValue) (\(value.title))")
    } else {
      writeStatus("menubar icon: save FAILED")
    }
    paintMenuIcon()
    rebuildSkinMenu()
  }

  private func paintMenuIcon() {
    guard let button = statusItem?.button else { return }
    if menuBarIconChoice == .wings {
      button.image = MenuBarIcon.wingsImage(root: root)
      return
    }
    guard let skin = skins?.resolved else {
      button.image = MenuBarIcon.image()
      return
    }
    button.image = MenuBarIcon.image(
      look: SkinLook(skin: skin),
      state: BubblePresentation.state(agent: agentStatus?.state, muted: mute.isMuted),
      level: level,
      muted: mute.isMuted
    )
  }

  private func applySkin(_ skin: SkinManifest?) {
    let look = SkinLook(skin: skin)
    bubble?.apply(look: look)
    overlay?.apply(look: look)
    transcriptPanel?.apply(look: look)
    drawingLayer?.apply(look: look)
    debugPanel?.apply(look: look)
    timingsPanel?.apply(look: look)
    agentViewPanel?.apply(look: look)
    cameraViewPanel?.apply(look: look)
    workingChip?.apply(look: look)
    audioLayer?.apply(look: look)
    liveCaptionPanel?.apply(look: look)
    hotkeyListPanel?.apply(look: look)
    agentAvatar?.apply(look: SkinLook(skin: skins?.pool[agentSkinId()]))
    rebuildSkinMenu()
    paintMenuIcon()
    workbar?.refreshTheme()
    if lastSkinLogged != look.id {
      lastSkinLogged = look.id
      writeStatus("skin: \(look.id) — \(look.name) · accent \(look.palette["accent"] ?? "-") · surface \(look.palette["surface"] ?? "-")")
    }
  }

  private func startAnimating() {
    guard animTimer == nil else { return }
    let timer = Timer(timeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
      guard let self else { return }
      let now = Date()
      let dt = min(0.25, max(0, now.timeIntervalSince(self.lastAnimAt)))
      self.lastAnimAt = now
      self.phase = (self.phase + (1.0 / 24.0) * 0.9).truncatingRemainder(dividingBy: 1.0)
      self.lensFocusShown = LensEase.step(current: self.lensFocusShown, target: self.lensFocusTarget, dt: dt)
      if abs(self.lensFocusShown - self.lensFocusTarget) > 0.002 {
        self.lensFocusGliding = true
      } else if self.lensFocusGliding {
        self.lensFocusGliding = false
        self.lensFocusShown = self.lensFocusTarget
        self.writeStatus(String(format: "lens focus: eased to %.2f (lens.json %.2f)", self.lensFocusShown, self.lensFocusTarget))
      }
      self.bubble?.setFocus(self.lensFocusShown)
      let feedLevel = self.levelController?.current() ?? 0
      let lvl = max(self.micLevel, feedLevel)
      self.level = lvl
      self.bubble?.setLevel(lvl)
      self.bubble?.setPhase(self.phase)
      self.agentAvatar?.setPhase(self.phase)
      self.audioLayer?.setLevel(lvl)
      self.audioLayer?.setPhase(self.phase)
      self.updateHotkeyHover()
      self.updateAvatarHover()
      self.updateAvatarClickThrough()
      if lvl > 0.02, Date().timeIntervalSince(self.lastLevelLog) >= 1 {
        self.lastLevelLog = Date()
        self.writeStatus(String(format: "level: mic %.2f feed %.2f → skin %.2f", self.micLevel, feedLevel, lvl))
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    animTimer = timer
  }

  func rebuildSkinMenu() {
    guard let menu = skinMenu, let controller = skins else { return }
    menu.removeAllItems()
    let active = controller.activeIds
    for id in controller.pool.keys.sorted() {
      let entry = NSMenuItem(title: id, action: #selector(selectSkin), keyEquivalent: "")
      entry.target = self
      entry.representedObject = [id]
      entry.state = (active == [id]) ? .on : .off
      menu.addItem(entry)
    }
    // The mixes live under their own submenu in the Skin menu: one row per
    // skin that can be added on top of the active one ("Mix: <active> + <id>"), and the
    // Unmix row when a mix is active. Skin options are NOT here — they are a top-level
    // submenu right below Skin (MenuBarLayout.skinSubmenu, buildStatusMenu).
    let mixChoices = controller.pool.keys.sorted().filter { !active.contains($0) }
    if !mixChoices.isEmpty || active.count > 1 {
      menu.addItem(.separator())
      let mixesItem = NSMenuItem(title: MenuBarLayout.mixesTitle, action: nil, keyEquivalent: "")
      let mixesMenu = NSMenu(title: MenuBarLayout.mixesTitle)
      for id in mixChoices {
        let label = active.isEmpty ? id : "Mix: \(active.joined(separator: "+")) + \(id)"
        let entry = NSMenuItem(title: label, action: #selector(selectSkin), keyEquivalent: "")
        entry.target = self
        entry.representedObject = active.isEmpty ? [id] : active + [id]
        mixesMenu.addItem(entry)
      }
      if active.count > 1 {
        let unmix = NSMenuItem(title: "Unmix (\(active[0]))", action: #selector(selectSkin), keyEquivalent: "")
        unmix.target = self
        unmix.representedObject = [active[0]]
        mixesMenu.addItem(unmix)
      }
      mixesItem.submenu = mixesMenu
      menu.addItem(mixesItem)
    }
    menu.addItem(.separator())
    let reload = NSMenuItem(title: "Reload config & skins", action: #selector(reloadSkins), keyEquivalent: "r")
    reload.target = self
    menu.addItem(reload)
    rebuildSkinOptionsMenu()
  }

  /// The Skin options submenu — a top-level item directly below Skin: the menu-bar icon choice and the active skin's
  /// own actions.
  private func rebuildSkinOptionsMenu() {
    guard let optionsMenu = skinOptionsMenu, let controller = skins else { return }
    optionsMenu.removeAllItems()
    let iconChoice = menuBarIconChoice
    let iconItem = NSMenuItem(
      title: MenuBarLayout.menuBarIconTitle, action: nil, keyEquivalent: "")
    let iconMenu = submenu(iconItem)
    for choice in SkinMenuBarIcon.allCases {
      let item = NSMenuItem(
        title: choice.title, action: #selector(setMenuBarIcon(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = choice.rawValue
      item.state = choice == iconChoice ? .on : .off
      iconMenu.addItem(item)
    }
    optionsMenu.addItem(iconItem)
    let actions = SkinOptions.actions(for: controller.resolved)
    if !actions.isEmpty {
      optionsMenu.addItem(.separator())
      for option in actions {
        switch option {
        case .resetAvatarPosition:
          let item = NSMenuItem(title: option.title, action: #selector(resetAvatarPosition), keyEquivalent: "")
          item.target = self
          optionsMenu.addItem(item)
        }
      }
    }
  }

  @objc private func selectSkin(_ sender: NSMenuItem) {
    guard let ids = sender.representedObject as? [String] else { return }
    skins?.activate(ids)
  }

  @objc private func reloadSkins() {
    skins?.reloadNow()
    writeStatus("config: reload requested — \(skins?.config.summary() ?? "(no config)")")
  }

  private func applyConfigChange(before: AppConfig, after: AppConfig) {
    guard before.dataDir != after.dataDir || before.memoryFile != after.memoryFile else { return }
    transcript?.stopWatching()
    transcript?.startWatching()
    drawingController?.stopWatching()
    drawingController?.startWatching()
    debugController?.stopWatching()
    debugController?.startWatching()
    agentStatusController?.stopWatching()
    agentStatusController?.startWatching()
    approvalController?.stopWatching()
    approvalController?.startWatching()
    levelController?.stopWatching()
    levelController?.startWatching()
    lensFocusController?.stopWatching()
    lensFocusController?.startWatching()
    agentPresence?.stopWatching()
    agentPresence?.startWatching()
    timingsController?.stopWatching()
    timingsController?.startWatching()
    agentViewController?.stopWatching()
    agentViewController?.startWatching()
    cameraViewController?.stopWatching()
    cameraViewController?.startWatching()
    MuteGate.write(dir: AgentStatusFile.dataDir(root: root), muted: mute.isMuted)
    startMuteGateWatch()
    startSkinPickWatch()
    cameraWatch?.rebind()
    audioCapture?.stop()
    audioListener?.stop()
    agentHost?.stop()
    agentHost = nil
    let capture = AudioCaptureController(root: root) { [weak self] line in self?.writeStatus(line) }
    capture.announce()
    audioCapture = capture
    let listener = ListenerProcess { [weak self] line in self?.writeStatus(line) }
    audioListener = listener
    if MicGate.shared.active {
      capture.start()
      listener.start(root: root)
    }
    if agentPresence?.enabled == true { startAgentHost() }
    wireServer?.stop()
    let wire = WireServer(
      root: root,
      voice: { [weak self] in self?.skins?.resolved?.voice },
      agentSkin: { [weak self] in self?.agentSkinForWire() },
      setAgentEnabled: { [weak self] on in self?.setAgentEnabledFromWire(on) ?? on },
      cleanState: { [weak self] in self?.cleanModeFromWire() ?? false },
      setClean: { [weak self] on in self?.setCleanModeFromWire(on) ?? on },
      avatarVisible: { [weak self] in self?.avatarVisibleFromWire() ?? true },
      setAvatarVisible: { [weak self] on in self?.setAvatarVisibleFromWire(on) ?? on },
      disableState: { [weak self] in self?.disabledFromWire() ?? false },
      setDisabled: { [weak self] on in self?.setDisabledFromWire(on) ?? on },
      depthState: { [weak self] in self?.cameraDepthFromWire() ?? true },
      setDepth: { [weak self] on in self?.setCameraDepthFromWire(on) ?? on },
      visionState: { [weak self] in self?.visionEnabledFromWire() ?? true },
      setVision: { [weak self] on in self?.setVisionEnabledFromWire(on) ?? on },
      webcamState: { [weak self] in self?.cameraEnabledFromWire() ?? true },
      setWebcam: { [weak self] on in self?.setCameraEnabledFromWire(on) ?? on },
      timingsState: { [weak self] in self?.timingsVisibleFromWire() ?? false },
      setTimings: { [weak self] on in self?.setTimingsVisibleFromWire(on) ?? on },
      hotkeys: { [weak self] in self?.hotkeyLabels() ?? [:] },
      setHotkey: { [weak self] action, keyCode, modifiers in
        self?.setHotkeyChord(action: action, keyCode: keyCode, modifiers: modifiers)
      },
      resetHotkeys: { [weak self] in self?.resetHotkeys() },
      onSpeaking: { [weak self] speaking in self?.setAgentSpeaking(speaking) },
      onReact: { [weak self] emoji in self?.agentReactedInAvatar(emoji) },
      onChat: { [weak self] in self?.showChat() },
      onAudioModels: { [weak self] in self?.showAudioModels() },
      onKaraoke: { [weak self] key, timing in self?.transcriptPanel?.setKaraoke(key: key, timing: timing) },
      onSpeechState: { [weak self] key, paused in
        self?.transcriptPanel?.setSpeechState(key: key, paused: paused)
      },
      micLevel: { [weak self] in self?.micLevel ?? 0 },
      onAct: { [weak self] kind, params in self?.telemetry?.recordAct(kind: kind, params: params) },
      onObserve: { [weak self] kind in self?.telemetry?.recordObserve(kind: kind) },
      onUsage: { [weak self] provider, model, input, output in
        self?.telemetry?.recordUsage(
          provider: provider, model: model, inputTokens: input, outputTokens: output)
      },
      onFeedback: { [weak self] kind, params in
        self?.feedbackFromWire(kind: kind, params: params) ?? ["ok": false, "error": "the app is going away"]
      },
      onSkins: { [weak self] params in
        self?.skinsFromWire(params: params) ?? ["ok": false, "error": "the app is going away"]
      },
      onUpdate: { [weak self] params in
        self?.updateFromWire(params: params) ?? ["ok": false, "error": "the app is going away"]
      },
      onWireError: { [weak self] in self?.telemetry?.recordError() },
      log: { [weak self] line in self?.writeStatus(line) }
    )
    wireServer = wire
    wire.start()
    writeStatus("config: data dir now \(after.dataDir) — watchers re-bound (no rebuild)")
  }

  @objc private func toggleMute() {
    agentStatusController?.reload(force: true)
    mute.toggle()
    if disabled { disableSaved?.muted = mute.isMuted }
    SuitSound.play(mute.isMuted ? .muted : .listening)
    writeStatus(
      mute.isMuted
        ? "active listening off — mic, webcam and vision stopped (preferences kept)"
        : "active listening on — each sense follows its preference")
  }

  // MARK: workbar 

  @objc private func toggleWorkbar() {
    if disabled { setDisabled(false) }
    guard let workbar else { return }
    let on = workbar.toggleVisible()
    workbarItem?.state = on ? .on : .off
  }

  private func workbarState(for action: String) -> WorkbarItemState {
    switch action {
    case "computer-use":
      let gate = ComputerUseGate.shared
      if gate.all { return WorkbarItemState(on: true) }
      return WorkbarItemState(on: false, mixed: gate.any)
    case "computer-use-mouse": return WorkbarItemState(on: ComputerUseGate.shared.mouse)
    case "computer-use-keyboard": return WorkbarItemState(on: ComputerUseGate.shared.keyboard)
    case "vision": return WorkbarItemState(on: VisionGate.shared.enabled)
    case "mic": return WorkbarItemState(on: MicGate.shared.enabled)
    case "webcam": return WorkbarItemState(on: WebcamGate.shared.enabled)
    case "speaking": return WorkbarItemState(on: SpeakingGate.shared.enabled)
    default: return WorkbarItemState(on: false)
    }
  }

  private func workbarRun(_ action: String) {
    switch action {
    case "computer-use":
      let gate = ComputerUseGate.shared
      setComputerUse(mouse: !gate.all, keyboard: !gate.all)
    case "computer-use-mouse":
      setComputerUse(mouse: !ComputerUseGate.shared.mouse, keyboard: ComputerUseGate.shared.keyboard)
    case "computer-use-keyboard":
      setComputerUse(mouse: ComputerUseGate.shared.mouse, keyboard: !ComputerUseGate.shared.keyboard)
    case "vision": toggleVisionEnabled()
    case "mic": toggleMicEnabled()
    case "webcam": toggleCameraEnabled()
    case "speaking": setSpeaking(!SpeakingGate.shared.enabled)
    case "settings": showSettings()
    case "chat": showChat()
    case "workboard":
      guard let wb = workboardPanel else { return }
      wb.toggle()
      writeStatus("workboard: \(wb.isVisible ? "shown" : "hidden")")
    default: writeStatus("workbar: unknown action \(action)")
    }
  }

  private func setComputerUse(mouse: Bool, keyboard: Bool) {
    ComputerUseGate.shared.set(mouse: mouse, keyboard: keyboard)
    ComputerUseState.write(
      in: AgentStatusFile.dataDir(root: root), mouse: mouse, keyboard: keyboard)
    workbar?.refresh()
    writeStatus("computer use: mouse \(mouse ? "on" : "off") · keyboard \(keyboard ? "on" : "off")")
  }

  private func setSpeaking(_ on: Bool) {
    SpeakingGate.shared.setEnabled(on)
    SpeakingState.write(in: AgentStatusFile.dataDir(root: root), enabled: on)
    if !on { wireServer?.muteAgentSpeech() }
    workbar?.refresh()
    writeStatus(on ? "speaking on — the agent's voice is allowed" : "speaking off — the agent's voice is muted")
  }

  private func startMuteGateWatch() {
    muteGateWatcher?.stop()
    let dir = AgentStatusFile.dataDir(root: root)
    muteGateWatcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reloadMuteGate() }
  }

  private func reloadMuteGate() {
    guard let gate = MuteGate.read(in: AgentStatusFile.dataDir(root: root)) else { return }
    guard gate.muted != mute.isMuted else { return }
    mute.set(gate.muted)
    writeStatus(gate.muted ? "muted from the link (iPhone Mac mic) — listening off" : "unmuted from the link (iPhone Mac mic) — listening on")
  }

  private func startSkinPickWatch() {
    skinPickWatcher?.stop()
    let dir = AgentStatusFile.dataDir(root: root)
    skinPickWatcher = FSWatcher(paths: [dir.path]) { [weak self] in self?.reloadSkinPick() }
  }

  private func reloadSkinPick() {
    guard let skins else { return }
    guard let pick = SkinController.readPick(skins.pickFileURL) else { return }
    let ids = Skins.parseMix(pick)
    guard !ids.isEmpty, ids != skins.activeIds else { return }
    skins.activate(ids)
    writeStatus("skin from the link (iPhone settings) — \(pick)")
  }

  private func updateHotkeyHover() {
    guard let panel = hotkeyListPanel else { return }
    let hovering = isPointerOverAvatar()
    let shift = HotkeyListHover.shiftHeld()
    let pinned = panel.isRecording || panel.isHoldingNotice
    let want = hotkeyHoverState.tick(
      hovering: hovering, shiftHeld: shift, recording: pinned, wasShown: panel.isVisible)
    if want != panel.isVisible {
      if want {
        panel.place(screen: NSScreen.main ?? NSScreen.screens[0])
        panel.show()
      } else {
        panel.hide()
      }
    }
    panel.setInteractive((want && (shift || hotkeyHoverState.latched)) || panel.isRecording)
    hotkeyHover = want
  }

  private func closeHotkeyList() {
    hotkeyListPanel?.endRecording(notice: nil)
    hotkeyListPanel?.hide()
    hotkeyHoverState.close()
    hotkeyHover = false
  }

  private func hotkeyHandler(for action: String) -> () -> Void {
    switch action {
    case HotkeyAction.mute: return { [weak self] in self?.toggleMute() }
    case HotkeyAction.clean: return { [weak self] in self?.toggleCleanMode() }
    case HotkeyAction.avatar: return { [weak self] in self?.toggleAvatar() }
    case HotkeyAction.disable: return { [weak self] in self?.toggleDisabled() }
    default: return {}
    }
  }

  private func hotkeyLabel(_ action: String) -> String {
    hotkeyBindings[action]?.label ?? HotkeyBindings.defaults()[action]?.label ?? ""
  }

  private func hotkeyLabels() -> [String: String] {
    var out: [String: String] = [:]
    for action in HotkeyAction.all { out[action] = hotkeyLabel(action) }
    return out
  }

  private func installHotkeys() {
    for action in HotkeyAction.all {
      _ = registerHotkey(action: action)
    }
  }

  @discardableResult
  private func registerHotkey(action: String) -> Bool {
    hotkeyObjects[action]?.unregister()
    hotkeyObjects[action] = nil
    let binding = hotkeyBindings[action] ?? HotkeyBindings.defaults()[action]!
    let chord = GlobalHotKey.Chord(action: action, binding: binding)
    let key = GlobalHotKey(chord: chord, onFire: hotkeyHandler(for: action))
    let ok = key.register()
    if ok { hotkeyObjects[action] = key }
    writeStatus(
      "hotkey: \(binding.label) \(HotkeyAction.statusVerb(action)) — \(ok ? "registered" : "refused by the system")"
    )
    return ok
  }

  private func refreshHotkeyUI() {
    cleanItem?.title = "Hide all but the avatar (\(hotkeyLabel(HotkeyAction.clean)))"
    avatarItem?.title = "Avatar (\(hotkeyLabel(HotkeyAction.avatar)))"
    disableItem?.title = "Disable skysuit (\(hotkeyLabel(HotkeyAction.disable)))"
    hotkeyListPanel?.setRows(HotkeyListContent.rows(bindings: hotkeyBindings))
  }

  @discardableResult
  private func setHotkeyChord(action: String, keyCode: UInt32, modifiers: UInt32) -> String? {
    guard HotkeyAction.all.contains(action) else {
      return "unknown shortcut \(action) — try mute · clean · avatar · disable"
    }
    guard let binding = HotkeyChordParser.binding(action: action, keyCode: keyCode, modifiers: modifiers)
    else {
      return "a system-wide shortcut needs ⌘, ⌥ or ⌃ plus a key"
    }
    if let other = HotkeyBindings.conflictingAction(
      in: hotkeyBindings, keyCode: keyCode, modifiers: modifiers, excluding: action)
    {
      return "\(binding.label) is already \(other) — try another"
    }
    let previous = hotkeyBindings[action]
    hotkeyBindings[action] = binding
    if !registerHotkey(action: action) {
      if let previous {
        hotkeyBindings[action] = previous
      } else {
        hotkeyBindings.removeValue(forKey: action)
      }
      _ = registerHotkey(action: action)
      return "\(binding.label) is taken by another app — try another"
    }
    HotkeyBindings.save(hotkeyBindings, in: AgentStatusFile.dataDir(root: root))
    refreshHotkeyUI()
    writeStatus("hotkey: \(action) is now \(binding.label) (edited)")
    return nil
  }

  private func resetHotkeys() {
    hotkeyBindings = HotkeyBindings.defaults()
    try? FileManager.default.removeItem(at: HotkeyBindings.path(in: AgentStatusFile.dataDir(root: root)))
    installHotkeys()
    refreshHotkeyUI()
    writeStatus("hotkey: reset to defaults")
  }

  private func beginRecordingHotkey(_ action: String) {
    hotkeyListPanel?.beginRecording(action: action)
  }

  private func recordHotkey(_ action: String, keyCode: UInt32, modifiers: UInt32) {
    if let error = setHotkeyChord(action: action, keyCode: keyCode, modifiers: modifiers) {
      hotkeyListPanel?.showNotice(error)
    } else {
      hotkeyListPanel?.endRecording(notice: "\(HotkeyAction.title(action)) is now \(hotkeyLabel(action))")
    }
  }

  private func isPointerOverAvatar() -> Bool {
    guard !disabled, !avatarHidden, let bubble else { return false }
    let point = NSEvent.mouseLocation
    let agentFrame: NSRect? =
      (agentPresence?.enabled == true && agentAvatar?.isVisible == true) ? agentAvatar?.frame : nil
    return AvatarHover.contains(
      point: point, lensFrame: bubble.lensFrame, agentFrame: agentFrame, faceHit: bubble.faceHit(point))
  }

  private func updateAvatarClickThrough() {
    guard let bubble else { return }
    guard NSEvent.pressedMouseButtons == 0 else { return }
    let through = !bubble.acceptsClick(at: NSEvent.mouseLocation)
    if through != bubble.clickThrough {
      writeStatus(
        "avatar: click-through \(through ? "ON (pointer off the face)" : "OFF (pointer on the face)") — \(bubble.lensFrame)"
      )
    }
    bubble.setClickThrough(through)
  }

  private func updateAvatarHover() {
    guard let bubble else { return }
    guard isPointerOverAvatar() else { bubble.setHoverU(nil); return }
    let face = bubble.visibleFaceFrame
    let point = NSEvent.mouseLocation
    guard face.width > 0 else { bubble.setHoverU(nil); return }
    bubble.setHoverU(max(0, min(1, Double((point.x - face.minX) / face.width))))
  }

  private func renderWorkingChip(_ feed: TimingsFeed?) {
    guard let chip = workingChip else { return }
    if avatarHidden || disabled {
      let changed = WorkingChipLayout.reservedHeight != 0
      chip.hide()
      if changed { transcriptPanel?.reflow() }
      return
    }
    let lens = bubble?.visibleFaceFrame ?? .zero
    let changed = chip.render(label: WorkingChipText.label(feed), lensFrame: lens)
    if changed { transcriptPanel?.reflow() }
  }

  private func avatarMoved() {
    guard let bubble else { return }
    let lensD = MuteBubblePanel.lensDiameter(for: NSScreen.main ?? NSScreen.screens.first)
    if agentAvatar?.isVisible == true {
      agentAvatar?.place(lensFrame: bubble.lensFrame, lens: lensD)
    }
    renderWorkingChip(timingsPanel?.feed)
  }

  @objc private func toggleCleanMode() {
    if disabled {
      setDisabled(false)
      setCleanMode(true)
      return
    }
    setCleanMode(!cleanMode)
  }

  @objc private func toggleAudioLayer() {
    if disabled { setDisabled(false) }
    guard let audio = audioLayer else { return }
    if audio.isVisible {
      audio.hide()
      audioLayerItem?.state = .off
    } else {
      audio.show()
      audioLayerItem?.state = .on
    }
  }

  @objc private func toggleLiveCaptionLayer() {
    if disabled { setDisabled(false) }
    guard let layer = liveCaptionPanel else { return }
    if layer.isVisible {
      layer.hide()
      liveCaptionItem?.state = .off
    } else {
      layer.show()
      liveCaptionItem?.state = .on
    }
  }

  private func setCleanMode(_ on: Bool) {
    guard on != cleanMode else { return }
    if on {
      cleanSaved = CleanSavedState(
        timings: timingsPanel?.debugShown ?? false,
        agentView: agentViewPanel?.isVisible ?? false,
        cameraView: cameraViewPanel?.isVisible ?? false,
        drawing: drawingLayer?.isVisible ?? false,
        debug: debugPanel?.isVisible ?? false,
        overlay: overlay?.isVisible ?? false,
        audioLayer: audioLayer?.isVisible ?? false,
        liveCaption: liveCaptionPanel?.isVisible ?? false
      )
      transcriptPanel?.setSuppressed(true)
      liveCaptionPanel?.setSuppressed(true)
      workbar?.setSuppressed(true)
      versionLabel?.hide()
      if timingsPanel?.debugShown == true {
        timingsPanel?.setDebugShown(false)
        timingsDebugItem?.state = .off
      }
      if agentViewPanel?.isVisible == true {
        agentViewPanel?.hide()
        agentViewItem?.state = .off
      }
      if cameraViewPanel?.isVisible == true {
        cameraViewPanel?.hide()
        WebcamGate.shared.set(false)
        cameraViewItem?.state = .off
      }
      drawingLayer?.hide()
      drawingLayerItem?.state = .off
      debugPanel?.hide()
      debugViewItem?.state = .off
      overlay?.hide()
      overlayDemoItem?.state = .off
      audioLayer?.hide()
      audioLayerItem?.state = .off
      liveCaptionItem?.state = .off
      cleanMode = true
      cleanItem?.state = .on
      writeStatus(
        "clean view on — everything hidden but the avatar + the working box (\(hotkeyLabel(HotkeyAction.clean)) restores)"
      )
    } else {
      if let s = cleanSaved {
        if s.timings {
          timingsPanel?.show()
          timingsDebugItem?.state = .on
        }
        if s.agentView {
          agentViewPanel?.show()
          agentViewItem?.state = .on
        }
        if s.cameraView {
          cameraViewPanel?.show()
          WebcamGate.shared.set(true)
          cameraViewItem?.state = .on
        }
        if s.drawing {
          drawingLayer?.show()
          drawingLayerItem?.state = .on
        }
        if s.debug {
          debugPanel?.show()
          debugViewItem?.state = .on
        }
        if s.overlay {
          overlay?.show()
          overlayDemoItem?.state = .on
        }
        if s.audioLayer {
          audioLayer?.show()
          audioLayerItem?.state = .on
        }
        if s.liveCaption {
          liveCaptionPanel?.setSuppressed(false)
          liveCaptionItem?.state = .on
        }
      }
      cleanSaved = nil
      transcriptPanel?.setSuppressed(false)
      workbar?.setSuppressed(false)
      versionLabel?.show()
      cleanMode = false
      cleanItem?.state = .off
      writeStatus("clean view off — panels restored")
    }
  }

  private func setCleanModeFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setCleanMode(on)
      return self?.cleanMode ?? on
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  private func cleanModeFromWire() -> Bool {
    if Thread.isMainThread { return cleanMode }
    return DispatchQueue.main.sync { cleanMode }
  }

  @objc private func toggleAvatar() {
    if disabled {
      setDisabled(false)
      if avatarHidden { setAvatarVisible(true) }
      return
    }
    setAvatarVisible(avatarHidden)
  }

  private func setAvatarVisible(_ on: Bool) {
    guard on == avatarHidden else { return }
    avatarHidden = !on
    avatarItem?.state = on ? .on : .off
    if on {
      bubble?.show()
      if showsGuestAgentBadge, !disabled {
        let lens = MuteBubblePanel.lensDiameter(for: NSScreen.main ?? NSScreen.screens.first)
        if let avatar = agentAvatar, let bubble {
          avatar.place(lensFrame: bubble.lensFrame, lens: lens)
          avatar.show()
        }
      }
      renderWorkingChip(timingsPanel?.feed)
      writeStatus("avatar: on — the avatar is shown (\(hotkeyLabel(HotkeyAction.avatar)) hides it)")
    } else {
      bubble?.hide()
      agentAvatar?.hide()
      workingChip?.hide()
      transcriptPanel?.reflow()
      hotkeyListPanel?.hide()
      hotkeyHoverState.close()
      hotkeyHover = false
      writeStatus("avatar: off — the avatar is hidden (\(hotkeyLabel(HotkeyAction.avatar)) shows it)")
    }
  }

  @objc private func toggleDisabled() {
    setDisabled(!disabled)
  }

  private func setDisabled(_ on: Bool) {
    guard on != disabled else { return }
    if on {
      disableSaved = DisableSavedState(
        timings: timingsPanel?.debugShown ?? false,
        agentView: agentViewPanel?.isVisible ?? false,
        cameraView: cameraViewPanel?.isVisible ?? false,
        drawing: drawingLayer?.isVisible ?? false,
        debug: debugPanel?.isVisible ?? false,
        overlay: overlay?.isVisible ?? false,
        audioLayer: audioLayer?.isVisible ?? false,
        liveCaption: liveCaptionPanel?.isVisible ?? false,
        cleanMode: cleanMode,
        avatarHidden: avatarHidden,
        muted: mute.isMuted
      )
      transcriptPanel?.setSuppressed(true)
      liveCaptionPanel?.setSuppressed(true)
      workbar?.setSuppressed(true)
      versionLabel?.hide()
      if timingsPanel?.debugShown == true {
        timingsPanel?.setDebugShown(false)
        timingsDebugItem?.state = .off
      }
      if agentViewPanel?.isVisible == true {
        agentViewPanel?.hide()
        agentViewItem?.state = .off
      }
      if cameraViewPanel?.isVisible == true {
        cameraViewPanel?.hide()
        WebcamGate.shared.set(false)
        cameraViewItem?.state = .off
      }
      drawingLayer?.hide()
      drawingLayerItem?.state = .off
      debugPanel?.hide()
      debugViewItem?.state = .off
      overlay?.hide()
      overlayDemoItem?.state = .off
      audioLayer?.hide()
      audioLayerItem?.state = .off
      liveCaptionItem?.state = .off
      bubble?.hide()
      agentAvatar?.hide()
      workingChip?.hide()
      transcriptPanel?.reflow()
      hotkeyListPanel?.hide()
      hotkeyHoverState.close()
      hotkeyHover = false
      if !mute.isMuted { mute.set(true) }
      disabled = true
      disableItem?.state = .on
      writeStatus(
        "disabled — all of skysuit off: panels, avatar and listening (\(hotkeyLabel(HotkeyAction.disable)) restores)"
      )
    } else {
      let saved = disableSaved
      disableSaved = nil
      disabled = false
      disableItem?.state = .off
      if let s = saved {
        if !s.muted { mute.set(false) }
        if cleanMode {
        } else {
          if s.timings {
            timingsPanel?.show()
            timingsDebugItem?.state = .on
          }
          if s.agentView {
            agentViewPanel?.show()
            agentViewItem?.state = .on
          }
          if s.cameraView {
            cameraViewPanel?.show()
            WebcamGate.shared.set(true)
            cameraViewItem?.state = .on
          }
          if s.drawing {
            drawingLayer?.show()
            drawingLayerItem?.state = .on
          }
          if s.debug {
            debugPanel?.show()
            debugViewItem?.state = .on
          }
          if s.overlay {
            overlay?.show()
            overlayDemoItem?.state = .on
          }
          if s.audioLayer {
            audioLayer?.show()
            audioLayerItem?.state = .on
          }
          if s.liveCaption {
            liveCaptionPanel?.setSuppressed(false)
            liveCaptionItem?.state = .on
          }
          transcriptPanel?.setSuppressed(false)
          workbar?.setSuppressed(false)
          versionLabel?.show()
        }
        if !avatarHidden {
          bubble?.show()
          if showsGuestAgentBadge {
            let lens = MuteBubblePanel.lensDiameter(for: NSScreen.main ?? NSScreen.screens.first)
            if let avatar = agentAvatar, let bubble {
              avatar.place(lensFrame: bubble.lensFrame, lens: lens)
              avatar.show()
            }
          }
          renderWorkingChip(timingsPanel?.feed)
        }
      }
      writeStatus("disable off — the suit is back as it was")
    }
  }

  private func setDisabledFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setDisabled(on)
      return self?.disabled ?? on
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  private func disabledFromWire() -> Bool {
    if Thread.isMainThread { return disabled }
    return DispatchQueue.main.sync { disabled }
  }

  private func setAvatarVisibleFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setAvatarVisible(on)
      return self?.avatarHidden == false
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  private func avatarVisibleFromWire() -> Bool {
    if Thread.isMainThread { return !avatarHidden }
    return DispatchQueue.main.sync { !avatarHidden }
  }

  @objc private func toggleAgent() {
    guard let presence = agentPresence else { return }
    presence.setEnabled(!presence.enabled)
  }

  /// The in-app agent host: runs while the agent is on — the
  /// menu-bar Agent item or the roster's Activate — and watches the live transcript
  /// for the utterance the wearer addressed to the agent. Off with the agent.
  private func startAgentHost() {
    guard agentHost == nil else { return }
    // agent activation on a fresh DMG must not leave hostd on the null driver —
    // point the config at the bundled screen-mac plugin (no-op once set).
    SettingsConfigStore.ensureLocalDriver(root: root)
    let host = HostProcess { [weak self] line in self?.writeStatus(line) }
    agentHost = host
    host.start(root: root)
  }

  private func stopAgentHost() {
    agentHost?.stop()
    agentHost = nil
  }

  private func agentSkinForWire() -> SkinManifest? {
    let read: () -> SkinManifest? = { [weak self] in
      guard let self, self.agentPresence?.enabled == true else { return nil }
      return self.skins?.pool[self.agentSkinId()]
    }
    if Thread.isMainThread { return read() }
    return DispatchQueue.main.sync(execute: read)
  }

  private func setAgentEnabledFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.agentPresence?.setEnabled(on)
      return self?.agentPresence?.enabled ?? on
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  private func applyAgentPresence(_ enabled: Bool) {
    agentItem?.state = enabled ? .on : .off
    let skin = skins?.pool[agentSkinId()]
    let name = activeAgentRecord()?.name ?? AgentIdentity.defaultName
    if enabled {
      let lens = MuteBubblePanel.lensDiameter(for: NSScreen.main ?? NSScreen.screens.first)
      if let avatar = agentAvatar, let bubble {
        avatar.apply(look: SkinLook(skin: skin))
        avatar.place(lensFrame: bubble.lensFrame, lens: lens)
        if !avatarHidden && !disabled && showsGuestAgentBadge { avatar.show() } else { avatar.hide() }
      }
      let voice = skin?.voice?.say ?? "the suit's voice"
      writeStatus(
        showsGuestAgentBadge
          ? "agent: \(name) on — avatar right of the lens · chat as \(name) · voice \(voice)"
          : "agent: \(name) on — the avatar is the agent · chat as \(name) · voice \(voice)"
      )
      startAgentHost()
    } else {
      stopAgentHost()
      agentAvatar?.hide()
      agentAvatar?.setSpeaking(false)
      agentSpeaking = false
      writeStatus("agent: \(name) off — the suit's own voice only")
    }
  }

  private func agentReactedInAvatar(_ emoji: String) {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in self?.agentReactedInAvatar(emoji) }
      return
    }
    agentAvatar?.react(emoji)
    writeStatus("agent: reacted \(emoji)")
  }

  private func setAgentSpeaking(_ speaking: Bool) {
    if !Thread.isMainThread {
      DispatchQueue.main.async { [weak self] in self?.setAgentSpeaking(speaking) }
      return
    }
    agentSpeaking = speaking
    agentAvatar?.setSpeaking(speaking)
    if speaking { writeStatus("agent: speaking") }
  }

  private func replayEntry(_ entry: TranscriptEntry) {
    let text = TranscriptLayout.caption(entry)
    guard !text.isEmpty else { return }
    let agentRow = TranscriptFeed.isAgent(entry)
    let voice = agentRow ? skins?.pool[agentSkinId()]?.voice : skins?.resolved?.voice
    writeStatus(
      "transcript: replay #\(TranscriptFeed.messageId(entry)) — \(text.prefix(60)) · \(SuitVoice.describeVoice(text, voice: voice))"
    )
    _ = wireServer?.replay(
      text: text, key: TranscriptLayout.entryKey(entry), voice: voice,
      isAgent: agentRow, speaker: entry.speaker ?? agentDisplayName()
    )
  }

  private func acknowledgeEntry(_ entry: TranscriptEntry) {
    guard let server = wireServer else { return }
    let marked = server.acknowledge(at: entry.at, sourceId: entry.sourceId, acknowledged: true)
    let skipped = server.skipSpeech(key: TranscriptLayout.entryKey(entry))
    writeStatus(
      "transcript: acknowledge #\(TranscriptFeed.messageId(entry))\(marked ? "" : " (row not found)")\(skipped ? " — line skipped" : "")")
  }

  private func clearAcknowledgedEntry(_ entry: TranscriptEntry) {
    let marked = wireServer?.acknowledge(at: entry.at, sourceId: entry.sourceId, acknowledged: false) ?? false
    writeStatus(
      "transcript: clear acknowledge #\(TranscriptFeed.messageId(entry))\(marked ? "" : " (row not found)")")
  }

  @objc private func stopAgent() {
    stopController?.requestStop(by: "menu")
  }

  private func applyAgentStatus(_ feed: AgentStatusFeed?) {
    if let cue = AgentCue.cue(previous: lastAgentStatusState, next: feed?.state) {
      SuitSound.play(cue)
    }
    telemetry?.recordTurn(feed?.turn)
    lastAgentStatusState = feed?.state
    agentStatus = feed
    let active: String? = {
      guard let s = feed?.state else { return nil }
      return (s == "thinking" || s == "acting" || s == "paused" || s == "stopped") ? s : nil
    }()
    bubble?.setAgent(state: active, tool: feed?.tool)
    paintMenuIcon()
  }

  @objc private func showOverlay() {
    if disabled { setDisabled(false) }
    if overlay == nil { overlay = OverlayPanelController() }
    overlay?.apply(look: SkinLook(skin: skins?.resolved))
    overlay?.show()
    writeStatus("overlay demo shown")
  }

  @objc private func hideOverlay() {
    overlay?.hide()
    writeStatus("overlay demo hidden")
  }

  @objc private func showDrawingLayer() {
    if disabled { setDisabled(false) }
    drawingLayer?.show()
    writeStatus("drawing layer shown")
  }

  @objc private func hideDrawingLayer() {
    drawingLayer?.hide()
    writeStatus("drawing layer hidden")
  }

  @objc private func showDebugView() {
    if disabled { setDisabled(false) }
    debugPanel?.show()
    let reading = debugController?.reading ?? DebugReading(wakes: [], records: 0, badLines: 0)
    writeStatus("debug view shown — \(reading.summary)")
  }

  @objc private func hideDebugView() {
    debugPanel?.hide()
    writeStatus("debug view hidden")
  }

  /// The folded "Overlay demo" toggle.
  @objc private func toggleOverlayDemo() {
    if disabled { setDisabled(false) }
    if overlay == nil { overlay = OverlayPanelController() }
    if overlay?.isVisible == true {
      overlay?.hide()
      overlayDemoItem?.state = .off
      writeStatus("overlay demo hidden")
    } else {
      overlay?.apply(look: SkinLook(skin: skins?.resolved))
      overlay?.show()
      overlayDemoItem?.state = .on
      writeStatus("overlay demo shown")
    }
  }

  /// The folded "Drawing layer" toggle.
  @objc private func toggleDrawingLayer() {
    if disabled { setDisabled(false) }
    guard let layer = drawingLayer else { return }
    if layer.isVisible {
      layer.hide()
      drawingLayerItem?.state = .off
      writeStatus("drawing layer hidden")
    } else {
      layer.show()
      drawingLayerItem?.state = .on
      writeStatus("drawing layer shown")
    }
  }

  /// The folded "Debug view" toggle.
  @objc private func toggleDebugView() {
    if disabled { setDisabled(false) }
    guard let panel = debugPanel else { return }
    if panel.isVisible {
      panel.hide()
      debugViewItem?.state = .off
      writeStatus("debug view hidden")
    } else {
      panel.show()
      debugViewItem?.state = .on
      let reading = debugController?.reading ?? DebugReading(wakes: [], records: 0, badLines: 0)
      writeStatus("debug view shown — \(reading.summary)")
    }
  }

  @objc private func toggleTimingsDebug() {
    if disabled { setDisabled(false) }
    guard let panel = timingsPanel else { return }
    let on = !panel.debugShown
    setTimingsVisible(on)
    writeStatus(on ? "timings HUD shown — timings, cost and queue (debug on)" : "timings HUD hidden — debug off")
  }

  /// Shows/hides the TIMINGS panel and PERSISTS the choice (timings-visible.json) so a
  /// recorded screen starts without it while the timings data keeps being written.
  private func setTimingsVisible(_ on: Bool) {
    timingsPanel?.setDebugShown(on)
    timingsDebugItem?.state = on ? .on : .off
    PanelVisibility.write(
      in: AgentStatusFile.dataDir(root: root), visible: on,
      fileName: PanelVisibility.timingsFileName)
  }

  private func timingsVisibleFromWire() -> Bool {
    if Thread.isMainThread { return timingsPanel?.debugShown ?? false }
    return DispatchQueue.main.sync { self.timingsPanel?.debugShown ?? false }
  }

  private func setTimingsVisibleFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setTimingsVisible(on)
      return self?.timingsPanel?.debugShown ?? on
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  /// A two-finger tap on a workbar toggle: show/hide the HUD element
  /// the toggle reports on — vision → what the agent sees, webcam → the webcam PiP.
  /// The switch itself is the single click; this never flips it.
  private func workbarToggleHud(_ hud: WorkbarHud) {
    switch hud {
    case .agentView: toggleAgentView()
    case .webcam: toggleCameraView()
    }
  }

  @objc private func toggleAgentView() {
    if disabled { setDisabled(false) }
    guard let panel = agentViewPanel else { return }
    let on = panel.toggle()
    agentViewItem?.state = on ? .on : .off
    writeStatus(on ? "agent view shown — the live desktop (top-right PiP)" : "agent view hidden")
  }

  @objc private func toggleCameraView() {
    if disabled { setDisabled(false) }
    guard let panel = cameraViewPanel else { return }
    let on = panel.toggle()
    cameraViewItem?.state = on ? .on : .off
    WebcamGate.shared.set(on)
    writeStatus(on ? "webcam shown — the room (bottom-right PiP)" : "webcam hidden — camera off")
  }

  private func toggleVisionEnabled() {
    setVisionEnabled(!VisionGate.shared.enabled)
  }

  private func setVisionEnabled(_ on: Bool) {
    VisionGate.shared.setEnabled(on)
    VisionToggleState.write(in: AgentStatusFile.dataDir(root: root), enabled: on)
    // the vision toggle on means the agent's screen tools are wanted — a fresh
    // DMG's config still said driver.adapter "null", so write the bundled screen-mac driver
    // + model.vision in with it (no-op when the config already names an adapter).
    if on { SettingsConfigStore.ensureLocalDriver(root: root) }
    agentViewPanel?.setVisionEnabled(on)
    workbar?.refresh()
    // the vision toggle is a PREFERENCE: it takes effect live only while
    // active listening is on (the master gates all three senses)
    let live = VisionGate.shared.active
    writeStatus(
      on
        ? (live ? "vision on — live screen capture on" : "vision preference on — screen capture starts when active listening is on")
        : "vision off — screen capture stopped")
  }

  private func toggleCameraEnabled() {
    setCameraEnabled(!WebcamGate.shared.enabled)
  }

  private func setCameraEnabled(_ on: Bool) {
    WebcamGate.shared.setEnabled(on)
    CameraToggleState.write(in: cameraDir, enabled: on)
    cameraViewPanel?.setEnabled(on)
    workbar?.refresh()
    // the webcam PREFERENCE is the capture gate: the listening
    // master and the PiP shown state no longer stop the camera (per-stream)
    writeStatus(on ? "webcam on — camera capture on" : "webcam off — camera capture stopped")
  }

  private func toggleMicEnabled() {
    setMicEnabled(!MicGate.shared.enabled)
  }

  private func setMicEnabled(_ on: Bool) {
    MicGate.shared.setEnabled(on)
    MicToggleState.write(in: AgentStatusFile.dataDir(root: root), enabled: on)
    workbar?.refresh()
    applyMicCapture()
    let live = MicGate.shared.active
    writeStatus(
      on
        ? (live ? "mic on — listening" : "mic preference on — the mic listens when active listening is on")
        : "mic off — capture stopped (preference saved)")
  }

  @objc private func toggleCameraDepth() {
    setCameraDepth(cameraDepthItem?.state != .on)
  }

  private func setCameraDepth(_ on: Bool) {
    guard let panel = cameraViewPanel else { return }
    cameraDepthItem?.state = on ? .on : .off
    panel.setShowsDepth(on)
    CameraDepthView.write(in: cameraDir, showsDepth: on)
    writeStatus(
      on ? "webcam: depth map on — warm = near, cool = far" : "webcam: depth map off — the camera picture")
  }

  private var cameraDir: URL {
    AgentStatusFile.dataDir(root: root).appendingPathComponent("camera", isDirectory: true)
  }

  private func setCameraDepthFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setCameraDepth(on)
      return self?.cameraViewPanel?.showsDepth ?? on
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  private func cameraDepthFromWire() -> Bool {
    if Thread.isMainThread { return cameraViewPanel?.showsDepth ?? true }
    return DispatchQueue.main.sync { cameraViewPanel?.showsDepth ?? true }
  }

  private func visionEnabledFromWire() -> Bool {
    if Thread.isMainThread { return VisionGate.shared.enabled }
    return DispatchQueue.main.sync { VisionGate.shared.enabled }
  }

  private func setVisionEnabledFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setVisionEnabled(on)
      return VisionGate.shared.enabled
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  private func cameraEnabledFromWire() -> Bool {
    if Thread.isMainThread { return WebcamGate.shared.enabled }
    return DispatchQueue.main.sync { WebcamGate.shared.enabled }
  }

  private func setCameraEnabledFromWire(_ on: Bool) -> Bool {
    let apply: () -> Bool = { [weak self] in
      self?.setCameraEnabled(on)
      return WebcamGate.shared.enabled
    }
    if Thread.isMainThread { return apply() }
    return DispatchQueue.main.sync(execute: apply)
  }

  @objc private func toggleDrawingInteractive() {
    if disabled { setDisabled(false) }
    guard let dl = drawingLayer else { return }
    let on = !dl.interactive
    dl.setInteractive(on)
    drawingInteractiveItem?.state = on ? .on : .off
    writeStatus(on ? "drawing: interactive — freehand drags + callback/ui clicks on" : "drawing: click-through")
  }

  private func addFreehand(_ points: [AnnotationPoint]) {
    let now = Date()
    let annotation = Annotation(
      id: "freehand-\(Int(now.timeIntervalSince1970 * 1000))",
      kind: .path,
      interaction: .passThrough,
      createdAt: ISODate.string(now),
      lifetime: .momentary,
      ttlMs: DrawingLayerModel.defaultTtlMs,
      points: points
    )
    drawingController?.addLocal(annotation)
    writeStatus("drawing: freehand \(annotation.id) — \(points.count) points (momentary 4 s)")
  }

  private func versionMenuTitle() -> String {
    guard let updates = updateController else { return "Skysuit \(BuildInfo.display())" }
    switch updates.status {
    case .downloading(let fraction):
      return "Skysuit \(BuildInfo.display()) — downloading update… \(Int(fraction * 100))%"
    case .verifying: return "Skysuit \(BuildInfo.display()) — verifying update…"
    case .installing: return "Skysuit \(BuildInfo.display()) — installing update…"
    default:
      if let manifest = updates.available {
        return "Skysuit \(BuildInfo.display()) — update \(manifest.version) (\(manifest.build)) available"
      }
      return "Skysuit \(BuildInfo.display())"
    }
  }

  private func paintUpdateState() {
    guard let updates = updateController else { return }
    let suffix = mute.isMuted ? "muted" : "listening"
    var tip = "Skysuit \(BuildInfo.display()) — \(suffix)"
    if case .downloading(let fraction) = updates.status {
      tip += " · downloading update \(Int(fraction * 100))%"
    } else if let manifest = updates.available {
      tip += " · update \(manifest.version) (\(manifest.build)) available"
    }
    statusItem?.button?.toolTip = tip
  }

  @objc private func checkForUpdates(_ sender: Any?) {
    guard let updates = updateController else { return }
    updates.check { [weak self] manifest, error in
      guard let self else { return }
      if let error {
        let alert = NSAlert()
        alert.messageText = "Could not check for updates"
        alert.informativeText = error
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        return
      }
      guard let manifest else {
        let alert = NSAlert()
        alert.messageText = "Skysuit is up to date"
        alert.informativeText = "You have \(BuildInfo.display())."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        return
      }
      self.promptUpdate(manifest)
    }
  }

  @objc private func installUpdate(_ sender: Any?) {
    guard let manifest = updateController?.available else { return }
    promptUpdate(manifest)
  }

  private func promptUpdate(_ manifest: UpdateManifest) {
    let alert = NSAlert()
    alert.messageText = "Skysuit \(manifest.version) (\(manifest.build)) is available"
    var body = "You have \(BuildInfo.display()).\n\n"
    if let notes = manifest.notes, !notes.isEmpty { body += notes + "\n\n" }
    body +=
      "Skysuit downloads the update, verifies its sha256 and signature, replaces the app and reopens it. Your settings and data are untouched."
    alert.informativeText = body
    alert.addButton(withTitle: "Download & Update")
    alert.addButton(withTitle: "Later")
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    updateController?.install(manifest)
  }

  /// The wire `update` method (`app.update` tool): status · check · install.
  private func updateFromWire(params: [String: Any]) -> [String: Any] {
    guard let updates = updateController else {
      return ["ok": false, "error": "the updater is not running"]
    }
    let action = (params["action"] as? String) ?? "status"
    switch action {
    case "status":
      return updates.snapshot()
    case "check":
      updates.check()
      return updates.snapshot()
    case "install", "download":
      guard let manifest = updates.available else {
        return ["ok": false, "error": "no update is known yet — run check first"]
      }
      if updates.isInstalling { return ["ok": false, "error": "an update is already in progress"] }
      updates.install(manifest)
      var out = updates.snapshot()
      out["started"] = true
      out["version"] = manifest.version
      out["build"] = manifest.build
      return out
    default:
      return [
        "ok": false, "error": "unknown update action '\(action)' — try status · check · install",
      ]
    }
  }

  @objc private func about() {
    let line = "Skysuit — the macOS app · skysuit.artzi.ai · MIT · \(BuildInfo.display())"
    writeStatus(line)
    let alert = NSAlert()
    alert.messageText = "Skysuit \(BuildInfo.version)"
    alert.informativeText = "Build \(BuildInfo.build) — the macOS app (skysuit.artzi.ai · MIT)."
    alert.alertStyle = .informational
    alert.addButton(withTitle: "OK")
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
  }

  @objc private func quit() {
    NSApp.terminate(nil)
  }

  private func writeStatus(_ line: String) {
    let stamped = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n"
    print(stamped, terminator: "")
    fflush(stdout)

    let path = NSHomeDirectory() + "/Library/Logs/Skysuit.log"
    if !FileManager.default.fileExists(atPath: path) {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    if let handle = FileHandle(forWritingAtPath: path) {
      handle.seekToEndOfFile()
      handle.write(stamped.data(using: .utf8)!)
      handle.closeFile()
    }
  }
}
