# GUI and HUD — the windows, the overlay, and walkthroughs

Skysuit puts two things on your Mac:

- **the GUI** — ordinary macOS windows you open when you need them: **Settings**, the
  **Permissions** screen, **Chat**, **Audio models**, and the **debug view**;
- **the HUD** — the overlay that floats on screen while the suit runs: the **avatar** (the lens),
  the **transcript**, the **working-on box**, the **timings panel**, **WHAT I SEE**, the
  **webcam**, the **live caption** and **audio level** layers, the **hotkey list**, the
  **version label**, and the **drawing layer**.

This page is the reference for both, followed by step-by-step walkthroughs.

## Contents

- [1. The menu-bar icon — every door](#1-the-menu-bar-icon-every-door)
- [2. The GUI — the windows](#2-the-gui-the-windows)
- [3. The HUD — the overlay](#3-the-hud-the-overlay)
- [4. Walkthroughs](#4-walkthroughs)
- [5. Where the settings live](#5-where-the-settings-live)

---

## 1. The menu-bar icon — every door

The Skysuit icon in the menu bar is the active skin's face (a small 18 pt glyph). Click it for
the whole menu — its top line is the version + build (`Skysuit 0.2.0 (build 229)`).

The menu is the skysuit-menubar layout: seven sections separated by a
hairline, top-down in the order below. Every toggle is ONE row with a ✓ while it is on.

**AGENT**

| item | what it does |
|---|---|
| `<name> agent` | on/off — the **guest agent** (*experimental*): a second agent that uses the suit the way you do — small avatar beside the lens, its own name and voice; the menu label uses `identity.name`. See [Architecture → The guest agent](architecture#the-guest-agent-experimental-a-second-agent-beside-the-lens) |
| Switch to ▸ | the agent roster — one row per agent on this Mac (✓ on the active one) · **New Agent…** |

**CONTROL**

| item | what it does |
|---|---|
| Active listening (⌘M) | ✓ while listening — toggles the mute gate |
| STOP | writes the STOP signal (Escape twice) |
| Disable skysuit (⌥⌘X) | everything off — every panel, the avatar and listening; press again to bring it back |

**SKIN**

| item | what it does |
|---|---|
| Skin ▸ | the installed skins · **Mixes ▸** (a mix with another skin, `b13 + hal-9000` · **Unmix**) · **Reload config & skins** (⌘R) |
| Skin options ▸ | **Menu bar icon ▸** (Skin icon / App wings icon) · **Reset avatar position** (notched skins) |

**VIEW**

| item | what it does |
|---|---|
| Avatar (⌥⌘A) | ✓ while shown — hides the avatar itself (the lens, the guest agent's avatar, the working-on box) |
| Hide all but the avatar (⌥⌘H) | ✓ clean view — hides every panel but the avatar and the working-on box; press again to restore |
| What the agent sees (⌘V) | ✓ the WHAT I SEE picture-in-picture |
| Webcam ▸ | **Webcam** (⌘W) ✓ the webcam picture-in-picture · **Webcam depth map** ✓ the colour-mapped depth picture over the webcam picture |
| Layers ▸ | **Overlay demo** ✓ a sample annotation on the drawing layer · **Drawing layer** ✓ the agent's drawings on screen · **Draw freehand (interactive)** (⌘D) ✓ makes the layer take the mouse · **Audio layer** ✓ the draggable mic-level waveform layer · **Live caption layer** ✓ the draggable live-caption layer |
| Workbar | ✓ the menubar strip under the mac menu bar |

**DEBUG**

| item | what it does |
|---|---|
| Debug view | ✓ the floating agent debug panel (ticks & turns) |
| Timings (debug) | ✓ on by default — gates the whole timings HUD (timings, cost, queue) |

**WINDOWS / SETTINGS**

| item | what it does |
|---|---|
| Chat… | opens the chat window |
| Settings ▸ | **Settings…** (⌘,) opens the Settings window · **Permissions…** opens the permissions screen · **Agents…** the agents pane · **Audio ▸** (**Audio models…** · **Audio stack…**) |

**ABOUT & FEEDBACK**

| item | what it does |
|---|---|
| Feedback ▸ | **Send feedback…** · **Report a bug…** |
| Request assistance… | let an agent assist this Mac (code + approval) |
| Assist another Mac… | help another Mac (assist id + 6-char code) |
| About Skysuit | version + build |
| Quit (⌘Q) | quits the app |

The app also shows a **Dock icon** (Skysuit's app icon). Clicking it brings up the Permissions
screen; right-clicking it gives a small menu — **Chat… · Audio models… · Permissions… ·
Settings…**.

### The system-wide hotkeys

| chord | action |
|---|---|
| ⌥⌘M | mute / unmute |
| ⌥⌘H | clean view — hide all but the avatar |
| ⌥⌘A | show / hide avatar |
| ⌥⌘X | disable skysuit — everything off |
| esc esc | STOP the agent (Escape twice within 1.5 s) |

The four chords are editable from the hotkey list (see §3.10); the `esc esc` STOP is fixed.

---

## 2. The GUI — the windows

### 2.1 Settings (⌘, or menu → Settings…)

One window in the shape of macOS System Settings: a sidebar of five panes and a detail pane.

- **Welcome** — the intro. Opens by itself once, on the first launch (after the Permissions
  screen). Three cards with live status — **Permissions** (`N of 4 allowed`), **API keys**
  (set / not set), **Model** (the current provider + model) — each with a button that jumps to
  its pane.
- **API Keys** — the two cloud provider keys: **OpenRouter API key** and **Google Gemini API
  key**. Paste the key, **Save** (Return also saves); **Remove** clears it; **Get key…** opens
  the provider's key page. The badge reads *Not set* / *Saved* / *Set in environment* — an
  environment variable wins over the saved file. Keys are kept in an owner-only file
  `<data>/api-keys.json` (mode 0600), never in `skysuit.config.json`.
- **Model** — pick the provider (**Local** · **OpenRouter** · **Google Gemini**), the **Model**
  name, and — for Local — the **Base URL** (default `http://127.0.0.1:11434/v1`, Ollama).
  **Save** writes the model block into `config/skysuit.config.json` (or
  `~/.skysuit/config/skysuit.config.json` for the bundled app) and
  keeps every other field intact. A hint line says if the chosen provider's key is missing.
- **Permissions** — the four grants at a glance with their live state; a button opens the full
  Permissions screen.
- **About** — version + build, the file paths, and **Open docs — skysuit.artzi.ai/docs**.

### 2.2 The Permissions screen (menu → Permissions…, or click the Dock icon)

Opens by itself on first launch. One window, four rows — the four macOS grants Skysuit uses:

| permission | what it buys |
|---|---|
| **Microphone** | hear your voice and the room — the capture spool, the live captions and the level under the lens |
| **Screen Recording** | see the screen (WHAT I SEE) and capture the computer's own audio |
| **Camera** | look at the room with the webcam and its depth map (the camera stays off while Skysuit is muted) |
| **Accessibility** | STOP with Escape twice, and let the agent click and type |

Each row names the exact switch — *System Settings → Privacy & Security → &lt;pane&gt; → turn on
Skysuit* — and has two buttons: **Ask macOS** (the system prompt, which also adds Skysuit to the
list) and **Open Settings** (the privacy pane itself). The screen re-checks every 0.75 s while
open, so a green ✓ appears beside a switch the moment it is allowed. Screen Recording is the one
macOS applies only after a quit and reopen (the row says so).

### 2.3 Chat (menu → Chat…, or the Dock menu)

A normal resizable window with the **whole conversation**, oldest first — every transcript day
file, the live ring, and the agent's own rows. Type in the composer at the bottom and press
Return (or **Send**): the message is written as a wearer utterance from the Mac's own device
(`Mac chat`), so the agent hears it exactly like a spoken turn, and its reply lands in the same
list.

### 2.4 Audio models (menu → Audio models…)

The listen + speak models — Whisper for hearing, Piper voices for speaking. The window runs the
same CLI as the terminal (`skysuit audio status` / `skysuit audio install`) and follows it: each
model's state, a progress bar while it downloads, a ✓ when done, the error text if one fails.
Models land in `<data>/models/audio` and are checked by size and sha256.

### 2.5 The debug view (menu → Show debug view)

A floating, resizable panel on the right side of the screen: the agent's ticks and turns, read
from `<data>/session.jsonl` — the same text `skysuit --debug` prints.

---

## 3. The HUD — the overlay

Everything below floats above your windows, on every Space and over full-screen apps. None of it
takes focus.

### 3.1 The avatar (the lens) — top centre

The active skin's face (HAL 9000's red ring, B13's CRT head, Cylon's scanner visor, a reticle for
the default — or a notch skin such as `notch-drop`). Its face shows the agent's state: a turning
arc while **thinking**, a reticle while **acting**. **Click the lens to toggle mute** — muted
means nothing is captured: the microphone spool stays empty and the camera is released. The suit
starts muted on first launch and remembers the state it was left in. Drag the avatar anywhere;
its place is saved, and the guest agent's small avatar and the working-on box follow it.

### 3.2 The working-on box — under the avatar

A small chip with 2–3 words of what the agent is working on right now — the head of the WORKING
list. It hides when nothing is in flight.

### 3.3 The transcript — under the avatar

The newest utterances as a stack of rows: speaker label + wrapped caption. A row's tag tells you
what it is:

| tag | meaning |
|---|---|
| **● LIVE** | the utterance being said right now (the interim caption, growing as the words are recognised) |
| **WILL ACT** | a closed utterance that addresses the agent — highlighted in the skin's accent |
| **ACKNOWLEDGED** | a row the agent took into account without acting on it |
| **TEXT** | a line put on screen without being said out loud (`speak:false`) |
| **ECHO** | the suit's own voice heard back through the microphone |
| **EVENT** | a non-speech event (e.g. a cough) |

Each closed row leaves on its own clock — 10 s after its own end. A closed row carries a
**replay speaker** button (hear the line again), an **acknowledge** button (mark it
ACKNOWLEDGED and skip its line — with a × to undo), and while the agent speaks its row the
words highlight karaoke-style.

### 3.4 The live caption layer

Your own live caption as its own draggable layer: while you speak it shows the interim mic
caption with an accent bar and the **● LIVE** tag; when the utterance closes, its final stays
until its own chat clock runs out, tagged **HEARD**; otherwise the layer rests as a small strip
with its state (*listening* / *muted*). Toggle in the menu → **Live caption layer**; drag it
anywhere.

### 3.5 The audio level layer

A small draggable panel with a travelling waveform whose bars follow the microphone level, in
the active skin's look. Toggle: menu → **Audio layer**.

### 3.6 The TIMINGS HUD — top left

The suit's measurements for the newest turn, live:

| row | what it is |
|---|---|
| **mic → text** | the catch leg: the microphone utterance's end to its final transcript |
| **wait for run** | the text to the agent run starting (ticks while queued) |
| **reply** | the run to the agent's reply line |
| **say → voice** | the reply line to the voice starting |
| **TOTAL** | end to end |
| **avg** | the running average (`n=… · total …`) |
| **COST** | the last credits reading time + `$ left` |
| **$/h** | the current hourly rate over the newest window |
| **last 1 h** · **last 3 h** · **last 24 h** | spend over those windows |
| **SPARK** | the sparkline window, **burn $/h** and **tokens/h** |
| **QUEUE** | `N waiting · M running`, the oldest age, and the waiting asks |
| **WORKING** | `N of M running` and the runs in flight — each with its title and what it is doing now (fast-lane items marked **FAST**) |

Drag it anywhere; its place is saved. The menu item **Timings (debug)** switches the whole panel
on and off (on by default).

### 3.7 WHAT I SEE — the agent's screen, top right

A picture-in-picture of the live desktop (captured in-app about once a second) with the agent's
focus points drawn as a heat map. Drag it by its background, resize it from the bottom-right
grip. A **vision on / vision off** pill in the picture's top-right corner switches the live
screen capture on and off; the menu item **What the agent sees** (⌘V) shows/hides the panel.
Position and visibility survive a relaunch.

### 3.8 The webcam — the room, its own picture-in-picture

The room camera with the face/object box and its focus reading; the **depth map** (warm = near,
cool = far) is painted over the picture by default (menu → **Webcam depth map** toggles it). Two
pills sit on the picture: **webcam on / webcam off** (top left — off releases the camera
altogether) and **depth on / depth off** (top right). The camera runs only while the suit is
unmuted and the panel is shown. Toggle: menu → **Webcam** (⌘W).

### 3.9 The version label — top left, under the Apple icon

`v0.2.0 · 229` in a fixed neutral grey with a slight drop shadow — readable on light and dark
backgrounds alike, never the skin's accent.

### 3.10 The hotkey list — bottom centre

Hover the pointer over the avatar and a strip appears above the bottom of the screen, listing
every system-wide chord (mute / unmute · clean view · show / hide avatar · disable skysuit ·
`esc esc` STOP the agent). Hold **Shift** while you leave the avatar and the strip stays
**pinned** open (with a ✕ to close it; the pin clears on the next hover-in → hover-out without
Shift). While pinned it is clickable: **click a row to record a new chord** (press the new
shortcut; Escape cancels). Edits are saved to `<data>/hotkeys.json` and registered at launch.

### 3.11 The drawing layer

The agent's annotations on screen — `rect`, `circle`, `path`, `arrow`, `component`, `image`,
with lifetimes `momentary` (fades after its TTL), `persistent` or `tracking`. It is
click-through by default; **⌘D** (menu → **Draw freehand (interactive)**) makes it take the
mouse: drag = a momentary freehand path, clicking a `callback` annotation logs the callback, a
`ui` annotation opens the UI drawer.

---

## 4. Walkthroughs

### Walkthrough A — first run: from app to a listening, answering suit

1. **Open Skysuit.app.** The menu-bar icon appears (and the Dock icon). On the very first
   launch the **Permissions** screen opens by itself.
2. **Allow the four grants.** For each row click **Ask macOS** (or **Open Settings** and flip
   the switch): *System Settings → Privacy & Security → Microphone / Screen Recording / Camera
   / Accessibility → turn on Skysuit*. A green ✓ appears as each one lands. Quit and reopen the
   app once for Screen Recording.
3. Close the Permissions screen — the **Settings** window opens on its **Welcome** pane (once).
   Its three cards show what is still missing.
4. **Pick the model** — Settings → **Model**: *Local* (Ollama at `http://127.0.0.1:11434/v1`,
   no key) or *OpenRouter* / *Google Gemini* (paste the key in **API Keys** first) → **Save**.
5. **Install the audio models** — menu → **Audio models…** → install the listen + speak models
   (Whisper, a Piper voice); wait for the ✓s.
6. **Unmute** — click the lens (or ⌥⌘M). The audio layer starts moving with your voice, and
   the live caption layer shows **● LIVE** as you speak.
7. **Turn the guest agent on** — menu → **`<name> agent`** (on by default). Its small avatar appears
   to the right of the lens. (Experimental — see [Architecture → The guest agent](architecture#the-guest-agent-experimental-a-second-agent-beside-the-lens).)
8. **Say "Hey &lt;name&gt;"** — the name from `identity.name` in the config. Your words show in
   the transcript tagged **WILL ACT**, the working-on box appears under the avatar, and the
   TIMINGS HUD starts its chain.
9. **Watch the reply** — it lands in the transcript as the agent's row (karaoke-highlighted
   while spoken) and is spoken in the active skin's voice.
10. **Prefer typing?** Menu → **Chat…**, type in the composer, press Return.

### Walkthrough B — watch what the agent is doing

1. The **working-on box** under the avatar gives the 2–3 word version.
2. The **TIMINGS HUD** (top left) gives the full picture: the turn's legs, the average, cost,
   the queue, and the WORKING list (`N of M running` with each run's title and its *doing*).
3. **What the agent sees** (⌘V) shows the live desktop with the agent's focus heat map; the
   **webcam** (⌘W) shows the room with the depth map.
4. Menu → **Show debug view** opens the ticks-and-turns panel from `session.jsonl`.
5. Menu → **Chat…** has the whole history, not just the last 10 seconds.

### Walkthrough C — get it out of the way (and back)

1. **⌥⌘H — clean view**: everything disappears except the avatar and the working-on box. Press
   again to restore.
2. **⌥⌘A — show / hide avatar**: hides the avatar itself (lens, the guest agent's avatar, working box).
3. **⌥⌘X — disable skysuit**: everything off — every panel, the avatar and listening. Press
   again to bring it back.
4. **Click the lens** (or ⌥⌘M) — mute. Muted = nothing captured; the camera is released.
5. **Escape twice** (within 1.5 s) — STOP the agent mid-turn. The menu item **STOP (Escape
   twice)** and `skysuit --stop` do the same.

### Walkthrough D — arrange the HUD the way you like

1. **Drag** the avatar (the guest agent's avatar and the working-on box follow), the timings HUD, the
   live caption layer, the audio layer, WHAT I SEE (by its background) and the webcam.
2. **Resize** the two picture-in-pictures from their bottom-right grip.
3. Every position and size is saved — the layout survives a relaunch.
4. **Hover the avatar** to see the hotkey list; hold **Shift** while leaving to pin it; click a
   row to record a new chord; ✕ closes it.
5. Menu → **Timings (debug)** hides/shows the timings panel; **Audio layer** and **Live caption
   layer** toggle their layers; **What the agent sees** and **Webcam** toggle the two PiPs.

### Walkthrough E — change the look (skins)

1. Menu → **Skin ▸** — pick a skin (`hal-9000`, `b13`, `cylon`,
   `notch-drop`, `notch-wings`, `notch-pod`, `te-lcd`, `te-paper`, …). It repaints at once: the
   lens, the menu-bar icon and the HUD's colours all follow the active skin.
2. Pick **Mix: … + &lt;skin&gt;** to combine two; **Unmix** goes back to the first.
3. Edit a skin's `skins/<id>/skin.json` or `identity.skin` and save, or menu → **Reload config &
   skins** (⌘R) — no rebuild needed.

### Walkthrough F — give it the screen and the room (and take them back)

1. **What the agent sees** (⌘V): the live desktop and the focus heat map. The **vision on /
   vision off** pill in the picture turns the live screen capture off/on.
2. **Webcam** (⌘W): the room picture with the depth map; the **webcam on / webcam off** pill
   releases the camera; the **depth on / depth off** pill turns the depth picture off.
3. Hiding the webcam panel or muting the suit stops the camera altogether (the camera light
   goes off).

---

## 5. Where the settings live

Under `<root>/<directories.data>/` (default `./data`), next to the rest of the runtime files:

| file | what it holds |
|---|---|
| `api-keys.json` | the OpenRouter / Gemini keys (owner-only, 0600) |
| `permissions-shown.json` · `settings-intro-shown.json` | the two one-shot first-run markers |
| `hotkeys.json` | the four edited system-wide chords |
| `mute.json` | the mute gate |
| `agent-pick.json` | the guest agent on/off (absent = on) |
| `lens-panel.json` · `timings-panel.json` · `audio-layer.json` · `live-caption.json` · `agentview.json` · `cameraview.json` | the HUD panels' saved positions/sizes |
| `agentview-visible.json` · `cameraview-visible.json` · `vision.json` · `camera/enabled.json` | the PiPs' shown/hidden and on/off switches |
| `timings.json` | the feed the TIMINGS HUD reads (written by the suit's measurement script) |
| `transcript/live.json` · `transcript/agent.json` · `transcript/<YYYY-MM-DD>.jsonl` | the transcript rows the HUD and the Chat window read |
| `drawings/annotations.json` | the drawing-layer feed |
| `camera/presence.json` · `camera/depth.json` | the webcam's focus reading and depth picture |
| `status.json` · `stop.json` | the agent status the avatar paints, and the STOP signal |

The model provider + model name live in `config/skysuit.config.json` (Settings → Model writes
it). More detail: [the Guide](guide) (install, use, wire) and
[Architecture](architecture).
