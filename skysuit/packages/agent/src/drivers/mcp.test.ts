// The skysuit MCP bridge — the wire mapping, the JSON-RPC surface, and a real
// child process speaking the stdio protocol against a fake wire socket.
import test from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, existsSync, writeFileSync } from "node:fs";
import { createServer, type Server } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { createBuiltinTools } from "../tools.js";
import {
  createSkysuitMcp,
  screenshotImageContent,
  screenshotImagePart,
  skysuitMcpServer,
  skysuitMcpToolApprovals,
  WIRE_SEAT_METHODS,
  type WireCaller,
} from "./mcp.js";

class FakeWire implements WireCaller {
  calls: Array<{ method: string; params: Record<string, unknown> }> = [];
  responders = new Map<string, (params: Record<string, unknown>) => unknown>();

  async request<T = unknown>(method: string, params: Record<string, unknown> = {}): Promise<T> {
    this.calls.push({ method, params });
    const fn = this.responders.get(method);
    if (!fn) return {} as T;
    return (await fn(params)) as T;
  }

  methods(): string[] {
    return this.calls.map((c) => c.method);
  }
}

const tempDir = (prefix: string) => mkdtempSync(join(tmpdir(), prefix));

const AX_TREE = {
  role: "AXApplication",
  title: "Finder",
  children: [
    { role: "AXButton", title: "Close", frame: { x: 10, y: 20, width: 30, height: 30 } },
    { role: "AXStaticText", value: "hello" },
  ],
};

test("mcp: initialize negotiates a known protocol version and advertises the tools capability", async () => {
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire: new FakeWire() });
  const reply = await bridge.handle({
    jsonrpc: "2.0",
    id: 1,
    method: "initialize",
    params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "0" } },
  });
  const result = reply!.result as any;
  assert.equal(result.protocolVersion, "2025-06-18");
  assert.deepEqual(result.capabilities, { tools: {} });
  assert.equal(result.serverInfo.name, "skysuit");
  // an unknown revision falls back to the bridge's own default instead of echoing it
  const older = await bridge.handle({ jsonrpc: "2.0", id: 2, method: "initialize", params: { protocolVersion: "1999-01-01" } });
  assert.equal((older!.result as any).protocolVersion, "2025-06-18");
  // a notification is never answered
  assert.equal(await bridge.handle({ jsonrpc: "2.0", method: "notifications/initialized" }), null);
  assert.equal(await bridge.handle({ jsonrpc: "2.0", id: 3, method: "ping" }).then((r) => r !== null), true);
});

test("mcp: tools/list carries the built-in tools' own schemas (one definition with the loop)", async () => {
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire: new FakeWire() });
  const reply = await bridge.handle({ jsonrpc: "2.0", id: 1, method: "tools/list" });
  const tools = (reply!.result as any).tools as Array<{ name: string; description: string; inputSchema: unknown }>;
  const builtin = createBuiltinTools({});
  assert.deepEqual(tools.map((t) => t.name), builtin.map((t) => t.name));
  for (const tool of tools) {
    const source = builtin.find((b) => b.name === tool.name)!;
    assert.equal(tool.description, source.description);
    assert.deepEqual(tool.inputSchema, source.parameters);
  }
});

test("mcp: tools/call maps every family to the wire (observe · act · draw · say) and never the seat", async () => {
  const wire = new FakeWire();
  wire.responders.set("observe", (params) =>
    params.kind === "ax"
      ? { app: { name: "Finder", pid: 7 }, tree: AX_TREE, count: 3, truncated: false }
      : { displayId: "1", width: 100, height: 50, scale: 2, takenAt: "t", out: "/tmp/shot.png" }
  );
  wire.responders.set("draw", () => ({ id: "a-1", kind: "rect", at: "t" }));
  wire.responders.set("say", () => ({ said: "hi", at: "t" }));
  const stateDir = tempDir("skysuit-mcp-state-");
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire, stateDir, memoryCapChars: 2000 });

  const call = async (name: string, args: Record<string, unknown> = {}) => {
    const reply = await bridge.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } });
    const result = reply!.result as any;
    return { text: String(result.content[0]?.text ?? ""), isError: Boolean(result.isError) };
  };

  // screen.ax: observe {kind:ax, limit, depth} → the bounded outline
  const ax = await call("screen.ax", { limit: 30, depth: 4 });
  assert.equal(ax.isError, false);
  assert.deepEqual(wire.calls.at(-1), { method: "observe", params: { kind: "ax", limit: 30, depth: 4 } });
  const reading = JSON.parse(ax.text);
  assert.equal(reading.app.name, "Finder");
  assert.equal(reading.nodes, 3);
  assert.match(reading.outline, /AXApplication "Finder"/);
  assert.match(reading.outline, /AXButton "Close"/);

  // screen.screenshot
  const shot = await call("screen.screenshot", { displayId: "2" });
  assert.equal(shot.isError, false);
  assert.deepEqual(wire.calls.at(-1), { method: "observe", params: { kind: "screenshot", displayId: "2" } });
  assert.match(shot.text, /shot\.png/);

  // pointer.click · pointer.drag · keyboard.key · keyboard.typeText → wire act
  await call("pointer.click", { x: 10, y: 20 });
  assert.deepEqual(wire.calls.at(-1), { method: "act", params: { kind: "click", x: 10, y: 20, button: "left" } });
  await call("pointer.click", { x: 1, y: 2, button: "right" });
  assert.deepEqual(wire.calls.at(-1), { method: "act", params: { kind: "click", x: 1, y: 2, button: "right" } });
  await call("pointer.drag", { from: { x: 1, y: 2 }, to: { x: 3, y: 4 }, steps: 5, durationMs: 200 });
  assert.deepEqual(wire.calls.at(-1), {
    method: "act",
    params: { kind: "drag", x1: 1, y1: 2, x2: 3, y2: 4, steps: 5, durationMs: 200 },
  });
  await call("keyboard.key", { combo: "cmd+tab" });
  assert.deepEqual(wire.calls.at(-1), { method: "act", params: { kind: "key", combo: "cmd+tab" } });
  await call("keyboard.typeText", { text: "hello" });
  assert.deepEqual(wire.calls.at(-1), { method: "act", params: { kind: "type", text: "hello" } });

  // overlay.draw → wire draw · voice.speak → wire say
  const draw = await call("overlay.draw", { kind: "rect", rect: { x: 0, y: 0, width: 10, height: 10 } });
  assert.equal(draw.isError, false);
  assert.equal(wire.calls.at(-1)!.method, "draw");
  assert.equal(wire.calls.at(-1)!.params.kind, "rect");
  await call("voice.speak", { text: "hi" });
  assert.deepEqual(wire.calls.at(-1), { method: "say", params: { text: "hi" } });

  // memory.note · agent.handoff → the local state dir, no wire call
  const before = wire.calls.length;
  const note = await call("memory.note", { note: "something to remember" });
  assert.equal(note.isError, false);
  await call("agent.handoff", { to: "user", message: "over to you" });
  assert.equal(wire.calls.length, before, "memory / handoff never touch the wire");
  assert.match(readFileSync(join(stateDir, "memory.md"), "utf8"), /something to remember/);
  assert.match(readFileSync(join(stateDir, "session.jsonl"), "utf8"), /"kind":"handoff"/);

  // THE ONE-SEAT TRAP: the bridge never calls hello / bye
  for (const method of wire.methods()) {
    assert.ok(!(WIRE_SEAT_METHODS as readonly string[]).includes(method), `bridge must never call ${method}`);
  }
  // and no call went to a seat-taking method by accident
  assert.deepEqual(new Set(wire.methods()), new Set(["observe", "act", "draw", "say"]));
});

test("mcp: window.list / window.place / window.tile ride observe{kind:windows} and act{kind:place} through the wire", async () => {
  const wire = new FakeWire();
  const VISIBLE = { x: 0, y: 25, width: 2000, height: 1000 };
  wire.responders.set("observe", (params) =>
    params.kind === "windows"
      ? {
          visible: VISIBLE,
          frontmost: "Safari",
          windows: [
            { id: "10", app: "Safari", title: "Story A", frame: { x: 10, y: 40, width: 900, height: 800 }, front: true },
            { id: "11", app: "Safari", title: "Story B", frame: { x: 1000, y: 40, width: 900, height: 800 } },
          ],
        }
      : {}
  );
  wire.responders.set("act", (params) => ({
    id: params.id,
    app: "Safari",
    title: params.id === "10" ? "Story A" : "Story B",
    requested: { x: params.x, y: params.y, width: params.w, height: params.h },
    actual: { x: params.x, y: params.y, width: params.w, height: params.h },
    matched: true,
  }));
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire });
  const call = async (name: string, args: Record<string, unknown> = {}) => {
    const reply = await bridge.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } });
    const result = reply!.result as any;
    return { text: String(result.content[0]?.text ?? ""), isError: Boolean(result.isError) };
  };

  const listed = await call("window.list", { app: "safari" });
  assert.equal(listed.isError, false);
  assert.deepEqual(wire.calls.at(-1), { method: "observe", params: { kind: "windows" } });
  const listing = JSON.parse(listed.text) as { visible: unknown; count: number; windows: Array<{ id: string }> };
  assert.deepEqual(listing.visible, VISIBLE);
  assert.equal(listing.count, 2);

  const placed = await call("window.place", { id: "10", slot: "left-half" });
  assert.equal(placed.isError, false);
  assert.deepEqual(wire.calls.at(-1), { method: "act", params: { kind: "place", id: "10", x: 0, y: 25, w: 1000, h: 1000 } });
  const placement = JSON.parse(placed.text) as { actual: { width: number }; overlaps: unknown[] };
  assert.equal(placement.actual.width, 1000);
  assert.deepEqual(placement.overlaps, []);

  const tiled = await call("window.tile", { layout: "columns", app: "Safari" });
  assert.equal(tiled.isError, false);
  const tile = JSON.parse(tiled.text) as { count: number; placements: Array<{ id: string }>; overlaps: unknown[] };
  assert.equal(tile.count, 2);
  assert.deepEqual(tile.placements.map((p) => p.id), ["10", "11"]);
  assert.equal(tile.overlaps.length, 0);
});

test("mcp: a screenshot reading rides its own tool result as an MCP image block (no Read round trip)", async () => {
  const dir = tempDir("skysuit-mcp-shot-");
  const png = join(dir, "shot.png");
  const bytes = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);
  writeFileSync(png, bytes);
  const wire = new FakeWire();
  wire.responders.set("observe", (params) =>
    params.kind === "screenshot"
      ? { kind: "screenshot", at: "t", out: png, width: 1800, height: 1169, displayId: "1", scale: 1 }
      : { app: { name: "Finder", pid: 7 }, tree: AX_TREE, count: 3, truncated: false }
  );
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire });
  const call = async (name: string, args: Record<string, unknown> = {}) => {
    const reply = await bridge.handle({ jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } });
    return (reply!.result as any).content as Array<Record<string, unknown>>;
  };

  // the screenshot: the JSON reading (path, size) stays as text AND the png rides beside it
  const content = await call("screen.screenshot", { displayId: "1" });
  assert.equal(content.length, 2);
  assert.equal(content[0]!.type, "text");
  assert.match(String(content[0]!.text), /shot\.png/);
  assert.equal(content[1]!.type, "image");
  assert.equal(content[1]!.mimeType, "image/png");
  assert.equal(content[1]!.data, bytes.toString("base64"));

  // every other tool keeps its single text block
  const ax = await call("screen.ax", {});
  assert.deepEqual(ax.map((block) => block.type), ["text"]);

  // a screenshot whose png cannot be read falls back to the text reading alone
  wire.responders.set("observe", () => ({ kind: "screenshot", at: "t", out: join(dir, "gone.png"), width: 10, height: 10 }));
  const gone = await call("screen.screenshot");
  assert.deepEqual(gone.map((block) => block.type), ["text"]);
  assert.match(String(gone[0]!.text), /gone\.png/);
});

test("mcp: model.screenshotMaxWidth — the bridge downscales the png and appends the MULTIPLY scale note", async () => {
  const dir = tempDir("skysuit-mcp-scale-");
  const png = join(dir, "shot.png");
  writeFileSync(png, Buffer.from("FULL-PNG"));
  const seen: Array<{ bytes: string; maxWidth: number }> = [];
  const shrink = (bytes: Buffer, maxWidth: number) => {
    seen.push({ bytes: bytes.toString(), maxWidth });
    return { png: Buffer.from("SMALL-PNG"), width: 1120, height: 630 };
  };

  // the helper: a 2240-wide screen shrunk to 1120 ⇒ scale 2 in the note
  const reading = { kind: "screenshot", out: png, width: 2240, height: 1260 };
  const content = screenshotImageContent(reading, () => Buffer.from("FULL-PNG"), { maxWidth: 1120, shrink });
  assert.equal(content!.image.data, Buffer.from("SMALL-PNG").toString("base64"));
  assert.equal(
    content!.note,
    "[screen.screenshot image — scaled to 1120×630; the screen is 2240×1260: MULTIPLY image pixel coordinates by 2 for screen coordinates]"
  );
  assert.deepEqual(seen, [{ bytes: "FULL-PNG", maxWidth: 1120 }]);
  // a screen already under the max stays full size with no note
  const small = screenshotImageContent(
    { kind: "screenshot", out: png, width: 800, height: 600 },
    () => Buffer.from("FULL-PNG"),
    { maxWidth: 1120, shrink }
  );
  assert.equal(small!.note, null);
  assert.equal(small!.image.data, Buffer.from("FULL-PNG").toString("base64"));
  // a shrinker that refuses (no sips / non-darwin) falls back to the full png, no note
  const refused = screenshotImageContent(reading, () => Buffer.from("FULL-PNG"), { maxWidth: 1120, shrink: () => null });
  assert.equal(refused!.note, null);
  assert.equal(refused!.image.data, Buffer.from("FULL-PNG").toString("base64"));

  // the bridge end-to-end: the tool result carries text, the shrunk image, then the note
  const wire = new FakeWire();
  wire.responders.set("observe", () => reading);
  const bridge = createSkysuitMcp({
    root: tempDir("skysuit-mcp-"),
    wire,
    readFile: () => Buffer.from("FULL-PNG"),
    imageMaxWidth: 1120,
    shrink,
  });
  const reply = await bridge.handle({
    jsonrpc: "2.0",
    id: 1,
    method: "tools/call",
    params: { name: "screen.screenshot", arguments: {} },
  });
  const blocks = (reply!.result as any).content as Array<Record<string, unknown>>;
  assert.deepEqual(blocks.map((b) => b.type), ["text", "image", "text"]);
  assert.equal(blocks[1]!.data, Buffer.from("SMALL-PNG").toString("base64"));
  assert.match(String(blocks[2]!.text), /MULTIPLY image pixel coordinates by 2 for screen coordinates/);
  // without the option the bridge returns the full png and no note (today's behaviour)
  const plain = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire, readFile: () => Buffer.from("FULL-PNG") });
  const plainReply = await plain.handle({
    jsonrpc: "2.0",
    id: 2,
    method: "tools/call",
    params: { name: "screen.screenshot", arguments: {} },
  });
  const plainBlocks = (plainReply!.result as any).content as Array<Record<string, unknown>>;
  assert.deepEqual(plainBlocks.map((b) => b.type), ["text", "image"]);
  assert.equal(plainBlocks[1]!.data, Buffer.from("FULL-PNG").toString("base64"));
});

test("mcp: an unknown tool and a wire failure are tool errors the model can read", async () => {
  const wire = new FakeWire();
  wire.responders.set("say", () => {
    throw new Error("wire: could not connect to /tmp/wire.sock");
  });
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire });
  const unknown = await bridge.handle({
    jsonrpc: "2.0",
    id: 1,
    method: "tools/call",
    params: { name: "nope", arguments: {} },
  });
  const unknownResult = unknown!.result as any;
  assert.equal(unknownResult.isError, true);
  assert.match(unknownResult.content[0].text, /unknown tool 'nope'/);
  const failed = await bridge.handle({
    jsonrpc: "2.0",
    id: 2,
    method: "tools/call",
    params: { name: "voice.speak", arguments: { text: "hi" } },
  });
  const failedResult = failed!.result as any;
  assert.equal(failedResult.isError, true);
  assert.match(failedResult.content[0].text, /could not connect/);
  const missing = await bridge.handle({ jsonrpc: "2.0", id: 3, method: "nope/nope" });
  assert.equal((missing as any).error.code, -32601);
});

test("mcp: skysuitMcpServer builds the codex entry — node runs the bridge, every tool auto-approved", () => {
  const entry = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", memoryCapChars: 3000 });
  assert.equal(entry.command, process.execPath);
  assert.ok(entry.args.some((a) => a.endsWith("mcp.ts") || a.endsWith("mcp.js")), "the bridge entry script");
  assert.equal(entry.args[entry.args.indexOf("--root") + 1], "/tmp/root");
  assert.equal(entry.args[entry.args.indexOf("--state-dir") + 1], "/tmp/root/data");
  assert.equal(entry.args[entry.args.indexOf("--memory-cap") + 1], "3000");
  // the screenshot downscale rides the child's argv when the config sets it, absent otherwise
  assert.equal(entry.args.includes("--image-max-width"), false);
  const scaled = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", imageMaxWidth: 1120 });
  assert.equal(scaled.args[scaled.args.indexOf("--image-max-width") + 1], "1120");
  const approvals = skysuitMcpToolApprovals();
  for (const tool of createBuiltinTools({})) {
    assert.deepEqual(approvals[tool.name], { approval_mode: "approve" });
  }
});

test("mcp: config.tools.enabled is honoured — disabled families are neither listed nor dispatchable (discovery + dispatch)", async () => {
  const wire = new FakeWire();
  const bridge = createSkysuitMcp({ root: tempDir("skysuit-mcp-"), wire, enabledFamilies: ["see", "remember"] });
  const listed = await bridge.handle({ jsonrpc: "2.0", id: 1, method: "tools/list" });
  const names = ((listed!.result as any).tools as Array<{ name: string }>).map((t) => t.name);
  assert.ok(names.includes("screen.screenshot"), "see tools stay");
  assert.ok(names.includes("memory.note"), "remember tools stay");
  assert.ok(!names.includes("pointer.click"), "act is not listed");
  assert.ok(!names.includes("keyboard.typeText"), "act is not listed");
  assert.ok(!names.includes("overlay.draw"), "draw is not listed");

  const call = async (name: string, args: Record<string, unknown> = {}) => {
    const reply = await bridge.handle({ jsonrpc: "2.0", id: 2, method: "tools/call", params: { name, arguments: args } });
    const result = reply!.result as any;
    return { text: String(result.content[0]?.text ?? ""), isError: Boolean(result.isError) };
  };
  const denied = await call("pointer.click", { x: 1, y: 2 });
  assert.equal(denied.isError, true, "dispatch refuses a disabled tool");
  assert.match(denied.text, /disabled — config\.tools\.enabled/);
  assert.deepEqual(wire.methods(), [], "nothing reached the wire for a disabled family");
  // an enabled tool still dispatches
  wire.responders.set("observe", () => ({ app: { name: "Finder" }, tree: AX_TREE, count: 1, truncated: false }));
  const ok = await call("screen.ax", {});
  assert.equal(ok.isError, false);
  assert.deepEqual(wire.methods(), ["observe"]);
});

test("mcp: the codex approvals + server entry carry the enabled families only (--tools <csv>)", () => {
  const approvals = skysuitMcpToolApprovals(["see"]);
  const seeNames = createBuiltinTools({}).filter((t) => t.family === "see").map((t) => t.name);
  const actNames = createBuiltinTools({}).filter((t) => t.family === "act").map((t) => t.name);
  for (const name of seeNames) assert.deepEqual(approvals[name], { approval_mode: "approve" });
  for (const name of actNames) assert.equal(approvals[name], undefined, `${name} is not auto-approved`);
  const entry = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", enabledFamilies: ["see", "speak"] });
  assert.equal(entry.args[entry.args.indexOf("--tools") + 1], "see,speak");
  assert.equal(entry.tools["pointer.click"], undefined);
  assert.deepEqual(entry.tools["voice.speak"], { approval_mode: "approve" });
  const none = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", enabledFamilies: [] });
  assert.equal(none.args[none.args.indexOf("--tools") + 1], "", "an empty enabled list is passed as an empty --tools");
  assert.deepEqual(Object.keys(none.tools), []);
});

test("mcp: skysuitMcpServer --socket — an explicit socket or SKYSUIT_WIRE_SOCKET points the bridge at another suit's wire", () => {
  const plain = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data" });
  const saved = process.env.SKYSUIT_WIRE_SOCKET;
  try {
    delete process.env.SKYSUIT_WIRE_SOCKET;
    assert.equal(plain.args.includes("--socket"), false, "no socket flag when none was given");
    const explicit = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", socketPath: "/tmp/guest-wire.sock" });
    assert.equal(explicit.args[explicit.args.indexOf("--socket") + 1], "/tmp/guest-wire.sock");
    process.env.SKYSUIT_WIRE_SOCKET = "/tmp/env-wire.sock";
    const fromEnv = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data" });
    assert.equal(fromEnv.args[fromEnv.args.indexOf("--socket") + 1], "/tmp/env-wire.sock");
    // an explicit socket wins over the env
    const both = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", socketPath: "/tmp/x.sock" });
    assert.equal(both.args[both.args.indexOf("--socket") + 1], "/tmp/x.sock");
    // a remote file script rides along (the guest wire's screenshot path is on the guest's disk)
    const remote = skysuitMcpServer({ root: "/tmp/root", stateDir: "/tmp/root/data", fileScript: "/tmp/guest-ssh.sh" });
    assert.equal(remote.args[remote.args.indexOf("--file-script") + 1], "/tmp/guest-ssh.sh");
  } finally {
    if (saved === undefined) delete process.env.SKYSUIT_WIRE_SOCKET;
    else process.env.SKYSUIT_WIRE_SOCKET = saved;
  }
});

test("mcp: a screenshot on another machine's disk rides as an image block through the readFile hook", () => {
  const shot = { kind: "screenshot", out: "/Users/example/skysuit/data/observations/shot-1.png", width: 10, height: 10 };
  // default readFileSync cannot read that path on this machine ⇒ no image
  assert.equal(screenshotImagePart(shot), null);
  const seen: string[] = [];
  const png = screenshotImagePart(shot, (p) => {
    seen.push(p);
    return Buffer.from("PNGDATA");
  });
  assert.equal(png?.mimeType, "image/png");
  assert.equal(Buffer.from(png!.data, "base64").toString(), "PNGDATA");
  assert.deepEqual(seen, [shot.out]);
  // a reader that throws still falls back to text-only
  assert.equal(screenshotImagePart(shot, () => { throw new Error("ssh down"); }), null);
});

test("mcp: an approval socket adds the CLI's approval tool and returns the door's decision verbatim", async () => {
  const dir = tempDir("skysuit-mcp-approval-");
  const socketPath = join(dir, "approval.sock");
  const seen: Array<Record<string, unknown>> = [];
  const door = createServer((conn) => {
    conn.setEncoding("utf8");
    let buf = "";
    conn.on("data", (chunk) => {
      buf += chunk;
      const nl = buf.indexOf("\n");
      if (nl < 0) return;
      seen.push(JSON.parse(buf.slice(0, nl)));
      conn.end(`${JSON.stringify({ behavior: "allow", updatedInput: { command: "ls" } })}\n`);
    });
  });
  await new Promise<void>((resolvePromise) => door.listen(socketPath, resolvePromise));
  try {
    const bridge = createSkysuitMcp({ root: dir, wire: new FakeWire(), approvalSocket: socketPath });
    // Without an approval socket the tool list is exactly the built-ins (codex's path).
    const plain = createSkysuitMcp({ root: dir, wire: new FakeWire() });
    const plainList = await plain.handle({ jsonrpc: "2.0", id: 1, method: "tools/list" });
    assert.equal((plainList!.result as any).tools.length, createBuiltinTools({}).length);

    const list = await bridge.handle({ jsonrpc: "2.0", id: 2, method: "tools/list" });
    const names = ((list!.result as any).tools as Array<{ name: string }>).map((t) => t.name);
    assert.deepEqual(names, [...createBuiltinTools({}).map((t) => t.name), "approval"]);

    const call = await bridge.handle({
      jsonrpc: "2.0",
      id: 3,
      method: "tools/call",
      params: { name: "approval", arguments: { tool_name: "Bash", input: { command: "ls" }, tool_use_id: "toolu_1" } },
    });
    const text = (call!.result as any).content[0].text as string;
    assert.deepEqual(JSON.parse(text), { behavior: "allow", updatedInput: { command: "ls" } });
    assert.deepEqual(seen, [{ tool: "Bash", input: { command: "ls" }, tool_use_id: "toolu_1" }]);

    // An unreachable door is a DENY in the CLI's own contract, never an error-less allow.
    const dead = createSkysuitMcp({ root: dir, wire: new FakeWire(), approvalSocket: join(dir, "missing.sock") });
    const refused = await dead.handle({
      jsonrpc: "2.0",
      id: 4,
      method: "tools/call",
      params: { name: "approval", arguments: { tool_name: "Bash", input: { command: "rm -rf /" } } },
    });
    const decision = JSON.parse((refused!.result as any).content[0].text);
    assert.equal(decision.behavior, "deny");
    assert.match(decision.message, /unreachable/);
  } finally {
    await new Promise<void>((resolvePromise) => door.close(() => resolvePromise()));
  }
});

// ---- the real relation: a child process speaking stdio JSON-RPC to a fake wire socket ----

interface FakeWireServer {
  server: Server;
  socketPath: string;
  requests: Array<{ id: string; method: string; params: Record<string, unknown> }>;
  close(): Promise<void>;
}

async function startFakeWire(dir: string): Promise<FakeWireServer> {
  const socketPath = join(dir, "wire.sock");
  const requests: Array<{ id: string; method: string; params: Record<string, unknown> }> = [];
  const server = createServer((socket) => {
    socket.setEncoding("utf8");
    let buffer = "";
    socket.on("data", (chunk: string) => {
      buffer += chunk;
      let index: number;
      while ((index = buffer.indexOf("\n")) >= 0) {
        const line = buffer.slice(0, index).trim();
        buffer = buffer.slice(index + 1);
        if (!line) continue;
        const req = JSON.parse(line) as { id: string; method: string; params?: Record<string, unknown> };
        const params = req.params ?? {};
        requests.push({ id: req.id, method: req.method, params });
        let result: unknown = {};
        if (req.method === "observe") {
          result =
            params.kind === "ax"
              ? { app: { name: "Finder", pid: 7 }, tree: AX_TREE, count: 3, truncated: false }
              : { displayId: "1", width: 100, height: 50, scale: 2, takenAt: "t", out: "/tmp/shot.png" };
        } else if (req.method === "say") {
          result = { said: params.text, at: "t" };
        } else if (req.method === "act") {
          result = { kind: params.kind, at: "t" };
        } else if (req.method === "draw") {
          result = { id: "a-1", kind: params.kind, at: "t" };
        } else if (req.method === "hello" || req.method === "bye") {
          result = { seat: null, version: "0", dataDir: dir, socket: socketPath, at: "t" };
        }
        socket.write(`${JSON.stringify({ id: req.id, ok: true, result })}\n`);
      }
    });
  });
  await new Promise<void>((resolvePromise) => server.listen(socketPath, resolvePromise));
  return {
    server,
    socketPath,
    requests,
    close: () =>
      new Promise<void>((resolvePromise) => {
        server.close(() => resolvePromise());
      }),
  };
}

test("mcp: a spawned bridge speaks newline JSON-RPC over stdio and rides the wire socket", async () => {
  const dir = tempDir("skysuit-mcp-e2e-");
  const wire = await startFakeWire(dir);
  const stateDir = join(dir, "state");
  const tsxCli = fileURLToPath(import.meta.resolve("tsx/cli"));
  const mcpTs = fileURLToPath(new URL("./mcp.ts", import.meta.url));
  const child = spawn(
    process.execPath,
    [tsxCli, mcpTs, "--root", dir, "--socket", wire.socketPath, "--state-dir", stateDir],
    { stdio: ["pipe", "pipe", "pipe"] }
  );
  const replies = new Map<number, any>();
  let waiters: Array<() => void> = [];
  let buffer = "";
  child.stdout.setEncoding("utf8");
  child.stdout.on("data", (chunk: string) => {
    buffer += chunk;
    let index: number;
    while ((index = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, index).trim();
      buffer = buffer.slice(index + 1);
      if (!line) continue;
      const msg = JSON.parse(line);
      replies.set(msg.id, msg);
      for (const w of waiters) w();
      waiters = [];
    }
  });
  let stderr = "";
  child.stderr.setEncoding("utf8");
  child.stderr.on("data", (chunk: string) => (stderr += chunk));

  const waitReply = (id: number, timeoutMs = 20_000) =>
    new Promise<any>((resolvePromise, rejectPromise) => {
      const timer = setTimeout(() => rejectPromise(new Error(`timed out waiting for reply ${id}; stderr: ${stderr}`)), timeoutMs);
      const check = () => {
        if (replies.has(id)) {
          clearTimeout(timer);
          resolvePromise(replies.get(id));
        } else {
          waiters.push(check);
        }
      };
      check();
    });

  const send = (message: unknown) => child.stdin.write(`${JSON.stringify(message)}\n`);
  try {
    send({
      jsonrpc: "2.0",
      id: 1,
      method: "initialize",
      params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "0" } },
    });
    send({ jsonrpc: "2.0", method: "notifications/initialized" });
    send({ jsonrpc: "2.0", id: 2, method: "tools/list" });
    send({ jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "screen.ax", arguments: { limit: 5 } } });
    send({ jsonrpc: "2.0", id: 4, method: "tools/call", params: { name: "voice.speak", arguments: { text: "hi" } } });
    send({ jsonrpc: "2.0", id: 5, method: "tools/call", params: { name: "memory.note", arguments: { note: "from codex" } } });

    const init = await waitReply(1);
    assert.equal(init.result.protocolVersion, "2025-06-18");
    assert.equal(init.result.serverInfo.name, "skysuit");
    const list = await waitReply(2);
    assert.equal(list.result.tools.length, createBuiltinTools({}).length);
    assert.deepEqual(
      list.result.tools.map((t: { name: string }) => t.name).filter((n: string) => n.startsWith("window.")),
      ["window.list", "window.place", "window.tile"]
    );
    const ax = await waitReply(3);
    assert.equal(ax.result.isError, undefined);
    const axReading = JSON.parse(ax.result.content[0].text) as { nodes: number; outline: string };
    assert.equal(axReading.nodes, 3);
    assert.match(axReading.outline, /AXApplication "Finder"/);
    const say = await waitReply(4);
    assert.match(say.result.content[0].text, /spoken/);
    assert.deepEqual(wire.requests.find((r) => r.method === "say")!.params, { text: "hi" });
    await waitReply(5);

    // the wire saw observe + say through the socket, and never hello/bye
    assert.deepEqual(
      wire.requests.map((r) => r.method).sort(),
      ["observe", "say"]
    );
    assert.deepEqual(wire.requests.find((r) => r.method === "observe")!.params, { kind: "ax", limit: 5, depth: 8 });
    assert.ok(existsSync(join(stateDir, "memory.md")), "memory.note wrote the state memory file");
    assert.match(readFileSync(join(stateDir, "memory.md"), "utf8"), /from codex/);

    // stdin EOF ends the bridge cleanly (a driver closing its child). The child may
    // ALREADY have exited by the time we register the listener: a bare once("exit")
    // would then never fire and the runner would hang forever, holding its temp wire
    // socket (orphaned test-runner pairs, PPID 1, 0% CPU).
    child.stdin.end();
    const exitCode = await new Promise<number | null>((resolvePromise) => {
      if (child.exitCode !== null || child.signalCode !== null) return resolvePromise(child.exitCode);
      const timer = setTimeout(() => {
        child.kill("SIGKILL");
        resolvePromise(-1);
      }, 10_000);
      child.once("exit", (code) => {
        clearTimeout(timer);
        resolvePromise(code);
      });
    });
    assert.equal(exitCode, 0);
  } finally {
    child.kill("SIGKILL");
    await wire.close();
  }
});
