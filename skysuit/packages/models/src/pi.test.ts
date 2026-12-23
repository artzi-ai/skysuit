import test from "node:test";
import assert from "node:assert/strict";
import { createModels, fauxAssistantMessage, fauxProvider, fauxText, fauxToolCall, fauxThinking, type TranscriptContext } from "@earendil-works/pi-ai";
import { createProvider } from "./index.js";
import { piProvider } from "./pi.js";

function piFaux(responses: Parameters<ReturnType<typeof fauxProvider>["setResponses"]>[0], provider: "openrouter" | "google" = "openrouter") {
  const faux = fauxProvider({ provider, models: [{ id: "m1" }] });
  const models = createModels();
  models.setProvider(faux.provider);
  faux.setResponses(responses);
  return { faux, models };
}

test("pi provider: skysuit request maps onto pi-ai context, response blocks map back", async () => {
  let seen: TranscriptContext | undefined;
  const { faux, models } = piFaux([
    (context) => {
      seen = context;
      return fauxAssistantMessage([fauxThinking("looking"), fauxText("on it"), fauxToolCall("screen.ax", { limit: 25 }, { id: "c1" })], {
        stopReason: "toolUse",
      });
    },
  ]);
  const provider = piProvider({ provider: "openrouter", model: "m1", models, now: () => 1234 });
  assert.equal(provider.id, "pi-openrouter");
  assert.equal(provider.label, "Pi (openrouter: m1)");
  assert.equal(provider.isConfigured(), true);

  const res = await provider.complete({
    messages: [
      { role: "system", content: "You are Skysuit." },
      { role: "user", content: "look at the screen" },
      { role: "assistant", content: "", toolCalls: [{ id: "c0", name: "screen.screenshot", arguments: {} }] },
      { role: "tool", name: "screen.screenshot", toolCallId: "c0", content: JSON.stringify({ ok: true }) },
    ],
    tools: [
      {
        name: "screen.ax",
        description: "read the accessibility tree",
        parameters: { type: "object", properties: { limit: { type: "number" } } },
      },
    ],
    maxTokens: 100,
    temperature: 0.2,
  });

  // response: text blocks concatenated (thinking dropped), toolCall blocks mapped
  assert.equal(res.text, "on it");
  assert.deepEqual(res.toolCalls, [{ id: "c1", name: "screen.ax", arguments: { limit: 25 } }]);
  assert.equal(typeof res.usage?.inputTokens, "number");
  assert.equal(typeof res.usage?.outputTokens, "number");
  assert.equal(faux.state.callCount, 1);

  // request: system prompt + tools fold into the leading system message
  const ctx = seen!;
  const system = ctx.messages[0]!;
  assert.equal(system.role, "system");
  assert.equal(system.role === "system" ? system.content : "", "You are Skysuit.");
  const tools = system.role === "system" ? (system.toolsAdded ?? []) : [];
  assert.deepEqual(
    tools.map((t) => ({ name: t.name, description: t.description, parameters: t.parameters })),
    [{ name: "screen.ax", description: "read the accessibility tree", parameters: { type: "object", properties: { limit: { type: "number" } } } }],
  );
  // the transcript keeps the assistant's tool call and links the tool result to it by id
  const assistant = ctx.messages[2]!;
  assert.equal(assistant.role, "assistant");
  if (assistant.role === "assistant") {
    assert.equal(assistant.provider, "openrouter");
    assert.equal(assistant.model, "m1");
    assert.equal(assistant.stopReason, "toolUse");
    const calls = assistant.content.filter((b) => b.type === "toolCall");
    assert.deepEqual(calls, [{ type: "toolCall", id: "c0", name: "screen.screenshot", arguments: {} }]);
  }
  const toolResult = ctx.messages[3]!;
  assert.equal(toolResult.role, "toolResult");
  if (toolResult.role === "toolResult") {
    assert.equal(toolResult.toolCallId, "c0");
    assert.equal(toolResult.toolName, "screen.screenshot");
    assert.equal(toolResult.isError, false);
    assert.deepEqual(toolResult.content, [{ type: "text", text: '{"ok":true}' }]);
  }
});

test("pi provider: an error stop reason throws with the provider message", async () => {
  const { models } = piFaux([
    fauxAssistantMessage([], { stopReason: "error", errorMessage: "rate limited" }),
  ]);
  const provider = piProvider({ provider: "openrouter", model: "m1", models });
  await assert.rejects(() => provider.complete({ messages: [{ role: "user", content: "x" }] }), /rate limited/);
});

test("pi provider: no key refuses before any model lookup, and createProvider wires pi-*", async () => {
  const provider = createProvider({ provider: "pi-openrouter", model: "deepseek/deepseek-v4.1-flash" }, {});
  assert.equal(provider.id, "pi-openrouter");
  assert.equal(provider.isConfigured(), false);
  await assert.rejects(() => provider.complete({ messages: [{ role: "user", content: "x" }] }), /OPENROUTER_API_KEY/);

  const google = createProvider({ provider: "pi-google", model: "gemini-2.5-flash" }, {});
  assert.equal(google.id, "pi-google");
  assert.equal(google.isConfigured(), false);
  await assert.rejects(() => google.complete({ messages: [{ role: "user", content: "x" }] }), /GEMINI_API_KEY/);

  const keyed = createProvider({ provider: "pi-openrouter", model: "deepseek/deepseek-v4.1-flash" }, { OPENROUTER_API_KEY: "sk-test" });
  assert.equal(keyed.isConfigured(), true);
});

test("pi provider: a model id outside the pi-ai catalogue names the catalogue size", async () => {
  const { models } = piFaux([]);
  const provider = piProvider({ provider: "openrouter", model: "no/such-model", models });
  await assert.rejects(() => provider.complete({ messages: [{ role: "user", content: "x" }] }), /no\/such-model.*1 models bundled/);
});
