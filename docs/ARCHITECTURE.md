# Architecture

This document maps the repository to the agent's parts — the harness, variables, configurations,
the suit (the Mac app, skins, overlay and wire) and the guest agent. Each section names the
packages and entry points it covers.

## HARNESS — what runs (`skysuit/packages/agent`)

| part | here |
|---|---|
| the loop — assemble → model → tools → repeat, interruptible, STOP | `loop.ts` (`AgentHarness.wake`, `requestStop`) |
| context assembly — the context mapping | `context.ts` (`assembleContext`) |
| tools = see / act / draw / speak / remember / hand off | `tools.ts` (`createBuiltinTools`, `selectTools`) |
| model — provider-agnostic, plug-and-play | `skysuit/packages/contracts/src/model.ts`, `skysuit/packages/models` |
| state — session jsonl + memory + action log | `state.ts` (`AgentState`) |
| the clock — injected at every wake, never remembered | `clock.ts` (`wakeStamp`, `clockLine`) |
| triggers — quiet-state tick, wake-on-speak | `triggers.ts` (`tickSchedule`) |

### The clock

The harness applies five rules to time:

1. **The clock is injected at every wake, never remembered** — `wakeStamp()` stamps `at` (ISO) and
   `sinceLastMs`; `assembleContext()` puts `time: <ISO> (Ns since the previous wake)` into the
   system block of every turn.
2. **Every state entry is dated** — `AgentState.append()` adds `at` to every journal record; memory
   lines are `- <ISO> — <note>`.
3. **The clock wakes the agent** — `tickSchedule(intervalMs, anchor)` says when the next tick is
   due; a wake-on-speak path is the other trigger.
4. **Age is a policy checked before acting** — the caller decides (a stale wake, a running stop).
5. **Memory is capped and dated, so time compresses** — `AgentState.appendMemory()` trims the
   oldest lines when the character cap is exceeded.

### THE TURN

`utterance → sense → assemble → model → act/draw → observe → settle`:

- `wake(utterance)` stamps the wake and records it (`wake` / `utterance`),
- `assembleContext()` builds `[system, ...turns]` under `limits.contextBudgetChars` (`assemble`),
- `provider.complete()` is called with the tool specs (`model`),
- each requested tool call runs and is recorded (`tool` / `draw`); a `draw` result is an
  `Annotation` the host can keep on screen (`onAnnotation`),
- the loop repeats while the model asks for tools, up to `limits.maxTurnsPerWake`, and stops
  between steps on `requestStop()`,
- the `settle` record lands in the journal with the reply, annotations, tool calls, stop flag and
  elapsed time.

## FIRST TURN — the host (`skysuit/packages/host`)

One utterance, end to end on the local Mac: `createHost(options)` (async) wires the parts and returns
`{ config, state, provider, driver, tools, harness, turn(utterance), journal() }`.

- **config** — `loadConfig(<root>/config/skysuit.config.json)`; a missing file is the **local**
  preset (zero-config first run). `config.identity` becomes the `AgentConfig`; `limits` and
  `memory` carry through.
- **model** — `createProvider(config.model, env, fetch, ModelRegistry)` — the built-in local /
  OpenRouter / Gemini / OpenAI / Anthropic providers, or a model plugin loaded from
  `<root>/<directories.plugins>`.
- **state** — `AgentState` in the directory of `config.memory.file` (`<root>/<directories.data>` by
  default): `session.jsonl` (every step dated) and `memory.md` (dated, capped).
- **driver** — `DriverRegistry` loads `kind: "driver"` plugins and `require()`s the configured
  `driver.adapter` (`null` by default). `options.driver` overrides it.
- **tools** — `createBuiltinTools(hostImpls)` + `ToolRegistry` plugins, gated by
  `config.tools.enabled` (families `see · act · draw · speak · remember · handoff`).
- **impls** (`hostImpls`) — the default host: `screen.screenshot`/`pointer.click`/`pointer.drag`/`keyboard.*` go
  through the `ScreenDriver` seam (`NullDriver` refuses by name); `overlay.draw` builds the
  `Annotation`, the harness journals it and calls `onAnnotation`; `memory.note` appends to the
  capped memory; `agent.handoff` journals; `voice.speak` uses `options.speak` else macOS `say`
  (bounded, 15 s) else the tool refuses. A **screenshot tool result is its reading** (display, size,
  scale, takenAt, bytes) — the PNG never rides the text-only turn.
- **the turn** — `host.turn(utterance)` = `harness.wake(utterance)`. The CLI
  (`yarn turn "<utterance>" [--root <dir>] [--config <file>] [--json]`) prints the settle + the
  journal path.
- **limit** — the app does not host the agent in-process yet (in-process vs sidecar is undecided);
  this package is the seam a CLI turn and the app's host both call.

## SEE THE SCREEN (`plugins/screen-mac` → the `see` family)

The first real ScreenDriver: a `kind: "driver"` plugin under
`plugins/screen-mac/` behind the same `ScreenDriver` contract (`skysuit/packages/contracts/src/driver.ts`)
`NullDriver` implements. It is self-contained (no workspace imports): a small Swift CLI beside it
(`skysuit-screen.swift`, compiled once into `bin/` on first use with `swiftc`) does the macOS work.

| capability | how |
|---|---|
| `displays()` | CoreGraphics (`CGGetActiveDisplayList`): id · frame in points · scale · primary |
| `screenshot(id?)` | ScreenCaptureKit (`SCShareableContent` + `SCScreenshotManager.captureImage`) → PNG to a temp file, read by the plugin: bytes, width/height, scale, takenAt |
| `accessibilityTree({limit, depth})` | AXUIElement: the frontmost app's tree (role, title, value, frame, children), bounded by `limit` / `depth` |
| pointer / keyboard | CGEvent: `movePointer` · `click` · `key("cmd+shift+4")` · `typeText` |
| `windows()` · `placeWindow(id, rect)` | CGWindowListCopyWindowInfo (on-screen normal windows + the visible screen frame) · AX position/size — a window is placed directly, never dragged |

- **permissions (TCC)** — the helper checks `CGPreflightScreenCaptureAccess()` (Screen Recording,
  for frames) and `AXIsProcessTrusted()` (Accessibility, for the AX tree and input) before the call
  and answers a NAMED `DriverUnavailableError` carrying the System Settings remedy — never a
  silent empty result, never a prompt. `permissions()` returns both booleans as a reading.
- **the tool** — `screen.ax` (family `see`, `skysuit/packages/agent/src/tools.ts`) sits beside
  `screen.screenshot`; `hostImpls.accessibilityTree` (`skysuit/packages/host/src/impls.ts`) passes
  `limit`/`depth` (default 120/8) to the driver and turns the tree into a bounded text `outline`
  (`axOutline`, 6000 chars: `role "title" = value @ x,y wxh`, indented) so one AX read cannot blow
  the turn's context budget.
- **using it** — set `"driver": { "adapter": "screen-mac" }` in `config/skysuit.config.json`
  (`DriverRegistry.loadDir` loads `plugins/`); the host then resolves `screen-mac` instead of
  `null`, and `yarn turn "what is on the screen?"` runs the `see` tools through it.
- **limit** — a CLI process run from a shell is usually not granted either TCC permission
  (`permissions()` → `screenRecording:false, accessibility:false`), so
  `screenshot` / `screen.ax` / `click` refuse by name with the remedy; grant both to the app that
  runs Skysuit (System Settings → Privacy & Security → Screen Recording / Accessibility) and
  relaunch. `displays()` works without permission. The granted path is proven with a fake helper.

## WINDOW PLACEMENT (`window.list` · `window.place` · `window.tile` → `act`)

The agent tiles windows directly instead of dragging the mouse around.

- **the tools** (`skysuit/packages/agent/src/tools.ts`): `window.list` (family `see`) returns the on-screen normal
  windows (`id`, `app`, `title`, `frame`, `front`) plus the usable screen area (`visible`);
  `window.place` (family `act`, risky) moves ONE window to a named slot (`left-half` · `right-half` ·
  `top-half` · `bottom-half` · `top-left` · `top-right` · `bottom-left` · `bottom-right` · `fill`) or an
  explicit rect; `window.tile` (family `act`, risky) lays several windows out in `columns`, `rows`,
  `grid`, `main-left` or `main-right` across the visible frame. The geometry (slots, tile cells, gap,
  overlap check) is one definition in `skysuit/packages/agent/src/windows.ts`.
- **the seam**: `ScreenDriver.windows()` / `placeWindow(id, rect)` (`skysuit/packages/contracts/src/driver.ts`,
  capability `windows`), implemented by the `screen-mac` plugin's helper subcommands `windows` and
  `place` (AX `kAXPositionAttribute` / `kAXSizeAttribute` — no CGEvent drag) and over the wire by
  `observe {kind:"windows"}` / `act {kind:"place", id, x, y, w, h}` (`App/Wire.swift`, `wireToolImpls`),
  so the claude/codex MCP bridge sees the same tools as the loop.
- **result**: a placement returns `requested` · `actual` · `matched`; when an app clamps a window
  to its minimum size (Safari: 574 px wide) `matched` is false and `window.place`/`window.tile` list
  the overlaps that remain — the agent can adapt instead of assuming the tile fitted.

## SEE THE ROOM (`plugins/camera-mac` → `see` + the lens focus feed)

The suit sees a visual picture from the webcam, and a HAL 9000-style lens shifts its focus based on
the distance of the object in front of it.

- **the plugin** — `plugins/camera-mac/` (a `kind: "tool"` plugin, family `see`): the tools
  `camera.look` (one webcam frame → `<data>/camera/latest.png` + its reading) and `camera.presence`
  (the object in front of the camera + the lens focus its apparent size implies). The macOS work
  is `skysuit-camera.swift` — `devices · permissions · frame · presence · depth · watch`, JSON
  on stdout, compiled once into `bin/` like screen-mac.
- **the distance proxy** — no MacBook camera has a depth sensor, so distance is apparent SIZE:
  face (`VNDetectFaceRectanglesRequest`, band 0.10…0.40) → human body (0.15…0.60) → attention
  saliency (0.15…0.65), `size = sqrt(bbox w × h)` of the frame,
  `focus = clamp((size − far)/(near − far))`, nothing detected ⇒ 0 (far); `watch` smooths with a
  time-based EMA (τ 0.22 s from the elapsed interval — the same curve at any `--interval-ms`;
  the app spawns it at 300 ms so the lens does not lag).
- **the depth map** — a depth map for the webcam. No MacBook camera has a depth sensor, so the
  map is monocular:
  **Depth Anything V2 (small, F16)** — Apple's Core ML port
  (`apple/coreml-depth-anything-v2-small`, Apache-2.0; 49 MB in
  `<data>/depth-models/DepthAnythingV2SmallF16.mlpackage` — data/ is git-ignored, not in the repo).
  Input 518×392 → a relative-depth map where larger = nearer. The helper normalises it 0…1 and
  writes `watch --depth <data>/camera/depth.png --depth-json <data>/camera/depth.json` (every
  ~0.9 s): `depth.png` is the colour map (warm red/yellow = near → indigo = far), `depth.json`
  its reading `{at, width, height, min, max, mean, center, box}` (box = mean depth inside the
  detected object's bbox). `skysuit-camera depth --input <png> --out <png>` is the still-frame
  witness (no camera needed); a missing model is NOT fatal — the helper logs it once and the lens
  focus feed keeps running.
- **the lens follow** — `watch --lens <data>/lens.json` writes `{at, focus}` (0 far … 1 near) — the
  feed `LensFocusController` already watches — so the HAL lens's focus ring travels with how close
  the object is. The **Skysuit app owns the camera watch** (`Senses/CameraWatch.swift`):
  the app spawns the helper while unmuted and terminates it on mute (the camera is released).
- **TCC** — Camera permission follows the *responsible process*: the helper must be spawned by the
  **Skysuit app** (the Camera TCC-granted process — `NSCameraUsageDescription` in the app's
  Info.plist; a shell-run helper is refused by TCC, as with screen-mac). The app is also the
  `observe camera` wire door for the agent's one-shot look.
- **the mute gate** — `MuteState` is the one flag (muting by clicking the avatar stops both the mic
  and the webcam):
  muted ⇒ the app writes `<data>/mute.json` (`{muted, at}`), stops the mic/system capture AND
  terminates the camera helper, and the WEBCAM panel blanks (header `WEBCAM · muted — camera off`);
  unmuted ⇒ capture resumes. `camera-mac`'s `captureFrame`/`presence` and the wire's `observe camera`
  refuse while muted.
- **the webcam-visible gate** — removing the WEBCAM panel stops the camera altogether:
  the `Webcam` menu item sets `WebcamGate.shared` (`Senses/CameraWatch.swift`), and the camera watch runs
  only while the suit is unmuted AND the webcam is shown — hidden ⇒ the helper is terminated (the
  camera is released, the lens rests at 0), shown ⇒ back if unmuted; quitting the app
  (`applicationWillTerminate`) stops the helper too, and `observe camera` refuses while hidden.
- **ONE camera-consent check (fail closed)** — every capture path reads the same three files the
  app persists in `<data>`: `mute.json` (`{muted}`), `camera/enabled.json` (`{enabled}`, the
  menu-bar Webcam on/off) and `camera/visible.json` (`{visible}`, the PiP shown). The wire's
  `observe camera` (`CameraConsent.refusal(in:)`) and the `camera-mac` plugin's `camera.look` /
  `camera.presence` (`cameraConsent()`) apply the identical rule: capture only when all three are
  explicitly on, and refuse (a named error) when any file is missing or unreadable — an unknown
  state never means "allowed". The app writes the effective state at launch so a fresh install
  has all three files.
- **the agent's look** — an agent asks the app over the wire
  (`observe camera` → one frame into `<data>/observations/shot-<ms>.png` + its reading + presence;
  same folder as `wire observe --kind screenshot`); the agent describes the frame in its own words.

## WHAT I SEE — the live desktop + heat map, the webcam as its own window

The what-I-see panel shows what the agent actually sees, live, with the heat map; the webcam does
not replace it — it is another window: there is the desktop and there is the webcam.

- **the desktop (WHAT I SEE)** — `Agent/AgentViewPanel.swift` + `Senses/LiveScreen.swift`: the panel is the
  LIVE display, not the last `observations/shot-*.png`. `LiveScreenController` captures the main
  display in-process with `SCScreenshotManager` every ~1 s (the APP is the
  Screen-Recording-granted responsible process — the screen-mac helper is refused from a shell),
  leaving the two PiP panels themselves out of the frame; `AgentViewController` carries the
  frame + the decaying focus heat map (`<data>/focus.jsonl` — `wire act` / `wire focus`).
  Header: `WHAT I SEE · live · N s ago`; witness: `skysuit --agentview` reads
  `<data>/screen-live.json` (size, capture instant, or the last failure).
- **the webcam (WEBCAM)** — `Senses/CameraViewPanel.swift`: its own draggable, aspect-locked PiP reading
  `<data>/camera/latest.png` (the camera watch rewrites it every ~1 s), its frame saved in
  `<data>/cameraview.json`; the `Webcam` menu item toggles it — hidden also stops the camera
  (`WebcamGate`, see the mute/webcam-visible gates above). The desktop panel does not
  follow `observations/`, so a webcam `--frame` cannot replace it.
- **the depth map on the webcam** — the WEBCAM panel paints the
  camera watch's colour-mapped depth picture (`<data>/camera/depth.png`, warm = near, cool = far)
  over the camera picture at 92 % opacity, with the focus box on top; the header reads
  `WEBCAM · live · N s ago · depth map`. A clickable pill in the picture's top-right corner
  (`depth on` ↔ `depth off`) and the menu item toggle it
  (on by default); off ⇒ the plain camera picture and the focus heat blob come back. The flag
  is saved in `<data>/camera/depth-view.json` (`CameraDepthView`, read at launch and by
  `skysuit --webcam`), and the wire's `depth` method reads/sets it (`{"on": false}`;
  `wire state` carries `depth`). `skysuit --webcam` prints the recorded reading
  (`camera depth: mean · centre · box`) and the overlay state.

## HEAR THE ROOM (`skysuit/packages/audio` + the Mac app's capture backend)

The audio loop, behind the `AudioCapture` contract:

- **capture (the app)** — `skysuit/apps/skysuit-mac/Sources/SkysuitApp/Audio/AudioCapture.swift`: the
  microphone (AVAudioEngine input tap, with Apple's voice processing enabled —
  `setVoiceProcessingEnabled(true)` through a silent input → mixer → output graph, so the
  system's Voice Isolation mic mode actually filters the room; with the voice processing
  `voiceProcessingOtherAudioDuckingConfiguration` set to minimum ducking, advanced off —
  Apple's VPIO ducks OTHER audio (the suit's own `say` voice) by default while the mic is
  live; minimum ducking keeps the suit's voice audible. Falls back to the plain tap if the
  device refuses) and system audio (ScreenCaptureKit `capturesAudio`,
  `excludesCurrentProcessAudio`) → mono → 16 kHz Int16 (`Pcm16Converter`) → 250 ms chunks.
  Gated on `MuteState` (resumes the last mute state at launch — `<data>/mute.json`; first launch muted; unmute turns capture on).
- **transport — the spool** — a plain directory contract:
  `<data>/audio/spool/sources.json` = `{ at, sampleRate: 16000, sources: [{ id: "mic", kind: "microphone" }, …] }`
  and `<data>/audio/spool/<sourceId>/<seq>@<epochMs>.pcm` = raw little-endian Int16 PCM, mono,
  16 kHz, written atomically (tmp → rename). `SpoolAudioCapture` (`skysuit/packages/audio/src/spool.ts`)
  reads them in name order, deletes what it read, and bridges a wall-clock gap with a bounded
  silence chunk so an open utterance closes at the RMS gate. `NullAudioCapture` refuses by name.
- **listener CLI** — `yarn listen` (`skysuit/packages/audio/src/listen-cli.ts`): loads
  `config/skysuit.config.json` (else the local preset), wires `SpoolAudioCapture` + the ASR the
  config's `audio.asr` names + `TranscriptStore` + `LiveTranscript` + `nameAddresser` into a
  `RoomListener`, and prints each new entry (`[ACT]` when the agent will act on it).
- **ASR** — `AsrEngine.transcribe(wav)`: `WhisperCliAsr` (local `whisper-cli` + a ggml model, no server)
  and `OpenAiCompatibleAsr` (`/v1/audio/transcriptions` — a local WhisperLiveKit server, or any
  compatible endpoint). A relative `audio.asr.modelPath` resolves against the repo root.
- **audio models (installable locally)** — `yarn skysuit audio list | install | status`
  (`skysuit/apps/skysuit-cli/src/audio-models.ts`): a catalog of the known-good listen + speak models
  (`whisper-small` → whisper.cpp `ggml-small.bin`, multilingual auto-language; Piper
  `en_US-amy-medium` + `he_IL-noa-medium` → `.onnx` + `.onnx.json`), downloaded into
  `<data>/models/audio/` with size + sha256 verification and recorded in `installed.json`. `install`
  writes `audio.asr = { engine: "whisper-cli", modelPath, language: "auto" }` and
  `audio.tts = { engine: "piper", voices: [...] }` into `config/skysuit.config.json`; `--json`
  prints one progress event per line (`model-start` / `file-progress` / `file-done` / `model-done` /
  `done`). The engine binaries (`whisper-cli`, `piper`) are bundled in the DMG and otherwise
  must be on PATH — `audio status` reports whether they are.
- **audio models panel (Mac app)** — `Audio/AudioModelsPanel.swift` (menu bar → **Audio
  models…**, Dock menu, wire `audio-models`): spawns `node skysuit/apps/skysuit-cli/dist/cli.js audio
  status --json --root <root>` on open and `audio install <id|defaults> --json` per Install, reads
  stdout line by line, and paints each model's state, a progress bar from `file-progress.percent`,
  a ✓ on `model-done` and the error on `model-error`.
- **transcript** — `TranscriptStore`: one JSONL file per LOCAL day, `<dir>/YYYY-MM-DD.jsonl`, every line
  a dated `TranscriptEntry` (`at`, `sourceId`, `sourceKind`, `startedAt`, `endedAt`, optional
  `speaker`/`speakers`, `text`).
- **listener** — `RoomListener`: one utterance buffer per source (frame-RMS silence gate: trailing
  700 ms closes, 15 s max, <250 ms voiced discarded); each closed utterance is resampled to 16 kHz,
  sent to the ASR, and appended as a dated entry; `onEntry` is the live-transcript hook. Multiparty:
  mic/system never share an entry, and an optional `Diarizer` names the speaker(s) over the utterance's
  own window.

## THE LIVE TRANSCRIPT (`skysuit/packages/audio` → the Mac app's bubble)

Transcribed content shows in real time under the notch bubble as the suit hears it, and the lines
the agent wants to act on are marked/highlighted.

- **feed** — `LiveTranscript` (`skysuit/packages/audio/src/live.ts`): the newest entries (a bounded ring,
  default 48 — enough for the chat's last-ten floor) in ONE JSON file, `<data>/transcript/live.json` (`transcriptDirectory(config)` =
  `<root>/<directories.data>/transcript`), rewritten atomically on every change. Each entry is a
  `TranscriptEntry` plus its optional `mark: TranscriptMark` (`{ act, by, reason?, at }`, in
  `skysuit/packages/contracts/src/audio.ts`). The dated day file (`TranscriptStore`) stays the ledger.
- **addressing** — `Addresser` (`skysuit/packages/audio/src/address.ts`): `(entry) => { act, by, reason? } | undefined`.
  v1 ships `nameAddresser({ names: [config.identity.name] })`: an utterance that names the agent
  (whole word, case-insensitive, and tolerant of an ASR split like "Sky suit") is marked
  `act: true`; no name heard = no mark. `RoomListener({ addresser, live })` writes the mark into
  the store entry AND pushes the entry to the live feed; a mark decided later by the agent rides
  `LiveTranscript.mark(entryKey(entry), { act, by, reason })`.
- **panel** — `skysuit/apps/skysuit-mac` (`TranscriptController` / `Transcript/TranscriptPanel.swift`,
  `Transcript/Transcript.swift` is the Swift mirror of the feed): the app watches the transcript dir with
  FSEvents, reads `live.json` (a missing file = empty; a malformed one is logged, never a crash),
  and draws the live interim caption(s) and the closed chat rows under the mute bubble — speaker
  label (`entry.speaker`, else the source kind: mic / system / media) + wrapped caption. Row
  lifetime (`TranscriptLayout`): EACH CLOSED ROW ON ITS OWN CLOCK — on screen while `now <
  expiry(row)` = its own end + `entryTTL` (10 s), plus 15 s `spokenGrace` for a spoken agent
  line after its speech really finishes; a spoken row is pending (never expires) while queued or
  being said; every row fades in the last `fadeOut` (2.5 s) of its own lifetime. There is no
  shared quiet clear and no exchange walk (messages disappear individually a few seconds after
  appearing), so a row never goes
  back on screen; the panel drops the oldest closed rows when it would run past the bottom of
  the screen (`fitted`). The transcript watcher is the ONE FSEvents watcher without
  `kFSEventStreamCreateFlagIgnoreSelf`: the app writes its own agent rows (wire `say`, the finish
  stamp) into `agent.json`, and with IgnoreSelf the panel never saw its own reply until the next
  mic write. A row whose `mark.act` is true gets the
  skin's accent: tinted surface, accent border, leading bar and a `WILL ACT` tag. The panel
  passes every mouse event through (`ignoresMouseEvents`). `skysuit --transcript` prints the
  feed the bubble reads (`[ACT]` on the marked rows).
- **capture** — the feed is written by `yarn listen` from the app's capture spool:
  unmute in the app, run `yarn listen`, speak — entries land in
  `<data>/transcript/YYYY-MM-DD.jsonl` and `live.json`, and the bubble paints them. The spool is
  ordered by each chunk's `at` instant, not by its `seq` — the app's writer resets `seq` to 1 on
  every launch, so a seq-ordered reader went deaf after an app restart.
- **live partials** — while an utterance is still open, `RoomListener` re-transcribes what has been
  said so far every ~600 ms (`partialEveryMs`, on in `yarn listen`) and upserts an `interim: true`
  entry into `live.json` under the utterance's key (`LiveTranscript.put`), so the bubble shows the
  words being written as the speaker talks; the closed utterance's final entry replaces that row
  (no duplicate), and an interim never lands in the dated store (or carries a mark). A restart
  drops stranded interims; the panel ends an interim caption with an ellipsis.
- **message ids** — every row carries a short id (`#k3f9x2`)
  derived from the utterance's own identity (`startedAt|sourceId`) by
  `TranscriptFeed.messageId` — the same key the live ring upserts under, so an interim and its
  final share it and every reader computes it with no store: the panel draws it beside the
  speaker label, `skysuit --transcript` prints it, and the wire `ledger` adds `id` to each
  entry (a client can name a row the way the wearer does: *"message k3f9x2"*).
- **the voiceprint — who is speaking** — the system knows when the wearer is the one speaking, and
  every voice that is not the wearer's is marked on screen as such so it is not instantly acted
  upon. `skysuit/packages/audio/src/voiceprint.ts`: the listener grades every microphone
  utterance against the enrolled wearer voiceprint (`<data>/voiceprint/profile.json`, built with
  `yarn voiceprint enroll <audio files…>` from 16 kHz mono audio; the wearer's model is one
  diagonal Gaussian over the voiced frames' MFCCs c1…c19). The score is the log-likelihood ratio
  of the wearer's model against the universal background model (`VOICEPRINT_UBM`);
  `score >= threshold` (measured 0.07: 100 of the wearer's own recorded voice notes, 0 of 39
  other voices; four live mic lines scored 0.09–0.23) → `speaker: "<name>"` and the matched frames are folded back into the model
  (alpha 0.05) so a changed voice keeps matching; below it → `speaker: "not <name>"` and the row is
  never marked will-act and an agent's request watcher never routes it. The verdict rides the entry
  as `voiceprint: {score, match}`; the panel already draws `entry.speaker` as the row's label.
- **the live caption moves into the history** — `TranscriptLayout`
  puts one `liveGap` (16 pt) between the live caption(s) and the closed history below
  (`rowOffsets`), and when an utterance closes its row travels from the live slot to its
  history slot over `TranscriptView.moveMs` (280 ms) with its ink settled — the words were
  already typed in the live card, so a closed row is never re-typed (typewriter/morph alike).
- **the loudspeaker replay icon** — every closed chat row carries a clickable loudspeaker that
  repeats what was said: a
  small speaker at its top-right (`TranscriptLayout.replayIconRect` / `replayHitRect`; the
  `WILL ACT` / `LIVE` tag ends at `tagRightEdge`, left of it). The transcript panel stays
  click-through, so each speaker is its own tiny nonactivating `ReplayButtonPanel`
  (`TranscriptPanel.syncReplayButtons`) one level above the transcript; a click calls
  `AppController.replayEntry(entry)` — the row's line is spoken again via `SuitVoice.speak`:
  the agent's own rows in its voice (its avatar reacts), the room's rows in the active
  skin's voice. One replay at a time (a new click stops the previous voice); no new chat row.
- **the original message card** — when the agent replies on screen, voiced or otherwise, the
  message (or list of messages) that caused the reply is shown to its left at the same height:
  beside each agent reply row, at the
  same height on its LEFT, a card (`TranscriptLayout.contextCardRect`, column `contextWidth`
  = 300 + `contextGap`) shows the wearer message(s) that CAUSED the reply. `TranscriptFeed.askedMessages`
  resolves each `askAt` / `askAts` instant (`wire say --ask <ISO>` — repeatable) to the ask row
  whose `endedAt` or `at` equals it (`TranscriptFeed.isAskRow` = a non-echo, non-interim
  `microphone` OR `device` row — an iPhone ask is a `device` row whose `at` is the instant stamped;
  pooling mic rows only made every phone reply fall back to the last Mac-mic line), else the
  newest ask row that ended before the reply; the live ring only keeps its bounded 48 rows, so the lookup also reads the local-day
  transcript files (`TranscriptFeed.history` = today + yesterday, `localDay`). The chat column stays 420
  wide under the lens; the panel widens LEFT (`leftContextOffset`) only while a reply on
  screen carries a card.
- **related messages** — when the agent realizes that a new message is related to an earlier
  message on screen, it marks a connection between the two: `wire relate --from <id|ISO>
  --to <id|ISO>` (`RelationStore`, `<data>/transcript/relations.json`, own file like
  `reactions.json`) marks a connection between a message and an earlier one (`from` = the
  newer message). The panel draws an accent line down the left margin with a dot at each end
  between the two rows, and a `↪ #<id>` pill beside the newer row's own id; a fresh relation
  keeps BOTH rows on screen for `TranscriptLayout.relationGrace` (12 s) after it lands (their
  own 10 s lifetime has usually run out by the time the agent realizes the link).

## THE DRAWING LAYER (`skysuit/packages/overlay` → the Mac app's panel)

The agent draws in real time on screen — momentary, persistent, or tracking an element — including
freehand ink; annotations may be interactive in either direction per use case.

- **lifetimes** — `@skysuit/contracts` `AnnotationLifetime` (`momentary` | `persistent` |
  `tracking`) plus `ttlMs` and `anchor` (`AnnotationAnchor`: an AX node's role + title, or a
  fixed rect/point). Absent `lifetime` = `persistent`. `skysuit/packages/overlay/src/lifetime.ts`:
  `expiresAt`/`isExpired`/`pruneExpired` (momentary fades after `ttlMs`, default 4000 ms),
  `followAnchor` (rect/component fit the anchor; circle/path/arrow translate by the anchor's
  centre delta), `findAnchorRect` (walk an `AxNode` tree for role + title), and
  `resolveAnnotations` (prune + follow in one call).
- **feed** — `DrawingLayer` (`skysuit/packages/overlay/src/feed.ts`): the live annotations + the current
  anchor rectangles in ONE JSON file, `<data>/drawings/annotations.json`
  (`{ at, annotations, anchors }`), rewritten atomically on every change. `add` · `remove` ·
  `setAnchor(id, rect)` · `prune` · `snapshot` · `readFeed`. `anchors` is keyed by annotation id
  so a tracked element moves by updating one entry.
- **panel** — `skysuit/apps/skysuit-mac` (`Panels/DrawingLayer.swift`): a transparent, click-through `NSPanel`
  **above the menu bar** (`mainMenu + 1`) painting all five kinds (`rect`, `circle`, `path`,
  `arrow`, `component`) + a label, the Swift mirror of the annotation/feed shapes, and the same
  lifetime rules (`DrawingLayerModel`: `expiresAt`/`isExpired`/`prune`/`follow`/`hitTest`/
  `topmost`). `DrawingLayerController` watches `<data>/drawings/` with FSEvents and a 4 Hz clock
  drops expired momentary annotations (`drawing: N live annotation(s) — …` in the log).
- **interactions** — the panel is click-through (`ignoresMouseEvents = true`) by default:
  every annotation behaves as `pass-through`. The menu item **Draw freehand (interactive)** (⌘D)
  turns the panel interactive: a drag draws a momentary freehand `path` annotation, a click on a
  `callback` annotation logs `drawing: callback <id>` and calls the handler, and a click on a `ui`
  annotation opens the UI drawer (`DrawingUIDrawer`) beside it. `skysuit --drawing` prints the
  feed (`[lifetime] kind id — interaction — label`).
- **limit** — no accessibility-tree reader yet: a `tracking` annotation follows the
  `anchors[id]` rect the feed carries (the producer updates it via `setAnchor`), not a live AX
  node. Click-through is the whole panel (one toggle), not per-region.

## THE DEBUG VIEW (`skysuit/packages/agent` journal → the Mac app's debug panel)

A debug view shows the agent's ticks and turns for review and debugging.

- **the source** — the journal `AgentHarness` → `AgentState` already writes for every step:
  `<root>/<data>/session.jsonl` (the directory of `config.memory.file`, the same rule
  `skysuit/packages/host` uses): `wake` → `utterance` → `assemble` → `model` → `tool`/`draw`/`handoff` →
  … → `settle`, each record dated (`at`). A `wake` with no utterance is a **tick** (the clock woke
  it); with an utterance it is a **turn**. No new writer: the debug view reads the journal the
  agent already keeps.
- **the reading** (`skysuit/apps/skysuit-mac/.../App/Debug.swift`) — the Swift mirror: `DebugJournal.parse`
  groups the records into `DebugWake`s (steps, model/tool/error/draw counts, reply, `sinceLastMs`,
  elapsed from `wake.at` → `settle.at`); a malformed line is counted (`badLines`) and skipped, never
  a crash. `DebugController` watches the state dir with FSEvents (one clock, no polling) and emits
  the newest reading; `DebugText` is the one renderer — `#<n> <clock> TURN "…"` / `TICK (quiet)`,
  one line per step, a settle summary (`turn #3 · 3 model · 2 tool · 0 error(s) · 2 draw · 8.0s`).
- **the panel** (`Panels/DebugPanel.swift`) — a floating `NSPanel` on the right side of the screen
  (menu: **Show debug view** / **Hide debug view**), a read-only monospaced text view in the skin's
  ink/surface colours, repainted on every journal change (the newest 5 wakes).
- **the probe** — `skysuit --debug [--last N] [--json]` prints the same `DebugText` reading (or the
  reading as JSON) from the journal under `SKYSUIT_ROOT` — the shell-drivable witness.
- **limit** — the app does not run the agent in-process yet:
  the journal the panel reads is the one `yarn turn` (the host CLI) writes today, so an empty panel
  means no turn has run under this root yet.

## THE SUIT'S OWN UI — thinking, STOP, hotkey, safety

The suit — the Mac app — shows what the agent is doing and can always be stopped: a different
animation plus an indicator while the agent is thinking, a STOP control, and a small button and a
hotkey to toggle mute.

- **status feed** — `StatusFeed` (`skysuit/packages/agent/src/status.ts`) writes ONE JSON file,
  `<data>/status.json`: `{ at, state, since, turn?, utterance?, tool?, note? }`, `state` =
  `thinking` · `acting` · `paused` · `stopped` · `idle`. The harness writes `thinking` at wake,
  `acting` before each tool call, `paused` during the risky-action pause, `stopped` when STOP
  interrupted, `idle` at settle. Atomic (tmp → rename).
- **bubble + skin** — `AgentStatusController` (`skysuit/apps/skysuit-mac/.../Agent/AgentStatus.swift`) watches
  the data dir with FSEvents and `BubblePresentation.state` maps the feed onto the skin's face:
  `thinking` paints the turning arc, `acting` the acting reticle, `paused` the pause.
  `skysuit --status` prints the feed; `--glyph --state thinking` renders the arc.
- **STOP (Escape twice)** — an always-on stop: `StopController` installs a global + local key
  monitor; two Escape presses within 1.5 s (`EscapeStopDetector`) write `<data>/stop.json`
  `{ at: <epoch ms>, by }`. The menu item `STOP (Escape twice)` and `skysuit --stop` do the
  same. `StopSignal` (`skysuit/packages/agent/src/stop.ts`) is what the harness reads:
  `requestedSince(wakeStartMs)` between steps and inside the pause. A signal older than the current
  wake is stale and ignored. `skysuit --stop` is the CLI witness. Limit: a GLOBAL key
  monitor needs Accessibility (`AXIsProcessTrusted()`); the log says whether it is granted, and the
  button / menu item / CLI always work.
- **mute hotkey** — `GlobalHotKey` (`App/HotKey.swift`) registers **⌥⌘M** with Carbon
  `RegisterEventHotKey` (no Accessibility grant needed) to toggle mute; the menu item keeps ⌘M.
- **clean view hotkey (⌥⌘H)** — `GlobalHotKey` also registers **⌥⌘H** (`Chord.cleanToggle`,
  its own Carbon hot-key id, so the two chords never cross-fire): it hides EVERY panel (chat,
  timings HUD, agent view, webcam — `WebcamGate` off, drawing layer, debug view, overlay) and
  leaves only the avatar(s) + the working-on box; pressing again restores what was on
  (`CleanSavedState`, remembered in `AppController.setCleanMode`). The wire's `clean {enabled}`
  method (and `skysuit --wire clean '{"enabled":true}'`) does the same — so the interface never
  blocks the view: everything hides except the avatar and what the agent is doing now.
- **avatar toggle (⌥⌘A) and full DISABLE mode (⌥⌘X)** — two more `GlobalHotKey` chords
  (`Chord.avatarToggle`, `Chord.disableToggle`, distinct Carbon ids): **⌥⌘A** shows/hides the
  avatar cluster (the lens, the guest agent's small avatar and the working-on box under it); **⌥⌘X**
  turns ALL of skysuit off — every panel, the avatar and listening (muted, camera released) —
  and a second press restores what was on (`DisableSavedState`). The wire carries `avatar
  {visible}` and `disable {enabled}`, and `state` names `avatar` + `disabled`.
- **hotkey list on hover** — `HotkeyListPanel` (`Panels/HotkeyListPanel.swift`): a bottom-centre
  read-out (the "subtitles area", `HotkeyListLayout.bottomInset` above the visible frame's
  bottom edge) drawn while the pointer hovers the avatar — `AvatarHover.contains` is the round
  lens or the small agent avatar beside it, polled on the 24 Hz tick; its rows come from the
  current `HotkeyBinding`s so the list can never name a chord nobody registered. `ignoresMouseEvents`
  while merely hovered (a read-out), never a click target.
- **shift-hold + editable shortcuts** — the list is readable, stays open while Shift is held, and
  each shortcut is editable. So: the strip is bigger (18 pt keycap-pill chords, 15 pt
  labels, a 12 pt hint line at the bottom: `hold ⇧ shift to keep this open · click a shortcut to
  change it`); `HotkeyListHover.shouldShow` keeps it up while Shift is held after the pointer
  leaves the avatar (and while recording); holding Shift also flips the panel interactive
  (`ignoresMouseEvents = false`) — clicking an action row begins recording (`HotkeyListWindow`
  becomes key, `keyDown` parses the chord via `HotkeyChordParser`), a successful chord is saved
  to `<data>/hotkeys.json` (`HotkeyBindings`, `App/HotkeyBindings.swift`) and re-registered
  (`GlobalHotKey` with the same
  Carbon id per action), the menu titles and the strip's rows follow it. `esc` cancels; a chord
  that conflicts with another action or is refused by the system is reported on the hint line.
  The wire's `hotkeys` method reads the labels, sets one (`{action,keyCode,modifiers}` Carbon
  mask) and `{reset:true}` restores the defaults.
- **working-on box** — `WorkingChipPanel` (`Avatar/WorkingChipPanel.swift`) draws a small rounded box
  centred under the lens: the newest `working.items[].short` from `<data>/timings.json` (the
  2–3 word label the agent's timings writer derives from the run's ask / doing),
  falling back to the text's first content words; nothing in flight ⇒ the box hides. Its band
  (`WorkingChipLayout.reservedHeight`) is added to `TranscriptLayout.topOffset` so chat rows
  start under it — a small box below the avatar that says in two or three words what the agent
  is working on.
- **safety posture** — a tool marked `risky: true` (the `act` tools: `pointer.click`, `pointer.drag`,
  `keyboard.key`, `keyboard.typeText`) is preceded by a pause of `config.safety.pauseBeforeRiskyMs`
  (default 3 000 ms) in `AgentHarness`, checked against the STOP signal every 100 ms: STOP during
  the pause skips the action (tool result `{ skipped: "stopped before the action ran" }`). `0` turns
  it off. Limit: the pause is a timed window — there is no per-action approval prompt yet.
- **local action log** — `AgentState.appendAction` writes `<data>/actions.jsonl` (one dated line
  per action): `action` (tool · family · risky · ok/error · ms), `pause` (tool, ms), `skip` (tool,
  reason), `stop` (source). It is local only — nothing is uploaded.

## APPROVAL CARDS + THE SHELL SWITCH 

A `claude` (or `codex`) driver raises an **approval card** (`DriverState.approvals[]`) for any
call its allowlist does not cover — every shell / python command, since the read-only allowlist
is only Read / Glob / Grep. Scheme:

- **host → app** — `host.approvals()` / `host.approve(id, accept, always)` (`skysuit/packages/host/src/host.ts`)
expose the live provider-CLI driver's pending cards. `hostd` mirrors them to
  `<data>/approvals.json` (`{ at, approvals: [...] }`) every poll — also WHILE a turn is waiting on
  the card — and writes `approvals: []` when they clear or on stop.
- **app → host** — `CommandApprovalController` (`skysuit/apps/skysuit-mac/Sources/SkysuitApp/Agent/CommandApproval.swift`)
watches the data dir, draws one card at a time (the command as the heading) and writes
  `<data>/approval-answer.json` `{ id, accept, at }`; `hostd` consumes the file, calls
  `host.approve(id, accept, always)` and removes it. An unanswered card is denied after 5 minutes.
- **the three choices** — **Allow once** (`accept: true`) runs that call only; **Allow always**
  (`accept: true`) also switches the ACTIVE agent's shell switch on (`<data>/agents.json` → that
  record's `shellAccess: true`) — the card carries a note under the button saying it covers every
  command from then on, permanently. **Deny** refuses and tells the agent.
- **the switch** — `agentShellAccess()` in `host.ts` reads `<data>/agents.json`; when on, the
  claude driver is built with `permissionMode: "bypassPermissions"` + `allowDanger: true` (a
  rebuilt driver on the next turn), and any card raised by the already-spawned CLI child is
  auto-approved for the rest of the live turn. Settings → Agents shows the switch ("Shell
  commands allowed — no approval cards") and can turn it back off.

## VARIABLES — what changes per install, per user (`skysuit/packages/config`)

`SkysuitConfig` (`skysuit/packages/contracts/src/config.ts`): `model` · `identity` (name, persona, skin) ·
`tools.enabled` (families) · `driver.adapter` · `audio.inputs` + `diarization` · `directories` ·
`triggers` · `limits` · `memory` · `permissions`.

- `PRESETS`: **local** (OpenAI-compatible endpoint, no key) · **openrouter** · **gemini** ·
  **openai** (OpenAI chat-completions, `OPENAI_API_KEY`) · **anthropic** (Claude messages API,
  `ANTHROPIC_API_KEY`).
- `loadConfig()`: `skysuit.config.json` merges onto its `preset`; a missing file returns the
  local preset (zero-config first run).
- **Secrets are read from the environment, never the config** — `OPENROUTER_API_KEY`,
  `GEMINI_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`. The Mac app's Settings → API Keys
  pane can save them to an owner-only
  `<data>/api-keys.json` (0600); the host reads that file UNDER the environment (`withApiKeys`
  in `skysuit/packages/config/src/keys.ts` — an env var wins), then the ACTIVE agent's own
  custom key on top (`<data>/agent-keys.json`, `withAgentKey` in the same file).

## CONFIGURATIONS — the files, the presets, the repo

| item | here |
|---|---|
| one config file | `config/skysuit.config.example.json` → `config/skysuit.config.json` |
| presets (local / OpenRouter / Gemini / OpenAI / Anthropic) | `skysuit/packages/config` `PRESETS` |
| zero-config first run | `loadConfig()` with no file → local preset |
| plugin spots | `plugins/` + `docs/PLUGIN-SPOTS.md` |
| repo shape (turbo, clean modular) | yarn workspaces + turbo + strict TS + eslint |
| dynamic assets | `skysuit/packages/skins` (`SkinRegistry`, `mixSkins`, `watchDir`) + `skins/<id>/skin.json` read by the Mac app (`Skins/Skin.swift` / `Skins/SkinController.swift`) |
| user-created code | `skysuit/packages/user-code` — runtime store under `<data>/user-code`, trust bound to bytes, portable `skysuit.user-code/1` bundle (`docs/USER-CODE.md`) |

## SETTINGS / INTRO SCREEN

`skysuit/apps/skysuit-mac/Sources/SkysuitApp/Settings/SettingsPanel.swift` — the macOS-Settings-style window
(`SettingsWindowController`): a sidebar of nine panes (Welcome · API Keys · Model · Skins · Avatar ·
Permissions · Telemetry · Echo tests · About) with a detail pane. Opened from the menu-bar **Settings…**
and the Dock menu. The
**Welcome** pane is the intro: it opens once per data dir (`<data>/settings-intro-shown.json` — its
own marker, separate from `<data>/permissions-shown.json`; on a first launch it appears after the
permissions screen closes).

- **API Keys** (`ApiKeyRowView`, `ApiKeyStore`) — OpenRouter (`OPENROUTER_API_KEY`), Google
  Gemini (`GEMINI_API_KEY`), OpenAI (`OPENAI_API_KEY`) and Anthropic (`ANTHROPIC_API_KEY`) — the
  keys `skysuit/packages/models` reads. Stored in `<data>/api-keys.json`
  (0600, never in `skysuit.config.json`), shown masked as `sk-o…cdef`; an env var wins over the
  file (`withApiKeys` in `skysuit/packages/config/src/keys.ts`, used by `skysuit/packages/host/src/host.ts`). The
  codex/claude drivers use their own CLI accounts — no key here.
- **Model** (`SettingsConfigStore`) — provider popup (Local / OpenRouter / Gemini / OpenAI /
  Anthropic Claude), model name,
  base URL (Local only) — writes `preset` + `model.provider` / `model.model` into
  `config/skysuit.config.json` (or `~/.skysuit/config/skysuit.config.json`
  for a sealed bundle — `SkysuitPaths.configCandidates`), keeping every other config field.
- **Skins** (`Skins/SkinOptions.swift`) — pick the active skin from the installed pool
  (`SkinController.pool`, remembered in `<data>/skin-pick.json`), or open **Skin options…** — the
  active skin's own options and actions. `SkinOptions.actions(for:)` gives the connected-to-notch
  (`slot.width: "notch"`) skins **Reset avatar position**, which drops the dragged avatar anchor
  (`<data>/lens-panel.json`) and puts the panel back at the active slot's default origin
  (`MuteBubblePanel.resetAnchor()`; also reachable from the menu-bar Skin menu's **Skin options**
  submenu, below the skins list). An anchor saved near a notch skin's default place is not
  mistaken for a drag against the default-lens geometry (the moved notch tab stays centred).
- **Menu bar icon** (`Skins/SkinMenuBarIcon.swift`) — a two-way choice offered for every
  skin (`SkinOptions.choices`): the status item draws either the active skin's own glyph (`.skin`,
  the default — `MenuBarIcon.image(look:…)`) or the Skysuit app wings mark (`.wings` —
  `MenuBarIcon.wingsImage(root:)`, the template PNG `assets/brand/menubar-wings.png` rendered from
  `skysuit-icon.svg`, also copied into the bundle's `Resources/assets/brand/`). Stored in
  `<data>/menubar-icon.json` (`SkinMenuBarIconStore`: `{"icon":"skin"|"wings"}`, missing =
  `.skin`); settable from Settings › Skins › Skin options and the menu-bar Skin › Skin options
  submenu (checkmarks), and printed by `skysuit --settings` as `menuBarIcon`.
- **Avatar** (`Avatar/AvatarClicks.swift`) — what clicking the avatar does, one popup
  per gesture: Left click · ⌃ Click · ⌘ Click · ⇧ Click. Each maps to an `AvatarClickAction`
  (`toggleMute` · `toggleHud` · `typeMessage` · `openChat` · `openSettings` · `stopAgent` · `none`) stored in
  `<data>/avatar-clicks.json` (`AvatarClickBindings`, merged over the defaults: click = mute /
  unmute, ⌃ click = type a message, ⌘ click = open Chat, ⇧ click = nothing). The click's
  modifiers (`NSEvent.ModifierFlags`, ⌃ → ⌘ → ⇧ precedence) are routed by `MuteBubblePanel`
  (`onClickModifiers` / rightMouseDown for a control-click delivered as a secondary click) to
  `AppController.handleAvatarClick`. **Type a message** pops `AvatarTextPromptController` — a
  small one-field panel under the avatar's visible face (`Avatar/AvatarTextPrompt.swift`): Return sends
  the line via `ChatOutbox.appendUtterance` (the Chat window's own path to the agent); Esc closes.
- **Permissions** — live status of the four TCC grants + the existing permissions screen.
- **Echo tests** (`EchoTests.swift`, `EchoTestsPane.swift`) — three self-checks on a scrollable pane:
  (1) **Message the model** — a text field + Send runs a plain completion against the configured
  provider (Local/OpenRouter/OpenAI `POST <base>/chat/completions`, Gemini `models/<id>:generateContent`,
  Anthropic `POST /v1/messages`,
  key from env else `<data>/api-keys.json`) with **no tools** and shows the raw reply or the named
  failure (`EchoModelPing.call`/`parse`/`send`); (2) **Push-to-talk** — a hold button (`HoldButton`)
  starts its own `EchoTestAudio` mic tap on press, re-transcribes the buffered 16 kHz PCM with
  `audio.asr` (`EchoTranscriber`: `whisper-cli -m <model> -f <wav> -nt -np -l <lang>`, or a
  multipart `POST` to the configured `/v1/audio/transcriptions` endpoint) as you hold so the live
  transcript updates, and runs the final transcription on release; (3) **Open-mic echo** — the mic
  stays open, `EchoOpenMicGate` (speech opens above the MicLevelMath 0…1 threshold, 700 ms of
  silence closes, a <250 ms blip is dropped) segments each phrase, the words appear live, and the
  closed phrase's recorded WAV is played back through the speakers (`AVAudioPlayer`); audio captured
  while the echo plays is ignored so the mic never hears itself. `stopAll()` on pane switch / window
  close. The ASR config is read from the first existing config file's `audio.asr`, else the local
  endpoint default (:8001 / `mlx-whisper`).
- **About** — version/build, the config/data/keys paths, the docs link.
- **`skysuit --settings`** prints the saved state as JSON (provider/model, paths, each key
  `set`/`missing`/`environment`, the active skin + its `skinOptions`, the saved `avatarAnchor`) —
  never a key value.

## The suit ↔ agent seam and the app

- `skysuit/apps/skysuit-mac` is the Mac app: a menu-bar item and an in-process `NSPanel` overlay.
- The overlay view draws one example annotation carrying its `interaction` mode — a click on
  it prints a callback line; a click elsewhere is pass-through.
- The driver seam is `ScreenDriver` (`skysuit/packages/contracts/src/driver.ts`): `displays()`,
  `screenshot()`, optional pointer/keyboard/AX calls. `NullDriver` is the default and refuses every
  capability with a named remedy.
- The overlay contract (`skysuit/packages/contracts/src/overlay.ts`) holds the five annotation kinds —
  `rect`, `circle`, `path` (freehand), `arrow`, `component` (on-the-fly) — each with
  `interaction: "pass-through" | "callback" | "ui"` and a `createdAt`.

## SKINS IN THE APP (swap and mix in realtime)

The Mac app paints a skin, not hard-coded colours:

- **`Skins/Skin.swift`** — the Swift mirror of the skin schema (`skysuit/packages/contracts/src/skin.ts`):
  `SkinManifest` (id · name · version · palette · states · actions · behaviours), `Skins.loadDir`
  (`<dir>/<id>/skin.json`), `Skins.mix` (same rule as `mixSkins`: later layers override palette
  keys, states by key with their look merged, actions/behaviours by id) and `SkinLook` (the
  resolved `NSColor`s: `#rrggbb`/`#rrggbbaa`; `states.<state>.look.ink` resolves `var:<key>`).
- **`Skins/SkinController.swift`** — reads `config/skysuit.config.json` (else the tracked example) for
  `identity.skin` — one id, or a mix list `b13+hal-9000` — loads the pool from
  `directories.skins` (`./skins`) with `skysuit/packages/skins/examples/` as the shipped fallback, and
  watches those dirs + `config/` with a debounced FSEvents stream: a saved `skin.json` or config
  re-resolves and repaints the bubble + overlay with **no rebuild**.
- **The Skin menu** — every installed id (hot swap), `Mix: <active> + <id>` items, `Unmix`, and
  `Reload config & skins` (⌘R).
- **Shipped examples** — `skins/hal-9000/skin.json` (a red eye on black) and
  `skins/b13/skin.json` (B13 — an old CRT monitor for a head, a girly-computerized voice;
  see THE B13 SKIN below), `skins/cylon/skin.json` (the Cylon visor — a red scanner bar),
  `skins/notch-pod/skin.json` (the connected-to-notch pod — a charcoal cap with a recessed visor
  and two cyan eye bars), `skins/notch-drop/skin.json` (the
  connected-to-notch agent — a compact tab at rest, a teardrop pod with a glass visor when
  awake), `skins/notch-wings/skin.json` (the connected-to-notch sky-wings — a
  matte shield pod with two white-cyan almond eyes and a camera lens, flanked by two swept
  mirror-chrome wing blades to needle tips), `skins/te-lcd/skin.json`
  (the Teenage-Engineering dot-matrix LCD device — a wide-short matte off-white pocket-radio
  shell with a round-dot amber LED matrix, grille, mic slit and orange key),
  `skins/te-paper/skin.json` (the TE ePaper device — the same wide-short shell in matte putty
  with a paper-white 1-bit screen of crisp ink pixels, top-edge roller, orange key and pinhole
  grille), `skins/wheatley/skin.json` (the floating sphere — a white shell with one bright blue
  eye and a chrome bail, spinning about its vertical axis and bobbing up and down).
- **The shell probe** — `skysuit --skins` lists the pool + the active skin; `skysuit --skin
  [mix]` prints the resolved manifest (e.g. `--skin b13+hal-9000`).
- **THE AVATAR SLOT PER SKIN** (`SkinManifest.slot`) — a skin may size its own
  avatar slot — the square its face is drawn in at the top-centre of the screen
  (`MuteBubblePanel.lensFrame`): `"slot": { "width": 220 }` (points) or
  `"slot": { "width": "notch" }` (the screen's full notch width). A skin with no `slot` keeps
  the default half-notch lens. A skin's own slot hangs from the notch's underside
  (`MuteBubblePanel.notchBottom`), centred under the notch; a skin swap resizes the panel in
  place (`MuteBubblePanel.setSlotWidth`, a dragged avatar keeping its slot's top-centre) and the
  transcript's top offset follows the live slot width (`MuteBubblePanel.currentSlotWidth`). The
  connected-to-notch skins (`notch-pod` · `notch-drop` · `notch-wings`) and the TE devices
  (`te-lcd` · `te-paper`) declare `"slot": { "width": "notch" }`; `skysuit --lens` prints the
  active slot beside the lens/notch.
- **THE NOTCH FIT** (`Avatar/NotchGeometry.swift` + `SkinGlyph.drawNotchCover`) — the notch skins
  fit right under the notch, pitch black, covering the notch's rounded corners. The
  connected-to-notch skins use the `"notch"` slot, so the face square's top edge
  is the notch's underside and its width the full notch width (2 r). `SkinGlyph.draw(..., notch:)`
  fills the notch's own rectangle — square-cornered, so the hardware notch's rounded lower
  corners are covered — plus a short collar down to the face's top edge, in pitch black
  (`SkinGlyph.pitchBlack`), drawn before the body and re-filled over the notch after it (a glow
  never lights the notch's black). The notch families' bodies are pitch black and their top edges
  span the notch width (`notch-drop` compact tab 2 r wide, square top corners, bottom corners
  rounded; `notch-pod` top edge ± r; `notch-wings` blades ± r, flush at the notch bottom). The
  notch rect comes from `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea` + `frame.maxY`
  (`NotchGeometry.about(screen:panelFrame:)`), nil on a display without a notch.
- **THE VERSION LABEL** (`Panels/VersionLabelPanel.swift`) — the version string sits in the top
  left under the Apple icon: `v0.2.0 · 229` (`BuildInfo.short()`) drawn top-left under the
  menu bar's Apple icon (`visibleFrame.minX + 14`, `visibleFrame.maxY − 6`) in its own borderless
  click-through `.floating` panel, fixed neutral gray (white 0.78 @ 0.95) + slight drop shadow —
  the same place as the iOS app's top-left label; hidden in the clean view and the disable mode.
- **THE FACE** (`Skins/SkinGlyph.swift`, one `Skins/<Skin>/SkinGlyph+<Skin>.swift` per face family)
  — a skin is *actually visual*: the lens (the top-centre bubble)
  and the menu-bar item draw the skin's own face, not a tinted dot. Family comes from the skin's
  behaviours: `lens-glow` → HAL 9000's ring lens with the radial red glow in the middle, `ring-dot`
  → a thin ring + centre dot, `reticle` → the default's blue ring with four ticks,
  `crt-face` → B13's old CRT monitor head, `cylon-eye` → the Battlestar Galactica Cylon
  (a dark helmet visor with one red scanner bar sweeping across it,
  `skins/cylon`), `notch-pod` → the connected-to-notch pod (a charcoal cap flush with the notch
  above, chamfered shoulders, a recessed pill visor with two inward-canted cyan eye bars and a
  cyan chin rim light, `skins/notch-pod`), `notch-face` → the
  connected-to-notch agent (compact tab at rest; teardrop pod with an inset glass visor, two
  vertical capsule eyes and a curved glowing mouth when awake,
  `skins/notch-drop`), `notch-wings` → the connected-to-notch sky-wings face (a matte shield
  pod from the notch with two white-cyan almond eyes + camera lens, flanked by two swept
  mirror-chrome wing blades to needle tips, a hairline cyan under-edge,
  `skins/notch-wings`), `te-lcd` → the Teenage-Engineering dot-matrix LCD device (a wide-short
  matte off-white pocket-radio shell — `teBody` 2.7:1 — with a dark round-dot LED matrix in
  glowing amber: two dot-eye diamonds idle, a waveform listening, a dotted spinner ring
  thinking, a bracket reticle acting; speaker grille, mic slit and orange key on the right
  strip, `skins/te-lcd`), `te-paper` → the TE ePaper device (the same
  wide-short shell in matte putty, a paper-white 1-bit screen with sharp un-antialiased ink
  pixels and no glow: pixel eyes with eyebrows, waveform bars, a twelve-dot spinner ring, a
  bracket/crosshair reticle; dual bezel, top-edge roller, orange key and pinhole grille,
  `skins/te-paper`), `wheatley-orb` → the floating sphere (a white shell with one bright blue
  eye and a chrome bail — `drawWheatley`: the shell spins about its vertical axis, the eye rides
  the front longitude and turns away behind the shell, the meridian seams sweep and the bail
  swings with it, the whole body bobs up and down; lid half-closed idle, open wide listening
  with a speech-dilating pupil, glancing + spinner arc thinking, squint + focus reticle acting,
  `skins/wheatley`); a skin
  with none draws its state `bar` token directly (`pill` · `wave` · `dots` · `box` · `spinner` ·
  `dot`). The state's `bar` token is the motion: `wave` draws the audio-level bars, `pulse`/`spin`/
  `spinner` turn the ring, `reticle` adds ticks. Every face takes `state` (idle · listening ·
  thinking · acting), `level` 0…1, `phase` 0…1 and `focus` 0…1 (far ↔ near, the lens family only)
  — the ring swells and wobbles and the centre glow flickers with the level.
- **THE AUDIO LEVEL** (`Audio/AudioLevel.swift`) — two sources, one number: `LevelController` watches
  the audio stack's level feed (`<data>/audio/level.json`, written by `skysuit/packages/audio/src/level.ts`,
  `LiveLevel`, which `RoomListener` publishes per metered frame) with the same FSEvents clock the
  transcript panel uses, and the capture backend's own microphone tap meters RMS while the app is
  unmuted (`MicCapture.onLevel` → `MicLevelMath`, `MuteState`). A stale feed (>1.5 s) reads as
  silence. One AVAudioEngine on the microphone: a second meter engine (`MicLevelMeter`) read
  nothing once voice processing was enabled on the capture engine (the HAL ring went
  constant). The app runs a 24 fps phase clock while the bubble is up (the flicker/pulse/spin).
- **The glyph probe** — `skysuit --glyph [mix] [--state …] [--level 0..1] [--phase 0..1]
  [--focus 0..1] [--size N] [--out file.png]` renders one face to a PNG and prints its pixel
  probes (the proof needs numbers, not a claim).

## THE LENS — the suit's face

The face is a lens at the top centre under the notch — no pill, surface or label. The lens family
changes its specular and focus ring with the focus input.

- **The panel** — `MuteBubblePanel` (`Avatar/MuteBubblePanel.swift`) is the lens: no
  surface, no border, no label text.
  `lensDiameter(for:)` = `notchWidth(for:) * 0.5`, where `notchWidth` is `screen.frame.width −
  auxiliaryTopLeftArea.width − auxiliaryTopRightArea.width` (220 pt on a typical notched MacBook →
  110 pt lens; no notch → 88 pt). `MuteBubblePanel.size` = the lens **plus `lensPadding` (50 pt) of
  transparent padding on every side** (the HAL 9000 outer ring is drawn at
  0.90–0.97 r and was clipped at the panel edge — the view draws the face in `bounds` inset by
  `lensPadding`, and the padding is not a click target). It sits at the top centre under the notch
  (`MuteBubblePanel.origin(for:)`); the padded panel's top is capped at the screen's top edge
  (`LensPanel.constrainFrameRect` lets it into the menu-bar band; on a notched MacBook the lens starts
  `lensTopInset` = 11 pt below the visible frame top and the transcript starts under the lens via
  `TranscriptLayout.topOffset`). The **lens itself is the mute click target** (`MuteBubbleView.hitTest`:
  the round lens of radius `lensDiameter / 2` takes the click, padding and corners pass through).
  The agent state still paints the face (`BubblePresentation.state`).
- **The specular** — the lens family (`SkinGlyph.drawLens`) draws a dark glass disc with a soft top
  light and a bright upper-left bevel, the outer ring (swells with the level; while the agent speaks it
  is a pronounced multi-lobe WAVEFORM around its circle — 9/15/23 lobes, amplitude 0.20 r of the lens, the
  harmonic mix morphing with the animation clock and the crests
  travelling at their own slow per-harmonic rates — no crest-lock, no rigid spin), the centre
  glow + core, a high-resolution specular (a tight white catch-light + a soft elliptical
  highlight), a faint accent bounce at the lower-right edge, and the focus ring / front element.
- **Focus — the one input** — `SkinGlyph.draw(..., focus:)` (0 = far … 1 = near, default 0.5):
  the front element and focus ring travel along the optical axis (radius grows toward the rim as
  it comes near) and the specular **tightens** as the lens focuses (softer/broader at 0, tight +
  brighter at 1). It is visual only — nothing binds it — and the app reads it from
  `<data>/lens.json` (`{ "at": "<ISO>", "focus": 0.8 }`, `LensFocusController`
  (`Skins/Hal9000/LensFocus.swift`), FSEvents on the
  data dir, 10 ms debounce; absent/malformed = the default) so a later binder (e.g. camera depth)
  writes that one file. **The lens glides** (`LensEase` — a smoothing function instead of jumping
  between positions): the feed arrives in
  steps, so `LensFocusController.onChange` only sets the TARGET and the 24 Hz animation clock
  moves the shown focus toward it with a frame-rate independent exponential approach (τ 0.12 s) —
  glass, iris ring, pupil and flare ease, never jump; a settle writes `lens focus: eased to …` to
  the status log. `skysuit --lens` prints the lens the app draws; `--glyph … --focus 0..1`
  renders it.

## THE B13 SKIN — a CRT-monitor head with a voice

B13 is a robot character whose head is an old CRT monitor, with a girly-computerized voice.

- **`skins/b13/skin.json`** — the fourth drop-in skin (Skin menu → B13, hot swap, no rebuild):
  palette = beige monitor plastic (`casing` · `casing-light` · `casing-dark`), a phosphor-green
  screen (`screen`, `accent` #63ffaa, `ink-dim`), a pink power LED (`led` #ff6ad5); states idle ·
  listening · thinking · acting; the `crt-face` behaviour, a `transcript-ink` typewriter, and a
  `voice` block (below).
- **THE CRT FACE** (`SkinGlyph.drawCRT`, `Skins/B13/SkinGlyph+B13.swift`; family `.crt` when the
  skin has a `crt-face` behaviour) —
  an old CRT monitor for a head: a beige casing, a dark screen with scanlines (behaviour
  `scanlines`, default 4), a phosphor glow that grows with the audio level (`glow` param), two
  glowing eyes (they blink once per phase cycle), a smile when idle, the audio waveform as the
  mouth while listening, a turning arc while thinking and a flat line while acting; two pink
  cheek dots when the screen is lit; a pink power LED on the chin that brightens while
  listening/acting, and (at readable sizes) a three-slot speaker grille. `skysuit --glyph b13
  --state listening --level 0.8 --out b13.png` renders it; the menu bar draws the same face at
  18 pt (fine details drop below 24 pt).
- **THE SKIN'S VOICE** (`SkinManifest.voice` — `{ say, rate, pitch }`) — a skin is not only a
  look. b13 declares `{ “say”: “Samantha”, “rate”: 205, “pitch”: 50 }` (a girly, brisk, slightly
  pitch-lifted `say` voice). The host reads the active skin
  (`skysuit/packages/host/src/skin-voice.ts` `resolveSkinVoice` — `config.identity.skin`, one id or an
  `a+b` mix; an unknown id / no voice = no voice, never an error) and `voice.speak` runs `say -v
  Samantha -r 205 “[[pbas 50]] …”` (`sayArguments` in `skysuit/packages/host/src/impls.ts`: `-v`, `-r`
  and the `[[pbas N]]` pitch-base speech command). `mixSkins` / `Skins.mix` take the last layer
  that declares a voice (TS merges field by field; Swift takes the layer's voice).

## THE SUIT'S OWN VOICE — the app speaks

The suit itself has a robotic old-school voice: every launch (so every version update) it says
“System starting...”, with additional auditory indications.

- **`SuitVoice`** (`Audio/Voice.swift`) — the app itself speaks now, in the ACTIVE SKIN's voice
  (`SkinManifest.voice` → `say -v <say> -r <rate> "[[pbas N]] <text>"`, the same argv as the
  host's `sayArguments`; a skin with no voice is a plain `say text`). Read per call, so a
  hot-swapped skin is heard on the next sentence.
  - **wire `say`** speaks in the active skin's voice (B13's `Samantha · 205 · pitch 50`); the
    response carries `voice`.
  - **Chatterbox engine** — a skin whose `voice` block says `engine: "chatterbox"` (+ optional
    `url`, default `http://127.0.0.1:10301`) is spoken by a local Chatterbox TTS server instead of
    `say`: `curl` POSTs `{text}` to `<url>/tts`, `afplay` plays the returned WAV (one shell
    process, bounded 180 s — the render is ~8× real time on CPU, so a 3 s line takes ~24 s and
    the wire `say` returns at once while it runs). The log line reads `chatterbox POST http://127.0.0.1:10301/tts`.
  - **Bridge engine** — a skin whose `voice` block says `engine: "bridge"` (+ `url`, default
    `http://127.0.0.1:8991` — a local voice bridge; + `voice`, the
    bridge's voice id, default `en_US-ryan-high` — `/voices` lists them) is spoken by the local
    voice bridge instead of `say`: `curl` POSTs `{text, voice}` to `<url>/say`, `afplay` plays the
    returned WAV (one shell process, bounded 60 s). Piper renders a short line in ~0.5 s (Kokoro
    ~1.3 s). The log line
    reads `bridge POST http://127.0.0.1:8991/say voice en_US-ryan-high`.
  - **Piper engine (local)** — a skin whose `voice` block says `engine: "piper"` speaks through a
    locally installed Piper voice: `LocalPiper` reads `audio.tts` from `config/skysuit.config.json`
    (written by `skysuit audio install`; relative paths resolved against the repo root) and picks
    the skin's named voice (a Hebrew line needs a Hebrew voice, else it falls through), then
    `printf '%s\n' <text> | piper --model <onnx> [--config <json>] --output_file <wav>` → `afplay`
    (one shell process, bounded 60 s). No voice / no `piper` binary on disk → the existing routes
    (`say` / bridge) as before.
  - **launch — every launch, so every version update too**: the boot chime plays and then the
    suit says **“System starting...”** in the active skin's voice; the log line is
    `voice: startup — chime played · say -v Samantha -r 205 "[[pbas 50]] System starting..."`.
- **`SuitSound`** (`Audio/Sound.swift`) — additional auditory indications, synthesised in-process
  (16-bit mono 44.1 kHz WAV played through `NSSound`, no asset files): `startup` (C5-E5-G5
  chime) · `listening` / `muted` (rising/falling blip on the mic toggle) · `agentBusy` /
  `agentDone` (one blip as the agent enters/leaves thinking·acting — `AgentCue`, not on every
  status write inside the same state).
- **Tests** — `VoiceTests` (say-argv shape, the startup line, cue tone shapes, the WAV header
  + `NSSound` acceptance, the agent-cue edges).

## VERSION STRING + HOT RELOAD

The app says which build it is, and config/skins edits land with no rebuild.

- **`BuildInfo`** (`skysuit/apps/skysuit-mac/.../App/BuildInfo.swift`) — `version` + `build` from the bundle's
  `Info.plist` (written by `Scripts/build-app.sh` from `version.txt` / `build.txt`; the build number
  increments on every build) with `display()` (`0.0.1 (build 12)`) and `short()`
  (`v0.0.1 · 12`).
- **Where it shows** — the menu-bar menu opens with a disabled `Skysuit 0.0.1 (build 12)` item;
  the menu-bar tooltip carries it; About (`NSAlert`) shows version + build; the launch log prints
  `menu-bar item up — 0.0.1 (build 12)`; `skysuit --version` prints the same string.
- **Hot reload (no rebuild)** — `SkinController` watches `config/`, `skins/` and
  `skysuit/packages/skins/examples/` with FSEvents (debounced) and re-reads `config/skysuit.config.json`
  on every edit. A change of config VALUES fires `onConfigChange(before, after)`:
  `AppController.applyConfigChange` re-binds the data-dir watchers (transcript, drawing, debug,
  agent status, audio level) and rebuilds the capture controller's spool when `directories.data` /
  `memory.file` moved; an `identity.skin` edit re-skins as before. The Skin menu's
  `Reload config & skins` (⌘R) is the manual trigger.
- **The probe** — `skysuit --version` (version string) + `skysuit --skins` (pool + active).

## THE WIRE — the agent wears the suit

The suit hosts a small JSON protocol (a unix-domain socket + a thin `skysuit` CLI on top); the
built-in agent, a Claude Code adapter and any external agent all speak that same wire — one
interface, two transports, ONE SEAT.

- **The socket** — the Mac app's `WireServer` (`skysuit/apps/skysuit-mac/.../App/Wire.swift`) listens on
  `<root>/<directories.data>/wire.sock` (mode 0600), newline-delimited JSON: a request
  `{"id":"1","method":"say","params":{"text":"hi"}}` gets exactly one response line
  `{"id":"1","ok":true,"result":{…}}` (or `{"id":"1","ok":false,"error":"…"}`); a `watch` turns the
  connection into an event stream — one `{"event":{"type":"utterance","at":"…","entry":{…}}}` line
  per change in the transcript ring (context OUT).
- **ONE SEAT** — `hello {"name":"my-agent"}` takes it; a different name is refused by name
  (`seat taken: my-agent`) until the holder says `bye`. The seat is a LATCH, not a
  connection: the thin CLI is one-shot, so a dropped connection does not free the seat it holds.
  `state` names the holder. Switching = bye + hello; the transcript ledger keeps everything.
- **Methods (v0)** — `state` · `hello` · `bye` · `ledger` (the `<data>/transcript/live.json` ring,
  `since`/`limit`) · `say` (macOS `say`, bounded 30 s) · `relate` (a connection between a
  message and an earlier one it relates to — `{from, to}`) · `draw` (appends an annotation to
  `<data>/drawings/annotations.json`, the feed the painting layer reads) · `observe` (`displays` ·
  `screenshot` · `ax`, through `plugins/screen-mac`'s helper — a TCC refusal is named, never a
  silent empty) · `mark-handled` (the agent's dated mark on an utterance: `{act, by, reason, at}`,
  never a rewrite of the words) · `watch` · `ping`.
- **`say` queues and can be TEXT ONLY** — a spoken `say`
  never replaces the line playing: requests line up (`queued: N`) and play ONE at a time, and the
  next is HELD while the wearer's mic caption is open (`live.json` interim microphone entry; an
  interim that echoes our own spoken line is skipped — `WireServer.interimIsEcho`, matching
  `<data>/transcript/spoken.jsonl`). `say {"text": "…", "speak": false}` (CLI `--text-only`) pulls
  a row up in the chat history WITHOUT speaking it: closed at once, `textOnly: true` on the
  entry, never in the voice queue; the panel draws it with a faint accent wash, a dashed outline
  and a `TEXT` tag (`--transcript` prints `[TXT]`).
- **The thin CLI on top** — `yarn wire <verb> …` (`skysuit/packages/wire/src/cli.ts`, the client
  `WireClient` in `@skysuit/wire`), and `skysuit --wire <method> [json]` on the app binary:
  `yarn wire state | hello --name <n> | ledger [--since] [--limit] | say "<text>" | draw '<json>' |
  observe --kind … | mark --at … --source … | watch [--once] | bye | call <method> '<params>'`.
- **Same level by construction** — every action the built-in path has (`observe` · `draw` · `say` ·
  `mark-handled` · `ledger`) is a message on this one wire, an external client has no private door.
- **Proof** — an end-to-end check drives the `yarn wire` CLI + the app's `--wire` probe against a
  live Skysuit.app. Swift `WireTests` 5/5, TS `skysuit/packages/wire` 5/5.

## USER-CREATED CODE — store, transport, trust

Store and transport "user created" code associated with skysuit: the user or the agent can define
additional (on-the-fly-created) components. The shipped half stays
`plugins/` / `skins/`; the runtime half is `@skysuit/user-code` (`docs/USER-CODE.md`).

- **Store** — `<root>/<directories.data>/user-code/<id>/code.json` + the item's files (plain JS/TS
  text or a component spec). The manifest is the plugin.json idea + provenance (`author`,
  `createdAt`, `updatedAt`) and a content `sha256` (sha256 over sorted path+bytes, recomputed on
  read). Kinds: `component` + the four plugin spots `tool · model · driver · skin`.
- **Trust is bound to the bytes, not the name** — every arriving item is untrusted;
  `trust(id)` records the current sha256 into `trust.json`; any edit makes it `changed`;
  `requireTrusted(id)` is the ONE gate a loader calls (it names `yarn code trust <id>` when it
  refuses). Trust never travels.
- **Transport** — ONE portable bundle file, `skysuit.user-code/1` (manifest + files per item):
  `makeBundle` / `yarn code export <file>` writes it, `importBundle` / `yarn code import <file>`
  recomputes each item's sha and refuses a tampered item by name, landing the rest untrusted.
- **CLI** — `yarn code list | show <id> | add <dir> | trust <id> | distrust <id> | remove <id> |
  export <file> [id…] | import <file>`.
- **Proof** — an end-to-end check through the CLI; TS tests
  `skysuit/packages/user-code/src/user-code.test.ts` 9/9.
- **Open** — no caller calls the gate yet (the plugin registries and the app's skin loader read
  `plugins/`/`skins/`); no wire `code.*` action; no trust UI; files are text only.

## THE GUEST AGENT — experimental — a second agent beside the lens

*Experimental: how several agents share one suit is still being designed.*

The suit can carry a **guest agent** — a second agent that uses the suit the way you do, with
its own skin. Its identity is configuration, not a literal: `identity.name` (default
`Skysuit`) and `identity.agentSkin` (default `default`) in the config;
`identity.pronunciations` holds word-boundary pronunciation aliases
(`[{ "written": "…", "spoken": "…" }]`, default `[]`). When the guest agent is enabled — on
b13 or any other skin — its avatar is shown as a smaller avatar to the top-right of the main
avatar; it responds in chat in its own name and speaks out loud in its own voice, and while
it speaks its avatar reacts visually to show that it is the one speaking.

- **The guest agent's skin** — the guest agent wears the skin named by `identity.agentSkin`,
  loaded from the same pool as the main skin (`~/.skysuit/skins/` first-class, the shipped pool
  beside it). A skin's `voice` block gives the guest agent's voice (engine `say` with the plain
  macOS system voice unless the skin names one; `bridge`/`chatterbox` engines work as for the
  main skin); a skin with no `voice` speaks in the suit's active voice. The spark family is `spark-face`
  (`Skins/Spark/SkinGlyph+Spark.swift`): a four-point spark turning inside a thin ring, on a
  deep indigo surface.
- **The toggle** — `<data>/agent-pick.json` `{"enabled": bool, "agent": "<id>"}` (absent = on),
  flipped from the menu (`<name> agent` ✓) or `skysuit --agent on|off` (the running app watches
  the file); the wire's `agent {enabled}` method reads/sets the same state, and `state` carries
  `agent: {enabled, id, name, speaking}`.
- **Enabled** — (1) the small avatar (`AgentAvatarPanel`, `Agent/AgentPresence.swift`, 42 % of
  the lens — the 110 pt lens gets a 47 pt badge) sits at the top-right of the main avatar,
  drawn with the guest agent's skin look — on b13 or any other skin; while it speaks it pulses an
  accent halo and runs its listening face (`AgentAvatarView`); (2) the wire's `say` is the
  guest agent's mouth: its own voice, plus a chat row in its own name — `<data>/transcript/agent.json`
  (`sourceKind: "agent"`, `speaker: "<identity.name>"`), merged into the transcript panel with
  the listener's `live.json` ring (`AgentChatFeed.merged`); the panel draws its name in the
  accent, with no ♪ audio-source marker; the row's `endedAt` is stamped when the `say` process
  exits, so its on-screen lifetime runs from the end of the words.
- **Disabled** — the avatar hides; the wire's `say` is the suit speaking as before (the active
  skin's voice) with no guest-agent row.
- **Proof** — an end-to-end check against a live build, Swift `AgentPresenceTests` 8/8, TS
  `skysuit/packages/skins` loader test.

## Open decisions

Agent process (in-process vs sidecar) · context budget · memory scope · safety posture · first
driver adapter · default persona/skin.
