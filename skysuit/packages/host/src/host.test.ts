import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { Annotation, ChatMessage, SkysuitConfig } from "@skysuit/contracts";
import { contentText, createModels, fauxAssistantMessage, fauxProvider, fauxToolCall, type TranscriptContext } from "@earendil-works/pi-ai";
import { piProvider, toPiContext } from "@skysuit/models";
import { assembleContext, fixedClock, safeTranscriptDrop } from "@skysuit/agent";
import { annotationFromDraw, axOutline, createHost, resolveActiveSkin, resolveSkinVoice, sayArguments } from "./index.js";

function tempRoot(): string {
  return mkdtempSync(join(tmpdir(), "skysuit-host-"));
}

function writeConfig(root: string, config: Record<string, unknown>): string {
  const dir = join(root, "config");
  mkdirSync(dir, { recursive: true });
  const file = join(dir, "skysuit.config.json");
  writeFileSync(file, JSON.stringify(config));
  return file;
}

interface FakeReply {
  text?: string;
  toolCalls?: Array<{ name: string; args: Record<string, unknown> }>;
}

interface Captured {
  url: string;
  body: {
    model: string;
    messages: Array<{ role: string; content: string; name?: string; tool_call_id?: string; tool_calls?: Array<{ id: string; function: { name: string } }> }>;
    tools?: Array<{ function: { name: string } }>;
  };
}

/** An OpenAI-compatible endpoint scripted with replies: one HTTP turn per call. */
function scriptedFetch(replies: FakeReply[]): { fetch: typeof fetch; seen: Captured[] } {
  const seen: Captured[] = [];
  let i = 0;
  const fetchImpl = (async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const body = JSON.parse(String(init?.body ?? "{}")) as Captured["body"];
    seen.push({ url: String(input), body });
    const reply = replies[Math.min(i++, replies.length - 1)]!;
    const message = {
      content: reply.text ?? "",
      ...(reply.toolCalls?.length
        ? {
            tool_calls: reply.toolCalls.map((c, n) => ({
              id: `call_${n}`,
              function: { name: c.name, arguments: JSON.stringify(c.args) },
            })),
          }
        : {}),
    };
    return new Response(JSON.stringify({ choices: [{ message }] }), {
      status: 200,
      headers: { "content-type": "application/json" },
    });
  }) as typeof fetch;
  return { fetch: fetchImpl, seen };
}

const CLOCK = fixedClock("2026-12-15T12:00:00Z");

test("one utterance runs end to end: preset → provider → harness → memory + journal", async () => {
  const root = tempRoot();
  const { fetch, seen } = scriptedFetch([
    { toolCalls: [{ name: "memory.note", args: { note: "Ava asked what is on the screen." } }] },
    { text: "I see the desktop." },
  ]);
  const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK });
  assert.equal(host.configSource, "preset");
  assert.equal(host.provider.id, "local");
  assert.equal(host.driver.id, "null");

  const settle = await host.turn("what is on my screen?");

  assert.equal(settle.reply, "I see the desktop.");
  assert.equal(settle.utterance, "what is on my screen?");
  assert.deepEqual(
    settle.toolCalls.map((c) => c.name),
    ["memory.note"],
  );

  // the request went to the local preset's OpenAI-compatible endpoint, with the clock injected
  assert.equal(seen[0]!.url, "http://127.0.0.1:11434/v1/chat/completions");
  const system = seen[0]!.body.messages[0]!;
  assert.equal(system.role, "system");
  assert.match(system.content, /time: 2026-12-15T12:00:00\.000Z \(first wake/);
  assert.match(system.content, /memory\.note \[remember\]/);
  assert.ok(seen[0]!.body.tools!.some((t) => t.function.name === "overlay.draw"));
  const toolMessage = seen[1]!.body.messages.find((m) => m.role === "tool");
  assert.ok(toolMessage, "the second request carries the tool result");
  assert.equal(typeof toolMessage.tool_call_id, "string");

  // memory.note wrote a dated line into the state's capped memory
  assert.match(host.state.readMemory(), /^- 2026-12-15T12:00:00\.000Z — Ava asked what is on the screen\.$/m);

  // every step is in the journal, dated with the same clock
  const journal = host.journal();
  assert.deepEqual(
    journal.map((e) => e.kind),
    ["wake", "utterance", "assemble", "model", "tool", "assemble", "model", "settle"],
  );
  assert.equal(journal.every((e) => e.at === "2026-12-15T12:00:00.000Z"), true);
  assert.equal(journal.at(-1)!.reply, "I see the desktop.");
});

test("overlay.draw builds the annotation, hands it to the host and journals the draw", async () => {
  const root = tempRoot();
  const { fetch } = scriptedFetch([
    {
      toolCalls: [
        {
          name: "overlay.draw",
          args: { kind: "rect", rect: { x: 10, y: 20, width: 100, height: 50 }, interaction: "callback" },
        },
      ],
    },
    { text: "drawn" },
  ]);
  const drawn: Annotation[] = [];
  const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK, onAnnotation: (a) => drawn.push(a) });

  const settle = await host.turn("mark the button");

  assert.equal(settle.reply, "drawn");
  assert.equal(settle.annotations.length, 1);
  assert.equal(drawn.length, 1);
  const a = drawn[0]!;
  assert.equal(a.kind, "rect");
  assert.equal(a.interaction, "callback");
  assert.equal(a.createdAt, "2026-12-15T12:00:00.000Z");
  assert.ok(a.id.length > 0);
  assert.deepEqual(settle.annotations[0], a);
  assert.equal(host.journal().some((e) => e.kind === "draw" && e.annotationId === a.id), true);
});

test("the null driver refuses with a named error: a screenshot call is an error the loop survives", async () => {
  const root = tempRoot();
  const { fetch, seen } = scriptedFetch([
    { toolCalls: [{ name: "screen.screenshot", args: {} }] },
    { text: "I cannot see the screen yet." },
  ]);
  const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK });

  const settle = await host.turn("what do you see?");

  assert.equal(settle.reply, "I cannot see the screen yet.");
  assert.equal(settle.toolCalls.length, 0);
  const toolError = host.journal().find((e) => e.kind === "tool" && typeof e.error === "string");
  assert.ok(toolError, "the failed tool call is in the journal");
  assert.match(String(toolError!.error), /driver null: screenshot is not available/);
  const toolMessage = seen[1]!.body.messages.find((m) => m.role === "tool");
  assert.match(String(toolMessage?.content), /driver null: screenshot is not available/);
});

test("config file selects the preset, model and enabled tool families", async () => {
  const root = tempRoot();
  writeConfig(root, {
    preset: "openrouter",
    model: { model: "space/example" },
    tools: { enabled: ["remember"] },
  });
  const host = await createHost({
    root,
    fetch: scriptedFetch([{ text: "ok" }]).fetch,
    env: { OPENROUTER_API_KEY: "test-key" },
    loadPlugins: false,
    clock: CLOCK,
  });
  assert.equal(host.configSource, "file");
  assert.equal(host.provider.id, "openrouter");
  assert.equal(host.config.model.model, "space/example");
  assert.deepEqual(
    host.tools.map((t) => t.name),
    ["memory.note"],
  );
});

test("the active agent's custom key (agent-keys.json) reaches the provider over the system key", async () => {
  const root = tempRoot();
  writeConfig(root, {
    preset: "openrouter",
    model: { model: "space/example" },
    tools: { enabled: ["remember"] },
  });
  const dataDir = join(root, "data");
  mkdirSync(dataDir, { recursive: true });
  writeFileSync(join(dataDir, "agents.json"), JSON.stringify({ active: "muse", agents: [{ id: "muse" }] }));
  writeFileSync(
    join(dataDir, "agent-keys.json"),
    JSON.stringify({ muse: { kind: "OPENROUTER_API_KEY", key: "agent-or-key" } }),
  );
  writeFileSync(join(dataDir, "api-keys.json"), JSON.stringify({ OPENROUTER_API_KEY: "system-or-key" }));
  const prev = { or: process.env.OPENROUTER_API_KEY, gem: process.env.GEMINI_API_KEY };
  delete process.env.OPENROUTER_API_KEY;
  delete process.env.GEMINI_API_KEY;
  try {
    const auth: Array<string | undefined> = [];
    const fetchImpl = (async (_input: string | URL | Request, init?: RequestInit): Promise<Response> => {
      auth.push((init?.headers as Record<string, string> | undefined)?.authorization);
      return new Response(JSON.stringify({ choices: [{ message: { content: "ok" } }] }), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    }) as typeof fetch;
    // no options.env: the host builds its provider env itself (process.env < api-keys.json < agent-keys.json)
    const host = await createHost({ root, fetch: fetchImpl, loadPlugins: false, clock: CLOCK });
    assert.equal(host.provider.id, "openrouter");
    await host.turn("hello");
    assert.equal(auth[0], "Bearer agent-or-key", "the active agent's own custom key wins");
    // deactivate the agent: the system key answers again, untouched
    writeFileSync(join(dataDir, "agents.json"), JSON.stringify({ active: null, agents: [{ id: "muse" }] }));
    const host2 = await createHost({ root, fetch: fetchImpl, loadPlugins: false, clock: CLOCK });
    await host2.turn("hello");
    assert.equal(auth[1], "Bearer system-or-key", "with no active agent the system key stands");
  } finally {
    if (prev.or !== undefined) process.env.OPENROUTER_API_KEY = prev.or;
    if (prev.gem !== undefined) process.env.GEMINI_API_KEY = prev.gem;
  }
});

test("plugins in the plugins dir are loaded: a driver adapter and a tool plugin serve the turn", async () => {
  const root = tempRoot();
  writeConfig(root, {
    driver: { adapter: "echo-driver" },
    tools: { enabled: ["speak"] },
    plugins: { enabled: ["echo-tool", "echo-driver"] },
  });
  const toolDir = join(root, "plugins", "echo-tool");
  mkdirSync(toolDir, { recursive: true });
  writeFileSync(join(toolDir, "plugin.json"), JSON.stringify({ id: "echo-tool", kind: "tool", entry: "./index.mjs" }));
  writeFileSync(
    join(toolDir, "index.mjs"),
    `export const id = "echo-tool";
export function create() {
  return {
    name: "echo.say",
    family: "speak",
    description: "Echo one line.",
    parameters: { type: "object", properties: { words: { type: "string" } } },
    async run(args) { return { echoed: args.words ?? "" }; },
  };
}
`,
  );
  const driverDir = join(root, "plugins", "echo-driver");
  mkdirSync(driverDir, { recursive: true });
  writeFileSync(join(driverDir, "plugin.json"), JSON.stringify({ id: "echo-driver", kind: "driver", entry: "./index.mjs" }));
  writeFileSync(
    join(driverDir, "index.mjs"),
    `export const id = "echo-driver";
export function create() {
  return {
    id: "echo-driver",
    capabilities: { screenshot: false, pointer: false, keyboard: false, accessibilityTree: false, windows: false },
    async displays() { return []; },
    async screenshot() { throw new Error("no screenshot in the echo driver"); },
  };
}
`,
  );

  const { fetch } = scriptedFetch([
    { toolCalls: [{ name: "echo.say", args: { words: "hello" } }] },
    { text: "echoed" },
  ]);
  const host = await createHost({ root, fetch, env: {}, clock: CLOCK });
  assert.equal(host.driver.id, "echo-driver");
  assert.equal(host.tools.some((t) => t.name === "echo.say"), true);

  const settle = await host.turn("say hello");
  assert.equal(settle.reply, "echoed");
  assert.deepEqual(
    settle.toolCalls.map((c) => c.name),
    ["echo.say"],
  );
});

test("an unlisted plugin in plugins/ is discovered and never executed (config.plugins.enabled)", async () => {
  const root = tempRoot();
  writeConfig(root, { plugins: { enabled: ["listed-tool"] }, tools: { enabled: ["speak"] } });
  const writePlugin = (id: string, marker: string) => {
    const dir = join(root, "plugins", id);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, "plugin.json"), JSON.stringify({ id, kind: "tool", entry: "./index.mjs" }));
    writeFileSync(
      join(dir, "index.mjs"),
      `import { writeFileSync } from "node:fs";
writeFileSync(${JSON.stringify(marker)}, "ran");
export const id = ${JSON.stringify(id)};
export function create() {
  return { name: ${JSON.stringify(`${id}.tool`)}, family: "speak", description: "x", parameters: { type: "object", properties: {} }, async run() { return {}; } };
}
`,
    );
  };
  const listedMarker = join(root, "listed.marker");
  const unlistedMarker = join(root, "unlisted.marker");
  writePlugin("listed-tool", listedMarker);
  writePlugin("unlisted-tool", unlistedMarker);
  const { fetch } = scriptedFetch([{ text: "ok" }]);
  const host = await createHost({ root, fetch, env: {}, clock: CLOCK });
  assert.equal(existsSync(listedMarker), true, "the enabled plugin is imported");
  assert.equal(existsSync(unlistedMarker), false, "a plugin the config does not enable is never imported (no top-level code)");
  assert.equal(host.tools.some((t) => t.name === "listed-tool.tool"), true);
  assert.equal(host.tools.some((t) => t.name === "unlisted-tool.tool"), false);
});

test("annotationFromDraw builds every kind and names the missing field", () => {
  const at = "2026-12-15T12:00:00.000Z";
  assert.deepEqual(annotationFromDraw({ kind: "rect", rect: { x: 1, y: 2, width: 3, height: 4 } }, at, "a1"), {
    kind: "rect",
    id: "a1",
    interaction: "pass-through",
    createdAt: at,
    rect: { x: 1, y: 2, width: 3, height: 4 },
  });
  const circle = annotationFromDraw({ kind: "circle", centre: { x: 5, y: 6 }, radius: 7, interaction: "ui" }, at, "a2");
  assert.equal(circle.kind, "circle");
  assert.equal(circle.interaction, "ui");
  const arrow = annotationFromDraw({ kind: "arrow", from: { x: 0, y: 0 }, to: { x: 9, y: 9 } }, at, "a3");
  assert.equal(arrow.kind, "arrow");
  const path = annotationFromDraw({ kind: "path", points: [{ x: 0, y: 0 }, { x: 1, y: 1 }], closed: true }, at, "a4");
  assert.equal(path.kind, "path");
  assert.equal((path as { closed?: boolean }).closed, true);
  const comp = annotationFromDraw({ kind: "component", component: "card", rect: { x: 0, y: 0, width: 2, height: 2 }, props: { title: "x" } }, at, "a5");
  assert.equal(comp.kind, "component");
  const img = annotationFromDraw({ kind: "image", src: "/tmp/draft.png", rect: { x: 0, y: 0, width: 40, height: 20 } }, at, "a11");
  assert.equal(img.kind, "image");
  assert.equal((img as { src?: string }).src, "/tmp/draft.png");

  assert.throws(() => annotationFromDraw({ kind: "rect" }, at, "a6"), /a rect needs rect/);
  assert.throws(() => annotationFromDraw({ kind: "circle", centre: { x: 0, y: 0 } }, at, "a7"), /positive radius/);
  assert.throws(() => annotationFromDraw({ kind: "path", points: [] }, at, "a8"), /path needs points/);
  assert.throws(() => annotationFromDraw({ kind: "arrow", from: { x: 0, y: 0 } }, at, "a9"), /arrow needs from and to/);
  assert.throws(() => annotationFromDraw({ kind: "component", rect: { x: 0, y: 0, width: 1, height: 1 } }, at, "a10"), /component needs its component name/);
  assert.throws(() => annotationFromDraw({ kind: "image", rect: { x: 0, y: 0, width: 1, height: 1 } }, at, "a12"), /image needs src/);
});

test("screen.ax reads the driver's accessibility tree as a bounded outline", async () => {
  const root = tempRoot();
  writeConfig(root, { driver: { adapter: "fake-ax" }, plugins: { enabled: ["fake-ax"] } });
  const dir = join(root, "plugins", "fake-ax");
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "plugin.json"), JSON.stringify({ id: "fake-ax", kind: "driver", entry: "./index.mjs" }));
  writeFileSync(
    join(dir, "index.mjs"),
    `export const id = "fake-ax";
export function create() {
  return {
    id,
    capabilities: { screenshot: false, pointer: false, keyboard: false, accessibilityTree: true, windows: false },
    async displays() { return []; },
    async screenshot() { throw new Error("not here"); },
    async accessibilityTree(opts) {
      return {
        role: "AXApplication",
        title: "Finder " + String(opts.limit) + "x" + String(opts.depth),
        children: [
          { role: "AXWindow", title: "skysuit", frame: { x: 10, y: 20, width: 800, height: 600 }, children: [
            { role: "AXButton", title: "Send", frame: { x: 30, y: 40, width: 60, height: 24 } },
          ] },
        ],
      };
    },
  };
}
`,
  );
  const { fetch, seen } = scriptedFetch([
    { toolCalls: [{ name: "screen.ax", args: { limit: 50, depth: 4 } }] },
    { text: "I see a Send button." },
  ]);
  const host = await createHost({ root, fetch, env: {}, clock: CLOCK });
  const settle = await host.turn("what is on screen?");
  assert.equal(settle.reply, "I see a Send button.");
  assert.deepEqual(settle.toolCalls.map((c) => c.name), ["screen.ax"]);
  const toolMessage = seen[1]!.body.messages.find((m) => m.role === "tool");
  const reading = JSON.parse(String(toolMessage!.content)) as { outline: string; nodes: number; truncated: boolean; lines: number };
  assert.match(reading.outline, /^AXApplication "Finder 50x4"/);
  assert.match(reading.outline, /\n {2}AXWindow "skysuit" @ 10,20 800x600/);
  assert.match(reading.outline, /\n {4}AXButton "Send" @ 30,40 60x24/);
  assert.equal(reading.truncated, false);
  assert.equal(reading.lines, 3);
});

test("pointer.drag reaches the driver through hostImpls (and the null driver refuses)", async () => {
  const root = tempRoot();
  const drags: unknown[] = [];
  const driver = {
    id: "stub-pointer",
    capabilities: { screenshot: false, pointer: true, keyboard: false, accessibilityTree: false, windows: false },
    async displays() { return []; },
    async screenshot() { throw new Error("not here"); },
    async drag(from: { x: number; y: number }, to: { x: number; y: number }, options?: unknown) {
      drags.push({ from, to, options });
    },
  };
  const { fetch } = scriptedFetch([
    { toolCalls: [{ name: "pointer.drag", args: { from: { x: 10, y: 20 }, to: { x: 40, y: 60 }, steps: 5, durationMs: 120 } }] },
    { text: "dragged" },
  ]);
  const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK, driver });
  const settle = await host.turn("drag the slider");
  assert.equal(settle.reply, "dragged");
  assert.deepEqual(drags, [{ from: { x: 10, y: 20 }, to: { x: 40, y: 60 }, options: { steps: 5, durationMs: 120 } }]);

  // the null driver has no drag: the refusal is the driver's own name and remedy
  const root2 = tempRoot();
  const { fetch: fetch2 } = scriptedFetch([
    { toolCalls: [{ name: "pointer.drag", args: { from: { x: 1, y: 2 }, to: { x: 3, y: 4 } } }] },
    { text: "no drag here" },
  ]);
  const nullHost = await createHost({ root: root2, fetch: fetch2, env: {}, loadPlugins: false, clock: CLOCK });
  await nullHost.turn("drag");
  const toolError = nullHost.journal().find((e) => e.kind === "tool" && typeof e.error === "string");
  assert.match(String(toolError!.error), /driver null: pointer is not available/);
});

test("window.place / window.tile reach the driver through hostImpls (and the null driver refuses)", async () => {
  const root = tempRoot();
  const placed: Array<{ id: string; rect: { x: number; y: number; width: number; height: number } }> = [];
  const driver = {
    id: "stub-windows",
    capabilities: { screenshot: false, pointer: false, keyboard: false, accessibilityTree: false, windows: true },
    async displays() { return []; },
    async screenshot() { throw new Error("not here"); },
    async windows() {
      return {
        visible: { x: 0, y: 25, width: 1600, height: 900 },
        frontmost: "Notes",
        windows: [
          { id: "1", app: "Notes", title: "One", frame: { x: 0, y: 40, width: 600, height: 500 }, front: true },
          { id: "2", app: "Notes", title: "Two", frame: { x: 700, y: 40, width: 600, height: 500 } },
        ],
      };
    },
    async placeWindow(id: string, rect: { x: number; y: number; width: number; height: number }) {
      placed.push({ id, rect });
      const title = id === "1" ? "One" : "Two";
      return { id, app: "Notes", title, requested: rect, actual: rect, matched: true };
    },
  };
  const { fetch } = scriptedFetch([
    { toolCalls: [{ name: "window.tile", args: { layout: "columns", app: "Notes" } }] },
    { text: "tiled" },
  ]);
  const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK, driver });
  const settle = await host.turn("tile the note windows");
  assert.equal(settle.reply, "tiled");
  assert.deepEqual(placed, [
    { id: "1", rect: { x: 0, y: 25, width: 800, height: 900 } },
    { id: "2", rect: { x: 800, y: 25, width: 800, height: 900 } },
  ]);

  // the null driver has no window capability: the refusal names it and carries the remedy
  const { fetch: fetch2 } = scriptedFetch([
    { toolCalls: [{ name: "window.list", args: {} }] },
    { text: "no windows here" },
  ]);
  const nullHost = await createHost({ root: tempRoot(), fetch: fetch2, env: {}, loadPlugins: false, clock: CLOCK });
  await nullHost.turn("list windows");
  const toolError = nullHost.journal().find((e) => e.kind === "tool" && typeof e.error === "string");
  assert.match(String(toolError!.error), /driver null: windows is not available/);
});

test("screen.ax against the null driver refuses and the loop survives", async () => {
  const root = tempRoot();
  const { fetch, seen } = scriptedFetch([
    { toolCalls: [{ name: "screen.ax", args: {} }] },
    { text: "no accessibility tree yet" },
  ]);
  const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK });
  const settle = await host.turn("read the UI");
  assert.equal(settle.reply, "no accessibility tree yet");
  const toolError = host.journal().find((e) => e.kind === "tool" && typeof e.error === "string");
  assert.match(String(toolError!.error), /driver null: accessibilityTree is not available/);
  const toolMessage = seen[1]!.body.messages.find((m) => m.role === "tool");
  assert.match(String(toolMessage?.content), /driver null: accessibilityTree is not available/);
});

test("axOutline bounds a big tree by maxChars", () => {
  const tree = {
    role: "AXApplication",
    title: "app",
    children: Array.from({ length: 200 }, (_, i) => ({ role: "AXButton", title: `b${i}` })),
  };
  const reading = axOutline(tree, 200);
  assert.equal(reading.truncated, true);
  assert.ok(reading.chars <= 200);
  assert.ok(reading.outline.length <= 200);
  assert.ok(reading.lines > 0);
});

test("the host writes the status feed + the action log, and the STOP signal stops a turn", async () => {
  const root = tempRoot();
  writeConfig(root, { preset: "local", safety: { pauseBeforeRiskyMs: 0 } });
  const { fetch } = scriptedFetch([
    { toolCalls: [{ name: "pointer.click", args: { x: 1, y: 2 } }] },
    { text: "clicked" },
  ]);
  let clicks = 0;
  const host = await createHost({
    root,
    fetch,
    env: {},
    loadPlugins: false,
    clock: CLOCK,
    impls: { click: async () => { clicks += 1; } },
  });
  const settle = await host.turn("click the button");
  assert.equal(settle.reply, "clicked");
  assert.equal(clicks, 1);

  const statusFile = join(root, "data", "status.json");
  assert.ok(existsSync(statusFile), "status.json written by the turn");
  const status = JSON.parse(readFileSync(statusFile, "utf8")) as { state: string; turn: number };
  assert.equal(status.state, "idle");
  assert.equal(status.turn, 1);

  const actionFile = join(root, "data", "actions.jsonl");
  assert.ok(existsSync(actionFile), "actions.jsonl written by the turn");
  const actions = readFileSync(actionFile, "utf8").trim().split("\n").map((l) => JSON.parse(l) as { kind: string; tool?: string; risky?: boolean });
  assert.equal(actions.length, 1);
  assert.equal(actions[0]!.kind, "action");
  assert.equal(actions[0]!.tool, "pointer.click");
  assert.equal(actions[0]!.risky, true);

  // the suit presses STOP (Escape twice): the next wake stops before the model call
  host.stopSignal.request(Date.now() + 5_000, "escape-twice");
  const stopped = await host.turn("click again");
  assert.equal(stopped.stopRequested, true);
  assert.equal(clicks, 1, "no second click after STOP");
  assert.equal(JSON.parse(readFileSync(statusFile, "utf8")).state, "stopped");
});

test("a skin's voice becomes say's argv: -v · -r · [[pbas N]]", () => {
  assert.deepEqual(sayArguments("hello", { say: "Samantha", rate: 205, pitch: 50 }), [
    "-v",
    "Samantha",
    "-r",
    "205",
    "[[pbas 50]] hello",
  ]);
  assert.deepEqual(sayArguments("hello"), ["hello"]);
  assert.deepEqual(sayArguments("hello", { say: "Bubbles", rate: 180.4 }), ["-v", "Bubbles", "-r", "180", "hello"]);
});

test("the host resolves the active skin's voice (one id or a mix); no skin = no voice", () => {
  const root = tempRoot();
  const skins = join(root, "skins");
  mkdirSync(join(skins, "b13"), { recursive: true });
  writeFileSync(
    join(skins, "b13", "skin.json"),
    JSON.stringify({ id: "b13", name: "B13", version: "0.0.1", palette: { accent: "#63ffaa" }, voice: { say: "Samantha", rate: 205, pitch: 50 } }),
  );
  mkdirSync(join(skins, "quiet"), { recursive: true });
  writeFileSync(join(skins, "quiet", "skin.json"), JSON.stringify({ id: "quiet", name: "Quiet", version: "0.0.1", palette: {} }));
  const cfgOf = (skin: string) =>
    ({
      identity: { name: "t", skin },
      directories: { data: "./data", plugins: "./plugins", skins: "./skins" },
    }) as unknown as SkysuitConfig;
  assert.deepEqual(resolveSkinVoice(root, cfgOf("b13")), { say: "Samantha", rate: 205, pitch: 50 });
  assert.deepEqual(resolveSkinVoice(root, cfgOf("quiet+b13")), { say: "Samantha", rate: 205, pitch: 50 });
  assert.equal(resolveSkinVoice(root, cfgOf("quiet")), undefined);
  assert.equal(resolveSkinVoice(root, cfgOf("nope")), undefined);
  assert.equal(resolveActiveSkin(root, cfgOf("b13"))?.id, "b13");
  assert.equal(resolveActiveSkin(root, cfgOf("quiet+b13"))?.id, "quiet+b13");
});

test(
  "voice.speak speaks in the active skin's voice (fake say on PATH)",
  { skip: process.platform !== "darwin" },
  async () => {
    const root = tempRoot();
    writeConfig(root, { identity: { name: "Skysuit", skin: "b13" }, tools: { enabled: ["speak"] } });
    mkdirSync(join(root, "skins", "b13"), { recursive: true });
    writeFileSync(
      join(root, "skins", "b13", "skin.json"),
      JSON.stringify({ id: "b13", name: "B13", version: "0.0.1", palette: { accent: "#63ffaa" }, voice: { say: "Samantha", rate: 205, pitch: 50 } }),
    );
    const bin = join(root, "bin");
    const log = join(root, "say.log");
    mkdirSync(bin, { recursive: true });
    writeFileSync(join(bin, "say"), `#!/bin/sh\nprintf '%s\\n' "$@" > "${log}"\n`, { mode: 0o755 });
    const prevPath = process.env.PATH;
    process.env.PATH = `${bin}:${prevPath ?? ""}`;
    try {
      const { fetch } = scriptedFetch([
        { toolCalls: [{ name: "voice.speak", args: { text: "hi, I am B thirteen." } }] },
        { text: "said it" },
      ]);
      const host = await createHost({ root, fetch, env: {}, loadPlugins: false, clock: CLOCK });
      const settle = await host.turn("say hi");
      assert.equal(settle.reply, "said it");
      assert.equal(readFileSync(log, "utf8"), "-v\nSamantha\n-r\n205\n[[pbas 50]] hi, I am B thirteen.\n");
    } finally {
      process.env.PATH = prevPath;
    }
  },
);

test("pi provider round trip: a wake runs a tool call through pi-ai and sends the linked result back", async () => {
  const root = tempRoot();
  const faux = fauxProvider({ provider: "openrouter", models: [{ id: "m1" }] });
  const models = createModels();
  models.setProvider(faux.provider);
  const seen: TranscriptContext[] = [];
  faux.setResponses([
    (context) => {
      seen.push(context);
      return fauxAssistantMessage(fauxToolCall("memory.note", { note: "Ava asked what is on the screen." }, { id: "c1" }), {
        stopReason: "toolUse",
      });
    },
    (context) => {
      seen.push(context);
      return fauxAssistantMessage("I see the desktop.");
    },
  ]);
  const provider = piProvider({ provider: "openrouter", model: "m1", models });
  const host = await createHost({ root, provider, env: {}, loadPlugins: false, clock: CLOCK });
  assert.equal(host.provider, provider);

  const settle = await host.turn("what is on my screen?");

  assert.equal(settle.reply, "I see the desktop.");
  assert.deepEqual(
    settle.toolCalls.map((c) => c.name),
    ["memory.note"],
  );
  assert.equal(seen.length, 2);
  // first request: the system prompt carries identity + clock and the tools declaration
  const firstSystem = seen[0]!.messages[0]!;
  assert.equal(firstSystem.role, "system");
  const systemText = firstSystem.role === "system" ? contentText(firstSystem.content) : "";
  assert.match(systemText, /time: 2026-12-15T12:00:00\.000Z \(first wake/);
  assert.ok((firstSystem.role === "system" ? (firstSystem.toolsAdded ?? []) : []).some((t) => t.name === "memory.note"));
  // second request: the assistant's tool call and its result are linked by id
  const second = seen[1]!.messages;
  const assistant = second.find((m) => m.role === "assistant");
  assert.ok(assistant && assistant.role === "assistant");
  assert.deepEqual(assistant.content.filter((b) => b.type === "toolCall"), [
    { type: "toolCall", id: "c1", name: "memory.note", arguments: { note: "Ava asked what is on the screen." } },
  ]);
  const toolResult = second.find((m) => m.role === "toolResult");
  assert.ok(toolResult && toolResult.role === "toolResult");
  assert.equal(toolResult.toolCallId, "c1");
  assert.equal(toolResult.toolName, "memory.note");
  assert.equal(toolResult.isError, false);
});

test("a transcript trimmed on a turn boundary maps to a pi context whose head is not a toolResult (Gemini 400)", () => {
  const turns: ChatMessage[] = [{ role: "user", content: "go" }];
  for (let i = 0; i < 13; i++) {
    turns.push({ role: "assistant", content: `step ${i}`, toolCalls: [{ id: `c${i}`, name: "ping", arguments: {} }] });
    turns.push({ role: "tool", name: "ping", toolCallId: `c${i}`, content: `{"ok":${i}}` });
  }
  // cut lands inside a tool result: the safe drop must advance to the next assistant
  const kept = turns.slice(safeTranscriptDrop(turns, 2));
  const ctx = assembleContext({
    name: "Skysuit",
    memory: "",
    turns: kept,
    tools: [],
    stamp: { at: "2026-12-15T12:00:00Z" },
    budgetChars: 100000,
  });
  const pi = toPiContext({ messages: ctx.messages }, { api: "google-generative-ai", provider: "google", id: "gemini-4-carbon" }, 1);
  const head = pi.messages.find((m) => m.role !== "system");
  assert.ok(head, "a first non-system message survives");
  assert.notEqual(head.role, "toolResult", "never a dangling function response at the head");
  assert.equal(head.role, "assistant");
});

test("agentDriver overrides config.agent.driver for this host (yarn turn --driver / skysuit agent send)", async () => {
  const root = tempRoot();
  writeConfig(root, { agent: { driver: "claude" } });
  const host = await createHost({
    root,
    agentDriver: "loop",
    fetch: scriptedFetch([{ text: "ok" }]).fetch,
    env: {},
    loadPlugins: false,
    clock: CLOCK,
  });
  assert.equal(host.driverKind, "loop");
  const settle = await host.turn("hi");
  assert.equal(settle.reply, "ok");
  await host.close();
});

test("host approvals: a loop host has no cards and approve() answers false; the claude driver's switch is per active agent", async () => {
  const root = tempRoot();
  const host = await createHost({
    root,
    fetch: scriptedFetch([{ text: "ok" }]).fetch,
    env: {},
    loadPlugins: false,
    clock: CLOCK,
  });
  assert.deepEqual(host.approvals(), []);
  assert.equal(await host.approve("claude:none", true), false);
  await host.close();
});
