import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

/**
 * THE SAVED API KEYS: the Mac app's
 * Settings → API Keys pane writes `<data>/api-keys.json` (owner-only, 0600)
 * with the cloud provider keys. The agent host reads the SAME file as a
 * fallback under the environment — an env var always wins, so an existing
 * shell/launchd setup keeps working unchanged.
 *
 * The keys never live in `skysuit.config.json`.
 */

/** The API key names the Settings screen stores and the host reads. */
export const API_KEY_NAMES = [
  "OPENROUTER_API_KEY",
  "GEMINI_API_KEY",
  "OPENAI_API_KEY",
  "ANTHROPIC_API_KEY",
] as const;
export type ApiKeyName = (typeof API_KEY_NAMES)[number];

/** The file the Settings → API Keys pane writes inside the data dir. */
export const API_KEYS_FILENAME = "api-keys.json";

export function apiKeysPath(dataDir: string): string {
  return resolve(dataDir, API_KEYS_FILENAME);
}

/**
 * Read the saved API keys. A missing, unreadable or malformed file is an empty
 * map (a broken keys file must never take the host down); unknown keys are
 * ignored and blank values dropped.
 */
export function readApiKeys(dataDir: string): Partial<Record<ApiKeyName, string>> {
  const file = apiKeysPath(dataDir);
  if (!existsSync(file)) return {};
  try {
    const raw: unknown = JSON.parse(readFileSync(file, "utf8"));
    if (typeof raw !== "object" || raw === null || Array.isArray(raw)) return {};
    const out: Partial<Record<ApiKeyName, string>> = {};
    for (const name of API_KEY_NAMES) {
      const v = (raw as Record<string, unknown>)[name];
      if (typeof v === "string" && v.trim()) out[name] = v.trim();
    }
    return out;
  } catch {
    return {};
  }
}

/** the environment a provider should see: the saved keys under the real env (env wins) */
export function withApiKeys<T extends Record<string, string | undefined>>(env: T, dataDir: string): T {
  const out: Record<string, string | undefined> = { ...readApiKeys(dataDir) };
  for (const [k, v] of Object.entries(env)) {
    if (v !== undefined && v !== "") out[k] = v;
  }
  return out as T;
}

/**
 * PER-AGENT CUSTOM API KEYS: the agent wizard offers "use the system key" OR
 * "a custom key for this agent". A custom key is kept in `<data>/agent-keys.json` (owner-only,
 * 0600), keyed by the roster agent id — NOT in `api-keys.json`, so it never overwrites the
 * system key, and removing it returns the agent to the system key unchanged.
 *
 * The entry records its KIND beside the value: if the agent's provider is later switched (say
 * OpenRouter → Gemini), its old OpenRouter key must never be handed to Gemini.
 */
export const AGENT_KEYS_FILENAME = "agent-keys.json";

export interface AgentKeyEntry {
  kind: ApiKeyName;
  key: string;
}

export function agentKeysPath(dataDir: string): string {
  return resolve(dataDir, AGENT_KEYS_FILENAME);
}

/** Read the per-agent custom keys. Missing/unreadable/malformed = empty map (same rule as readApiKeys). */
export function readAgentKeys(dataDir: string): Record<string, AgentKeyEntry> {
  const file = agentKeysPath(dataDir);
  if (!existsSync(file)) return {};
  try {
    const raw: unknown = JSON.parse(readFileSync(file, "utf8"));
    if (typeof raw !== "object" || raw === null || Array.isArray(raw)) return {};
    const out: Record<string, AgentKeyEntry> = {};
    for (const [agentId, v] of Object.entries(raw as Record<string, unknown>)) {
      if (!agentId.trim() || typeof v !== "object" || v === null) continue;
      const kind = (v as Record<string, unknown>).kind;
      const key = (v as Record<string, unknown>).key;
      if (typeof kind !== "string" || !(API_KEY_NAMES as readonly string[]).includes(kind)) continue;
      if (typeof key !== "string" || !key.trim()) continue;
      out[agentId] = { kind: kind as ApiKeyName, key: key.trim() };
    }
    return out;
  } catch {
    return {};
  }
}

/** The roster's ONE active agent id (`<data>/agents.json`), when there is one. */
export function activeAgentId(dataDir: string): string | undefined {
  const file = resolve(dataDir, "agents.json");
  if (!existsSync(file)) return undefined;
  try {
    const raw: unknown = JSON.parse(readFileSync(file, "utf8"));
    if (typeof raw !== "object" || raw === null) return undefined;
    const active = (raw as Record<string, unknown>).active;
    return typeof active === "string" && active.trim() ? active.trim() : undefined;
  } catch {
    return undefined;
  }
}

/** Which key name a model provider reads — the same mapping `createProvider` does. */
export function providerKeyName(provider: string): ApiKeyName | undefined {
  switch (provider) {
    case "openrouter":
    case "pi-openrouter":
      return "OPENROUTER_API_KEY";
    case "gemini":
    case "pi-google":
      return "GEMINI_API_KEY";
    case "openai":
    case "pi-openai":
      return "OPENAI_API_KEY";
    case "anthropic":
    case "pi-anthropic":
      return "ANTHROPIC_API_KEY";
    default:
      return undefined;
  }
}

/**
 * The active agent's custom key, applied over `env`: the MOST specific key wins for the agent
 * that was given one (the user chose "custom key for this agent"), while the system key (env,
 * then `api-keys.json`) stays untouched for every other agent. No active agent, no custom
 * entry for it, or an entry for a DIFFERENT key kind = env unchanged.
 */
export function withAgentKey<T extends Record<string, string | undefined>>(
  env: T,
  dataDir: string,
  provider: string,
): T {
  const name = providerKeyName(provider);
  if (!name) return env;
  const id = activeAgentId(dataDir);
  if (!id) return env;
  const entry = readAgentKeys(dataDir)[id];
  if (!entry || entry.kind !== name) return env;
  return { ...env, [name]: entry.key };
}
