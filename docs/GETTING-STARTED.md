# Getting started

Skysuit is a macOS app: an avatar under the notch with screen capture, speech input, a drawing
overlay and voice output.

Skysuit is the **suit**; you choose the **agent** that wears it. This page covers download
through to a running suit in five steps.

> **Want pictures?** The dedicated [installation guide](install) walks the same
> download-and-first-launch steps with a screenshot of every screen.

> **Status: experimental early build.** The app, the skins, the overlay, the live captions and
> the local wire all work. The built-in agent still runs one turn at a time from the source tree
> (see [3. Configure your agent](#3-configure-your-agent) and the
> [technical guide](guide) for the details), and the in-app agent host is the next leg.

## Contents

- [1. Download the app](#1-download-the-app)
- [2. Install and permissions](#2-install-and-permissions)
- [3. Configure your agent](#3-configure-your-agent)
- [4. Audio setup](#4-audio-setup)
- [5. Turn it on: click the avatar and speak](#5-turn-it-on-click-the-avatar-and-speak)
- [Where to go next](#where-to-go-next)

---

## 1. Download the app

Skysuit runs on **macOS 13 or newer**, **arm64 (Apple Silicon)** — the DMG is an arm64 build only;
Intel Macs need the source install (see [the technical guide](guide)).

**Download the DMG:** [Skysuit-0.2.27.dmg](https://skysuit.artzi.ai/media/app/Skysuit-0.2.27.dmg)
(all releases: https://github.com/artzi-ai/skysuit/releases).

Open the DMG and drag **Skysuit.app** onto the **Applications** folder link in the window —
the arrow points the way.

> **The DMG carries the suit and its engines** — the lens, the skins, the overlay, the drawing
layer, the live captions pane, the menu bar, the local wire, the `skysuit` CLI, `whisper-cli` /
`piper`, the in-app listener and the built-in agent host — but **not Node**: the CLI-backed parts
(the **Audio models…** window, live captions, the agent host) need **Node 22.13+** installed on
your Mac (`brew install node`, or https://nodejs.org). The audio models themselves are
downloaded by the **Audio models…** window; the screen/camera drivers come from the source tree
([3](#3-configure-your-agent), [4](#4-audio-setup)).

## 2. Install and permissions

1. **Open Skysuit** from your Applications folder. The Skysuit icon appears in the menu bar and
   in the Dock.
   The build is **ad-hoc signed** (not notarised), so macOS stops the first open with an
   unverified-developer message. Allow it **once** — the screens you see decide which route:
   - **The dialog offers Open Anyway** (*"Open "Skysuit"?"*) — click **Open Anyway**, confirm
     with your password or Touch ID, then open Skysuit again.
   - **The dialog only offers Done and Move to Trash** — click **Done**, then open **System
     Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** beside the
     *"Skysuit" was blocked to protect your Mac* notice; confirm with your password or Touch ID,
     then open Skysuit again.
   - **Right-click → Open** (older macOS) — **right-click (or Control-click) Skysuit.app →
     Open**, then **Open** once more in the dialog.
   - **Any macOS, from a terminal** — `xattr -dr com.apple.quarantine /Applications/Skysuit.app`,
     then open the app.
2. **The Permissions screen opens by itself on first launch.** It has four rows. Each row names
   the exact switch in System Settings → Privacy & Security and has two buttons: **Ask macOS**
   (shows the system prompt) and **Open Settings** (opens the right pane). A green ✓ appears as
   soon as a switch is on.

   | permission | what it lets Skysuit do | without it |
   |---|---|---|
   | **Microphone** | hear your voice and the room — live captions and the avatar's voice wave | the suit cannot hear you |
   | **Screen Recording** | see the screen (WHAT I SEE) and capture the computer's own audio | it cannot see the screen; the mic still works |
   | **Camera** | the webcam picture and its depth map (the camera stays off while muted) | no webcam view |
   | **Accessibility** | STOP with Escape twice; click and type for the agent | STOP via Escape is unavailable |

3. **Permissions are optional.** None of the four is required to open the app — Skysuit still
   runs and reports what is missing when a feature needs a permission.
   Screen Recording is the one macOS applies only after you quit and reopen Skysuit (the row
   says so).
4. **Close the Permissions screen** — the **Settings** window opens on its **Welcome** pane
   (once). You can re-open either screen any time: menu-bar icon → **Permissions…** /
   **Settings…** (⌘,), or click the Dock icon.

## 3. Configure your agent

Skysuit is the face, the ears and the voice — an agent needs to be behind them. Pick one of
three:

### A. The built-in agent — the simplest (start here)

Open the menu-bar icon → **Settings…** (⌘,):

1. **API Keys** — if you use a cloud model, paste an **OpenRouter** key or a **Google Gemini**
   key and press **Save** (the pane links to where to get each one). Keys are stored locally in
   an owner-only file, never in the config file. **No key is needed for a local model.**
2. **Model** — pick **Local** (an Ollama endpoint on this Mac, default
   `http://127.0.0.1:11434/v1`), **OpenRouter** or **Google Gemini**; type the model name (each
   provider has a sensible default); **Save**.
3. The built-in agent is configured. In today's early build it runs one turn at a
   time from the source tree: `yarn turn "what's on my screen?"` (see the
   [technical guide](guide) for the source install and the other drivers).

### B. Want to use Claude or Codex instead?

If the **Claude Code CLI** (`claude`) or the **Codex CLI** (`codex`) is installed and signed in
on this Mac (`claude auth` / `codex login`), Skysuit can let that CLI wear the suit — no API key
needed in Skysuit, it uses the CLI's own login.

Add one line to your Skysuit config (`config/skysuit.config.json` in a checkout, or
`~/.skysuit/config/skysuit.config.json` for the app):

```json
"agent": { "driver": "claude" }
```

or `"driver": "codex"`. The CLI then gets the suit's tools (see the screen, point and click,
type, draw, speak) through Skysuit's MCP bridge. Exact paths and options: the
[technical guide](guide#10-mcp-the-suit-as-an-mcp-server).

### C. Want something else — your own agent?

Any agent can wear Skysuit over its **local wire** (a small JSON protocol on
`<data>/wire.sock`) or through the **MCP server**. The
[technical guide](guide) has the protocol, the methods, the wire CLI, an external-agent recipe
and the MCP client config.

**Platform guides — one simple setup each:** [Claude Code](connect-claude-code) ·
[ChatGPT and Codex](connect-chatgpt-codex) · [Grok](connect-grok) ·
[Perplexity](connect-perplexity) · [any MCP client](connect-other-mcp-clients).

## 4. Audio setup

Skysuit hears you through the microphone and speaks in the active skin's voice. The listening
and speaking models are **local** — they run on this Mac, nothing goes to the cloud.

1. **Install the audio models** — menu-bar icon → **Audio models…**: the window lists the
   models and installs them (unmuting picks up the configured ones). The default set is
   *Whisper small* for speech recognition (multilingual, English + Hebrew) and the *Piper*
   voices for the suit's voice (English *amy*, Hebrew *noa*). Each row shows a progress bar
   and a ✓ when it is installed and checksum-verified.
   From the terminal: `yarn skysuit audio install` (same install, `yarn skysuit audio status`
   shows what is on disk).
2. **Two small engines** do the work — `whisper-cli` (whisper.cpp) and `piper` (piper-tts).
   The DMG bundles both in `Contents/Resources`; a source install needs them on your PATH
   (`brew install whisper-cpp`, `pip3 install piper-tts`) — the Audio models window's status
   line says whether they are found.
3. **The listener turns your voice into captions.** From the source tree, `yarn listen` reads
   the audio the app captures and writes the dated transcript (live captions and the
   **WILL ACT** marks your agent reads).
4. Notes: the app captures audio **only while unmuted** (next section) and writes it to
   `<data>/audio/spool/`; its microphone level drives the avatar's wave. In the bundled DMG the
   Audio models window runs the bundled CLI — it needs **Node 22.13+** on your Mac (Skysuit does
   not bundle Node; `brew install node`, or https://nodejs.org).

## 5. Turn it on: click the avatar and speak

Once your agent is configured:

1. **Click the agent avatar** — the face under your notch (the "lens"). That turns listening
   **on**: the suit is unmuted and starts hearing you. **⌥⌘M** does the same from anywhere.
   Click it again to mute; on a first launch the suit starts muted. (The app picks up the mute
   state it was left in.)
2. **Speak.** The avatar's wave follows your voice and your words appear as live captions under
   the avatar. Lines addressed to your agent are marked **WILL ACT**.
3. **Your agent answers** — its reply lands in the transcript (spoken in the suit's voice) and
   in the **Chat** window (menu-bar icon → Chat…). Prefer typing? Type in the Chat window's
   composer and press Return.
4. **STOP is always there** — press **Escape twice** (within 1.5 s), or menu-bar icon → STOP.

## Where to go next

- **GUI and HUD** — the app's windows, the on-screen overlay elements, and step-by-step
  walkthroughs: [GUI and HUD](gui-and-hud)
- **Wire your own agent** — the deep technical guide (install from source, config reference,
  the wire protocol and CLI, MCP, the codex/claude drivers, audio, where everything lives):
  [the technical guide](guide)
- **Platforms** — connect the agent you already use: [Claude Code](connect-claude-code),
  [ChatGPT and Codex](connect-chatgpt-codex), [Grok](connect-grok),
  [Perplexity](connect-perplexity), [any MCP client](connect-other-mcp-clients)
- **Advanced topics** — [Architecture](architecture), [Plugin spots](plugin-spots),
  [User-created code](user-code), [Design decisions](decisions)
- The code, releases and issues: https://github.com/artzi-ai/skysuit
