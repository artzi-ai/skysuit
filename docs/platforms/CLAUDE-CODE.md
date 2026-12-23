# Connect Claude Code to Skysuit

Give **Claude Code** — the `claude` CLI, its VS Code extension, or the Claude Desktop **Code**
tab — the suit's tools: see the screen, click and type, draw on it and speak. One MCP server
entry wires it up.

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

3. **Claude Code installed and signed in** (`claude auth`), and **Node 22.13+** on your PATH.

Know your suit's data dir (where `wire.sock` lives):

| how you run Skysuit | data dir |
|---|---|
| the DMG app (`/Applications/Skysuit.app`) | `/Users/<you>/.skysuit/data` |
| from a checkout (`yarn skysuit dev`) | `<checkout>/data` |

## 1. Add the Skysuit MCP server

```bash
claude mcp add skysuit -- node /Users/you/skysuit/packages/agent/dist/drivers/mcp.js \
  --socket /Users/you/.skysuit/data/wire.sock \
  --state-dir /Users/you/.skysuit/data
```

Replace `/Users/you` with your home path. The server is added at **local** scope (this project
only) by default — add `--scope user` to make it available in every project.
If you run Skysuit from a checkout, point `--socket` at `<checkout>/data/wire.sock` and
`--state-dir` at `<checkout>/data`.

## 2. Check it works

- `claude mcp list` — `skysuit` is listed as connected. Inside a session, `/mcp` shows the same.
- Ask: **"What's on my screen?"** Claude calls `screen.screenshot` and answers about what it
  sees.

## 3. Claude Desktop

The Claude Desktop chat app reads MCP servers from `claude_desktop_config.json`
(`~/Library/Application Support/Claude/claude_desktop_config.json` on macOS) — add the same
stdio server:

```json
{
  "mcpServers": {
    "skysuit": {
      "command": "node",
      "args": [
        "/Users/you/skysuit/packages/agent/dist/drivers/mcp.js",
        "--socket", "/Users/you/.skysuit/data/wire.sock",
        "--state-dir", "/Users/you/.skysuit/data"
      ]
    }
  }
}
```

Quit and reopen Desktop. (To copy those servers into the CLI: `claude mcp add-from-claude-desktop`.)

## 4. What your agent can do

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
  `skysuit --wire state` or `yarn wire state` answers once the path is right.
- **`Cannot find module …/drivers/mcp.js`** — build the checkout: `cd ~/skysuit && yarn build`.
- **A screenshot or click is refused** — grant **Screen Recording** and **Accessibility** to
  Skysuit in System Settings → Privacy & Security (see [Getting started](getting-started)), then
  restart Skysuit.
- **`skysuit` is missing in `/mcp`** — check the entry: `claude mcp get skysuit`.

## Also: let Skysuit's own agent run on Claude

If you want the suit's *built-in* agent to use Claude Code (instead of your own Claude Code
session), set the driver in `config/skysuit.config.json`:

```json
"agent": { "driver": "claude" }
```

and run a turn from the checkout: `yarn turn "what's on my screen?" --driver claude`. The
built-in agent and its drivers are experimental and run from the source tree today — see the
[technical guide](guide#11-the-agent-drivers-loop-pi-codex-claude).
