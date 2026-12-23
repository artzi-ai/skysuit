import test from "node:test";
import assert from "node:assert/strict";
import { submitCodexInput, openCodexThread } from "./rpc.js";

test("busy messages steer the existing turn without starting or interrupting it", async () => {
  const calls: any[] = [];
  const rpc = {
    request: async (method: string, params: any) => {
      calls.push({ method, params });
      return { turnId: "active" };
    },
  };
  await submitCodexInput(rpc, "thread", "active", "Change direction", "request");
  assert.equal(calls.length, 1);
  assert.equal(calls[0]!.method, "turn/steer");
  assert.equal(calls[0]!.params.expectedTurnId, "active");
  assert.equal(calls[0]!.params.clientUserMessageId, "request");
});

test("a finished-turn race starts a fresh turn, but does not swallow other errors", async () => {
  const calls: string[] = [];
  const rpc = {
    request: async (method: string) => {
      calls.push(method);
      if (method === "turn/steer") throw Error("No active turn");
      if (method === "thread/read") return { thread: { turns: [{ status: "completed" }] } };
      return { turn: { id: "next" } };
    },
  };
  assert.deepEqual(await submitCodexInput(rpc, "thread", "old", "Hello", "id"), { turnId: "next" });
  assert.deepEqual(calls, ["turn/steer", "thread/read", "turn/start"]);
  await assert.rejects(
    submitCodexInput(
      {
        request: async () => {
          throw Error("Authentication failed");
        },
      },
      "thread",
      "active",
      "Hello",
      "id",
    ),
    /Authentication/,
  );
});

test("a mismatched but live turn does not accidentally start duplicate work", async () => {
  const calls: string[] = [];
  await assert.rejects(
    submitCodexInput(
      {
        request: async (method: string) => {
          calls.push(method);
          if (method === "turn/steer") throw Error("Expected turn mismatch");
          return { thread: { turns: [{ status: "inProgress" }] } };
        },
      },
      "thread",
      "old",
      "Hello",
      "id",
    ),
    /mismatch/,
  );
  assert.deepEqual(calls, ["turn/steer", "thread/read"]);
});

test("restart recreates only an empty missing native thread, preserving sessions with history", async () => {
  const calls: string[] = [];
  const rpc = {
    request: async (method: string) => {
      calls.push(method);
      if (method === "thread/resume") throw Error("no rollout found for thread id empty");
      return { thread: { id: "replacement" } };
    },
  };
  assert.equal((await openCodexThread(rpc, "empty", {}, false)).thread.id, "replacement");
  assert.deepEqual(calls, ["thread/resume", "thread/start"]);
  calls.length = 0;
  await assert.rejects(openCodexThread(rpc, "existing", {}, true), /no rollout/);
  assert.deepEqual(calls, ["thread/resume"]);
});

test("selected model applies to new Codex turns while steering preserves the running model", async () => {
  const calls: any[] = [];
  const rpc = {
    request: async (method: string, params: any) => {
      calls.push({ method, params });
      return method === "turn/start" ? { turn: { id: "next" } } : { turnId: "next" };
    },
  };
  await submitCodexInput(rpc, "thread", undefined, "Hello", "one", "chosen-model");
  await submitCodexInput(rpc, "thread", "next", "Steer", "two", "chosen-model");
  assert.equal(calls[0]!.params.model, "chosen-model");
  assert.equal(calls[0]!.params.threadId, "thread");
  assert.equal("model" in calls[1]!.params, false);
});
