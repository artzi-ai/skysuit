# Install Skysuit — zero to hero

This is the step-by-step installation guide: from a Mac with nothing on it to a running Skysuit
suit — the avatar under your notch that hears you, shows live captions, draws on the screen and
speaks. Every step is one screen, with a picture of what you should see.

There are two ways to install:

- **The DMG (this guide, steps 1–6)** — the quickest: download, drag to Applications, get past
  macOS's one-time warning, allow permissions, turn it on. About two minutes; no terminal.
- **[From source](#7-from-source-the-full-stack)** — the full stack, for Intel Macs, development,
  and the screen/camera drivers (see step 5 for what the DMG does and does not carry).

> **Requirements:** a Mac with **Apple Silicon (arm64)** and **macOS 13 or newer** for the DMG.
> The build is **ad-hoc signed** — no Apple Developer ID, not notarised — and the disk image
> itself is not signed, so macOS stops the first open. Step 3 is how you allow it; that is
> **once per download** (a new build is a new copy, so macOS asks again). Once the release is
> signed and notarised, step 3 disappears. The audio stack (Audio models…, live
> captions) and the in-app agent host also need **Node 22.13+** on your Mac — Skysuit does not
> bundle Node (see step 5: `brew install node`, or https://nodejs.org).

---

## 1. Download Skysuit

Go to **[skysuit.artzi.ai](https://skysuit.artzi.ai)** and click **Download**, or fetch the disk
image directly:

**[Skysuit-0.2.27.dmg](https://skysuit.artzi.ai/media/app/Skysuit-0.2.27.dmg)** (about 100 MB; all
releases and builds: https://github.com/artzi-ai/skysuit/releases)

The file lands in your **Downloads** folder. Your browser tags it with macOS's *quarantine* flag —
that flag is what makes macOS check the app on first launch (step 3); a file fetched from a
terminal (`curl`) carries none. If the browser asks whether the site may download files, allow
it. Double-click the DMG to open it.

## 2. Drag Skysuit into Applications

The disk image opens this window — the Skysuit icon on the left, the **Applications** folder on
the right:

![The Skysuit disk image window — drag Skysuit into Applications](https://skysuit.artzi.ai/media/app/install/01-dmg-window.png)

**Drag Skysuit onto Applications.** That copies the app into your Applications folder. After the
copy finishes, eject the disk image (the ⏏ beside "Skysuit 0.2.27" in the Finder sidebar).

## 3. First launch: allow Skysuit past Gatekeeper (once per download)

Open **Applications** and double-click **Skysuit**. Because the build is ad-hoc signed, macOS
stops the first open with an "unverified" dialog:

![macOS's first-launch dialog — "Open Skysuit?" — Apple is not able to verify that it is free from malware; the Open Anyway button is outlined in red](https://skysuit.artzi.ai/media/app/install/02-gatekeeper-dialog.png)

**What the dialog says:** *"Apple is not able to verify that it is free from malware that could
harm your Mac or compromise your privacy. Don't open this unless you are certain it is from a
trustworthy source."* — Skysuit is open source (MIT); the source is
https://github.com/artzi-ai/skysuit. Clicking **Move to Trash** would delete the app.

> **The blue default button on this dialog is Move to Trash.** Pressing Return would delete
> Skysuit — click **Open Anyway** instead (the gray button, outlined in red in the picture).

Allow it — **in the pictures the button to click is outlined in red and pointed at by an arrow**; which of these is yours depends on the screens you see:

1. **The dialog carries an Open Anyway button** — click **Open Anyway** on the dialog, confirm
   with your password or Touch ID, and open Skysuit again. **Done — go to step 4.**
2. **The dialog only offers Done and Move to Trash** — click **Done**, then open **System
   Settings → Privacy & Security** and scroll down to **Security**. macOS lists *"Skysuit" was
   blocked to protect your Mac* with an **Open Anyway** button:

   ![System Settings → Privacy & Security → Security: "Skysuit" was blocked to protect your Mac — the Open Anyway button is outlined in red](https://skysuit.artzi.ai/media/app/install/03-gatekeeper-settings.png)

   Click **Open Anyway**, authenticate with your password or Touch ID, then open Skysuit again.
3. **Right-click → Open** (older macOS) — in Applications, right-click (or Control-click)
   **Skysuit** → **Open**, then click **Open** again in the dialog.
4. **From a terminal (any macOS)** — the same thing in one line:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Skysuit.app
   ```

**This comes back for a new download.** The allowance belongs to that copy of the app: each new
DMG you download is a new copy, so macOS asks once more.

**Why this happens:** macOS will not open an app it cannot identify — the build is ad-hoc signed
(no Apple Developer ID) and not notarised, and the disk image itself is not signed. Saying
**Open Anyway** once (or removing the quarantine flag) is the whole fix. When the release is
signed with an Apple Developer ID and notarised, this step and its dialog disappear.

Once allowed, Skysuit opens like any other app: the Skysuit icon appears in the **menu bar** and
the **Dock**, and the avatar shows up under your notch.

## 4. The Permissions screen

The first time Skysuit opens, it shows the **Permissions** screen:

![The Skysuit Permissions screen — four rows: Microphone, Screen Recording, Camera, Accessibility](https://skysuit.artzi.ai/media/app/install/04-permissions.webp)

There are four permissions. Each row names the exact switch in **System Settings → Privacy &
Security** and has two buttons: **Ask macOS** (shows the system prompt) and **Open Settings**
(opens the right pane). A green ✓ appears beside a row as soon as its switch is on.

| permission | what it lets Skysuit do | without it |
|---|---|---|
| **Microphone** | hear your voice and the room — live captions and the avatar's voice wave | the suit cannot hear you |
| **Screen Recording** | see the screen (WHAT I SEE) and capture the computer's own audio | it cannot see the screen; the mic still works |
| **Camera** | the webcam picture and its depth map (the camera stays off while muted) | no webcam view |
| **Accessibility** | STOP with Escape twice; let the agent click and type | STOP via Escape is unavailable |

**None of the four is required to open the app** — Skysuit keeps running and reports what is
missing when a feature needs a permission. **Screen Recording** is applied by macOS only after
you **quit and reopen** Skysuit (the row says so).

Close the Permissions screen. The **Settings** window opens on its **Welcome** pane; you can
re-open either screen any time: menu-bar icon → **Permissions…** / **Settings…**, or click the
Dock icon.

![Skysuit Settings → Welcome — one card each for Permissions, API keys, Model, Audio, Agent and Telemetry, each stating what is ready and what is not](https://skysuit.artzi.ai/media/app/install/05-welcome-pane.png)

The **Welcome** pane is the checklist: each card says whether that part of Skysuit is ready on
this Mac and what it needs. (The screenshot is from a Mac where the four permissions are
granted and a local model server is running; on a fresh Mac the cards that need a permission
or a server read red until you do them.)

## 5. What the DMG is, and what to do next

The DMG is **the suit plus its engines**: the lens under the notch, the skins, the drawing
layer, the overlay, the live captions pane, the menu bar and the local wire — with the
`skysuit` CLI, the speech engines (`whisper-cli`, `piper`), the in-app listener and the
built-in agent host in `Contents/Resources`, and the agent setup + API-key wizard.

It does **not** carry:

- **Node** — the CLI-backed parts (the **Audio models…** window, live captions, the agent host)
  run on **Node 22.13+**, which you install yourself as part of the setup (`brew install node`,
  or the installer at https://nodejs.org). Without it the window reads *"node was not found —
  install Node 22.13+ or set SKYSUIT_NODE"*. On first startup Skysuit looks for Node where it
  actually lives (PATH, Homebrew, `/usr/local`, nvm, fnm, asdf, volta): one working runtime is
  used automatically, several are confirmed with you (newest first), and the choice is saved in
  `<data>/node.json` (SKYSUIT_NODE still overrides it) — `skysuit --nodes` prints what was found;
- **the audio models** — the **Audio models…** window downloads them and checksum-verifies
  each one (Whisper small for speech recognition, Piper voices for the suit's voice);
- **the screen / camera drivers** (`plugins/screen-mac`, `plugins/camera-mac`) — from the
  source install (step 7).

And **no API key is asked for**: the default model preset is `Local` — an OpenAI-compatible
endpoint running on this Mac (e.g. Ollama at `http://127.0.0.1:11434/v1`), which the DMG does not
install. So after step 4, open **menu-bar icon → Settings…** and:

- **API Keys** — paste an **OpenRouter** or **Google Gemini** key and press **Save** if you will
  use a cloud model; or
- **Model** — pick **Local** and run Ollama (or another OpenAI-compatible server) on this Mac, or
  pick **OpenRouter** / **Google Gemini** with your key.

![Skysuit Settings → API Keys — OpenRouter API key and Google Gemini API key, both "Not set", each with Get key… and Save](https://skysuit.artzi.ai/media/app/install/06-api-keys-pane.png)

The **API Keys** pane is where a cloud key goes — stored in an owner-only file under your
`~/.skysuit/data/`, never in the config file. Both keys read **Not set** on a fresh install.

The **Welcome** pane's green "Local needs none" is about API keys only — a `local` preset still
needs a model server answering on this Mac.

Full detail on agents and audio: [Getting started](getting-started) § 3 and § 4.

## 6. Turn it on: click the avatar and speak

1. **Click the avatar** under your notch. That unmutes the suit: it starts listening.
   **⌥⌘M** does the same from anywhere. On a first launch the suit starts muted; click again to
   mute.
2. **Speak.** The wave under the avatar follows your voice; your words appear as live captions.
3. **The agent answers** — in the transcript and in the **Chat** window (menu-bar icon → Chat…).
   Prefer typing? Type in the Chat window's composer and press Return.
4. **STOP is always there** — press **Escape twice** (within 1.5 s), or menu-bar icon → STOP.

What works from the DMG: the avatar, the skins, the waveform, the drawing layer, the HUD and
the live caption pane. Live captions need Node 22.13+ and the audio models (step 5, **Audio
models…**), and an answer needs an agent configured in the wizard (or the source install).

## 7. From source (the full stack)

For Intel Macs, live captions, and an agent that answers:

```bash
xcode-select --install                                   # Xcode Command Line Tools
# Node 22.13+ and Yarn 4 (packageManager: yarn@4.18.1) are required
git clone https://github.com/artzi-ai/skysuit.git
cd skysuit
yarn install
yarn build          # build every package
yarn mac:build      # build the Mac app
```

Then, from the same checkout:

```bash
cp config/skysuit.config.example.json config/skysuit.config.json
brew install whisper-cpp && pip3 install piper-tts        # the two speech engines
yarn skysuit audio install                                # the speech models
yarn listen                                               # voice → live captions
yarn turn "what's on my screen?"                          # one agent turn
```

Every flag, config field and driver (built-in, Claude Code, Codex, or your own agent over the
wire): [the technical guide](guide) and [Getting started](getting-started).

## Troubleshooting

- **"Skysuit is damaged and can't be opened"** or **"cannot be opened because it is from an
  unidentified developer"** — the one-time Gatekeeper step in [3](#3-first-launch-allow-skysuit-past-gatekeeper-once-per-download)
  was not completed; repeat it (or run the `xattr` command).
- **The app opens, but nothing answers** — open **menu-bar icon → Settings…**: check **API Keys**
  (OpenRouter / Gemini) or that a local model server is running for the `Local` preset.
- **The audio bars move when I speak, but no words appear** — the bars are the microphone level
  meter (Microphone permission is enough for that). Live captions need the listener and a speech
  model: Node 22.13+ on your Mac, then install the models in **Audio models…** (`yarn listen` +
  `yarn skysuit audio install` from the source install).
- **No camera picture** — Camera permission; the camera stays off while Skysuit is muted.
- **Escape twice does nothing** — Accessibility permission.

## Where to go next

- [Getting started](getting-started) — the five-step tour: download → agent → audio → talk.
- [GUI and HUD](gui-and-hud) — every window, overlay and walkthrough.
- [The technical guide](guide) — source install, config reference, the wire protocol, MCP.
- [Connect your agent](connect-claude-code) — Claude Code, ChatGPT/Codex, Grok, Perplexity, any
  MCP client.
