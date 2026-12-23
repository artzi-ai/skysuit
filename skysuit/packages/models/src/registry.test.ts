import test from "node:test";
import assert from "node:assert/strict";
import { createProvider } from "./index.js";

interface Captured {
  url: string;
  headers: Record<string, string>;
  body: Record<string, unknown>;
}

function fakeFetch(captured: Captured[], payload: unknown): typeof fetch {
  return (async (url: string | URL | Request, init?: RequestInit) => {
    captured.push({
      url: String(url),
      headers: (init?.headers ?? {}) as Record<string, string>,
      body: JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>,
    });
    return new Response(JSON.stringify(payload), { status: 200, headers: { "content-type": "application/json" } });
  }) as typeof fetch;
}

test("openrouter: bearer key, model and tool mapping", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "openrouter", model: "openrouter/auto" },
    { OPENROUTER_API_KEY: "sk-test" },
    fakeFetch(captured, {
      choices: [{ message: { content: "hi", tool_calls: [{ id: "c1", function: { name: "draw", arguments: "{\"x\":1}" } }] } }],
      usage: { prompt_tokens: 3, completion_tokens: 2 },
    }),
  );
  assert.equal(provider.isConfigured(), true);
  const res = await provider.complete({ messages: [{ role: "user", content: "hello" }] });
  assert.equal(res.text, "hi");
  assert.deepEqual(res.toolCalls, [{ id: "c1", name: "draw", arguments: { x: 1 } }]);
  assert.equal(captured[0]!.url, "https://openrouter.ai/api/v1/chat/completions");
  assert.equal(captured[0]!.headers.authorization, "Bearer sk-test");
  assert.equal(captured[0]!.body.model, "openrouter/auto");
});

test("openrouter without a key refuses before any fetch", async () => {
  const captured: Captured[] = [];
  const provider = createProvider({ provider: "openrouter", model: "openrouter/auto" }, {}, fakeFetch(captured, {}));
  assert.equal(provider.isConfigured(), false);
  await assert.rejects(() => provider.complete({ messages: [{ role: "user", content: "x" }] }), /OPENROUTER_API_KEY/);
  assert.equal(captured.length, 0);
});

test("gemini: system split into systemInstruction, model role mapped, key in header", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "gemini", model: "gemini-2.5-flash" },
    { GEMINI_API_KEY: "gk" },
    fakeFetch(captured, { candidates: [{ content: { parts: [{ text: "yo" }] } }] }),
  );
  const res = await provider.complete({
    messages: [
      { role: "system", content: "be brief" },
      { role: "user", content: "hi" },
      { role: "assistant", content: "hello" },
      { role: "user", content: "again" },
    ],
  });
  assert.equal(res.text, "yo");
  assert.match(captured[0]!.url, /models\/gemini-2\.5-flash:generateContent$/);
  assert.equal(captured[0]!.headers["x-goog-api-key"], "gk");
  assert.deepEqual((captured[0]!.body.systemInstruction as { parts: Array<{ text: string }> }).parts[0]!.text, "be brief");
  const contents = captured[0]!.body.contents as Array<{ role: string }>;
  assert.deepEqual(contents.map((c) => c.role), ["user", "model", "user"]);
});

test("local: no key required, base URL from config", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "local", model: "qwen2.5:7b-instruct", baseUrl: "http://127.0.0.1:11434/v1" },
    {},
    fakeFetch(captured, { choices: [{ message: { content: "local hi" } }] }),
  );
  assert.equal(provider.isConfigured(), true);
  const res = await provider.complete({ messages: [{ role: "user", content: "hi" }] });
  assert.equal(res.text, "local hi");
  assert.equal(captured[0]!.url, "http://127.0.0.1:11434/v1/chat/completions");
  assert.equal(captured[0]!.headers.authorization, undefined);
});

test("unknown provider names the remedy", () => {
  assert.throws(
    () => createProvider({ provider: "mystery", model: "m" }, {}),
    /unknown model provider 'mystery'.*plugins\//,
  );
});

test("openrouter: a tool round trip sends the assistant tool_calls and the tool_call_id back", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "openrouter", model: "openrouter/auto" },
    { OPENROUTER_API_KEY: "sk-test" },
    fakeFetch(captured, { choices: [{ message: { content: "done" } }] }),
  );
  const res = await provider.complete({
    messages: [
      { role: "user", content: "look" },
      { role: "assistant", content: "", toolCalls: [{ id: "c1", name: "screen.ax", arguments: { limit: 25 } }] },
      { role: "tool", name: "screen.ax", toolCallId: "c1", content: "{\"nodes\":[]}" },
    ],
  });
  assert.equal(res.text, "done");
  const messages = captured[0]!.body.messages as Array<Record<string, unknown>>;
  assert.deepEqual(messages[1], {
    role: "assistant",
    content: null,
    tool_calls: [{ id: "c1", type: "function", function: { name: "screen.ax", arguments: "{\"limit\":25}" } }],
  });
  assert.deepEqual(messages[2], { role: "tool", tool_call_id: "c1", content: "{\"nodes\":[]}" });
});

test("local: an image message maps to an OpenAI content array with a data-URL image part", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "local", model: "qwen3.8:latest" },
    {},
    fakeFetch(captured, { choices: [{ message: { content: "ok" } }] }),
  );
  await provider.complete({
    messages: [
      { role: "user", content: "look", images: ["RkFLRQ=="] },
      { role: "user", content: "plain" },
    ],
  });
  const msgs = captured[0]!.body.messages as Array<Record<string, unknown>>;
  assert.deepEqual(msgs[0]!.content, [
    { type: "text", text: "look" },
    { type: "image_url", image_url: { url: "data:image/png;base64,RkFLRQ==" } },
  ]);
  assert.equal(msgs[1]!.content, "plain");
});

test("local: model.reasoningEffort is passed through as OpenAI reasoning_effort", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "local", model: "qwen3.8:latest", reasoningEffort: "none" },
    {},
    fakeFetch(captured, { choices: [{ message: { content: "ok" } }] }),
  );
  await provider.complete({ messages: [{ role: "user", content: "hi" }] });
  assert.equal(captured[0]!.body.reasoning_effort, "none");
});

// ── OpenAI · Anthropic API-key providers ───────────────

test("openai: bearer key, chat-completions URL, model and tool mapping", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "openai", model: "gpt-5.4" },
    { OPENAI_API_KEY: "sk-oai" },
    fakeFetch(captured, { choices: [{ message: { content: "hi from openai" } }] }),
  );
  assert.equal(provider.isConfigured(), true);
  const res = await provider.complete({ messages: [{ role: "user", content: "hello" }] });
  assert.equal(res.text, "hi from openai");
  assert.equal(captured[0]!.url, "https://api.openai.com/v1/chat/completions");
  assert.equal(captured[0]!.headers.authorization, "Bearer sk-oai");
  assert.equal(captured[0]!.body.model, "gpt-5.4");
});

test("openai without a key refuses before any fetch, naming OPENAI_API_KEY", async () => {
  const captured: Captured[] = [];
  const provider = createProvider({ provider: "openai", model: "gpt-5.4" }, {}, fakeFetch(captured, {}));
  assert.equal(provider.isConfigured(), false);
  await assert.rejects(() => provider.complete({ messages: [{ role: "user", content: "x" }] }), /OPENAI_API_KEY/);
  assert.equal(captured.length, 0);
});

test("anthropic: messages API — system top-level, x-api-key, tool_use / tool_result round trip", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "anthropic", model: "claude-sonnet-5-5" },
    { ANTHROPIC_API_KEY: "sk-ant" },
    fakeFetch(captured, {
      content: [
        { type: "text", text: "checking" },
        { type: "tool_use", id: "tu1", name: "screen.ax", input: { limit: 25 } },
      ],
      usage: { input_tokens: 5, output_tokens: 7 },
    }),
  );
  assert.equal(provider.isConfigured(), true);
  const res = await provider.complete({
    messages: [
      { role: "system", content: "be brief" },
      { role: "user", content: "look" },
      { role: "assistant", content: "", toolCalls: [{ id: "c1", name: "screen.ax", arguments: { limit: 25 } }] },
      { role: "tool", name: "screen.ax", toolCallId: "c1", content: "{\"nodes\":[]}" },
    ],
    tools: [{ name: "screen.ax", description: "read the accessibility tree", parameters: { type: "object" } }],
    maxTokens: 300,
  });
  assert.equal(res.text, "checking");
  assert.deepEqual(res.toolCalls, [{ id: "tu1", name: "screen.ax", arguments: { limit: 25 } }]);
  assert.deepEqual(res.usage, { inputTokens: 5, outputTokens: 7 });
  assert.equal(captured[0]!.url, "https://api.anthropic.com/v1/messages");
  assert.equal(captured[0]!.headers["x-api-key"], "sk-ant");
  assert.equal(captured[0]!.headers["anthropic-version"], "2023-06-01");
  assert.equal(captured[0]!.body.system, "be brief");
  assert.equal(captured[0]!.body.max_tokens, 300);
  assert.deepEqual(captured[0]!.body.tools, [
    { name: "screen.ax", description: "read the accessibility tree", input_schema: { type: "object" } },
  ]);
  const messages = captured[0]!.body.messages as Array<{ role: string; content: Array<Record<string, unknown>> }>;
  assert.deepEqual(messages.map((m) => m.role), ["user", "assistant", "user"]);
  assert.deepEqual(messages[1]!.content, [{ type: "tool_use", id: "c1", name: "screen.ax", input: { limit: 25 } }]);
  assert.deepEqual(messages[2]!.content, [{ type: "tool_result", tool_use_id: "c1", content: "{\"nodes\":[]}" }]);
});

test("anthropic without a key refuses before any fetch, naming ANTHROPIC_API_KEY", async () => {
  const captured: Captured[] = [];
  const provider = createProvider({ provider: "anthropic", model: "claude-sonnet-5-5" }, {}, fakeFetch(captured, {}));
  assert.equal(provider.isConfigured(), false);
  await assert.rejects(() => provider.complete({ messages: [{ role: "user", content: "x" }] }), /ANTHROPIC_API_KEY/);
  assert.equal(captured.length, 0);
});

test("anthropic: an image rides as a base64 image block; consecutive user turns merge; max_tokens has a default", async () => {
  const captured: Captured[] = [];
  const provider = createProvider(
    { provider: "anthropic", model: "claude-sonnet-5-5" },
    { ANTHROPIC_API_KEY: "sk-ant" },
    fakeFetch(captured, { content: [{ type: "text", text: "ok" }] }),
  );
  await provider.complete({
    messages: [
      { role: "user", content: "look", images: ["RkFLRQ=="] },
      { role: "user", content: "plain" },
    ],
  });
  const messages = captured[0]!.body.messages as Array<{ role: string; content: Array<Record<string, unknown>> }>;
  assert.equal(messages.length, 1, "consecutive user turns merge into one");
  assert.deepEqual(messages[0]!.content, [
    { type: "text", text: "look" },
    { type: "image", source: { type: "base64", media_type: "image/png", data: "RkFLRQ==" } },
    { type: "text", text: "plain" },
  ]);
  assert.equal(typeof captured[0]!.body.max_tokens, "number");
});

test("pi provider: pi-openai and pi-anthropic wire the same seam with their own env keys", () => {
  const captured: Captured[] = [];
  const oai = createProvider({ provider: "pi-openai", model: "gpt-5.4" }, {});
  assert.equal(oai.id, "pi-openai");
  assert.equal(oai.isConfigured(), false);
  const ant = createProvider({ provider: "pi-anthropic", model: "claude-sonnet-5-5" }, {});
  assert.equal(ant.id, "pi-anthropic");
  assert.equal(ant.isConfigured(), false);
  const keyed = createProvider({ provider: "pi-anthropic", model: "claude-sonnet-5-5" }, { ANTHROPIC_API_KEY: "sk-ant" });
  assert.equal(keyed.isConfigured(), true);
  assert.equal(captured.length, 0);
});
