# Connect ChatGPT and Codex to Skysuit

Wire **the ChatGPT desktop app, the Codex CLI or the Codex IDE extension** to Skysuit so your
agent can see the screen, click and type, draw on it and speak — over Skysuit's local MCP
server. The three share one MCP configuration on this Mac (`~/.codex/config.toml`), so you set
it up once.

> **Not on chatgpt.com:** ChatGPT on the web connects to *remote* MCP servers through plugins,
> not to a local stdio server. Use the desktop app or the Codex CLI for the suit.

## Before you start

1. **Skysuit is running.** Install the app first: [Getting started](getting-started).
2. **A built checkout of the Skysuit repo** — the MCP bridge is a small Node program in the
   repo (`skysuit/packages/agent/dist/drivers/mcp.js`); the DMG app does not ship it yet.

   ```bash
   git clone https://github.com/artzi-ai/skysuit.git ~/skysuit
   cd ~/skysuit
   yarn install
   yarn build
   ```

3. **Node 22.13+** on your PATH.

Know your suit's data dir (where `wire.sock` lives):

| how you run Skysuit | data dir |
|---|---|
| the DMG app (`/Applications/Skysuit.app`) | `/Users/<you>/.skysuit/data` |
| from a checkout (`yarn skysuit dev`) | `<checkout>/data` |

## 1. Add the Skysuit MCP server

Add this table to `~/.codex/config.toml` (the ChatGPT desktop app's **Settings → MCP servers →
Add server** writes the same file — name it `skysuit`, type **STDIO**, command `node`, and the
arguments below):

```toml
[mcp_servers.skysuit]
command = "node"
args = [
  "/Users/you/skysuit/packages/agent/dist/drivers/mcp.js",
  "--socket", "/Users/you/.skysuit/data/wire.sock",
  "--state-dir", "/Users/you/.skysuit/data",
]
```

Replace `/Users/you` with your home path — clients do **not** expand `~` in config values.
If you run Skysuit from a checkout, point `--socket` at `<checkout>/data/wire.sock` and
`--state-dir` at `<checkout>/data`.

Then **restart** the ChatGPT desktop app (Settings → MCP servers → Restart) or start a new
Codex session.

## 2. Check it works

- In ChatGPT desktop or Codex, type `/mcp` — `skysuit` is listed and connected.
- Ask: **"What's on my screen?"** The agent calls `screen.screenshot` and answers about what it
  sees.

## 3. What your agent can do

| tool | what it does |
|---|---|
| `screen.screenshot` | a look at the screen — the reading and the screenshot image |
| `screen.ax` | the frontmost app's accessibility tree |
| `window.list` · `window.place` · `window.tile` | list, move and tile windows |
| `pointer.click` · `pointer.drag` | click and drag the pointer |
| `keyboard.key` · `keyboard.typeText` | press key combos and type text |
| `overlay.draw` | draw on the screen's drawing layer |
| `voice.speak` | speak a line in the suit's voice |
| `memory.note` · `agent.handoff` | append to the suit's memory / journal a handoff |

The bridge never takes the suit's one seat, so it cannot displace the built-in agent.

## Troubleshooting

- **`connect ENOENT … wire.sock`** — Skysuit is not running, or the socket path is wrong. The
  DMG app uses `~/.skysuit/data/wire.sock`; a checkout uses `<checkout>/data/wire.sock`.
  `skysuit --wire state` (with the app binary) or `yarn wire state` (in the checkout) answers
  once the path is right.
- **`Cannot find module …/drivers/mcp.js`** — build the checkout: `cd ~/skysuit && yarn build`.
- **A screenshot or click is refused** — grant **Screen Recording** and **Accessibility** to
  Skysuit in System Settings → Privacy & Security (see [Getting started](getting-started)), then
  restart Skysuit.
- **The server is not in `/mcp`** — after editing `config.toml`, restart the app (or start a
  new Codex session).

## Also: let Skysuit's own agent run on Codex

If you want the suit's *built-in* agent to use Codex (instead of your own ChatGPT/Codex
session), set the driver in `config/skysuit.config.json`:

```json
"agent": { "driver": "codex" }
```

and run a turn from the checkout: `yarn turn "what's on my screen?" --driver codex`. The
built-in agent and its drivers are experimental and run from the source tree today — see the
[technical guide](guide#11-the-agent-drivers-loop-pi-codex-claude).
