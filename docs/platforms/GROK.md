# Connect Grok to Skysuit

Short answer: **the local Grok agent (Grok Build — Terminal UI and Agents Window) can drive
Skysuit today. The cloud Grok Bot cannot** — its computer is in the cloud, and Skysuit's MCP
bridge runs on your Mac.

## Grok Build (local) — works

Grok Build supports local **stdio** MCP servers, so it runs Skysuit's bridge the same way Claude
Code or Codex does.

### Before you start

1. **Skysuit is running.** Install the app first: [Getting started](getting-started).
2. **A built checkout of the Skysuit repo** — the MCP bridge is `skysuit/packages/agent/dist/drivers/mcp.js`;
   the DMG app does not ship it yet:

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

### 1. Add the server

From the Terminal UI:

```bash
grok mcp add skysuit -- node /Users/you/skysuit/packages/agent/dist/drivers/mcp.js \
  --socket /Users/you/.skysuit/data/wire.sock \
  --state-dir /Users/you/.skysuit/data
```

or add the table to `~/.grok/config.toml`:

```toml
[mcp_servers.skysuit]
command = "node"
args = [
  "/Users/you/skysuit/packages/agent/dist/drivers/mcp.js",
  "--socket", "/Users/you/.skysuit/data/wire.sock",
  "--state-dir", "/Users/you/.skysuit/data",
]
```

The Agents Window configures MCP servers in `mcp.json` (and reads `.cursor/mcp.json`); the
terminal UI also reads `.cursor/mcp.json` for compatibility. Replace `/Users/you` with your home
path — `~` is not expanded in most config values.

### 2. Check it works

- `grok mcp list` — `skysuit` is listed; `grok mcp doctor skysuit` diagnoses it. In the TUI,
  `/mcps` shows the servers.
- Ask: **"What's on my screen?"** Grok calls `screen.screenshot` and answers about what it sees.

### What Grok gets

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

### Troubleshooting

- **`connect ENOENT … wire.sock`** — Skysuit is not running, or the socket path is wrong. The
  DMG app uses `~/.skysuit/data/wire.sock`; a checkout uses `<checkout>/data/wire.sock`.
- **`Cannot find module …/drivers/mcp.js`** — build the checkout: `cd ~/skysuit && yarn build`.
- **A screenshot or click is refused** — grant **Screen Recording** and **Accessibility** to
  Skysuit in System Settings → Privacy & Security, then restart Skysuit.

## Grok Bot (cloud) — not yet

Grok Bot runs on its own **cloud computer**. Both of its MCP options miss a local Skysuit:

- A **Command (stdio) connector** starts on the Bot's cloud computer, not on your Mac — it would
  find no `wire.sock` there.
- A **Remote HTTPS connector** (grok.com → Connectors → New Connector → Custom, or Grok Bot's
  **Connect apps → Add a custom connector → Remote HTTPS**) needs a public **HTTPS** MCP server
  URL. Skysuit's bridge is a local stdio program, not an HTTP server.

So a cloud Grok Bot cannot reach the suit on your Mac today. It would need an HTTP/SSE endpoint
in front of the suit's wire — the wire protocol it would call is documented in the
[technical guide](guide#5-the-wire-socket-and-protocol).
