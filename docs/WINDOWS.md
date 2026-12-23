# Skysuit on Windows (arm64)

Skysuit on **Windows 11 (arm64)**: the same TypeScript core the Mac app runs, a Windows screen
driver (`screen-win`), SAPI voice out, the local wire over a named pipe, and an always-on-top
bubble that draws the active skin's face.

> **First package (0.0.1) — a preview, not a parity build.** It is a zip, not an installer, and
> it is **unsigned** (SmartScreen may warn on first run). The shell is the first light: a bubble,
> the core, the wire and the screen driver. Read [What is not here yet](#what-is-not-here-yet)
> before you expect the Mac app's full surface.

## Contents

- [0. What you need](#0-what-you-need)
- [1. Extract the package](#1-extract-the-package)
- [2. Point it at a model](#2-point-it-at-a-model)
- [3. Start it](#3-start-it)
- [4. Check the screen tools](#4-check-the-screen-tools)
- [Configuration](#configuration)
- [What works](#what-works)
- [What is not here yet](#what-is-not-here-yet)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)

---

## 0. What you need

- **Windows 11 on arm64** (Snapdragon X / Windows Dev Kit). The binaries in this package are
  arm64 only — x64 is not included.
- An OpenAI-compatible **model endpoint**: Ollama on this PC (`http://127.0.0.1:11434/v1`, the
  default) or any remote endpoint with a key.
- Nothing else: Electron, Node, PowerShell (built into Windows) and the screen driver are
  bundled. No admin rights, no permission prompts — Windows has no screen-recording gate.

The Windows zip is a **preview package** (0.0.1, about 190 MB) and is not on the site's Download
button yet — that is still the macOS DMG: [Install Skysuit](install).

## 1. Extract the package

Unzip `Skysuit-Windows-arm64-0.0.1.zip` to a folder you can write to, for example:

```
C:\Users\<you>\Skysuit-Windows-arm64-0.0.1
```

Do not run it from inside the zip — `root\data` must be writable.

What is in the folder:

| path | what |
|---|---|
| `Skysuit.cmd` | Start the suit: `electron\electron.exe skysuit-win --root=root` (the bubble + the core). `--utter="one sentence"` runs one turn on launch and exits after it settles. |
| `Skysuit-turn.cmd` | A headless turn over the same core, no window: `Skysuit-turn.cmd "what is on my screen?" --json` |
| `skysuit-win/` | The Electron shell: `main.cjs` (bubble window, wire server, core), `preload.cjs`, `renderer.html`, `core-shell.bundle.mjs` (the TS core), `wire-shell.bundle.mjs` |
| `electron/` | Electron 45.8.2 (win32-arm64, official build, unmodified) |
| `node/` | `node.exe` v22.22.2 (win-arm64) — used by `Skysuit-turn.cmd` |
| `root/` | Your Skysuit root: `config/skysuit.config.json`, `skins/` (10 public skins), `plugins/screen-win/`, `data/` (created on the first turn) |

If Windows SmartScreen warns ("Windows protected your PC") on first launch, the build is
unsigned: **More info → Run anyway**.

## 2. Point it at a model

Edit `root\config\skysuit.config.json`:

```json
"model": {
  "provider": "local",
  "model": "qwen3.6:27b-coding-mxfp8",
  "baseUrl": "http://127.0.0.1:11434/v1"
}
```

- **Ollama on this PC**: set `model` to a model you have pulled (`ollama list` shows the names;
  `ollama pull qwen2.5:7b-instruct` is a small starter).
- **A remote OpenAI-compatible endpoint**: set `baseUrl` and `model.model`, and put the key in
  the environment (`OPENROUTER_API_KEY` / `GEMINI_API_KEY`) or in `root\data\api-keys.json` —
  the same file the Mac app's Settings → API Keys pane writes, read under the environment
  ([Architecture](architecture)).
- To let the agent look at screenshots, add `"vision": true` to `model` — with a vision-capable
  model.

## 3. Start it

Double-click **`Skysuit.cmd`**.

- A **220×240 transparent bubble** appears at the top-centre of the primary display, drawing the
  face of the skin named by `identity.skin` (`cylon` by default — see `root\skins\`).
- A console window opens for the Electron shell — closing it closes the suit.
- Add `--utter="Say hello in one short sentence."` to the command to run one turn on launch (it
  exits by itself when the turn settles).

No window? Run a headless turn to check the core:

```
Skysuit-turn.cmd "Say hello in one short sentence." --json
```

It prints the turn record (`reply`, `toolCalls`, `elapsedMs`).

`root\data\` is written on the first turn: `status.json` (the live face state), the transcript,
observations/screenshots, and the journal.

## 4. Check the screen tools

With `driver.adapter: "screen-win"` in the config (it is the default), ask a question that
needs the screen:

```
Skysuit-turn.cmd "What is on my screen? Take a screenshot and describe it." --json
```

With a vision-capable model the reply describes the real desktop. `root\data\observations\`
holds the frame the model saw; `root\data\status.json` holds the live face state;
`root\data\transcript\` holds the words.

The screen driver implements `displays`, `screenshot`, `windows`, `movePointer`, `click`, `drag`,
`key`, `typeText` and `placeWindow`. `accessibilityTree` is not implemented — it refuses by name.

## Configuration

`root\config\skysuit.config.json`:

```json
{
  "preset": "local",
  "model": { "provider": "local", "model": "qwen3.6:27b-coding-mxfp8",
             "baseUrl": "http://127.0.0.1:11434/v1", "vision": false },
  "driver": { "adapter": "screen-win" },
  "identity": { "name": "Skysuit", "skin": "cylon", "agentSkin": "cylon", "pronunciations": [] }
}
```

- `identity.skin` picks the face from `root/skins/<id>/skin.json`. Shipped ids: `b13`, `cylon`,
  `hal-9000`, `notch-drop`, `notch-drop-compact`, `notch-pod`, `notch-wings`, `te-lcd`,
  `te-paper`, `wheatley`. An unknown id falls back to the lens face.
- `driver.adapter: "screen-win"` enables the screen tools.

## What works

- **One real agent turn through the core on Windows**: the model replies and any tool it calls
  runs.
- **The bubble**: transparent, frameless, always-on-top, top-centre; follows
  `root/data/status.json`.
- **Voice out via SAPI** (`voice.speak`) — needs an audio output device (in a VM: add one).
- **The screen driver** `screen-win` (above), including screenshots a vision model can read.
- **The wire**: the TS `WireServer` on the root-derived named pipe `\\.\pipe\skysuit-wire-<sha8>`
  — `ledger`, `mark-handled`, `say`, `draw`, `observe`, `watch`, and `utter`.

## What is not here yet

- **No captions window, tray icon, global hotkey, click-through when idle, or text input box** —
  utterances come from `--utter=` or the wire.
- **No voice in** — no microphone capture or speech recognition. Voice out only.
- **Only three faces are drawn by the bubble so far** (`cylon`, `hal-9000`, and a generic lens
  fallback); the other shipped skins' designs are not rendered yet.
- **No NSIS installer** — this zip only. Unsigned and unnotarised: SmartScreen may warn on first
  run (**More info → Run anyway**); there is no code-signing certificate yet.
- **No auto-update**, and no claim of macOS parity.

## Troubleshooting

| symptom | cause / fix |
|---|---|
| bubble draws a plain lens, no face | `identity.skin` names a skin missing from `root\skins\` — pick a shipped id |
| `Skysuit-turn.cmd` returns a connection error | the model endpoint is not answering at `model.baseUrl` — start Ollama or fix the URL |
| `voice.speak` fails | no audio output device (in a VM: add an audio device) |
| SmartScreen blocks the `.cmd` | unsigned build: **More info → Run anyway** |
| `screenshot` refuses | the session must be interactive (a locked screen refuses by name) |

## Uninstall

Delete the folder. Nothing is installed outside it — no registry entries, no services.

## Where this comes from

Built and verified on a Windows 11 ARM64 VM (fresh extract, one headless turn and the bubble):
the provenance — shell and core bundles from the `skydive` repo, the `screen-win` driver, the
public skins, Electron 45.8.2 and Node 22.22.2 — is recorded in the package's `README.md`.
Licence: MIT, same as Skysuit.

## Where to go next

- [Getting started](getting-started) — the Mac app tour (download → agent → audio → talk).
- [Architecture](architecture) — the core, the config, the wire, the keys.
- [GUI and HUD](gui-and-hud) — the Mac app's windows and overlay (not on Windows yet).
