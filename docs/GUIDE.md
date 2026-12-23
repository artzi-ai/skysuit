# Wire your own agent — the technical guide

This is the **deep, technical guide** for developers: build Skysuit from source, configure it,
and wire your own agent to it over the local wire or MCP — or pick one of the built-in drivers
(the built-in loop, `pi`, the Codex CLI, the Claude Code CLI).

User-facing docs: [Getting started](getting-started); the app's windows and overlay:
[GUI and HUD](gui-and-hud).

> **Status: experimental early build.** The built-in agent harness (`skysuit/packages/agent` +
> `skysuit/packages/host`) is **work in progress — not an active feature yet**: the code and its tests
> are real, and a turn runs from the CLI (`yarn turn "…"`, with `--driver loop|pi|codex|claude`),
> but no agent process runs inside the Mac app. Today the suit is driven by an **external agent
> over its local wire** (section 5–9), by one turn from the terminal (section 11), or through
> the **MCP bridge** (section 10). Known gaps are listed at the end.

## Contents

- [1. Install from source](#1-install-from-source)
- [2. Configure](#2-configure)
- [3. macOS permissions](#3-macos-permissions)
- [4. Audio: models and transcription](#4-audio-models-and-transcription)
- [5. The wire: socket and protocol](#5-the-wire-socket-and-protocol)
- [6. The one seat](#6-the-one-seat)
- [7. Methods](#7-methods)
- [8. The wire CLI](#8-the-wire-cli)
- [9. Wiring an external agent](#9-wiring-an-external-agent)
- [10. MCP: the suit as an MCP server](#10-mcp-the-suit-as-an-mcp-server)
- [11. The agent drivers: loop, pi, codex, claude](#11-the-agent-drivers-loop-pi-codex-claude)
- [12. The iPhone link door](#12-the-iphone-link-door)
- [13. The Mac app CLI](#13-the-mac-app-cli)
- [14. Plugins and user code](#14-plugins-and-user-code)
- [15. Where everything lives](#15-where-everything-lives)
- [16. Limits](#16-limits)

---

## 1. Install from source

### Requirements

- **macOS 13+** with the Xcode Command Line Tools (`xcode-select --install`) — the Mac app is a
  SwiftPM package with a shell build script, no `.xcodeproj` and no Xcode needed.
- **Node 22.13+** and **Yarn 4** (the repo pins `packageManager: yarn@4.18.1`).
  If Corepack is not available: `npx @yarnpkg/cli-dist install`.

### Get the code and build the workspace

```bash
git clone https://github.com/artzi-ai/skysuit.git
cd skysuit
yarn install        # deps — also builds the CLI itself (the root postinstall)
yarn build          # turbo: tsc every package
yarn test           # turbo: tsx --test on every package
```

`yarn skysuit` is the repo's developer CLI (`yarn skysuit --help` lists every command: `build`,
`dev`, `mac:build`, `mac:dmg`, `mac:open`, `mac:sign`, `audio` (install/list/status the audio
models), and the package CLIs `turn` · `listen` · `wire` · `door` · `code` · `voiceprint`). It
runs from source through tsx, so `yarn install` is the only setup step. The direct scripts
(`yarn build`, `yarn mac:build`, `yarn turn`, `yarn door`, …) still work too.

### Build and launch the Mac app

```bash
yarn mac:build          # swift build + Scripts/build-app.sh → skysuit/apps/skysuit-mac/build/Skysuit.app
yarn skysuit mac:open   # or: open skysuit/apps/skysuit-mac/build/Skysuit.app
yarn skysuit dev        # workspace build + swift build + Scripts/build-app.sh, then relaunch
```

`Scripts/build-app.sh` bumps `skysuit/apps/skysuit-mac/build.txt` on every build and writes the
bundle's Info.plist from `version.txt` / `build.txt`. So every build has its own number
(`skysuit --version`, the menu's top line, and the About dialog all show it).

Code signing is part of the CLI too: `yarn skysuit sign mac` signs the bundle ad-hoc with a
stable designated requirement (the TCC grants survive a rebuild); pass `--identity "<name>"` to
sign with a real Developer ID / Apple certificate (hardened runtime + timestamp).

Cut a DMG yourself: `yarn mac:dmg` (or `yarn skysuit mac:dmg`) →
`skysuit/apps/skysuit-mac/build/Skysuit-<version>.dmg`, with the "drag to Applications" Finder window.
The prebuilt DMG is on the releases page: https://github.com/artzi-ai/skysuit/releases.

## 2. Configure

```bash
cp config/skysuit.config.example.json config/skysuit.config.json   # gitignored
```

The app's Settings screen (Settings → Model) writes this file too; a bundled `Skysuit.app` uses
`~/.skysuit/config/skysuit.config.json`.

- **`preset`** picks the base: `local` (an OpenAI-compatible endpoint, e.g. Ollama at
  `http://127.0.0.1:11434/v1`, no key needed) · `openrouter` · `gemini` · `openai` · `anthropic`.
  Keys come from the environment — `OPENROUTER_API_KEY`, `GEMINI_API_KEY`, `OPENAI_API_KEY`,
  `ANTHROPIC_API_KEY` — **never** from the
  config file. The app's Settings → API Keys pane saves them to an owner-only
  `<data>/api-keys.json` (0600); an environment variable wins over the saved file.
  The agent wizard can instead keep a **custom key for one agent** in
  `<data>/agent-keys.json` (0600, keyed by the roster agent id, with its kind) — the
  active agent's own key wins for that agent's provider and never overwrites the
  system key (`withAgentKey` in `skysuit/packages/config/src/keys.ts`).
- **`model`** — `provider` + `model` (for the local preset, a model that endpoint has), plus
  optional `vision` (the model sees the screenshot PNG), `reasoningEffort`
  (OpenAI-compatible pass-through) and `screenshotMaxWidth`.
- **`identity`** — `name` (the name the addresser listens for), `persona`, `skin` (a skin id or a
  mix such as `b13+hal-9000`).
- **`driver.adapter`** — `null` by default (refuses every capability by name); set
  `screen-mac` to use `plugins/screen-mac`.
- **`agent`** — the turn engine: `{"driver": "loop" | "pi" | "codex" | "claude"}` (default
  `loop`, the built-in harness), with per-driver blocks `agent.codex` (`model`, `sandbox`) and
  `agent.claude` (`model`, `permissionMode`, `allowDanger`, `hostTools`). See section 11.
- **`audio`** — `asr` is either `whisper-cli` + a ggml model, or an OpenAI-compatible
  `/v1/audio/transcriptions` endpoint; `inputs` declares microphone / system / media;
  `tts` lists the installed Piper voices. See section 4.
- **`directories.data`** (default `./data`) — every runtime file lives here: `wire.sock`,
  `transcript/`, `drawings/`, `audio/spool/`, `memory.md`, `session.jsonl`, `status.json`,
  `stop.json`, `actions.jsonl`, `mute.json`, `devices.json`. See
  [Where everything lives](#15-where-everything-lives).
- **`safety.pauseBeforeRiskyMs`** (default 3 000 ms) — a pause before `risky` tools
  (`pointer.click`, `keyboard.key`, `keyboard.typeText`, `pointer.drag`).

## 3. macOS permissions

Grant these to the process that runs the app (System Settings → Privacy & Security):

| permission | what needs it |
|---|---|
| **Screen Recording** | `plugins/screen-mac` frames + the accessibility tree + system audio (ScreenCaptureKit) |
| **Accessibility** | the accessibility tree, CGEvent input, and the global Escape STOP monitor |
| **Microphone** | the microphone capture tap (and the face's audio level) |
| **Camera** | the webcam view + depth map (`plugins/camera-mac`; off while muted) |

The app's own Permissions screen (first launch, menu → Permissions…) shows the four switches
with live state, **Ask macOS** (the system prompt) and **Open Settings** (the deep link).
Without a permission the driver refuses that capability by name with the System Settings
remedy — never a silent empty. `NullDriver` is the fallback.

## 4. Audio: models and transcription

The app writes the microphone (AVAudioEngine tap) and system audio (ScreenCaptureKit) as 250 ms
16 kHz mono PCM chunks into `<data>/audio/spool/` while **unmuted** (it starts muted). The
listener CLI turns that spool into the dated transcript the bubble reads:

```bash
yarn listen                       # spool → whisper ASR → dated transcript + live feed
yarn listen --help                # options (root, socket, json …)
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

Models land in `<data>/models/audio/` (manifest `installed.json`); every file is verified by
size + sha256 before it is kept. `audio install` then wires `config/skysuit.config.json`:
`audio.asr = { engine: "whisper-cli", modelPath: "./data/models/audio/whisper/ggml-small.bin", language: "auto" }`
(add `"languages": ["en", "he"]` to accept only those spoken languages — the listener auto-detects and
re-transcribes in an allowed one when whisper guesses outside the set; one language goes straight to `-l`;
none/empty = auto-detect. The Mac app's Audio stack window carries the same tick-boxes)
(so `yarn listen` needs no separate endpoint) and `audio.tts = { engine: "piper", voices: [...] }`.

The engines themselves are bundled in the DMG (`Contents/Resources/bin`); from a source install
**`whisper-cli`** (whisper.cpp — `brew install whisper-cpp`) and **`piper`** (piper-tts —
`pip3 install piper-tts`) must be on PATH; `audio status` reports whether they are. A skin with
`voice: { engine: "piper", voice: "<id>" }` then speaks through that local voice; a skin with
no `say` voice name takes it as the default (section 7, Voice).

In the Mac app the same installer is a window: **menu-bar → Audio models…** — it lists the
catalog, runs `skysuit audio install` for you and follows its progress lines. (In the bundled
DMG the window runs the bundled CLI at `<root>/apps/skysuit-cli/dist/cli.js` and needs
**Node 22.13+** on your Mac — the DMG does not bundle Node.)

## 5. The wire: socket and protocol

**The suit is driven over one local JSON protocol.** The built-in agent, an external agent
adapter and any other client speak the same wire — one interface, two transports (the unix
socket and the stdio `--wire` flag), **one seat**.

The Mac app's `WireServer` (`skysuit/apps/skysuit-mac/.../Wire.swift`) listens on
`<root>/<directories.data>/wire.sock` (mode 0600). Newline-delimited JSON:

```text
→ {"id":"1","method":"say","params":{"text":"hi"}}
← {"id":"1","ok":true,"result":{"said":"hi","at":"…"}}
← {"id":"1","ok":false,"error":"seat taken: my-agent"}
← {"event":{"type":"utterance","at":"…","entry":{…}}}       (after `watch`)
```

## 6. The one seat

`hello {"name":"<client>"}` takes the seat; a different name is refused by name
(`seat taken: <holder>`) until the holder says `bye`. The seat is a **latch**, not a
connection — a one-shot CLI call does not free the seat it holds. `state` names the holder;
switching is `bye` then `hello`. The transcript ledger keeps everything.

## 7. Methods

| method | what it does |
|---|---|
| `ping` | liveness |
| `state` | who holds the seat, the app version, data dir, socket path, `agent: {enabled, id, name, speaking}` |
| `hello` · `bye` | take / give the one seat (`{name}`) |
| `ledger` | the transcript ring the bubble reads (`{since?, limit?}`) |
| `say` | speak a line in the active skin's voice — **queued, one line at a time**; the next is held while the wearer's mic caption is open. `{text, speak?: false, askAt?: [ISO]}`; `speak:false` = TEXT ONLY (row on screen, not spoken); `askAt` stamps the ask instant for the turn-time chip |
| `react` | a reaction instead of a spoken line — `{emoji, askAt?, messageId?}` |
| `relate` | link a message to an earlier one it relates to — `{from, to, note?}` (6-char message id or ISO) |
| `stop` | cut the line being said now; its speech receipt records the word reached |
| `receipts` | speech receipts — how each spoken line ended (`complete` / `cut`, words said / not said) |
| `draw` | append an annotation to `<data>/drawings/annotations.json` — `{kind, rect?, centre?, radius?, points?, from?, to?, style?, lifetime?, ttlMs?, interaction?, …}` |
| `focus` | a focus point for the agent-view heat map — `{x, y, w?, note?}` (normalised, top-left origin) |
| `observe` | one look through `plugins/screen-mac` — `{kind: "displays" \| "screenshot" \| "ax", displayId?, limit?, depth?}`; a TCC refusal is named, never a silent empty |
| `mark-handled` | the agent's dated mark on an utterance — `{at, sourceId, act?, acknowledged?, by?, reason?}` (never a rewrite of the words) |
| `watch` | context OUT: the ring once, then one `{"event":{…}}` line per change (`{once?}`) |

Every capability the built-in path has (`observe` · `draw` · `say` · `mark-handled` ·
`ledger`) is a message on this wire — an external client has no private door.

## 8. The wire CLI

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

Global flags: `--root <dir>` (config + data), `--socket <path>`, `--json`. The app binary
speaks the same wire with `skysuit --wire <method> '[json]'`.

## 9. Wiring an external agent

The working wiring today is an **external agent** process beside the app. A minimal adapter:

1. **Launch the app** — it hosts `<root>/<data>/wire.sock`. Know the root (`--root`, else the
   working directory) and `directories.data` from `config/skysuit.config.json`.
2. **Take the seat**: `yarn wire hello --name my-agent` then `yarn wire state` (confirm the
   seat holder and version).
3. **Listen for what was said** — either the event stream `yarn wire watch` (one event per
   change in the transcript ring), or read the same files the built-in path reads:
   `<data>/transcript/live.json` (the ring — entries carry `mark.act` when the utterance
   addresses `config.identity.name`), `<data>/drawings/annotations.json`,
   `<data>/status.json`, `<data>/stop.json`, `<data>/mute.json`, `<data>/devices.json`.
4. **Act through the wire** — `observe` to see the screen, `draw` to put something on it,
   `say` to speak a line, `mark-handled` to stamp the utterance you answered.
5. **Give the seat back** with `yarn wire bye` when done (the seat is a latch).

In TypeScript you can use the `@skysuit/wire` client (`WireClient`) directly instead of
shelling out to the CLI. An external agent needs nothing private — only the socket path.

### The suit's own files and controls (what an agent reads and drives)

- **The live transcript** — `<data>/transcript/live.json` is the feed the transcript panel
  paints under the lens (speaker label + caption; `mark.act` rows are highlighted **WILL ACT**).
  The panel hides when the feed is empty. `yarn listen` writes it from the audio spool; the
  wire's `say` adds the agent's own rows. Each skin picks how its words arrive
  (`transcript-ink` behaviour: `morph`, `typewriter`, `plain`).
- **The drawing layer** — `<data>/drawings/annotations.json` is the feed of annotations
  (written by `@skysuit/overlay` or a wire `draw`). Its panel floats above the menu bar,
  click-through by default; **⌘D** turns it interactive (drag = momentary freehand path;
  clicking a `callback` annotation logs the callback; a `ui` annotation opens the UI drawer).
  Kinds: `rect`, `circle`, `path`, `arrow`, `component`, `image`; lifetimes `momentary` (fades
  after `ttlMs`, default 4 s), `persistent`, `tracking`.
- **Voice** — the app speaks in the active skin's voice: a wire `say` speaks through it, and
  every launch plays a short chime then says "System starting..." in it. A skin with
  `voice: { engine: "piper", voice: "<id>" }` uses the installed local Piper voice. A skin
  that names no `say` voice (no `voice` block at all, or only `engine: "say"`) speaks through
  the installed local Piper voice as the default — `en_US-amy-medium`, `he_IL-noa-medium`
  automatically for Hebrew text — and falls back to plain `say` when no Piper voice is
  installed; an explicit `say` voice name (b13 = Samantha, wheatley = Daniel) still wins.
- **STOP and safety** — **Escape twice** (1.5 s window), the **STOP pill** while the agent is
  mid-turn, the menu item, or `skysuit --stop` — all write `<data>/stop.json`, the signal the
  harness checks between steps. Risky tools pause `config.safety.pauseBeforeRiskyMs` first;
  every action lands in `<data>/actions.jsonl`.
- **Hotkeys** — system-wide: **⌥⌘M** mute/unmute · **⌥⌘H** clean view (hide all but the
  avatar) · **⌥⌘A** show/hide the avatar · **⌥⌘X** disable Skysuit · **Esc Esc** STOP. Hover
  the avatar for the hotkey list (hold Shift to pin it); click a row to record a new chord —
  edits persist in `<data>/hotkeys.json` (`hotkeys` wire method; `{"reset":true}` restores
  the defaults). Full list: [GUI and HUD](gui-and-hud).
- **Skins** — a skin is a directory `skins/<id>/skin.json` (examples: `hal-9000`, `b13`,
  `cylon`). The app watches the directory and the config: edit a skin or
  `identity.skin` and save — it repaints with no rebuild. A mix list resolves per token:
  `b13+hal-9000`.

## 10. MCP: the suit as an MCP server

The suit's built-in tools are exposed over a small **stdio MCP server**
(`skysuit/packages/agent/src/drivers/mcp.ts`, `skysuitMcpServer()`): JSON-RPC 2.0 on stdin/stdout
(`initialize` · `notifications/initialized` · `tools/list` · `tools/call` · `ping`), each tool
forwarded to the suit's wire. Protocol versions: `2025-06-18` (default), `2025-03-26`,
`2024-11-05`; server info `skysuit 0.0.1`.

| MCP tool | what it does |
|---|---|
| `screen.screenshot` | one look through `observe` — the reading **and the PNG as an MCP image block** |
| `screen.ax` | the frontmost app's accessibility tree (bounded outline) |
| `pointer.click` · `pointer.drag` | pointer input over the wire (`act`) |
| `keyboard.key` · `keyboard.typeText` | key combo / text input (`act`) |
| `overlay.draw` | append an annotation to the drawing layer (`draw`) |
| `voice.speak` | speak a line in the active skin's voice (`say`) |
| `memory.note` | append to `<data>/memory.md` (needs `--state-dir`) |
| `agent.handoff` | journal a handoff row in `<data>/session.jsonl` (needs `--state-dir`) |

The bridge rides `observe` · `act` · `draw` · `say` — it **never** calls `hello` / `bye`, so a
client on the far end of it can never take the one seat from the guest agent.

**Wired into the agent drivers.** Set `"agent": { "driver": "codex" }` or `"claude"` in
`config/skysuit.config.json` (or one turn with `yarn turn "…" --driver codex|claude`): the host
hands this bridge to the provider CLI as the MCP server **`skysuit`** (codex:
`mcp_servers.skysuit`; claude: a temp mcp config with `mcpServers.skysuit`), so the CLI sees the
suit's screen, pointer, keyboard, overlay and voice tools as its own. Only the `claude` driver
additionally passes `--approval-socket`: then `tools/list` also carries an `approval` tool for
the CLI's permission prompts, answered by the driver's approval door (an unreachable door is a
deny). `agent.claude.hostTools: false` starts the CLI with `--tools ""` — only the suit's MCP
tools are offered.

**Running the bridge from any MCP client.** Per-platform step-by-step guides: [Claude Code](connect-claude-code) · [ChatGPT and Codex](connect-chatgpt-codex) · [Grok](connect-grok) · [Perplexity](connect-perplexity) · [any MCP client](connect-other-mcp-clients).

The stdio command is (built to `dist/` by `yarn build`):

```bash
node skysuit/packages/agent/dist/drivers/mcp.js --root <root> --state-dir <root>/data
#   --socket <path>           another suit's wire (default <root>/<data>/wire.sock;
#                             env SKYSUIT_WIRE_SOCKET)
#   --file-script <script>    read a remote screenshot path through a host script
#                             (`<script> cat <path>`; env SKYSUIT_WIRE_FILE_SCRIPT)
#   --memory-cap <chars>      memory.md cap (default 4000)
#   --approval-socket <path>  add the `approval` tool (the claude driver's door)
```

A client config is a plain stdio MCP server entry:

```json
{
  "mcpServers": {
    "skysuit": {
      "command": "node",
      "args": ["<repo>/packages/agent/dist/drivers/mcp.js", "--root", "<root>", "--state-dir", "<root>/data"]
    }
  }
}
```

Limit: there is no standalone `skysuit mcp` CLI command yet — spawn the bridge from your
client config as above, or let the `codex` / `claude` driver spawn it for the built-in agent.

## 11. The agent drivers: loop, pi, codex, claude

`agent.driver` (or `--driver` for one turn) picks the turn engine for the built-in agent:

| driver | what runs |
|---|---|
| `loop` (default) | the built-in harness — `AgentHarness` in `skysuit/packages/agent` (utterance → context → model → tools) |
| `pi` | the provider loop (pi-ai models: pi-openrouter / pi-google) |
| `codex` | the Codex CLI app-server on this Mac's `~/.codex/auth.json` (a thread id persists in `<data>/codex-thread.json`) |
| `claude` | the Claude Code CLI on `~/.claude.json` (a session id persists in `<data>/claude-session.json`) |

`codex` / `claude` reach the suit's tools over the MCP bridge (section 10) and need no API key
in Skysuit — they use the CLI's own login.

### One turn from the terminal (built-in harness — work in progress)

```bash
yarn turn "what's on my screen?"        # utterance → context → model → action, journaled
yarn turn "…" --json [--root <dir>] [--config <file>] [--driver loop|pi|codex|claude]
yarn skysuit agent send "…" --driver codex|claude --json   # same turn through the developer CLI
```

It journals to `<data>/session.jsonl` (memory in `<data>/memory.md`). The debug view reads
that journal: menu **Show debug view**, or `skysuit --debug [--last N] [--json]`.

`SKYSUIT_WIRE_SOCKET=<socket>` makes the built-in loop's screen tools use another Skysuit.app's
wire (e.g. an SSH tunnel to a guest VM) instead of the local driver plugin;
`SKYSUIT_WIRE_FILE_SCRIPT=<script>` reads a guest screenshot path over `<script> cat <path>`.
`model.vision: true` hands the model the screenshot PNG as an image part.

### Approval cards + the shell switch 

A `claude` (or `codex`) driver asks for anything its allowlist does not cover — every shell /
python command goes here, because the read-only allowlist is only Read / Glob / Grep — through
its approval card. The in-app host (`hostd`) mirrors pending cards to `<data>/approvals.json`
and takes the app's answer from `<data>/approval-answer.json`; the Mac app draws the card (the
command as its heading) with three choices:

- **Allow once** — this call runs; the next command pops the card again.
- **Allow always** — this call runs AND the active agent's shell switch is turned on
  (`<data>/agents.json` → that record's `shellAccess: true`): the host then runs the claude CLI
  with `permissionMode: "bypassPermissions"` + `allowDanger: true` (and auto-approves the rest
  of the live turn), so every command from then on — shell or otherwise — runs without asking.
  The card carries a note under the button saying exactly that: it is permanent, not just this
  command.
- **Deny** — the call is refused and the agent is told the user declined.

The switch is per agent: Settings → Agents shows it ("Shell commands allowed — no approval
cards") and can switch it back off, after which every command asks on a card again. An
unanswered card is denied after 5 minutes (`CLAUDE_APPROVAL_TIMEOUT_MS`). `hostd` writes the
empty card list on stop, so a card never outlives the daemon that raised it.

## 12. The iPhone link door

`yarn door` (`skysuit/packages/link`) is a small read-only HTTP/JSON window for companion devices:

```text
GET  /state     the suit as the phone draws it (one snapshot, composed fresh per request)
GET  /devices   the device registry: the Mac (host) + every companion device
POST /device    a device heartbeat { id, name, model, systemVersion, battery }
POST /gone      a device leaving { id }
```

State is composed from the suit's own files (`live.json`, `agent.json`, `timings.json`,
`mute.json`, the wire's `state`) — the link adds no store; missing files are null, never an
error. The registry is written atomically to `<data>/devices.json`. The door takes no seat and
cannot speak, draw or act.

**The door is password-protected:** every request must carry the door's token —
`Authorization: Bearer <token>` (or `X-Skysuit-Token: <token>`); without it every route answers
401. The token is `<data>/link-token` (0600, minted on first start); `yarn door token` prints
it, `yarn door token --rotate` mints a new one (restart the door + update the phone). The door
listens on loopback by default (`127.0.0.1:8790`); a plain-HTTP LAN bind (`--bind 0.0.0.0`, a LAN
IP) is refused unless you pass `--allow-lan-http` — the bearer token would cross the network in
clear text. Bind it where only the phone can reach it: `yarn door --bind tailscale` binds the
Mac's tailnet IPv4 only (the LAN stays closed, encrypted by the tailnet).

## 13. The Mac app CLI

Run the built binary (`skysuit/apps/skysuit-mac/.build/debug/skysuit` or the app bundle's
`Contents/MacOS/skysuit`):

```bash
skysuit --version                       # version + build
skysuit --skins                         # installed skins + the active one
skysuit --skin hal-9000+b13             # the resolved skin
skysuit --glyph hal-9000 --state speaking --level 0.4 --out face.png
skysuit --lens | --transcript | --drawing | --capture
skysuit --settings                      # the Settings screen's saved state (never a key value)
skysuit --permissions                   # the four macOS permissions as JSON (preflight)
skysuit --debug [--last N] [--json]
skysuit --agent on|off                  # the guest agent's presence (experimental; small avatar beside the lens)
skysuit --stop                          # write the STOP signal
skysuit --wire <method> '[json]'        # one wire call on the stdio socket
skysuit --help
```

## 14. Plugins and user code

Drop-in plugins live one directory per plugin under `plugins/` (`plugin.json` + entry) — the
four spots are **driver · model · skin · tool** ([Plugin spots](plugin-spots)). Only plugins whose
id is listed in `config.plugins.enabled` are imported at startup (every other manifest is
discovered, never executed) and an entry must resolve inside the plugin's own directory.
User-created code has a runtime store, a bytes-bound trust gate and a portable bundle
(`yarn code`, [User-created code](user-code)).

`yarn code` is the CLI: `list`, `show`, `add`, `trust`, `export`, `import` — see
`docs/USER-CODE.md`.

## 15. Where everything lives

Under `<root>/<directories.data>/` (default `./data`):

| file | what it is |
|---|---|
| `wire.sock` | the wire (unix socket, mode 0600) |
| `transcript/live.json` | the live transcript ring the bubble reads |
| `transcript/agent.json` | the guest agent's chat rows (when it is on) |
| `transcript/spoken.jsonl` | spoken lines (echo matching for the mic) |
| `transcript/relations.json` | related-message pairs |
| `drawings/annotations.json` | the drawing-layer feed |
| `audio/spool/` | 250 ms 16 kHz mono PCM chunks from the app's capture backend |
| `audio/level.json` | the audio level feed |
| `audio/models/` | the audio models installed by `skysuit audio install` |
| `focus.jsonl` | the agent-view focus heat map |
| `devices.json` | the device registry (Mac host + phones) |
| `lens.json` | pieces the lens focus (`{focus}`) |
| `mute.json` | the mute gate |
| `status.json` | the agent status (`thinking` · `acting` · `paused` · `stopped` · `idle`) |
| `stop.json` | the STOP signal |
| `actions.jsonl` | the local action log |
| `session.jsonl` · `memory.md` | the built-in harness journal and memory (written by `yarn turn`) |
| `user-code/` | user-created code store ([User-created code](user-code)) |
| `api-keys.json` | the OpenRouter / Gemini / OpenAI / Anthropic keys saved by Settings → API Keys (0600) |
| `agent-keys.json` | per-agent custom keys (0600, keyed by roster agent id; wins for the active agent only) |

More detail: [Architecture](architecture), [Plugin spots](plugin-spots),
[Design decisions](decisions), [User-created code](user-code).

## 16. Limits

- **The built-in agent is work in progress — not an active feature yet.** `@skysuit/host` puts
  the parts together (`createHost`: config preset → model provider → dated `AgentState` →
  built-in tools + plugin tools → `AgentHarness`) and `yarn turn "<utterance>"` runs ONE
  end-to-end turn in the terminal, journaled to `<data>/session.jsonl` (memory in
  `<data>/memory.md`). The app's own host (in-process or sidecar) is still the next leg. With
  the `null` driver `see`/`act` refuse by name, and the turn's context is text-only unless
  `model.vision` is on.
- **The screen driver needs two permissions** — `plugins/screen-mac` answers `displays()` from
  CoreGraphics and carries ScreenCaptureKit frames (`screenshot`), the frontmost app's
  accessibility tree (`screen.ax`), and CGEvent pointer/keyboard input. Without Screen
  Recording / Accessibility granted to the process that runs Skysuit it refuses each by name
  with the System Settings remedy (`NullDriver` stays the fallback). Grant both and set
  `driver.adapter` to `screen-mac`.
- **STOP/safety** — a GLOBAL Escape monitor needs Accessibility granted; the risky-tool pause
  is timed, not a per-action approval prompt; the app's host is still the CLI (`yarn turn`)
  until the in-process host lands.
- **No standalone `skysuit mcp` command** yet — your client config spawns the bridge, or a
  driver does it for the built-in agent.
- **The bundled DMG** carries the suit plus its engines (the lens, the skins, the overlay, the
  drawing layer, the live captions, the menu bar, the local wire, the `skysuit` CLI,
  `whisper-cli`/`piper`, the in-app listener and the built-in agent host). It does not bundle
  **Node** (the CLI-backed parts need Node 22.13+ on your Mac), the audio models, or the
  screen/camera drivers — those come from the source tree.
