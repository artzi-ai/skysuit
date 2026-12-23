import test from "node:test";
import assert from "node:assert/strict";
import type { AgentConfig, AgentToolContext } from "@skysuit/contracts";
import { createBuiltinTools, selectTools, type FeedbackInput } from "./tools.js";

const CONFIG: AgentConfig = {
  name: "Skysuit",
  skin: "default",
  limits: { maxTurnsPerWake: 1, contextBudgetChars: 0 },
  memory: { capChars: 400 },
};

function ctx(): AgentToolContext {
  return { config: CONFIG, now: "2026-12-24T10:00:00Z", record: () => {} };
}

test("feedback.send is a feedback-family tool: form / send / send-open reach the host impl", async () => {
  const calls: FeedbackInput[] = [];
  const tools = createBuiltinTools({
    feedback: async (input) => {
      calls.push(input);
      return input.mode === "form" ? { ok: true, opened: true } : { ok: true, sent: true, id: "f-1" };
    },
  });
  const tool = tools.find((t) => t.name === "feedback.send")!;
  assert.ok(tool, "feedback.send is a built-in tool");
  assert.equal(tool.family, "feedback");
  assert.equal(selectTools(tools, ["feedback"]).some((t) => t.name === "feedback.send"), true);
  assert.equal(selectTools(tools, ["see"]).some((t) => t.name === "feedback.send"), false);

  const form = await tool.run({ kind: "bug", mode: "form", message: "it broke", email: "user@example.com" }, ctx());
  assert.deepEqual(form, { ok: true, opened: true });
  const direct = await tool.run({ kind: "feedback", mode: "send", message: "nice", email: "user@example.com" }, ctx());
  assert.deepEqual(direct, { ok: true, sent: true, id: "f-1" });
  const opened = await tool.run({ kind: "feedback", mode: "send-open" }, ctx());
  assert.deepEqual(opened, { ok: true, sent: true, id: "f-1" });
  assert.deepEqual(calls, [
    { kind: "bug", mode: "form", message: "it broke", email: "user@example.com" },
    { kind: "feedback", mode: "send", message: "nice", email: "user@example.com" },
    { kind: "feedback", mode: "send-open" },
  ]);
});

test("feedback.send validates kind and the direct-send inputs, and refuses without a host impl", async () => {
  const tool = createBuiltinTools({ feedback: async () => ({ ok: true }) }).find((t) => t.name === "feedback.send")!;
  await assert.rejects(() => tool.run({ kind: "idea" }, ctx()), /kind must be/);
  await assert.rejects(() => tool.run({ kind: "feedback", mode: "send", email: "user@example.com" }, ctx()), /needs a message/);
  await assert.rejects(() => tool.run({ kind: "feedback", mode: "send", message: "hi" }, ctx()), /needs the user's email/);
  await assert.rejects(() => tool.run({ kind: "feedback", mode: "weird" }, ctx()), /mode must be/);
  const unwired = createBuiltinTools({}).find((t) => t.name === "feedback.send")!;
  await assert.rejects(() => unwired.run({ kind: "feedback" }, ctx()), /not wired/);
});
