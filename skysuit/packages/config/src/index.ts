import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import type { SkysuitConfig, ProviderKind } from "@skysuit/contracts";

export {
  API_KEY_NAMES,
  API_KEYS_FILENAME,
  AGENT_KEYS_FILENAME,
  apiKeysPath,
  agentKeysPath,
  readApiKeys,
  readAgentKeys,
  activeAgentId,
  providerKeyName,
  withApiKeys,
  withAgentKey,
} from "./keys.js";
export type { ApiKeyName, AgentKeyEntry } from "./keys.js";

/** The one config file, in the repo root or beside the app's data dir. */
export const CONFIG_FILENAME = "skysuit.config.json";

/** The user's private Skysuit home: `~/.skysuit` (env SKYSUIT_HOME overrides). */
export function skysuitHome(env: Record<string, string | undefined> = process.env): string {
  const override = env.SKYSUIT_HOME;
  return override && override.trim() ? resolve(override) : join(homedir(), ".skysuit");
}

/**
 * Is `root` an app bundle's Resources (`Skysuit.app/Contents/Resources`) rather than a source
 * checkout? A bundle carries the shipped extras (`skysuit/packages/…`) and no package.json; a
 * checkout has both. Mirrors `SkysuitPaths.isBundledRoot` in the Mac app and the CLI's
 * `isBundledSkysuitRoot`.
 */
export function isBundledSkysuitRoot(root: string): boolean {
  return existsSync(join(root, "skysuit", "packages")) && !existsSync(join(root, "package.json"));
}

/** The user's plugins directory (`~/.skysuit/plugins`) — local driver · model · tool plugins. */
export function userPluginsDir(env: Record<string, string | undefined> = process.env): string {
  return join(skysuitHome(env), "plugins");
}

/** The user's config file (`~/.skysuit/config/skysuit.config.json`). */
export function userConfigPath(env: Record<string, string | undefined> = process.env): string {
  return join(skysuitHome(env), "config", CONFIG_FILENAME);
}

function base(): SkysuitConfig {
  return {
    model: { provider: "local", model: "qwen2.5:7b-instruct", baseUrl: "http://127.0.0.1:11434/v1" },
    // The persona the shipped example config carries: a zero-config first run must not leave
    // the built-in agent with no instruction to speak (fresh-install VM take seg14: the model
    // answered text-only and never called voice.speak — the reply was neither spoken nor shown).
    identity: {
      name: "Skysuit",
      persona: "You see the screen, draw on it, and speak briefly.",
      skin: "default",
      agentSkin: "default",
      pronunciations: [],
    },
    tools: { enabled: ["see", "act", "draw", "speak", "remember", "handoff", "feedback", "skins", "update"] },
    // the plugins whose modules may be imported at startup — every other manifest
    // is discovered but never executed (see SkysuitConfig.plugins)
    plugins: { enabled: ["camera-mac", "screen-mac"] },
    driver: { adapter: "null" },
    audio: {
      inputs: ["microphone", "system", "media"],
      diarization: true,
      asr: {
        engine: "endpoint",
        url: "http://127.0.0.1:8001/v1/audio/transcriptions",
        model: "mlx-whisper",
      },
    },
    directories: { data: "./data", plugins: "./plugins", skins: "./skins" },
    triggers: { tickMs: 30_000, wakeOnSpeak: true },
    limits: { maxTurnsPerWake: 6, contextBudgetChars: 24_000 },
    memory: { file: "./data/memory.md", capChars: 8_000 },
    safety: { pauseBeforeRiskyMs: 3_000 },
    permissions: { screenCapture: true, accessibility: true, microphone: true, input: true },
  };
}

/**
 * The model presets: local, OpenRouter, Gemini, OpenAI and Anthropic (Claude).
 * A preset is a starting point, not a rule: swap any field in skysuit.config.json.
 */
export const PRESETS: Record<ProviderKind, SkysuitConfig> = {
  // Ollama / llama.cpp / LM Studio — any OpenAI-compatible local endpoint, no key
  local: { ...base(), preset: "local", model: { provider: "local", model: "qwen2.5:7b-instruct", baseUrl: "http://127.0.0.1:11434/v1" } },
  // OpenRouter — key in OPENROUTER_API_KEY; openrouter/auto routes for you
  openrouter: { ...base(), preset: "openrouter", model: { provider: "openrouter", model: "openrouter/auto" } },
  // Gemini — key in GEMINI_API_KEY
  gemini: { ...base(), preset: "gemini", model: { provider: "gemini", model: "gemini-2.5-flash" } },
  // OpenAI — key in OPENAI_API_KEY
  openai: { ...base(), preset: "openai", model: { provider: "openai", model: "gpt-5.4" } },
  // Anthropic Claude — key in ANTHROPIC_API_KEY
  anthropic: { ...base(), preset: "anthropic", model: { provider: "anthropic", model: "claude-sonnet-5-5" } },
};

type Plain = Record<string, unknown>;

function isPlain(v: unknown): v is Plain {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/** Merge a partial config over a base, one plain object at a time (arrays replace). */
export function mergeConfig(baseConfig: SkysuitConfig, partial: unknown): SkysuitConfig {
  if (!isPlain(partial)) throw new Error("config patch must be an object");
  const out: Plain = { ...(baseConfig as unknown as Plain) };
  for (const [k, v] of Object.entries(partial)) {
    const current = out[k];
    out[k] = isPlain(v) && isPlain(current) ? mergeConfig(current as unknown as SkysuitConfig, v) : v;
  }
  return out as unknown as SkysuitConfig;
}

/** Zero-config first run: the local preset with every default. */
export function defaultConfig(preset: ProviderKind = "local"): SkysuitConfig {
  return structuredClone(PRESETS[preset]);
}

export interface LoadedConfig {
  config: SkysuitConfig;
  /** where the config came from: the preset alone, or a file (with the preset it built on) */
  source: "preset" | "file";
  path: string | null;
}

/**
 * Load skysuit.config.json when present, else return the preset.
 * A file's optional `"preset"` field selects the base the file is merged onto.
 */
export function loadConfig(path?: string): LoadedConfig {
  const file = resolve(path ?? CONFIG_FILENAME);
  if (!existsSync(file)) {
    return { config: defaultConfig("local"), source: "preset", path: null };
  }
  const raw: unknown = JSON.parse(readFileSync(file, "utf8"));
  if (!isPlain(raw)) throw new Error(`${file}: config must be a JSON object`);
  const presetName = typeof raw.preset === "string" && raw.preset in PRESETS ? (raw.preset as ProviderKind) : "local";
  return { config: mergeConfig(defaultConfig(presetName), raw), source: "file", path: file };
}
