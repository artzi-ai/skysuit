import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AgentConfig, Annotation, ChatMessage, ModelProvider, ModelRequest, ModelResponse } from "@skysuit/contracts";
import {
  AgentHarness,
  AgentState,
  assembleContext,
  createBuiltinTools,
  fixedClock,
  StatusFeed,
  StopSignal,
  tickSchedule,
  wakeStamp,
} from "./index.js";

const AGENT: AgentConfig = {
  name: "Skysuit",
  persona: "You see the screen and draw on it.",
  skin: "default",
  // 4600: the fixture budget leaves room for the full built-in tool list in the system block
  // (18 tools after app.update) plus a tool call + result; the prod config is 24 000.
  limits: { maxTurnsPerWake: 4, contextBudgetChars: 4600 },
  memory: { capChars: 400 },
};

function newState(): AgentState {
  return new AgentState({ dir: mkdtempSync(join(tmpdir(), "skysuit-agent-")), clock: fixedClock("2026-12-15T12:00:00Z"), memoryCapChars: AGENT.memory.capChars });
}

function scripted(responses: ModelResponse[]): { provider: ModelProvider; seen: ModelRequest[] } {
  const seen: ModelRequest[] = [];
  let i = 0;
  return {
    seen,
    provider: {
      id: "scripted",
      label: "Scripted",
      isConfigured: () => true,
      async complete(req) {
        seen.push(req);
        return responses[Math.min(i++, responses.length - 1)]!;
      },
    },
  };
}

test("the clock is injected at every wake, and sinceLastMs measures the gap", async () => {
  const state = newState();
  let t = new Date("2026-12-15T12:00:00Z");
  const clock = { now: () => new Date(t) };
  const { provider, seen } = scripted([{ text: "ok" }]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools: [], clock });

  await harness.wake("hello");
  assert.match(seen[0]!.messages[0]!.content, /time: 2026-12-15T12:00:00\.000Z \(first wake/);
  assert.equal(wakeStamp(clock, "2026-12-15T12:00:00Z").sinceLastMs, 0);

  t = new Date("2026-12-15T12:01:30Z");
  await harness.wake("again");
  assert.match(seen[1]!.messages[0]!.content, /90s since the previous wake/);
  const kinds = state.entries().map((e) => e.kind);
  assert.deepEqual(kinds.slice(0, 4), ["wake", "utterance", "assemble", "model"]);
  assert.ok(kinds.includes("settle"));
});

test("a tool call runs through the loop; a drawn annotation lands in the settle record", async () => {
  const state = newState();
  const drawn: Annotation[] = [];
  const tools = createBuiltinTools({
    draw: async (spec) => {
      const a: Annotation = {
        id: "a1",
        kind: "rect",
        rect: spec.rect ?? { x: 1, y: 2, width: 3, height: 4 },
        interaction: spec.interaction ?? "callback",
        createdAt: "2026-12-15T12:00:00Z",
      };
      drawn.push(a);
      return a;
    },
  });
  const { provider, seen } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "overlay.draw", arguments: { kind: "rect", rect: { x: 1, y: 2, width: 3, height: 4 }, interaction: "callback" } }] },
    { text: "drawn" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("outline the button");
  assert.equal(settle.reply, "drawn");
  assert.equal(settle.annotations.length, 1);
  assert.equal(settle.annotations[0]!.interaction, "callback");
  assert.deepEqual(settle.toolCalls, [{ name: "overlay.draw", args: { kind: "rect", rect: { x: 1, y: 2, width: 3, height: 4 }, interaction: "callback" } }]);
  assert.equal(seen.length, 2);
  assert.ok(seen[1]!.messages.some((m) => m.role === "tool" && m.name === "overlay.draw"));
  // the assistant turn keeps the tool call, and the tool result links back to it by id
  const assistant = seen[1]!.messages.find((m) => m.role === "assistant");
  assert.deepEqual(assistant?.toolCalls?.map((c) => ({ id: c.id, name: c.name })), [{ id: "c1", name: "overlay.draw" }]);
  assert.ok(seen[1]!.messages.some((m) => m.role === "tool" && m.toolCallId === "c1"));
});

test("overlay.draw carries lifetime, ttlMs and anchor through to the host's draw impl", async () => {
  const state = newState();
  const seenSpecs: unknown[] = [];
  const tools = createBuiltinTools({
    draw: async (spec) => {
      seenSpecs.push(spec);
      return {
        id: "a2",
        kind: "rect",
        rect: { x: 0, y: 0, width: 10, height: 10 },
        interaction: "callback",
        lifetime: "tracking",
        anchor: { kind: "ax", role: "AXButton", title: "Send" },
        createdAt: "2026-12-15T12:00:00Z",
      };
    },
  });
  const drawTool = tools.find((t) => t.name === "overlay.draw")!;
  const props = (drawTool.parameters as { properties?: Record<string, unknown> }).properties ?? {};
  assert.ok(props.lifetime, "overlay.draw advertises lifetime");
  assert.ok(props.ttlMs, "overlay.draw advertises ttlMs");
  const { provider } = scripted([
    {
      text: "",
      toolCalls: [
        {
          id: "c1",
          name: "overlay.draw",
          arguments: { kind: "rect", lifetime: "tracking", anchor: { kind: "ax", role: "AXButton", title: "Send" } },
        },
      ],
    },
    { text: "tracking the button" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("follow the send button");
  assert.equal(settle.reply, "tracking the button");
  assert.equal(seenSpecs.length, 1);
  assert.equal((seenSpecs[0] as { lifetime?: string }).lifetime, "tracking");
  assert.equal(settle.annotations[0]!.lifetime, "tracking");
});

test("screen.ax belongs to the see family and passes limit/depth to the host impl", async () => {
  const seenOpts: unknown[] = [];
  const tools = createBuiltinTools({
    accessibilityTree: async (options) => {
      seenOpts.push(options);
      return { outline: "AXApplication" };
    },
  });
  const tool = tools.find((t) => t.name === "screen.ax")!;
  assert.equal(tool.family, "see");
  const props = (tool.parameters as { properties?: Record<string, unknown> }).properties ?? {};
  assert.ok(props.limit, "screen.ax advertises limit");
  assert.ok(props.depth, "screen.ax advertises depth");
  const state = newState();
  const { provider, seen } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "screen.ax", arguments: { limit: 25, depth: 3 } }] },
    { text: "read the tree" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("what is on screen?");
  assert.equal(settle.reply, "read the tree");
  assert.deepEqual(seenOpts, [{ limit: 25, depth: 3 }]);
  const toolMsg = seen[1]!.messages.find((m) => m.role === "tool");
  assert.match(toolMsg!.content, /AXApplication/);
});

test("pointer.drag passes from, to and options to the host impl and is risky in the act family", async () => {
  const seenDrags: unknown[] = [];
  const tools = createBuiltinTools({
    drag: async (from, to, options) => {
      seenDrags.push({ from, to, options });
    },
  });
  const tool = tools.find((t) => t.name === "pointer.drag")!;
  assert.equal(tool.family, "act");
  assert.equal(tool.risky, true);
  const props = (tool.parameters as { properties?: Record<string, unknown> }).properties ?? {};
  assert.ok(props.from && props.to, "pointer.drag advertises from and to");
  const state = newState();
  const { provider } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "pointer.drag", arguments: { from: { x: 10, y: 20 }, to: { x: 40, y: 60 }, steps: 5, durationMs: 120 } }] },
    { text: "dragged" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("drag the slider");
  assert.equal(settle.reply, "dragged");
  assert.deepEqual(seenDrags, [{ from: { x: 10, y: 20 }, to: { x: 40, y: 60 }, options: { steps: 5, durationMs: 120 } }]);

  // a missing coordinate is a named refusal, never a NaN CGEvent
  const bad = createBuiltinTools({ drag: async () => {} }).find((t) => t.name === "pointer.drag")!;
  await assert.rejects(
    () => bad.run({ from: { x: 1 }, to: { x: 2, y: 3 } } as unknown as Record<string, unknown>, { record: () => {} } as never),
    /pointer\.drag needs numeric from\.x, from\.y, to\.x and to\.y/,
  );
});

test("a tool whose host implementation is missing refuses by name and the loop survives", async () => {
  const state = newState();
  const tools = createBuiltinTools({});
  const { provider, seen } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "voice.speak", arguments: { text: "hi" } }] },
    { text: "could not speak" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("say hi");
  assert.equal(settle.reply, "could not speak");
  const toolMsg = seen[1]!.messages.find((m) => m.role === "tool");
  assert.match(toolMsg!.content, /voice\.speak is not wired in this host/);
});

test("STOP interrupts between steps: a tool call after requestStop is not executed", async () => {
  const state = newState();
  let clicked = false;
  const tools = createBuiltinTools({ click: async () => { clicked = true; } });
  let harnessRef: AgentHarness | null = null;
  const provider: ModelProvider = {
    id: "stopper",
    label: "Stopper",
    isConfigured: () => true,
    async complete() {
      harnessRef!.requestStop();
      return { text: "", toolCalls: [{ id: "c1", name: "pointer.click", arguments: { x: 1, y: 1 } }] };
    },
  };
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  harnessRef = harness;
  const settle = await harness.wake("click");
  assert.equal(clicked, false);
  assert.equal(settle.stopRequested, true);
});

test("memory is capped in chars and keeps the newest lines", () => {
  const state = newState();
  for (let i = 0; i < 20; i++) state.appendMemory(`note number ${i}`);
  const body = state.readMemory();
  assert.ok(body.length <= AGENT.memory.capChars);
  assert.match(body, /note number 19/);
  assert.doesNotMatch(body, /note number 0\n/);
});

test("assembleContext drops the oldest turns to stay under the budget, never the clock", () => {
  const turns: ChatMessage[] = [];
  for (let i = 0; i < 30; i++) turns.push({ role: "user", content: `turn ${i} ${"x".repeat(100)}` });
  const ctx = assembleContext({
    name: "Skysuit",
    memory: "",
    turns,
    tools: [],
    stamp: { at: "2026-12-15T12:00:00Z", sinceLastMs: 1000 },
    budgetChars: 900,
  });
  const total = ctx.messages.reduce((n, m) => n + m.content.length, 0);
  assert.ok(total <= 900 + 1);
  assert.equal(ctx.messages[0]!.role, "system");
  assert.match(ctx.messages[0]!.content, /time: 2026-12-15T12:00:00Z/);
  assert.match(ctx.messages.at(-1)!.content, /turn 29/);
});

test("assembleContext trims on a turn boundary — never leaves a tool result at the head (Gemini 400)", () => {
  const turns: ChatMessage[] = [{ role: "user", content: "go" }];
  for (let i = 0; i < 3; i++) {
    turns.push({ role: "assistant", content: `step ${i} ${"a".repeat(55)}`, toolCalls: [{ id: `c${i}`, name: "ping", arguments: {} }] });
    turns.push({ role: "tool", name: "ping", toolCallId: `c${i}`, content: `"ok ${i} ${"t".repeat(55)}"` });
  }
  const stamp = { at: "2026-12-15T12:00:00Z" };
  const sysLen = assembleContext({ name: "Skysuit", memory: "", turns: [], tools: [], stamp, budgetChars: 1e9 }).messages[0]!.content.length;
  // budget lands right after an assistant turn is dropped: a one-at-a-time shift leaves the
  // following `tool` message at the head; the boundary drop skips to the next assistant
  const ctx = assembleContext({ name: "Skysuit", memory: "", turns, tools: [], stamp, budgetChars: sysLen + 210 });
  const head = ctx.messages[1]!;
  assert.notEqual(head.role, "tool", "the head is not a dangling tool result");
  assert.ok(head.role === "assistant" || (head.role === "user" && !(head.images?.length)), "the head is a turn boundary");
  assert.match(ctx.messages.at(-1)!.content, /ok 2/);
});

test("the rolling 24-message transcript cap trims on a turn boundary — the next wake's head is not a tool result", async () => {
  const state = newState();
  const agent: AgentConfig = { ...AGENT, limits: { maxTurnsPerWake: 30, contextBudgetChars: 100000 } };
  const tools = [
    {
      name: "ping",
      family: "act" as const,
      description: "ping",
      parameters: { type: "object", properties: {} },
      run: async () => ({ ok: true }),
    },
  ];
  const responses: ModelResponse[] = [];
  for (let i = 0; i < 26; i++) responses.push({ text: "", toolCalls: [{ id: `c${i}`, name: "ping", arguments: {} }] });
  responses.push({ text: "done" }, { text: "again" });
  const { provider, seen } = scripted(responses);
  const harness = new AgentHarness({ agent, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  await harness.wake("work");
  await harness.wake("next");
  const history = harness.history;
  assert.ok(history.length <= 24, "the transcript stays bounded");
  assert.notEqual(history[0]!.role, "tool");
  const head = seen.at(-1)!.messages.find((m) => m.role !== "system")!;
  assert.notEqual(head.role, "tool", "the next request's first non-system message is not a tool result");
  assert.equal(head.role, "assistant");
});

test("tickSchedule: next wake strictly after now, due only after the interval", () => {
  const s = tickSchedule(30_000, new Date("2026-12-15T12:00:00Z"));
  assert.equal(s.nextAt(new Date("2026-12-15T12:00:00Z")).toISOString(), "2026-12-15T12:00:30.000Z");
  assert.equal(s.nextAt(new Date("2026-12-15T12:00:30Z")).toISOString(), "2026-12-15T12:01:00.000Z");
  assert.equal(s.due(new Date("2026-12-15T12:00:10Z"), "2026-12-15T12:00:00Z"), false);
  assert.equal(s.due(new Date("2026-12-15T12:00:31Z"), "2026-12-15T12:00:00Z"), true);
  assert.equal(s.due(new Date("2026-12-15T12:00:00Z"), null), true);
});

test("the status feed follows the turn and the local action log dates every action", async () => {
  const state = newState();
  const clock = fixedClock("2026-12-15T12:00:00Z");
  const status = new StatusFeed({ file: join(state.dir, "status.json"), clock });
  const states: string[] = [];
  const origWrite = status.write.bind(status);
  status.write = (st, extra) => {
    states.push(st);
    return origWrite(st, extra);
  };
  const tools = createBuiltinTools({
    draw: async (spec) => {
      const a: Annotation = {
        id: "a1",
        kind: "rect",
        rect: spec.rect ?? { x: 1, y: 2, width: 10, height: 10 },
        interaction: spec.interaction ?? "pass-through",
        createdAt: "2026-12-15T12:00:00Z",
      };
      return a;
    },
  });
  const { provider } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "overlay.draw", arguments: { kind: "rect", rect: { x: 1, y: 2, width: 10, height: 10 } } }] },
    { text: "drawn" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock, status });
  const settle = await harness.wake("draw a box");

  assert.equal(settle.reply, "drawn");
  assert.deepEqual(states, ["thinking", "acting", "thinking", "idle"]);
  assert.equal(status.read()?.state, "idle");
  assert.equal(status.read()?.turn, 1);
  assert.equal(status.read()?.since, "2026-12-15T12:00:00.000Z");
  const actions = state.actions();
  assert.equal(actions.length, 1);
  assert.equal(actions[0]!.kind, "action");
  assert.equal(actions[0]!.tool, "overlay.draw");
  assert.equal(actions[0]!.family, "draw");
  assert.equal(actions[0]!.risky, false);
  assert.equal(actions[0]!.ok, true);
  assert.equal(actions[0]!.at, "2026-12-15T12:00:00.000Z");
});

test("a risky action pauses first, and the STOP signal cancels it before it runs", async () => {
  const state = newState();
  const clock = fixedClock("2026-12-15T12:00:00Z");
  const status = new StatusFeed({ file: join(state.dir, "status.json"), clock });
  const stop = new StopSignal(join(state.dir, "stop.json"));
  let clicked = false;
  const tools = createBuiltinTools({ click: async () => { clicked = true; } });
  const { provider } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "pointer.click", arguments: { x: 4, y: 5 } }] },
    { text: "stopped" },
  ]);
  const harness = new AgentHarness({
    agent: AGENT,
    state,
    provider,
    tools,
    clock,
    status,
    stop,
    pauseBeforeRiskyMs: 300,
    sleep: async () => {
      // the user hits Escape twice while the harness waits before the click
      stop.request(Date.now() + 5_000, "escape-twice");
    },
  });
  const settle = await harness.wake("click there");

  assert.equal(clicked, false, "the click must not run after STOP");
  assert.equal(settle.stopRequested, true);
  assert.equal(settle.toolCalls.length, 0);
  const kinds = state.actions().map((a) => a.kind);
  assert.deepEqual(kinds, ["pause", "stop", "skip"]);
  assert.equal(state.actions()[1]!.source, "signal");
  assert.equal(state.actions()[2]!.tool, "pointer.click");
  assert.equal(state.actions()[2]!.reason, "stopped");
  assert.equal(status.read()?.state, "stopped");
  assert.ok(state.entries().some((e) => e.kind === "stop"));
});

test("a risky action runs after the pause when no STOP arrives, and the action log records it", async () => {
  const state = newState();
  const clock = fixedClock("2026-12-15T12:00:00Z");
  const status = new StatusFeed({ file: join(state.dir, "status.json"), clock });
  const stop = new StopSignal(join(state.dir, "stop.json"));
  let clicked = false;
  const tools = createBuiltinTools({ click: async () => { clicked = true; } });
  const { provider } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "pointer.click", arguments: { x: 4, y: 5 } }] },
    { text: "clicked" },
  ]);
  const harness = new AgentHarness({
    agent: AGENT,
    state,
    provider,
    tools,
    clock,
    status,
    stop,
    pauseBeforeRiskyMs: 300,
    sleep: async () => {},
  });
  const settle = await harness.wake("click there");

  assert.equal(clicked, true);
  assert.equal(settle.stopRequested, false);
  assert.deepEqual(settle.toolCalls.map((c) => c.name), ["pointer.click"]);
  assert.deepEqual(state.actions().map((a) => a.kind), ["pause", "action"]);
  assert.equal(state.actions()[1]!.risky, true);
  assert.equal(status.read()?.state, "idle");
});

test("a stop signal older than the wake is stale and does not stop the next turn", async () => {
  const state = newState();
  const stop = new StopSignal(join(state.dir, "stop.json"));
  stop.request(Date.now() - 60_000, "escape-twice");
  const { provider } = scripted([{ text: "fine" }]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools: [], stop });
  const settle = await harness.wake("hello?");
  assert.equal(settle.stopRequested, false);
  assert.equal(settle.reply, "fine");
});

test("a screenshot tool result carries its png as an image message, not as JSON text", async () => {
  const state = newState();
  const png = Buffer.from("fakepng-bytes").toString("base64");
  const tools = createBuiltinTools({
    screenshot: async () => ({
      displayId: "1",
      width: 100,
      height: 50,
      scale: 1,
      takenAt: "2026-12-15T12:00:00Z",
      bytes: 13,
      image: png,
    }),
  });
  const { provider, seen } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "screen.screenshot", arguments: {} }] },
    { text: "seen" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("look at the screen");
  assert.equal(settle.reply, "seen");
  assert.equal(seen.length, 2);
  const msgs = seen[1]!.messages;
  const tool = msgs.find((m) => m.role === "tool" && m.name === "screen.screenshot");
  assert.ok(tool, "the screenshot reading rides a tool message");
  assert.ok(!tool.content.includes(png), "the png never JSON-stringifies into the text");
  assert.match(tool.content, /"width":100/);
  const imageMsg = msgs.find((m) => m.role === "user" && (m.images?.length ?? 0) > 0);
  assert.deepEqual(imageMsg?.images, [png], "the pixels ride a following user message as an image part");
});

test("only the latest screenshot image rides the transcript (older frames drop their images)", async () => {
  const state = newState();
  let n = 0;
  const tools = createBuiltinTools({
    screenshot: async () => ({ displayId: "1", width: 10, height: 5, image: Buffer.from(`png${++n}`).toString("base64") }),
  });
  const { provider, seen } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "screen.screenshot", arguments: {} }] },
    { text: "", toolCalls: [{ id: "c2", name: "screen.screenshot", arguments: {} }] },
    { text: "done" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  await harness.wake("look twice");
  const msgs = seen[2]!.messages;
  const withImages = msgs.filter((m) => (m.images?.length ?? 0) > 0);
  assert.equal(withImages.length, 1, "one image message in the request");
  assert.equal(withImages[0]!.images?.[0], Buffer.from("png2").toString("base64"), "the newest frame");
});

test("per-step timing: the model and tool journal lines carry their own ms (the debug view's timing column)", async () => {
  const state = newState();
  const tools = createBuiltinTools({
    remember: () => ({ chars: 12, trimmed: false }),
  });
  const { provider } = scripted([
    { text: "", toolCalls: [{ id: "c1", name: "memory.note", arguments: { note: "timed" } }] },
    { text: "noted" },
  ]);
  const harness = new AgentHarness({ agent: AGENT, state, provider, tools, clock: fixedClock("2026-12-15T12:00:00Z") });
  const settle = await harness.wake("note it");
  assert.equal(settle.reply, "noted");
  const entries = state.entries();
  const models = entries.filter((e) => e.kind === "model");
  assert.equal(models.length, 2);
  for (const m of models) assert.equal(typeof m.ms, "number", "every model line carries its own call time");
  const tool = entries.find((e) => e.kind === "tool");
  assert.ok(tool, "the tool's own journal line landed");
  assert.equal(tool.name, "memory.note");
  assert.equal(typeof tool.ms, "number", "the tool line carries the call's elapsed ms");
  assert.ok((tool.ms as number) >= 0);
  // the tool line still lands between the model line and the next assemble (order unchanged)
  const kinds = entries.map((e) => e.kind);
  assert.deepEqual(kinds, ["wake", "utterance", "assemble", "model", "tool", "assemble", "model", "settle"]);
});
