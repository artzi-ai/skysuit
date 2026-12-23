# Connect any MCP client to Skysuit

Any agent app that can start a local **stdio MCP server** can wear Skysuit — Cursor and other
editors that read an `mcpServers` config, Gemini CLI, or your own MCP client. The server
command is the same everywhere; only the config file's location differs.

Platform pages with step-by-step setup: [Claude Code](connect-claude-code) ·
[ChatGPT and Codex](connect-chatgpt-codex) · [Grok](connect-grok).

## The one command

Skysuit's MCP bridge is a stdio program in the Skysuit repo:

```bash
node /Users/you/skysuit/packages/agent/dist/drivers/mcp.js \
  --socket /Users/you/.skysuit/data/wire.sock \
  --state-dir /Users/you/.skysuit/data
```

- **Skysuit** must be running (the app hosts `wire.sock`).
- **The bridge comes from a built checkout** of the repo — `git clone
  https://github.com/artzi-ai/skysuit.git ~/skysuit && cd ~/skysuit && yarn install && yarn build`.
  The DMG app does not ship it yet.
- **Data dir:** `/Users/<you>/.skysuit/data` for the DMG app; `<checkout>/data` when you run
  Skysuit from a checkout (`yarn skysuit dev`). Replace `/Users/you` with your home path — most
  clients do not expand `~`.
- **Node 22.13+** on your PATH.

## The config entry

Most MCP clients take the same `mcpServers` block (for example `.cursor/mcp.json`, or
`.mcp.json` in a project):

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

If your client uses a different shape, keep the same **command** (`node`) and **arguments**.

## What the suit offers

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

The bridge never takes the suit's one seat, so a client on the far end cannot displace the
built-in agent.

## Check it works

Ask your agent: **"What's on my screen?"** It calls `screen.screenshot` and answers about what
it sees.

## Troubleshooting

- **`connect ENOENT … wire.sock`** — Skysuit is not running, or the socket path is wrong. The
  DMG app uses `~/.skysuit/data/wire.sock`; a checkout uses `<checkout>/data/wire.sock`.
  `skysuit --wire state` or `yarn wire state` answers once the path is right.
- **`Cannot find module …/drivers/mcp.js`** — build the checkout: `cd ~/skysuit && yarn build`.
- **A screenshot or click is refused** — grant **Screen Recording** and **Accessibility** to
  Skysuit in System Settings → Privacy & Security, then restart Skysuit.

## Go deeper

- [Wire your own agent](guide#10-mcp-the-suit-as-an-mcp-server) — the MCP bridge, its flags and
  the wire protocol.
- [Getting started](getting-started) — install and permissions.
