// ClaudeDriver against a fake child process — turn events, resume, approvals over the door.
import test from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { PassThrough } from "node:stream";
import { createConnection } from "node:net";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ClaudeDriver } from "./driver.js";
import type { ClaudeDriverOptions } from "./driver.js";
import type { DriverState } from "../types.js";

function fakeChild() {
  const stdin = new PassThrough();
  const stdout = new PassThrough();
  const stderr = new PassThrough();
  const child: any = new EventEmitter();
  child.stdin = stdin;
  child.stdout = stdout;
  child.stderr = stderr;
  child.kills = [] as Array<string | undefined>;
  child.lines = [] as string[];
  child.kill = (signal?: string) => {
    child.kills.push(signal);
    if (signal === "SIGTERM") queueMicrotask(() => child.emit("close", null, signal));
    return true;
  };
  stdin.setEncoding("utf8");
  let buf = "";
  stdin.on("data", (chunk: string) => {
    buf += chunk;
    let index: number;
    while ((index = buf.indexOf("\n")) >= 0) {
      child.lines.push(buf.slice(0, index));
      buf = buf.slice(index + 1);
    }
  });
  child.emitEvent = (event: any) => stdout.write(`${JSON.stringify(event)}\n`);
  return child;
}

function setup(overrides: Partial<ClaudeDriverOptions> = {}) {
  const dir = mkdtempSync(join(tmpdir(), "skc-test-"));
  const spawned: Array<{ bin: string; args: string[]; child: ReturnType<typeof fakeChild> }> = [];
  const states: DriverState[] = [];
  const driver = new ClaudeDriver({
    cwd: "/tmp/skysuit-test",
    instructions: "You are Skysuit.",
    mcpServer: { command: process.execPath, args: ["mcp.js", "--root", "/tmp/x"] },
    stateFile: join(dir, "claude-session.json"),
    resolveBinary: () => "/fake/bin/claude",
    spawn: (bin, args) => {
      const child = fakeChild();
      spawned.push({ bin, args, child });
      return child as any;
    },
    ...overrides,
  });
  driver.onState((state) => states.push(state));
  const cleanup = async () => {
    await driver.close();
    rmSync(dir, { recursive: true, force: true });
  };
  return { driver, spawned, states, dir, cleanup };
}

const sessionFrom = (args: string[], flag: string) => args[args.indexOf(flag) + 1]!;

test("claude driver: spawns the CLI with the bridge + approval socket, runs a turn to a reply", async () => {
  const { driver, spawned, states, cleanup } = setup();
  try {
    await driver.send("look at the screen", "req-1");
    assert.equal(spawned.length, 1);
    const { bin, args, child } = spawned[0]!;
    assert.equal(bin, "/fake/bin/claude");
    const session = sessionFrom(args, "--session-id");
    assert.equal(args[args.indexOf("--permission-prompt-tool") + 1], "mcp__skysuit__approval");
    // The mcp.json the driver wrote hands the bridge the door socket.
    const mcpFile = args[args.indexOf("--mcp-config") + 1]!;
    const mcp = JSON.parse(readFileSync(mcpFile, "utf8"));
    assert.equal(mcp.mcpServers.skysuit.command, process.execPath);
    assert.equal(mcp.mcpServers.skysuit.args.at(-2), "--approval-socket");
    assert.ok(existsSync(mcp.mcpServers.skysuit.args.at(-1)));
    // The user line went to stdin as stream-json.
    assert.equal(child.lines.length, 1);
    assert.deepEqual(JSON.parse(child.lines[0]), {
      type: "user",
      message: { role: "user", content: "look at the screen" },
    });
    assert.equal(driver.currentState().busy, true);

    child.emitEvent({ type: "system", subtype: "init", session_id: session, model: "claude-opus-5-5" });
    child.emitEvent({
      type: "assistant",
      message: { content: [{ type: "thinking", thinking: "let me look" }] },
    });
    child.emitEvent({
      type: "assistant",
      message: { content: [{ type: "tool_use", id: "toolu_1", name: "mcp__skysuit__screen_ax", input: { depth: 3 } }] },
    });
    child.emitEvent({
      type: "user",
      message: { content: [{ type: "tool_result", tool_use_id: "toolu_1", content: "AXApplication loginwindow", is_error: false }] },
    });
    child.emitEvent({ type: "assistant", message: { content: [{ type: "text", text: "The screen shows the login window." }] } });
    child.emitEvent({ type: "result", subtype: "success", is_error: false, result: "The screen shows the login window." });
    await driver.waitForIdle(2000);

    const state = driver.currentState();
    assert.equal(state.busy, false);
    assert.equal(state.model, "claude-opus-5-5");
    assert.equal(driver.lastReply(), "The screen shows the login window.");
    const tool = state.items.find((item) => item.role === "tool");
    assert.match(tool?.text ?? "", /^mcp__skysuit__screen_ax\n/);
    assert.match(tool?.text ?? "", /Tool result\nAXApplication loginwindow/);
    assert.equal(state.items.filter((item) => item.role === "assistant").length, 1, "the result event does not duplicate the reply");
    const user = state.items.find((item) => item.role === "user");
    assert.equal(user?.id, "req-1");
    assert.ok(states.some((s) => s.busy));
  } finally {
    await cleanup();
  }
});

test("a second message rides the same child; after a stop the next turn resumes the saved session", async () => {
  const { driver, spawned, dir, cleanup } = setup();
  try {
    await driver.send("one", "req-1");
    const first = spawned[0]!;
    const session = sessionFrom(first.args, "--session-id");
    first.child.emitEvent({ type: "system", subtype: "init", session_id: session, model: "claude-opus-5-5" });
    first.child.emitEvent({ type: "assistant", message: { content: [{ type: "text", text: "one done" }] } });
    first.child.emitEvent({ type: "result", subtype: "success", is_error: false });
    await driver.waitForIdle(2000);

    await driver.send("two", "req-2");
    assert.equal(spawned.length, 1, "the same child takes the next turn");
    assert.equal(first.child.lines.length, 2);
    first.child.emitEvent({ type: "assistant", message: { content: [{ type: "text", text: "two done" }] } });
    first.child.emitEvent({ type: "result", subtype: "success", is_error: false });
    await driver.waitForIdle(2000);

    await driver.send("three", "req-3");
    await driver.stop();
    assert.deepEqual(first.child.kills, ["SIGTERM"]);
    assert.match(driver.currentState().error ?? "", /interrupted/);
    assert.equal(JSON.parse(readFileSync(join(dir, "claude-session.json"), "utf8")).interrupted, true);

    // The next send respawns with --resume <session> and no --session-id.
    await driver.send("four", "req-4");
    assert.equal(spawned.length, 2);
    const second = spawned[1]!;
    assert.equal(sessionFrom(second.args, "--resume"), session);
    assert.ok(!second.args.includes("--session-id"));
    assert.match(second.child.lines[0]!, /"four"/);
  } finally {
    await cleanup();
  }
});

test("the CLI's permission prompt reaches an approval card over the door, and Always allow writes a standing rule", async () => {
  const { driver, spawned, cleanup } = setup();
  const ask = (payload: Record<string, unknown>) =>
    new Promise<string>((resolve, reject) => {
      const conn = createConnection(payload.socket as string);
      let buf = "";
      conn.setEncoding("utf8");
      conn.on("data", (chunk) => {
        buf += chunk;
      });
      conn.on("end", () => resolve(buf.trim()));
      conn.on("error", reject);
      conn.write(`${JSON.stringify({ tool: payload.tool, input: payload.input })}\n`);
    });
  try {
    await driver.send("go", "req-1");
    const args = spawned[0]!.args;
    const mcp = JSON.parse(readFileSync(args[args.indexOf("--mcp-config") + 1]!, "utf8"));
    const socket = mcp.mcpServers.skysuit.args.at(-1) as string;

    // A request the allowlist does not cover raises a card and waits.
    const first = ask({ socket, tool: "Bash", input: { command: "rm -rf /tmp/x" } });
    await new Promise((r) => setTimeout(r, 20));
    const card = driver.currentState().approvals[0];
    assert.ok(card, "the approval card is live while the request waits");
    assert.equal(card.kind, "claude/permission");
    assert.equal(card.command, "Bash");
    assert.match(card.details ?? "", /rm -rf \/tmp\/x/);
    assert.equal(card.always, "persistent");
    assert.match(card.reason ?? "", /asked to run a command/, "the reason states what was asked");
    await driver.approve(card.id, true, true);
    assert.deepEqual(JSON.parse(await first), { behavior: "allow", updatedInput: { command: "rm -rf /tmp/x" } });
    assert.equal(driver.currentState().approvals.length, 0, "the card leaves the state when answered");

    // The standing rule covers the next call without a card.
    const second = ask({ socket, tool: "Bash", input: { command: "rm -rf /tmp/y" } });
    assert.deepEqual(JSON.parse(await second), { behavior: "allow", updatedInput: { command: "rm -rf /tmp/y" } });
    assert.equal(driver.currentState().approvals.length, 0, "a covered request raises no card");

    // A different executable still asks; a decline refuses it.
    const third = ask({ socket, tool: "Bash", input: { command: "curl https://x" } });
    await new Promise((r) => setTimeout(r, 20));
    const card3 = driver.currentState().approvals[0];
    assert.ok(card3);
    await driver.approve(card3.id, false);
    const decision = JSON.parse(await third);
    assert.equal(decision.behavior, "deny");
    assert.match(decision.message, /declined/i);
  } finally {
    await cleanup();
  }
});

test("nobody answering is a DENY, never a hung turn; an unknown card is refused", async () => {
  const { driver, cleanup } = setup();
  try {
    const decision = await driver.requestApproval({ tool: "Bash", input: { command: "ls" }, timeoutMs: 20 });
    assert.equal(decision.behavior, "deny");
    assert.match((decision as { message: string }).message, /within/i);
    await assert.rejects(() => driver.approve("claude:never-existed", true), /no longer pending/);
  } finally {
    await cleanup();
  }
});

test("an empty thinking block paints no row", async () => {
  const { driver, spawned, cleanup } = setup();
  try {
    await driver.send("hi", "req-1");
    const child = spawned[0]!.child;
    const session = sessionFrom(spawned[0]!.args, "--session-id");
    child.emitEvent({ type: "system", subtype: "init", session_id: session, model: "claude-opus-5-5" });
    child.emitEvent({ type: "assistant", message: { content: [{ type: "thinking", thinking: "all but nine ran away" }] } });
    child.emitEvent({ type: "assistant", message: { content: [{ type: "thinking", thinking: "", signature: "sig" }] } });
    const thinking = driver.currentState().items.filter((item) => item.role === "thinking");
    assert.deepEqual(thinking.map((row) => row.text), ["all but nine ran away"]);
    // A denied permission event is recorded as a tool row.
    child.emitEvent({ type: "system", subtype: "permission_denied", tool_name: "mcp__skysuit__screen_screenshot", message: "not granted" });
    assert.ok(driver.currentState().items.some((row) => row.text.startsWith("Permission denied: mcp__skysuit__screen_screenshot")));
  } finally {
    await cleanup();
  }
});

test("the child declares the suit's MCP tools in full — tool-search deferral off unless the caller asked", async () => {
  const envs: Array<Record<string, string>> = [];
  const spawnCapturingEnv = (_bin: string, _args: string[], options: { cwd: string; env: Record<string, string> }) => {
    envs.push(options.env);
    return fakeChild() as any;
  };
  const first = setup({ spawn: spawnCapturingEnv });
  try {
    await first.driver.send("hi", "req-1");
    assert.equal(envs[0]?.ENABLE_TOOL_SEARCH, "false", "default: the CLI declares every tool in the request");
  } finally {
    await first.cleanup();
  }
  const second = setup({ env: { PATH: process.env.PATH ?? "", ENABLE_TOOL_SEARCH: "true" }, spawn: spawnCapturingEnv });
  try {
    await second.driver.send("hi", "req-2");
    assert.equal(envs[1]?.ENABLE_TOOL_SEARCH, "true", "an explicit caller value is respected");
  } finally {
    await second.cleanup();
  }
});

test("hostTools: false hands the CLI no built-in host tools (--tools \"\") — the suit's screen tools only", async () => {
  const { driver, spawned, cleanup } = setup({ hostTools: false });
  try {
    await driver.send("hi", "req-1");
    const { args } = spawned[0]!;
    assert.equal(args[args.indexOf("--tools") + 1], "");
    const allowed = args.slice(args.indexOf("--allowedTools") + 1, args.indexOf("--tools"));
    assert.ok(!allowed.some((rule) => rule.startsWith("Bash(")), "no host shell rule is pre-allowed");
    assert.ok(allowed.includes("mcp__skysuit__screen_ax"));
  } finally {
    await cleanup();
  }
});
