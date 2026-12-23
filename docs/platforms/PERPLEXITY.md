# Connect Perplexity to Skysuit

Short answer: **not directly today.** Perplexity's Mac app accepts only *remote* MCP
connectors (a server URL), and its CLI import skips local command servers — while Skysuit's MCP
bridge is a local **stdio** program on your Mac.

## Why it does not connect yet

- **Perplexity Mac app:** Plugins → **Add custom → Connector → Add MCP connector** takes a
  **Name** and an **MCP server URL** (HTTPS/SSE). The Perplexity Mac app does not support adding
  your own local (command-based) MCP servers.
- **Perplexity CLI:** `perplexity computer import --only mcp` imports *remote* MCP servers from
  Claude Code or Codex as personal plugins — **local stdio servers are not imported**.
- **Skysuit today:** the suit's MCP server is a stdio bridge
  (`skysuit/packages/agent/dist/drivers/mcp.js`) that talks to the Mac's local wire socket. There is no
  HTTP/SSE endpoint to give Perplexity.

## What works today instead

- Use a client that starts a local stdio MCP server: [Claude Code](connect-claude-code),
  [ChatGPT and Codex](connect-chatgpt-codex), or [Grok Build](connect-grok).
- Or write your own adapter against the suit's local wire — the protocol, the methods and the
  wire CLI are in the [technical guide](guide#5-the-wire-socket-and-protocol) (an external
  agent needs only the socket path).

## What would change this

An HTTP/SSE MCP endpoint for the suit's wire — a public URL (or a local endpoint Perplexity
could tunnel to) that offers the same tools as the stdio bridge. Until then, Perplexity is not
a supported Skysuit client; the suit's tools are the same ones the other platforms get:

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
