// CodexDriver against a fake RPC — thread start, a turn's notifications, approvals, stop.
import test from "node:test";
import assert from "node:assert/strict";
import { CodexDriver } from "./driver.js";
import type { CodexRpcLike } from "./driver.js";
import type { DriverState } from "../types.js";

class FakeRpc implements CodexRpcLike {
  requests: Array<{ method: string; params: any }> = [];
  sent: any[] = [];
  closed = false;
  private onMessage: (message: any) => void;
  private responders = new Map<string, (params: any) => any>();

  constructor(onMessage: (message: any) => void) {
    this.onMessage = onMessage;
  }

  respond(method: string, fn: (params: any) => any) {
    this.responders.set(method, fn);
  }

  async open() {
    this.requests.push({ method: "initialize", params: { clientInfo: { name: "skysuit" } } });
  }

  async request(method: string, params: any) {
    this.requests.push({ method, params });
    const fn = this.responders.get(method);
    if (!fn) throw new Error(`no fake responder for ${method}`);
    return fn(params);
  }

  send(message: any) {
    this.sent.push(message);
  }

  close() {
    this.closed = true;
  }

  notify(message: any) {
    this.onMessage(message);
  }
}

test("codex driver: opens a thread with the sandbox + instructions, then runs a turn to a reply", async () => {
  let driver!: CodexDriver;
  const rpc = new FakeRpc((m) => driver["onMessage"](m));
  driver = new CodexDriver({
    cwd: "/tmp/skysuit-test",
    instructions: "You are Skysuit.",
    model: "gpt-5-codex",
    rpc,
  });
  rpc.respond("thread/start", () => ({ thread: { id: "thread-1" }, model: "gpt-5-codex" }));
  rpc.respond("turn/start", (params) => {
    queueMicrotask(() => {
      rpc.notify({ method: "turn/started", params: { turn: { id: "turn-1" }, threadId: "thread-1" } });
      rpc.notify({
        method: "item/completed",
        params: {
          turnId: "turn-1",
          threadId: "thread-1",
          item: { type: "agentMessage", id: "msg-1", text: "The screen shows Finder." },
        },
      });
      rpc.notify({ method: "turn/completed", params: { turn: { id: "turn-1", status: "completed" }, threadId: "thread-1" } });
    });
    return { turn: { id: "turn-1" } };
  });

  // let the constructor's ready/open settle
  await new Promise((r) => setTimeout(r, 10));
  await driver.send("look at the screen", "req-1");
  await driver.waitForIdle(2000);

  const init = rpc.requests.find((r) => r.method === "initialize");
  assert.ok(init, "initialize was sent");
  const started = rpc.requests.find((r) => r.method === "thread/start");
  assert.ok(started, "thread/start was sent");
  assert.equal(started!.params.cwd, "/tmp/skysuit-test");
  assert.equal(started!.params.sandbox, "workspace-write");
  assert.equal(started!.params.approvalPolicy, "on-request");
  assert.equal(started!.params.model, "gpt-5-codex");
  assert.match(started!.params.developerInstructions, /You are Skysuit\./);
  assert.deepEqual(started!.params.config.sandbox_workspace_write, { network_access: true });

  const turn = rpc.requests.find((r) => r.method === "turn/start");
  assert.ok(turn);
  assert.equal(turn!.params.threadId, "thread-1");
  assert.equal(turn!.params.input[0].text, "look at the screen");
  assert.equal(driver.lastReply(), "The screen shows Finder.");
  assert.equal(driver.currentState().busy, false);
  assert.equal(driver.currentState().model, "gpt-5-codex");

  await driver.close();
});

test("codex driver: an approval request surfaces, approve answers in codex's payload, always is boolean-only", async () => {
  let driver!: CodexDriver;
  const rpc = new FakeRpc((m) => driver["onMessage"](m));
  driver = new CodexDriver({ cwd: "/tmp/skysuit-test", instructions: "", rpc });
  rpc.respond("thread/start", () => ({ thread: { id: "thread-1" } }));
  rpc.respond("turn/start", () => ({ turn: { id: "turn-1" } }));
  await new Promise((r) => setTimeout(r, 10));
  await driver.send("run a command", "req-1");

  rpc.notify({
    id: 77,
    method: "item/commandExecution/requestApproval",
    params: { threadId: "thread-1", turnId: "turn-1", itemId: "exec-1", command: "ls", cwd: "/tmp", reason: "list files" },
  });
  const state: DriverState = driver.currentState();
  assert.equal(state.approvals.length, 1);
  assert.equal(state.approvals[0]!.id, "77");
  assert.equal(state.approvals[0]!.kind, "item/commandExecution/requestApproval");
  assert.equal(state.approvals[0]!.command, "ls");
  assert.equal(state.approvals[0]!.always, "session");

  // a non-boolean `always` must not grant a longer reach
  await driver.approve("77", true, "false" as unknown as boolean);
  assert.deepEqual(rpc.sent.at(-1), { id: 77, result: { decision: "accept" } });
  assert.equal(driver.currentState().approvals.length, 0);
  await assert.rejects(driver.approve("77", true), /no longer pending/);
  await driver.close();
});

test("codex driver: stop interrupts the active turn; setModel refuses while busy", async () => {
  let driver!: CodexDriver;
  const rpc = new FakeRpc((m) => driver["onMessage"](m));
  driver = new CodexDriver({ cwd: "/tmp/skysuit-test", instructions: "", rpc });
  rpc.respond("thread/start", () => ({ thread: { id: "thread-1" } }));
  rpc.respond("turn/start", () => ({ turn: { id: "turn-1" } }));
  rpc.respond("turn/interrupt", () => ({}));
  await new Promise((r) => setTimeout(r, 10));
  await driver.send("do a thing", "req-1");
  rpc.notify({ method: "turn/started", params: { turn: { id: "turn-1" }, threadId: "thread-1" } });

  await assert.rejects(driver.setModel("other"), /Wait for this conversation to finish/);
  await driver.stop();
  const interrupt = rpc.requests.find((r) => r.method === "turn/interrupt");
  assert.ok(interrupt);
  assert.equal(interrupt!.params.turnId, "turn-1");
  rpc.notify({ method: "turn/completed", params: { turn: { id: "turn-1", status: "interrupted" }, threadId: "thread-1" } });
  assert.equal(driver.currentState().busy, false);
  await driver.setModel("other");
  assert.equal(driver.currentState().model, "other");
  await driver.close();
});
