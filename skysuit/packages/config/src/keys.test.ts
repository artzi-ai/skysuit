import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  AGENT_KEYS_FILENAME,
  API_KEYS_FILENAME,
  activeAgentId,
  agentKeysPath,
  apiKeysPath,
  providerKeyName,
  readAgentKeys,
  readApiKeys,
  withAgentKey,
  withApiKeys,
} from "./index.js";

function dir(): string {
  return mkdtempSync(join(tmpdir(), "skysuit-keys-"));
}

test("no keys file → empty map, and the env passes through untouched", () => {
  const d = dir();
  assert.deepEqual(readApiKeys(d), {});
  assert.deepEqual(withApiKeys({ PATH: "/bin" }, d), { PATH: "/bin" });
  assert.equal(apiKeysPath(d), join(d, API_KEYS_FILENAME));
});

test("a saved keys file is read; unknown keys and blanks are dropped", () => {
  const d = dir();
  writeFileSync(
    join(d, API_KEYS_FILENAME),
    JSON.stringify({
      OPENROUTER_API_KEY: "  sk-or-test  ",
      GEMINI_API_KEY: "gk-1",
      OTHER_SECRET: "nope",
      EMPTY: "   ",
    }),
  );
  assert.deepEqual(readApiKeys(d), { OPENROUTER_API_KEY: "sk-or-test", GEMINI_API_KEY: "gk-1" });
});

test("the real environment wins over the saved file; unset env vars do not erase it", () => {
  const d = dir();
  writeFileSync(join(d, API_KEYS_FILENAME), JSON.stringify({ OPENROUTER_API_KEY: "file-or", GEMINI_API_KEY: "file-g" }));
  const env: Record<string, string | undefined> = withApiKeys(
    { OPENROUTER_API_KEY: "env-or", PATH: "/usr/bin", EMPTY: "" },
    d,
  );
  assert.equal(env.OPENROUTER_API_KEY, "env-or");
  assert.equal(env.GEMINI_API_KEY, "file-g");
  assert.equal(env.PATH, "/usr/bin");
  assert.equal(env.EMPTY, undefined);
});

test("a malformed keys file is an empty map, never a crash", () => {
  const d = dir();
  writeFileSync(join(d, API_KEYS_FILENAME), "{ not json");
  assert.deepEqual(readApiKeys(d), {});
  writeFileSync(join(d, API_KEYS_FILENAME), "[1,2,3]");
  assert.deepEqual(readApiKeys(d), {});
});

// ── per-agent custom keys ─────────────────────────────────

function withAgent(d: string, agentId: string, entry: unknown): void {
  writeFileSync(join(d, "agents.json"), JSON.stringify({ active: agentId, agents: [{ id: agentId }] }));
  writeFileSync(agentKeysPath(d), JSON.stringify({ [agentId]: entry }));
}

test("agent keys file: only valid entries are read; a malformed file is empty", () => {
  const d = dir();
  assert.deepEqual(readAgentKeys(d), {});
  assert.equal(agentKeysPath(d), join(d, AGENT_KEYS_FILENAME));
  writeFileSync(
    agentKeysPath(d),
    JSON.stringify({
      muse: { kind: "OPENROUTER_API_KEY", key: "  sk-or-agent  " },
      bad: { kind: "NOT_A_KEY", key: "x" },
      blank: { kind: "GEMINI_API_KEY", key: "   " },
      wrong: "string",
    }),
  );
  assert.deepEqual(readAgentKeys(d), { muse: { kind: "OPENROUTER_API_KEY", key: "sk-or-agent" } });
  writeFileSync(agentKeysPath(d), "{ not json");
  assert.deepEqual(readAgentKeys(d), {});
});

test("the active agent's custom key wins for its provider; the system key stays untouched", () => {
  const d = dir();
  writeFileSync(join(d, API_KEYS_FILENAME), JSON.stringify({ OPENROUTER_API_KEY: "file-or" }));
  withAgent(d, "muse", { kind: "OPENROUTER_API_KEY", key: "sk-or-agent" });
  assert.equal(activeAgentId(d), "muse");
  const env = withAgentKey({ OPENROUTER_API_KEY: "env-or", PATH: "/bin" }, d, "openrouter");
  assert.equal(env.OPENROUTER_API_KEY, "sk-or-agent", "the agent's own key is the most specific");
  assert.equal(env.PATH, "/bin");
  // the same stored system keys are unchanged: a custom key never overwrites api-keys.json
  assert.deepEqual(readApiKeys(d), { OPENROUTER_API_KEY: "file-or" });
  // another provider's key is not touched by this entry
  const genv = withAgentKey({ GEMINI_API_KEY: "env-g" }, d, "gemini");
  assert.equal(genv.GEMINI_API_KEY, "env-g");
});

test("no active agent, no entry, or a different key kind leaves env unchanged", () => {
  const d = dir();
  const base = { OPENROUTER_API_KEY: "env-or" };
  // no agents.json at all
  assert.equal(withAgentKey({ ...base }, d, "openrouter").OPENROUTER_API_KEY, "env-or");
  // an active agent with no custom key
  writeFileSync(join(d, "agents.json"), JSON.stringify({ active: "muse", agents: [] }));
  assert.equal(withAgentKey({ ...base }, d, "openrouter").OPENROUTER_API_KEY, "env-or");
  // an agent key stored for GEMINI is never handed to OpenRouter (nor vice versa)
  withAgent(d, "muse", { kind: "GEMINI_API_KEY", key: "gk-agent" });
  assert.equal(withAgentKey({ ...base }, d, "openrouter").OPENROUTER_API_KEY, "env-or");
  const env: Record<string, string | undefined> = {};
  assert.equal(withAgentKey(env, d, "gemini").GEMINI_API_KEY, "gk-agent");
  // a local provider reads no key
  assert.equal(withAgentKey({ PATH: "/bin" }, d, "local").PATH, "/bin");
  assert.equal(withAgentKey(env, d, "local").GEMINI_API_KEY, undefined);
});

test("providerKeyName maps the built-in providers; local and unknown = none", () => {
  assert.equal(providerKeyName("openrouter"), "OPENROUTER_API_KEY");
  assert.equal(providerKeyName("pi-openrouter"), "OPENROUTER_API_KEY");
  assert.equal(providerKeyName("gemini"), "GEMINI_API_KEY");
  assert.equal(providerKeyName("pi-google"), "GEMINI_API_KEY");
  assert.equal(providerKeyName("openai"), "OPENAI_API_KEY");
  assert.equal(providerKeyName("pi-openai"), "OPENAI_API_KEY");
  assert.equal(providerKeyName("anthropic"), "ANTHROPIC_API_KEY");
  assert.equal(providerKeyName("pi-anthropic"), "ANTHROPIC_API_KEY");
  assert.equal(providerKeyName("local"), undefined);
  assert.equal(providerKeyName("whatever"), undefined);
});

test("the saved keys file also carries OPENAI_API_KEY and ANTHROPIC_API_KEY", () => {
  const d = dir();
  writeFileSync(
    join(d, API_KEYS_FILENAME),
    JSON.stringify({ OPENAI_API_KEY: "sk-oai-1", ANTHROPIC_API_KEY: "sk-ant-1" }),
  );
  assert.deepEqual(readApiKeys(d), { OPENAI_API_KEY: "sk-oai-1", ANTHROPIC_API_KEY: "sk-ant-1" });
  assert.deepEqual(withApiKeys({ PATH: "/bin" }, d), { PATH: "/bin", OPENAI_API_KEY: "sk-oai-1", ANTHROPIC_API_KEY: "sk-ant-1" });
});
