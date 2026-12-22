<p align="center">
  <img src="assets/skysuit-demo.gif" alt="Skysuit — the three shipped skins (B13, HAL 9000, Cylon) switching live" width="880">
</p>

<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/skysuit-lockup-dark.svg">
    <img src="assets/brand/skysuit-lockup-light.svg" alt="Skysuit — icon and lowercase Federo 500 wordmark" width="360" height="95">
  </picture>
</h1>

<p align="center"><b>A suit for an agent.</b> An open-source macOS app that sees the screen and the room,<br>draws on top of the screen, and speaks.</p>

<p align="center">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/license-MIT-63ffaa"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/platform-macOS%2013%2B-111111">
  <img alt="Node 22.13+" src="https://img.shields.io/badge/node-22.13%2B-3c873a">
  <img alt="Experimental early build" src="https://img.shields.io/badge/status-experimental%20early%20build-ff6ad5">
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#use">Use</a> · <a href="#wire-an-agent">Wire an agent</a> · <a href="#skins">Skins</a> · <a href="#plugin-spots">Plugins</a> · <a href="#docs">Docs</a>
</p>

Skysuit is a macOS app that **sees the screen and the room, draws on top of the screen, and speaks** — a fully self-contained stack with plugin spots for drivers, models, skins and tools.

**A suit, not an agent.** Skysuit is what an agent *wears*: a face under the notch, live captions, a drawing layer over the whole screen, a room-aware ear, a voice, a clock, and a STOP. Today the suit is driven by an **external agent over its local wire** ([Wire an agent](#wire-an-agent)) or one turn at a time from the terminal (`yarn turn "…"`). The **built-in agent** (`skysuit/packages/agent` + `skysuit/packages/host`) is real code with tests and is **work in progress — not an active feature yet**: no agent process runs in the app.

> **Status: experimental early build.** The workspace, the contracts, the model providers, the skins and the Mac app are real code with tests. Limits are listed in [Known gaps](#known-gaps).

## What it does

| | |
|---|---|
| **Sees** — the screen and the room | `plugins/screen-mac` is a real `ScreenDriver`: ScreenCaptureKit frames, the frontmost app's accessibility tree, and CGEvent pointer/keyboard input. The microphone, the computer's own audio and media come from a multiparty audio contract (mic + system + media + diarizer). |
| **Draws** — on top of the screen | Rectangles, circles, freehand paths, arrows and live components in an overlay panel above the menu bar — click-through by default, interactive when an annotation asks for it. |
| **Speaks** — with a face and a voice | A skin-drawn face in a bubble under the notch, live captions that type themselves out, and the skin's own voice. The face reacts to the live audio level. |
| **Hears** — who is talking | A room listener turns the audio spool into a dated transcript, and a wearer voiceprint grades each microphone utterance so only the right voice addresses it. |
| **Knows time** — a clock at every wake | The clock is injected at every wake, every state entry is dated, the clock can wake the agent, and memory is capped and dated. |
| **Stops** — always interruptible | A STOP pill, Escape twice, a system-wide hotkey, a pause before risky actions, and a local action log. See and act refuse by name when no permission is granted. |

## Install

### Requirements

- **macOS 13+** with the Xcode Command Line Tools (`xcode-select --install`) — the Mac app is a SwiftPM package and a shell build script; no Xcode project.
- **Node 22.13+** and **Yarn 4** (`packageManager: yarn@4.18.1`).
- **A model** — the `local` preset talks to an OpenAI-compatible endpoint (e.g. Ollama at `http://127.0.0.1:11434/v1`) with no key; `openrouter` and `gemini` read `OPENROUTER_API_KEY` / `GEMINI_API_KEY` from the environment.

### Prebuilt app (DMG)

Step-by-step with a screenshot of every screen: **[docs/INSTALL.md](docs/INSTALL.md)** (zero → hero).

`Skysuit-<version>.dmg` is attached to each GitHub release — https://github.com/artzi-ai/skysuit/releases.
Open the DMG and drag `Skysuit.app` into the `Applications` folder (an Applications link sits beside
the app in the window). The app is self-contained: the config example, the skins and the skin
examples ship inside `Skysuit.app/Contents/Resources`, and your private home — config, skins,
plugins and runtime data — is `~/.skysuit` (use `SKYSUIT_ROOT` to point the root at a repo
checkout instead).
**First launch — Gatekeeper.** The build is **arm64 only (Apple Silicon)**, macOS 13+ or newer,
and **ad-hoc signed** (not notarised), so macOS stops the first open as an unverified download.
The dialog's blue default button is **Move to Trash** — press Return and the app is deleted; click
**Open Anyway** instead. Allow it once (per download — a new build is a new copy, so macOS asks
again; the disk image itself is unsigned and not notarised too; once the release is signed with
an Apple Developer ID and notarised this step disappears):

- **The dialog offers Open Anyway** — macOS's first-launch dialog (*"Open "Skysuit"?" — Apple is
  not able to verify …*) carries an **Open Anyway** button: click it, confirm with your password
  or Touch ID, then open Skysuit again.
- **The dialog only offers Done and Move to Trash** — click **Done**, then open **System Settings
  → Privacy & Security**, scroll to **Security**, and click **Open Anyway** beside the *"Skysuit"
  was blocked to protect your Mac* notice; confirm with your password or Touch ID, then open
  Skysuit again.
- **Right-click → Open** (older macOS) — right-click (Control-click) `Skysuit.app` → **Open**,
  then **Open** again in the dialog.
- **Any macOS, from a terminal** — `xattr -dr com.apple.quarantine /Applications/Skysuit.app`, then
  open the app.

Screenshots of every step: [docs/INSTALL.md](docs/INSTALL.md).

On first launch Skysuit opens its **Permissions** screen — Microphone, Screen Recording, Camera
and Accessibility; each row names the System Settings switch and carries **Ask macOS** and
**Open Settings** buttons. None of the four is required to open the app, and Screen Recording
only takes effect after you quit and reopen (see
[docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) § 2).

**What the DMG is — and what it is not.** The DMG is the suit itself: the lens, the skins, the
overlay, the drawing layer, the live captions, the menu bar and the local wire — plus the
`skysuit` CLI, the speech engines (`whisper-cli`, `piper`), the in-app listener and the built-in
agent host in `Contents/Resources`. It does **not** carry **Node**: the CLI-backed parts (the
**Audio models…** window, live captions, the agent host) need **Node 22.13+** installed on your
Mac (`brew install node`, or https://nodejs.org). It also does not carry the audio models (the
**Audio models…** window downloads and checksum-verifies them) or the screen/camera drivers
(`plugins/screen-mac`, `plugins/camera-mac`, from the source tree below). The **Welcome** pane's
green "Local needs none" under the default `local` preset speaks about API keys only — a
`local` model is an OpenAI-compatible endpoint on this Mac (e.g. Ollama at
`http://127.0.0.1:11434/v1`) that the DMG does not install; choose **OpenRouter** or **Google
Gemini** and paste a key under **Settings → API Keys**, or install Ollama, before expecting a
reply.

Cut a DMG yourself: `yarn mac:dmg` (or `yarn skysuit mac:dmg`) → `skysuit/apps/skysuit-mac/build/Skysuit-<version>.dmg`
(the self-contained `Skysuit.app` in the "drag to Applications" Finder window over the Skysuit
background — `Scripts/make-dmg-background.py` renders the picture).

### From source

```bash
git clone https://github.com/artzi-ai/skysuit.git
cd skysuit
yarn install
yarn build        # turbo: tsc every package
yarn test         # turbo: tsx --test every package
```

`yarn skysuit` is the developer CLI (`skysuit/apps/skysuit-cli`; `yarn skysuit --help` lists every command — `build`, `dev`, `mac:build`, `mac:dmg`, `mac:open`, `mac:sign`, `sign mac`, `audio` (install/list/status the audio models), and the package CLIs `turn`, `listen`, `wire`, `door`, `code`, `voiceprint`). It runs from source through tsx, so `yarn install` is the only setup step; the direct scripts (`yarn build`, `yarn mac:build`, `yarn turn`, `yarn door`, …) still work unchanged.

### Your `~/.skysuit` directory

Everything personal lives in `~/.skysuit` (override with `SKYSUIT_HOME`), outside the repo:

```
~/.skysuit/config/skysuit.config.json   your config — the app reads it on top of the shipped example
~/.skysuit/skins/<id>/skin.json          your own skins (loaded beside the shipped ones, last)
~/.skysuit/plugins/<name>/plugin.json    local driver · model · tool plugins (loaded beside plugins/, last)
~/.skysuit/data/                         runtime state: wire.sock, transcript/, audio/, voiceprint/, telemetry.json, user-code/
```

The user-created code store is `<data>/user-code` (so `~/.skysuit/data/user-code`) — see
`docs/USER-CODE.md`. A dev checkout run from source (`yarn …, SKYSUIT_ROOT`) keeps using the
repo's own `config/` and `data/`, and reads `~/.skysuit/plugins` beside `plugins/`.

### Build and open the Mac app

```bash
yarn mac:build    # swift build + Scripts/build-app.sh → skysuit/apps/skysuit-mac/build/Skysuit.app
yarn skysuit mac:open   # or: open skysuit/apps/skysuit-mac/build/Skysuit.app
```

The app lives in the menu bar and shows its AppIcon in the Dock (regular app, `LSUIElement` false); it logs to `~/Library/Logs/Skysuit.log`. Every build bumps its own build number (the menu's top line, the About dialog and `skysuit --version` all show it).

### Configure

```bash
cp config/skysuit.config.example.json config/skysuit.config.json   # gitignored
```

- **`preset`** picks the base — `local` (an OpenAI-compatible endpoint, e.g. Ollama at `http://127.0.0.1:11434/v1`, no key needed) · `openrouter` · `gemini`. Keys come from the environment — `OPENROUTER_API_KEY`, `GEMINI_API_KEY` — **never** from the config file.
- **`model`** — the provider and model id (for the local preset, a model that endpoint has).
- **`directories.data`** (default `./data`) — every runtime file lives here: `wire.sock`, `transcript/`, `drawings/`, `audio/spool/`, `memory.md`, `session.jsonl`, `status.json`, `stop.json`, `actions.jsonl`, `mute.json`, `devices.json`.
- **`identity`** — `name` (the agent's name: the name the addresser listens for, the transcript speaker, the agent menu item), `persona`, `skin` (a skin id or a mix such as `b13+hal-9000`), `agentSkin` (the agent's own skin id, default `default`), `pronunciations` (TTS pronunciation aliases on word boundaries, e.g. `[{ "written": "…", "spoken": "…" }]`; default none).
- **`driver.adapter`** — `null` by default (refuses every capability by name); set `screen-mac` to use `plugins/screen-mac`.
- **`audio`** — `asr` is either `whisper-cli` + a ggml model, or an OpenAI-compatible `/v1/audio/transcriptions` endpoint; `inputs` declares microphone / system / media.
- **`safety.pauseBeforeRiskyMs`** (default 3 000 ms) — a pause before `risky` tools (`pointer.click`, `pointer.drag`, `keyboard.key`, `keyboard.typeText`).

### macOS permissions

Grant these to the process that runs the app (System Settings → Privacy & Security):

| permission | what needs it |
|---|---|
| **Screen Recording** | `plugins/screen-mac` frames + the accessibility tree + system audio (ScreenCaptureKit) |
| **Accessibility** | the accessibility tree, CGEvent input, and the global Escape STOP monitor |
| **Microphone** | the microphone capture tap (and the face's audio level) |
| **Input Monitoring** | global key/hotkey input (⌥⌘M, Escape) |

Without a permission the driver refuses that capability by name with the System Settings remedy — never a silent empty. `NullDriver` is the fallback.

### Audio capture and transcription (optional)

The app writes the microphone (AVAudioEngine tap) and system audio (ScreenCaptureKit) as 250 ms 16 kHz mono PCM chunks into `<data>/audio/spool/` while **unmuted** (it starts muted). The listener CLI turns that spool into the dated transcript the bubble reads:

```bash
yarn listen       # spool → whisper ASR → dated transcript + live feed
```

Without a listener the app still speaks and draws; the transcript panel stays empty.

### Audio models — local listen + speak

The ASR and the voice can run from models on this machine (`yarn skysuit audio …`):

```bash
yarn skysuit audio list            # the catalog (ASR + TTS) and what is installed
yarn skysuit audio install         # the default set: whisper-small (ASR) + Piper en_US-amy-medium + he_IL-noa-medium
yarn skysuit audio install --json  # machine-readable progress lines (the app spawns this and follows it)
yarn skysuit audio status          # files on disk + the engine binaries (whisper-cli, piper)
```

Models land in `<data>/models/audio/` (manifest `installed.json`); every file is verified
by size + sha256 before it is kept. `audio install` then wires `config/skysuit.config.json`:
`audio.asr = { engine: "whisper-cli", modelPath: "./data/models/audio/whisper/ggml-small.bin", language: "auto" }`
(add `"languages": ["en", "he"]` to accept only those spoken languages — the listener auto-detects and
re-transcribes in an allowed one when whisper guesses outside the set; one language goes straight to `-l`;
none/empty = auto-detect. The Mac app's Audio stack window carries the same tick-boxes)
(so `yarn listen` needs no external endpoint) and `audio.tts = { engine: "piper", voices: [...] }`.
The engines themselves (`whisper-cli`, `piper`) are bundled in the DMG; from a source install
they must be on PATH (`brew install whisper-cpp`, `pip3 install piper-tts`) — `audio status`
reports whether they are.

In the Mac app the same installer is a window: **menu bar → Audio models…** (or the Dock icon's
menu) lists the catalog, runs `skysuit audio install` for you and follows its progress lines. A skin
with `voice: { engine: "piper", voice: "<id>" }` then speaks through that local voice.

## Use

### The menu bar and the lens

- **Menu-bar item** (and a regular app in the Dock, with its AppIcon): the version line (`0.2.0 (build N)`) then seven sections — **AGENT** (`<name> agent` · Switch to ▸) · **CONTROL** (Active listening ⌘M · STOP · Disable skysuit ⌥⌘X) · **SKIN** (Skin ▸ swap · mix · unmix · Reload ⌘R · Skin options ▸) · **VIEW** (Avatar ⌥⌘A · Hide all but the avatar ⌥⌘H · What the agent sees ⌘V · Webcam ▸ · Layers ▸ · Workbar) · **DEBUG** (Debug view · Timings) · **WINDOWS / SETTINGS** (Chat… · Settings ▸) · **ABOUT & FEEDBACK** (Feedback ▸ · Request assistance… · Assist another Mac… · About · Quit) — every toggle one checked row. Full table: `docs/GUI-AND-HUD.md` §1.
- **The lens** — the top-centre bubble under the notch is the active skin's drawn face (HAL 9000's red ring, B13's CRT head, Cylon's scanner visor, or a reticle for the default). The round lens is the **mute** click target; **⌘M** toggles it from the menu bar and **⌥⌘M** toggles it system-wide (Carbon hotkey). Muted = nothing is captured and the audio spool stays empty. The app resumes the mute state it was left in.
- **Hotkeys** — system-wide: **⌥⌘M** mute / unmute · **⌥⌘H** clean view (hide all but the avatar) · **⌥⌘A** show / hide the avatar itself · **⌥⌘X** disable skysuit (everything off — every panel, the avatar and listening; press again to restore) · **Esc Esc** STOP. Hover the pointer over the avatar and the list appears bottom-centre (the "subtitles area"), and leaves with the pointer. **Hold ⇧ Shift** to keep it open after the pointer leaves, then **click a shortcut** to record a new chord (its hint line says so); edits persist in `<data>/hotkeys.json` (`hotkeys` wire method / `{"reset":true}` restores the defaults).
- **Lens focus** — `<data>/lens.json` (`{"focus": 0.8}`) slides a front element along the optical axis; visual only today.

### Skins — swap and mix live

A skin is a directory `skins/<id>/skin.json` (examples: `b13`, `hal-9000`, `cylon`). The app watches the directory and the config: edit a skin or `identity.skin` and save — it repaints with no rebuild. A mix list resolves per token: `b13+hal-9000`.

### The live transcript

`<data>/transcript/live.json` is the feed the transcript panel paints under the lens (speaker label + caption; `mark.act` rows are highlighted **WILL ACT**). The panel hides when the feed is empty. `yarn listen` writes it from the audio spool; the wire's `say` adds the agent's own rows. Each skin can pick how its words arrive (`transcript-ink` behaviour: `morph`, `typewriter`, `plain`).

### The drawing layer

`<data>/drawings/annotations.json` is the feed of annotations (written by `@skysuit/overlay` or a wire `draw`). Its panel floats above the menu bar, click-through by default; **⌘D** turns it interactive (drag = momentary freehand path; clicking a `callback` annotation logs the callback; a `ui` annotation opens the UI drawer). Kinds: `rect`, `circle`, `path`, `arrow`, `component`, `image`; lifetimes `momentary` (fades after `ttlMs`, default 4 s), `persistent`, `tracking`.

### Voice

The app speaks in the active skin's voice (a `say`-engine voice, or the bridge engines the skin names): a wire `say` speaks through it, and every launch plays a short chime then says "System starting..." in it.

### STOP and safety

- **Escape twice** (1.5 s window), the **STOP pill** while the agent is mid-turn, the menu item, or `skysuit --stop` — all write `<data>/stop.json`, the signal the harness checks between steps.
- Risky tools pause `config.safety.pauseBeforeRiskyMs` first; every action lands in `<data>/actions.jsonl`.

### One turn from the terminal (built-in harness — work in progress)

The built-in harness (`skysuit/packages/agent`) runs one end-to-end turn from the CLI today:

```bash
yarn turn "what's on my screen?"        # utterance → context → model → action, journaled
yarn turn "…" --json [--root <dir>] [--config <file>] [--driver loop|pi|codex|claude]
yarn skysuit agent send "…" --driver codex|claude --json   # same turn through the developer CLI
```

It journals to `<data>/session.jsonl` (memory in `<data>/memory.md`). The debug view reads that journal: menu **Show debug view**, or `skysuit --debug [--last N] [--json]`.

`agent.driver` (or `--driver`) picks the turn engine: `loop` is the built-in harness (default), `pi` a provider loop, `codex` / `claude` a provider CLI on this Mac's login — those two reach the suit's tools over the MCP bridge ([MCP](#mcp--the-suits-tools-for-any-mcp-client)).

### Mac app CLI

Run the built binary (`skysuit/apps/skysuit-mac/.build/debug/skysuit` or the app bundle's `Contents/MacOS/skysuit`):

```bash
skysuit --version                       # version + build
skysuit --skins                         # installed skins + the active one
skysuit --skin hal-9000+b13             # the resolved skin
skysuit --glyph hal-9000 --state speaking --level 0.4 --out face.png
skysuit --lens | --transcript | --drawing | --capture
skysuit --debug [--last N] [--json]
skysuit --agent on|off                  # the guest agent's avatar presence (experimental)
skysuit --stop                          # write the STOP signal
skysuit --wire <method> '[json]'        # one wire call on the stdio socket
skysuit --help
```

### Plugins and user code

Drop-in plugins live one directory per plugin under `plugins/` (`plugin.json` + entry) — the four spots are **driver · model · skin · tool** ([Plugin spots](#plugin-spots)). User-created code has a runtime store, a bytes-bound trust gate and a portable bundle (`yarn code`, `docs/USER-CODE.md`).

## Wire an agent

**The suit is driven over one local JSON protocol.** The built-in agent, an external agent adapter and any other client speak the same wire — one interface, two transports (the unix socket and the stdio `--wire` flag), **one seat**.

### The socket

The Mac app's `WireServer` (`skysuit/apps/skysuit-mac/.../Wire.swift`) listens on `<root>/<directories.data>/wire.sock` (mode 0600). Newline-delimited JSON:

```text
→ {"id":"1","method":"say","params":{"text":"hi"}}
← {"id":"1","ok":true,"result":{"said":"hi","at":"…"}}
← {"id":"1","ok":false,"error":"seat taken: my-agent"}
← {"event":{"type":"utterance","at":"…","entry":{…}}}       (after `watch`)
```

### The one seat

`hello {"name":"<client>"}` takes the seat; a different name is refused by name (`seat taken: <holder>`) until the holder says `bye`. The seat is a **latch**, not a connection — a one-shot CLI call does not free the seat it holds. `state` names the holder; switching is `bye` then `hello`.

### Methods

| method | what it does |
|---|---|
| `ping` | liveness |
| `state` | who holds the seat, the app version, data dir, socket path, `agent: {enabled, id, name, speaking}` |
| `hello` · `bye` | take / give the one seat (`{name}`) |
| `ledger` | the transcript ring the bubble reads (`{since?, limit?}`) |
| `say` | speak a line in the active skin's voice — **queued, one line at a time**. `{text, speak?: false, askAt?: [ISO]}`; `speak:false` = TEXT ONLY; `askAt` stamps the ask instant for the turn-time chip |
| `react` | a reaction instead of a spoken line — `{emoji, askAt?, messageId?}` |
| `relate` | link a message to an earlier one it relates to — `{from, to, note?}` |
| `stop` | cut the line being said now; its speech receipt records the word reached |
| `receipts` | speech receipts — how each spoken line ended (`complete` / `cut`, words said / not said) |
| `draw` | append an annotation to `<data>/drawings/annotations.json` — `{kind, rect?, centre?, radius?, points?, from?, to?, style?, lifetime?, ttlMs?, interaction?, …}` |
| `focus` | a focus point for the agent-view heat map — `{x, y, w?, note?}` (normalised, top-left origin) |
| `observe` | one look through `plugins/screen-mac` — `{kind: "displays" \| "screenshot" \| "ax", displayId?, limit?, depth?}`; a TCC refusal is named, never a silent empty |
| `mark-handled` | the agent's dated mark on an utterance — `{at, sourceId, act?, acknowledged?, by?, reason?}` |
| `watch` | context OUT: the ring once, then one `{"event":{…}}` line per change (`{once?}`) |

Every capability the built-in path has (`observe` · `draw` · `say` · `mark-handled` · `ledger`) is a message on this wire — an external client has no private door.

### The wire CLI

From the repo root:

```bash
yarn wire state
yarn wire hello --name my-agent
yarn wire ledger [--since ISO] [--limit N]
yarn wire say "on it"                    # or: yarn wire say --text-only "on it" --ask <ISO>
yarn wire draw '{"kind":"rect","rect":{"x":10,"y":10,"width":200,"height":80}}'
yarn wire observe --kind screenshot      # displays | screenshot | ax
yarn wire mark --at <at> --source <id> --act --by my-agent --reason "taking"
yarn wire watch [--once]
yarn wire stop | receipts | react … | relate … | focus … | ping | bye
yarn wire call <method> '<json params>'  # any wire method
```

Global flags: `--root <dir>` (config + data), `--socket <path>`, `--json`. The app binary speaks the same wire with `skysuit --wire <method> '[json]'`.

### Wiring an external agent

The working wiring today is an **external agent** process beside the app. A minimal adapter:

1. **Launch the app** — it hosts `<root>/<data>/wire.sock`. Know the root (`--root`, else the working directory) and `directories.data` from `config/skysuit.config.json`.
2. **Take the seat**: `yarn wire hello --name my-agent` then `yarn wire state` (confirm the seat holder and version).
3. **Listen for what was said** — either the event stream `yarn wire watch` (one event per change in the transcript ring), or read the same files the built-in path reads: `<data>/transcript/live.json`, `<data>/drawings/annotations.json`, `<data>/status.json`, `<data>/stop.json`, `<data>/mute.json`, `<data>/devices.json`.
4. **Act through the wire** — `observe` to see the screen, `draw` to put something on it, `say` to speak a line, `mark-handled` to stamp the utterance you answered.
5. **Give the seat back** with `yarn wire bye` when done (the seat is a latch).

In TypeScript you can use the `@skysuit/wire` client (`WireClient`) directly instead of shelling out to the CLI. An external agent needs nothing private — only the socket path.

### MCP — the suit's tools for any MCP client

The suit's built-in tools are also exposed over a small **stdio MCP server** (`skysuit/packages/agent/src/drivers/mcp.ts`): JSON-RPC 2.0 (`initialize` · `notifications/initialized` · `tools/list` · `tools/call` · `ping`) mapping the same tool families onto the wire — `screen.screenshot` (returns the PNG as an MCP image block), `screen.ax`, `pointer.click` · `pointer.drag`, `keyboard.key` · `keyboard.typeText`, `overlay.draw`, `voice.speak`, `memory.note`, `agent.handoff`. It rides `observe` · `act` · `draw` · `say` — never `hello`/`bye`, so it cannot take the one seat.

- **With the agent drivers** — set `"agent": { "driver": "codex" }` or `"claude"` in `config/skysuit.config.json` (or run one turn with `yarn turn "…" --driver codex|claude`, or `yarn skysuit agent send "…" --driver codex|claude`): the host hands the bridge to the provider CLI as the MCP server `skysuit`, so the CLI gets the suit's screen / pointer / keyboard / overlay / voice tools. Only the `claude` driver also adds an `approval` tool (its permission prompts → the driver's approval door; unreachable door = deny).
- **With any MCP client** — spawn it as a plain stdio server (after `yarn build`): `node skysuit/packages/agent/dist/drivers/mcp.js --root <root> --state-dir <root>/data` (`--socket <path>` or `SKYSUIT_WIRE_SOCKET` for another suit's wire, `--file-script <script>` for a remote screenshot path).

Limit: there is no standalone `skysuit mcp` command yet — your client config spawns the bridge, or a driver does it for the built-in agent. Full detail: `docs/GUIDE.md` § MCP.

### The link door

`yarn door` (`skysuit/packages/link`) is a small read-only HTTP/JSON window for companion devices (e.g. a phone app beside the repo):

```text
GET  /state     the suit as a device draws it (one snapshot, composed fresh per request)
GET  /devices   the device registry: the Mac (host) + every companion device
POST /device    a device heartbeat { id, name, model, systemVersion, battery }
POST /gone      a device leaving { id }
```

State is composed from the suit's own files (`live.json`, `agent.json`, `timings.json`, `mute.json`, the wire's `state`) — the link adds no store; missing files are null, never an error. The registry is written atomically to `<data>/devices.json`. The door takes no seat and cannot speak, draw or act.

**The door is password-protected**: every request must carry the door's token — `Authorization: Bearer <token>` (or `X-Skysuit-Token: <token>`); without it every route answers 401. The token is `<data>/link-token` (0600, minted on first start); `yarn door token` prints it, `yarn door token --rotate` mints a new one (restart the door + update the phone). The door listens on loopback by default (`127.0.0.1:8790`); a plain-HTTP LAN bind (`--bind 0.0.0.0` or a LAN IP) is refused unless you pass `--allow-lan-http` (the bearer token would cross the network in clear text). Bind it where only the phone can reach it: `yarn door --bind tailscale` binds the Mac's tailnet IPv4 only (the LAN stays closed, and the tailnet transport is encrypted).

## Skins

A skin is a small `skin.json` (`skins/<id>/skin.json`; schema in `skysuit/packages/contracts/src/skin.ts`). Both you and the agent can author them; the app hot-swaps on a file edit with no rebuild, and a mix list (`b13+hal-9000`) layers them.

- **B13** — the CRT monitor: a beige casing, a phosphor-green screen with scanlines, glowing eyes and a waveform mouth, and a pink power LED.
- **HAL 9000** — the red lens: one red eye on black, a lens with a soft halo that brightens while listening.
- **Cylon** — the visor: a dark helmet disc, a rounded visor slit, and a red scanner bar sweeping left and right.

Skins live in `skins/` and are read by `@skysuit/skins` (validation, mixing, live registry + watch) and the Mac app's Swift mirror (`Skin.swift`).

## Plugin spots

Four seams — **driver · model · skin · tool** — all read the same `plugin.json` manifest (`@skysuit/plugins`); driver, model and tool load their plugins from `plugins/` (`DriverRegistry` · `ModelRegistry` · `ToolRegistry`), and skins load from a directory of `<id>/skin.json` files (`SkinRegistry`). Full list: `docs/PLUGIN-SPOTS.md`.

- **Driver** — `ScreenDriver` is a thin interface: `NullDriver` refuses with a named error; `plugins/screen-mac` is the first real adapter (frames, accessibility tree, pointer/keyboard input). `plugins/camera-mac` is a tool plugin: the webcam as `camera.look` / `camera.presence` tools plus a distance→lens-focus feed.
- **Model** — local + cloud, first-class: `local` (any OpenAI-compatible endpoint), `openrouter`, `gemini`.
- **Skin** — the look, the states, the voice.
- **Tool** — the agent's hands: built-in tools (`see`, `act`, `draw`, `speak`, `remember`, `handoff`) plus plugin tools loaded into the harness loop.

## Project layout

```
skysuit/               the workspace code (yarn workspaces: skysuit/apps/* + skysuit/packages/*)
  apps/skysuit-cli/    the developer CLI — `yarn skysuit <command>`: build · dev · the Mac app · code signing
  apps/skysuit-mac/    the macOS app — SwiftPM package + Scripts/build-app.sh (no .xcodeproj)
  packages/contracts/  shared types: driver, model, skin, overlay, audio, agent, config
  packages/config/     SkysuitConfig: defaults + the three presets (local / openrouter / gemini)
  packages/models/     OpenRouter, Gemini and OpenAI-compatible local endpoints (zero deps, fetch only) + model plugin loader
  packages/drivers/    ScreenDriver seam, NullDriver (refuses with a named error), plugin loader
  packages/plugins/    the ONE plugin manifest reader + plugins/ scan shared by every spot
  packages/user-code/  user-created code: store (<data>/user-code), trust bound to bytes, portable bundle + the `yarn code` CLI
  packages/skins/      skin manifest validation, mixing, live registry + the shipped examples
  packages/overlay/    annotation geometry, lifetimes (momentary/persistent/tracking), hit-testing + the drawings feed
  packages/audio/      multiparty audio: ASR seam (whisper) + dated transcript store + room listener + live transcript feed + the spool capture seam + the `yarn listen` listener CLI
  packages/agent/      the built-in harness: clock, state, tools, context, loop, triggers + tool plugin loader
  packages/host/       the host that wires it together: config preset → provider → state → tools → AgentHarness + the turn CLI
  packages/link/       the suit's network door: HTTP /state + /devices + device heartbeat, and <data>/devices.json
  packages/wire/       the wire protocol + client (WireClient) + the `yarn wire` CLI
assets/brand/          the brand mark — icon, wordmark, lockups, the app icon (see its README)
plugins/               the drop-in plugin spot (one dir per plugin: plugin.json + entry module); screen-mac (driver), camera-mac (tool)
skins/                 the drop-in skins dir: <id>/skin.json (examples: b13, hal-9000, cylon)
config/                skysuit.config.example.json (the real file is gitignored)
docs/                  ARCHITECTURE.md · PLUGIN-SPOTS.md · DECISIONS.md · USER-CODE.md
```

## Known gaps

- **The built-in agent is work in progress — not an active feature yet.** `@skysuit/host` puts the parts together (`createHost`: config preset → model provider → dated `AgentState` → built-in tools + plugin tools → `AgentHarness`) and `yarn turn "<utterance>"` runs ONE end-to-end turn in the terminal, journaled to `<data>/session.jsonl` (memory in `<data>/memory.md`). The app's own host (in-process or sidecar) is still the next leg. With the `null` driver `see`/`act` refuse by name, and the turn's context is text-only (a screenshot reports its reading; the PNG stays with the host). The debug view reads the journal that `yarn turn` writes, it does not run the agent.
- **Skins in the app are palette-first** — the Mac app reads `skins/<id>/skin.json` (its own Swift mirror of the schema, `Skin.swift`), resolves `identity.skin` (one id or a `a+b` mix) and hot-swaps on a file edit; the `states` / `actions` / `behaviours` fields are carried but not yet acted on (the bubble paints palette + state ink; there is no animation engine yet).
- **The screen driver needs two permissions** — `plugins/screen-mac` answers `displays()` from CoreGraphics and carries ScreenCaptureKit frames (`screenshot`), the frontmost app's accessibility tree (`screen.ax`), and CGEvent pointer/keyboard input. Without Screen Recording / Accessibility granted to the process that runs Skysuit it refuses each by name with the System Settings remedy (`NullDriver` stays the fallback). Grant both and set `driver.adapter` to `screen-mac`.
- **Audio capture is wired; diarization is not** — the Mac app's capture backend writes 250 ms chunks into `<data>/audio/spool/` while the app is **unmuted**; `yarn listen` reads that spool (`SpoolAudioCapture`), runs the `RoomListener` → whisper ASR → dated `TranscriptStore` entries + the live feed the bubble reads (`<data>/transcript/live.json`, plus the `Addresser` mark: `nameAddresser` marks an utterance that names the agent, `config.identity.name`). Limits: no diarizer (`NullDiarizer`); system audio needs the Screen Recording permission (ScreenCaptureKit) and falls back to mic-only when it is unavailable.
- **The drawing layer is a panel + a feed** — `@skysuit/overlay` writes `<data>/drawings/annotations.json` (six kinds (`rect`, `circle`, `path`, `arrow`, `component`, `image`) + freehand, lifetimes `momentary`/`persistent`/`tracking`, interactions `pass-through`/`callback`/`ui`) and the Mac app's drawing-layer `NSPanel` (above the menu bar, click-through by default) paints it; freehand drags work in interactive mode. There is no accessibility-tree reader yet, so a `tracking` annotation follows the anchor rect the feed carries (`anchors[id]`), not a live AX node; and click-through is the whole panel (one mode toggle), not per-region.
- **The suit's own UI — thinking, STOP, hotkey, safety posture** — the bubble paints the agent's live status (`<data>/status.json`: `thinking` → the skin's turning arc, `acting` → the reticle, `paused`, `stopped`, `idle`), shows a STOP pill while the agent is mid-turn, and **⌥⌘M** toggles mute system-wide (Carbon hotkey). STOP is Escape twice (1.5 s window), the STOP pill, the menu item, or `skysuit --stop` — all write `<data>/stop.json`, the signal the harness checks between steps. A `risky` tool (`pointer.click`, `pointer.drag`, `keyboard.key`, `keyboard.typeText`) pauses `config.safety.pauseBeforeRiskyMs` (default 3 000 ms) first; every action lands in the local action log `<data>/actions.jsonl`. Limits: a GLOBAL Escape monitor needs Accessibility granted; the pause is timed, not a per-action approval prompt; the app's host is still the CLI (`yarn turn`) until the in-process host lands.
- **User-created code — store, transport, trust** (`skysuit/packages/user-code`, `yarn code`) — a runtime store under `<data>/user-code` (`code.json` + files; kinds `component` + the four plugin spots), trust bound to the item's bytes (`trust.json` sha256; an edit ⇒ `changed`), and ONE portable `skysuit.user-code/1` bundle (`export`/`import`, tamper refused by name, lands untrusted). Limit: no loader calls the trust gate yet — the plugin registries and the app's skin loader still read `plugins/`/`skins/`; no wire `code.*` action. See `docs/USER-CODE.md`.

## Docs

- `docs/platforms/` — per-platform connection guides: Claude Code, ChatGPT & Codex, Grok, Perplexity, any MCP client
- `docs/ARCHITECTURE.md` — how the pieces fit
- `docs/PLUGIN-SPOTS.md` — the four plugin seams
- `docs/USER-CODE.md` — the user-code store, trust and bundle
- `docs/DECISIONS.md` — the design decisions behind the repo (verbatim answers, with their dates)
- `assets/brand/README.md` — the brand mark: the icon, the wordmark (Federo 500, lowercase) and the lockups

The landing-page domain is **skysuit.artzi.ai**.

## Licence

MIT — see `LICENSE`.
