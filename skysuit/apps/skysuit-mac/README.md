# skysuit-mac — the macOS app (scaffold)

SwiftPM package, no `.xcodeproj` — the box has the Command Line Tools and no Xcode.

## Layout

`Sources/SkysuitApp/` is organised by concern (SwiftPM compiles every `.swift` file under the
target folder, subdirectories included — `Package.swift` names the folder, not the files):

- `App/` — `AppController` (the app lifecycle, menu bar, timers), `Wire` (the local JSON socket),
  `Debug`, `HotKey` / `HotkeyBindings`, `BuildInfo`
- `Avatar/` — the notch avatar: `MuteBubblePanel`, `MuteState` / `MuteGate`, `NotchGeometry`,
  `VisibleFaceHitbox`, `AvatarClicks` / `AvatarTextPrompt`, `WorkingChipPanel`, `PanelAnchor`,
  `Reaction`, `Relation`
- `Audio/` — capture (`AudioCapture`), level (`AudioLevel`), the suit's voice (`Voice`, `Sound`,
  `SpokenLog`, `SpeechCache`, `SpeechReceipt`), the audio models and layer panels
- `Transcript/` — the live transcript feed + panel, `TranscriptInk`, `Karaoke`, `LiveCaptionPanel`
- `Agent/` — `AgentPresence`, `AgentStatus` (the stop signal), `AgentViewPanel`, `ChatWindow`
- `Senses/` — the camera and screen: `CameraViewPanel`, `CameraWatch`, `LiveScreen`, `PhoneLiveFeed`
- `Panels/` — HUD windows: `OverlayPanel`, `DrawingLayer`, `TimingsPanel`, `DebugPanel`,
  `VersionLabelPanel`, `HotkeyListPanel`
- `Settings/` — `SettingsPanel` (Settings + Welcome), `PermissionsPanel`
- `Skins/` — the skin machinery: `Skin`, `SkinController` (paths, config, FSEvents), `SkinGlyph`
  (dispatch + shared drawing helpers + the face-artwork renderer), `SkinOptions`,
  `SkinMenuBarIcon`, `MenuBarIcon`, `SkysuitFont` — and ONE directory per procedural skin holding
  that skin's own drawing (`SkinGlyph+<Skin>.swift` = `extension SkinGlyph`): `Hal9000/` (with
  `LensFocus.swift`), `RingDot/`, `Default/`, `B13/`, `Spark/`, `Cylon/`, `NotchPod/`,
  `NotchDrop/`, `NotchWings/`, `TeLcd/`, `TePaper/`

`Tests/SkysuitAppTests/` mirrors the same folders.

## What is here

- **Settings / intro screen** (`SettingsPanel.swift`) — a macOS-Settings-style window: a sidebar of nine panes (Welcome · API Keys · Model · Skins · Avatar · Permissions · Telemetry · Echo tests · About). Opens from the menu-bar → **Settings…** and the Dock menu; the **Welcome** pane is the intro and opens once on first launch (`<data>/settings-intro-shown.json`, its own marker — separate from the permissions screen, shown after it closes). **API Keys** saves OpenRouter (`OPENROUTER_API_KEY`) and Google Gemini (`GEMINI_API_KEY`) to an owner-only `<data>/api-keys.json` (0600, never in `skysuit.config.json`; an env var wins — `skysuit/packages/config/src/keys.ts`; the agent wizard's "custom key for this agent" is kept apart in `<data>/agent-keys.json` under the roster agent id — `AgentKeyStore` — and wins for the active agent only); **Model** picks Local / OpenRouter / Gemini + model and writes `config/skysuit.config.json`; **Skins** picks the active skin (or a mix) and opens **Skin options…** — the active skin's own options and actions (`SkinOptions.swift`; the **Menu bar icon** choice — the skin's own glyph or the Skysuit app wings icon — is offered for every skin in `<data>/menubar-icon.json`; the notched skins offer **Reset avatar position**), also in the menu-bar Skin menu's **Skin options** submenu below the skins list; **Avatar** sets what a left click and a ⌘ / ⌃ / ⇧ click on the avatar do (`<data>/avatar-clicks.json` — default: left click mute / unmute, ⌃ click pops a text prompt sent to the agent, ⌘ click opens Chat, ⇧ click nothing; also Show / hide HUD = the ⌥⌘H clean view; `AvatarClicks.swift` + `AvatarTextPrompt.swift`); **Permissions** shows live grant state and opens the permissions screen; **About** lists version/build + paths; **Echo tests** (`EchoTests.swift` + `EchoTestsPane.swift`) holds three self-checks: (1) message the configured model directly (a plain completion, no tools) and show its raw reply; (2) push-to-talk — hold *Hold to talk*, the mic records while held and the transcript appears live (re-transcribed every ~0.2–0.6 s with `audio.asr`, `whisper-cli` or the `/v1/audio/transcriptions` endpoint), release for the final text; (3) open-mic echo — *Open mic* keeps a tap open, words appear live as you speak, and after ~700 ms of silence the phrase is transcribed and the recorded audio is played back through the speakers (its own `AVAudioEngine` tap + `AVAudioPlayer`, not the capture spool). `skysuit --settings` prints the saved state as JSON (never a key value).
- **First-run permissions screen** (`PermissionsPanel.swift`) — shown once on first launch (marker `<data>/permissions-shown.json`), re-openable any time by clicking the Skysuit icon in the Dock or the menu-bar menu → **Permissions…**. Four rows — Microphone, Screen Recording, Camera, Accessibility — each naming the exact switch path in System Settings → Privacy & Security, with an **Ask macOS** button (the system prompt), an **Open Settings** deep link, and a live state re-checked every 0.75 s: a green ✓ and "Allowed" appear beside a switch the moment it is on. `skysuit --permissions` prints the four preflight states as JSON.
- **Send feedback / Report a bug** (`FeedbackMail.swift`, `FeedbackWindow.swift`) — two doors in the menu-bar menu, the Dock menu and Settings → About. Each opens a small window with a text box and the line of what gets attached (app version/build · macOS · arch); **Send…** (⌘↩) hands the message to the Mac's email app addressed to `office@artzi.ai` with the diagnostics under a rule — nothing is sent from the app itself — and when no email app takes the hand-off the message is copied to the clipboard with the address on screen.
- **Menu-bar item** (`AppController.swift`, `MenuBarIcon.swift`, `Skins/MenuBarLayout.swift`) — a regular app: the Dock shows the AppIcon (`assets/brand/AppIcon.icns`): a disabled `Skysuit 0.2.0 (build N)` version line at the top, then the seven hairline-separated sections of the skysuit-menubar layout — AGENT (`<name> agent` · Switch to ▸) · CONTROL (Active listening ⌘M · STOP · Disable ⌥⌘X) · SKIN (Skin ▸ · Skin options ▸ with Menu bar icon ▸) · VIEW (Avatar ⌥⌘A · Hide all but the avatar ⌥⌘H · What the agent sees ⌘V · Webcam ▸ · Layers ▸ · Workbar) · DEBUG (Debug view · Timings (debug)) · WINDOWS / SETTINGS (Chat… · Settings ▸ → Settings… ⌘, · Permissions… · Agents… · Audio ▸) · ABOUT & FEEDBACK (Feedback ▸ · Request assistance… · Assist another Mac… · About (an `NSAlert` with version + build) · Quit). Every toggle is ONE row with a checkmark — the Show/Hide pairs are folded. Order: `MenuBarLayout.topLevel`, asserted by `MenuBarLayoutTests`.
- **Overlay panel** (`OverlayPanel.swift`) — an in-process borderless, floating `NSPanel` over the
  main screen that draws one example annotation (rounded rect + label +
  `interaction: callback`); clicking it prints a callback line, clicking elsewhere is pass-through.
- **The lens — the suit's face** (`MuteState.swift`, `MuteBubblePanel.swift`) —
  (no pill scaffolding: (no surface, border or label text) — the top-centre bubble is
  the active skin's own face, the **lens** (`SkinGlyph`), ~50 % of the notch width (else 88 pt),
  flush under the notch, and the lens itself is the mute click target (only the round lens takes
  the click; the square's corners pass through). The app **resumes the state it was left in** at
  launch (unmuted resumes unmuted, muted resumes muted — read from `<data>/mute.json`; no file
  yet, a first launch, starts MUTED):
  `MuteState` is the flag the capture backend reads — muted, nothing is captured; unmuted, the
  microphone + system audio go to the spool (below). The menu-bar item has the same
  toggle (⌘M). Status lines go to stdout and `~/Library/Logs/Skysuit.log` (a GUI launch has no
  terminal).
- **Lens focus** (`LensFocus.swift`, `SkinGlyph.swift`) — the lens's ONE input: `focus` 0 (far) …
  1 (near). A front element / focus ring travels along the optical axis and the specular tightens
  as the lens focuses (`SkinGlyph.draw(..., focus:)`); visual only for now, exposed so a later
  binder can drive it (e.g. camera depth). The app reads `<root>/<directories.data>/lens.json`
  (`{ "at": "<ISO>", "focus": 0.8 }`; absent = the neutral 0.5) and logs `lens focus: 0.80
  (lens.json)`. `--lens` prints the lens the app draws (diameter · notch width · focus).
- **Skins** (`Skin.swift`, `SkinController.swift`) — the app reads `skins/<id>/skin.json` (plus the
  shipped `skysuit/packages/skins/examples/`), resolves `identity.skin` from
  `config/skysuit.config.json` (one id or a `a+b` mix list; the tracked example is the fallback)
  and paints the bubble + overlay from the palette (`states.<state>.look.ink` resolved through
  `var:<key>`). A debounced FSEvents watcher re-reads on a saved file: edit a skin or the config and
  the app repaints with no rebuild. The menu-bar **Skin** submenu swaps a skin, mixes one over the
  active skin, unmixes, and reloads config + skins (⌘R). Examples: `skins/hal-9000`, `skins/b13`
  (B13 — an old CRT monitor for a head, a girly-computerized voice), `skins/cylon`.
- **The suit's own voice + sounds** (`Voice.swift`, `Sound.swift`) — the app itself speaks in
  the active skin's voice (`SuitVoice.sayArguments`: `say -v … -r … "[[pbas N]] …"`, the same
  shape the host's `voice.speak` uses): the wire's `say` speaks in it, and every launch (so
  every version update) plays a short chime then says **"System starting..."** in it. Small
  synthesised cues back the rest — the mic toggle (rising unmute / falling mute blips) and
  the agent's status entering/leaving thinking·acting — plus `SuitVoice.startupLine`.
- **Version string + hot reload** (`BuildInfo.swift`, `SkinController.swift`, `AppController.swift`)
  . `BuildInfo.display()` (`0.0.1 (build 12)`) is the menu header, the
  About dialog, the menu-bar tooltip, the launch log and `skysuit --version`. (The bubble no
  longer draws the compact version string: the lens is the whole face.) A config edit
  that changes a VALUE fires `onConfigChange` — `applyConfigChange` re-binds the data-dir watchers
  (transcript, drawing, debug, agent status, audio level, lens focus) and the capture spool
  without a rebuild, and `identity.skin` re-skins as before; the menu's **Reload config &
  skins** (⌘R) is the manual trigger.
- **Skin faces + audio reaction** (`SkinGlyph.swift`, `AudioLevel.swift`) — each skin's face is
  drawn, not tinted: `hal-9000` is the ring lens with the red glow in the middle, `ring-dot` a thin
  ring with a centre dot, `default` a blue reticle with ticks (the family comes from the skin's
  behaviours; a skin with none draws its state `bar` token directly). The state's `bar` token
  drives the motion — `wave` draws the audio waveform bars, `pulse`/`spin` turn the ring. The
  face reacts to the live audio level (0…1): while **unmuted** the app's microphone RMS meter
  (asks for microphone access once) drives it; the audio stack's level feed
  (`<data>/audio/level.json`, `skysuit/packages/audio/src/level.ts`) is watched too and a stale feed
  reads as silence. The menu-bar item is the same face in colour — or, with the **Menu bar icon** skin option set to the app wings, the Skysuit wings mark (`<data>/menubar-icon.json`, `SkinMenuBarIcon.swift`).
- **Audio capture — hear the room** (`AudioCapture.swift`) — the capture backend behind
  `skysuit/packages/audio`'s `AudioCapture` seam: the microphone (AVAudioEngine input tap) and system
  audio (ScreenCaptureKit `capturesAudio: true`, `excludesCurrentProcessAudio: true`) are
  downmixed to mono, converted to 16 kHz Int16 (`Pcm16Converter`) and written as 250 ms chunks into
  `<root>/<directories.data>/audio/spool/<sourceId>/<seq>@<epochMs>.pcm` — little-endian PCM,
  atomic tmp→rename — plus `sources.json` (`{ at, sampleRate: 16000, sources }`). Everything is
  gated on `MuteState`: the app resumes the last mute state (first launch = muted) and the
  spool stays empty until you unmute.
  `yarn listen` in the repo root reads the spool, transcribes (whisper) and pushes the dated
  transcript + live feed the bubble paints. `--capture` prints the spool state;
  `--capture-replay <file>` replays an audio file through the same converter + spool writer;
  `--capture-selftest [seconds]` captures the microphone into the spool for N s.
- **Live transcript** (`Transcript.swift`, `TranscriptController.swift`, `TranscriptPanel.swift`)
  — a panel under the mute bubble painting the newest entries from
  `<root>/<directories.data>/transcript/live.json` (the TS `LiveTranscript` feed): speaker label
  + wrapped caption, and the rows the agent will act on (`mark.act`) highlighted in the skin's
  accent (`WILL ACT`). Watched with FSEvents — a new entry or a mark shows up with no rebuild;
  an empty feed hides the panel. `--transcript` prints the feed the bubble reads.
  Each skin can choose how its words arrive (`TranscriptInk.swift`, a `transcript-ink` behaviour:
  `params.effect` = `morph` — new/changed words fade+rise in as the interim sharpens ·
  `typewriter` — the caption types itself out, hal-9000 · `plain` — no animation, the default).
- **Drawing layer** (`DrawingLayer.swift`) — a transparent, click-through `NSPanel` **above the
  menu bar** painting the annotations feed (`<root>/<directories.data>/drawings/annotations.json`,
  written by `@skysuit/overlay` `DrawingLayer`): all five kinds + freehand, labels in the active
  skin's palette. Lifetimes: `momentary` fades after `ttlMs` (default 4 s), `persistent` stays,
  `tracking` follows `anchors[id]` (the anchor rectangle the feed carries). Interactions:
  click-through by default (every annotation `pass-through`); the menu's **Draw freehand
  (interactive)** (⌘D) turns the panel interactive — a drag draws a momentary freehand path, a
  click on a `callback` annotation logs `drawing: callback <id>`, a click on a `ui` annotation
  opens the UI drawer. `--drawing` prints the feed the panel reads.
- **CLI face** — `--version` prints version + build; `--skins` lists the installed skins + the
  active one; `--skin [mix]` prints the resolved skin (`--skin b13+hal-9000`);
  `--glyph [mix] --state … --level … --phase … --focus … --muted --out file.png` renders a face (`--muted` = the ring in its muted blue);
  `--lens` prints the lens (diameter · notch width · focus);
  `--transcript` prints the live transcript feed (`[ACT]` = will act); `--drawing` prints the
  drawing-layer feed; `--capture` prints the audio spool; `--capture-replay <file>` /
  `--capture-selftest [s]` drive the capture converter without the UI; `--help` prints usage.

## Build and run

```bash
yarn skysuit mac:build      # from the repo root: swift build + Scripts/build-app.sh → build/Skysuit.app
                            # (or: yarn skysuit dev — workspace build + Mac app + relaunch)
yarn skysuit sign mac       # code-sign build/Skysuit.app (ad-hoc + stable designated requirement;
                            #  --identity "Developer ID Application: …" for a real cert)
swift build                 # or ./Scripts/build-app.sh for Skysuit.app (signs through the CLI)
swift test                  # SkinTests / TranscriptTests / DrawingLayerTests / AudioCaptureTests / VersionAndReloadTests
./.build/debug/skysuit --version
./.build/debug/skysuit --skins
./.build/debug/skysuit --skin b13+hal-9000
./.build/debug/skysuit --transcript
./.build/debug/skysuit --drawing
./.build/debug/skysuit --capture
./.build/debug/skysuit    # the menu-bar app
```

`Scripts/build-app.sh` writes `build/Skysuit.app`, with `CFBundleIdentifier app.skysuit.mac`
and the version/build read from `version.txt` / `build.txt` (the plist is written from those files,
never typed). Code signing is the CLI's `sign mac` (`skysuit/apps/skysuit-cli`): ad-hoc by default with a
stable designated requirement so the TCC grants survive a rebuild.

**Launch it through LaunchServices** — `yarn skysuit mac:open`, `open build/Skysuit.app`, the Dock, or
`yarn skysuit dev` — **never exec the binary from a shell** (`./build/Skysuit.app/Contents/MacOS/skysuit &`):
macOS attributes TCC to the *responsible* process, so an app exec'd from a terminal/VS Code is judged
against THAT app's grants — its Allow-access screen then reads "Not allowed yet" for Screen Recording /
Camera / Accessibility while System Settings shows Skysuit's own switches ON
(`log show --last 5m --predicate 'process == "tccd"' | grep AUTHREQ_ATTRIBUTION` names the responsible pid).

## Not wired yet

- The **screen driver** (ScreenCaptureKit frames + input) — the contract is
  `skysuit/packages/contracts/src/driver.ts`, the default is `NullDriver`.
- **Diarization** — `NullDiarizer`; multiple voices are not named yet (per-source buffers: mic
  and system audio never share an entry). System audio capture needs the Screen Recording
  permission and logs `system audio unavailable — …` without it (the mic still works).
- **The wire** — the app and the listener meet through the audio spool (`<data>/audio/spool`).
- The **agent host** — the TS harness (`skysuit/packages/agent`) is not launched from the app yet.
- The app drives the `idle` (muted) and `listening` (unmuted) states today; `thinking` and
  `acting` render (and are tested) but wait for the agent loop to feed them. The skin's `actions`
  and `behaviours` beyond the drawn family (`lens-glow` · `ring-dot` · `reticle`) plus the
  transcript's ink (`transcript-ink`) are carried, not interpreted.
