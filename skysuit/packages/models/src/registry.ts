import type { ModelProvider, SkysuitConfig } from "@skysuit/contracts";
import { anthropicProvider } from "./anthropic.js";
import { geminiProvider } from "./gemini.js";
import { geminiLiveProvider, isLiveGeminiModel } from "./live.js";
import { localProvider } from "./local.js";
import { openAiProvider } from "./openai.js";
import { piProvider } from "./pi.js";
import { openRouterProvider } from "./openrouter.js";
import type { ModelRegistry } from "./plugin.js";

export const BUILTIN_PROVIDERS = [
  "local",
  "openrouter",
  "gemini",
  "openai",
  "anthropic",
  "pi-openrouter",
  "pi-google",
  "pi-openai",
  "pi-anthropic",
] as const;

export interface ProviderEnv {
  OPENROUTER_API_KEY?: string;
  GEMINI_API_KEY?: string;
  OPENAI_API_KEY?: string;
  ANTHROPIC_API_KEY?: string;
}

/**
 * Resolve a model provider from a config's `model` block.
 * Keys come from the environment, never from the config file.
 */
export function createProvider(
  modelConfig: SkysuitConfig["model"],
  env: ProviderEnv = process.env as ProviderEnv,
  fetchImpl?: typeof fetch,
  plugins?: ModelRegistry,
): ModelProvider {
  switch (modelConfig.provider) {
    case "local":
      return localProvider({
        model: modelConfig.model,
        baseUrl: modelConfig.baseUrl,
        fetchImpl,
        ...(modelConfig.reasoningEffort ? { reasoningEffort: modelConfig.reasoningEffort } : {}),
      });
    case "openrouter":
      return openRouterProvider({ model: modelConfig.model, apiKey: env.OPENROUTER_API_KEY, fetchImpl });
    case "gemini":
      // gemini-live-1 / gemini-live-duplex-1 are Interactions-API only (generateContent refuses them)
      return isLiveGeminiModel(modelConfig.model)
        ? geminiLiveProvider({ model: modelConfig.model, apiKey: env.GEMINI_API_KEY, baseUrl: modelConfig.baseUrl })
        : geminiProvider({ model: modelConfig.model, apiKey: env.GEMINI_API_KEY, fetchImpl });
    case "openai":
      return openAiProvider({
        model: modelConfig.model,
        apiKey: env.OPENAI_API_KEY,
        baseUrl: modelConfig.baseUrl,
        fetchImpl,
      });
    case "anthropic":
      return anthropicProvider({
        model: modelConfig.model,
        apiKey: env.ANTHROPIC_API_KEY,
        baseUrl: modelConfig.baseUrl,
        fetchImpl,
      });
    // pi-ai provider families: `pi-*` selects the pi-ai runtime
    // (native provider catalogues + tool-calling wire format) behind the same seam.
    case "pi-openrouter":
      return piProvider({ provider: "openrouter", model: modelConfig.model, apiKey: env.OPENROUTER_API_KEY, baseUrl: modelConfig.baseUrl, fetchImpl });
    case "pi-google":
      return piProvider({ provider: "google", model: modelConfig.model, apiKey: env.GEMINI_API_KEY, baseUrl: modelConfig.baseUrl, fetchImpl });
    case "pi-openai":
      return piProvider({ provider: "openai", model: modelConfig.model, apiKey: env.OPENAI_API_KEY, baseUrl: modelConfig.baseUrl, fetchImpl });
    case "pi-anthropic":
      return piProvider({ provider: "anthropic", model: modelConfig.model, apiKey: env.ANTHROPIC_API_KEY, baseUrl: modelConfig.baseUrl, fetchImpl });
    default:
      if (plugins?.has(modelConfig.provider)) {
        return plugins.create(modelConfig.provider, {
          model: modelConfig.model,
          baseUrl: modelConfig.baseUrl,
          env,
          fetchImpl,
        });
      }
      throw new Error(
        `unknown model provider '${modelConfig.provider}' — built-in providers: ${BUILTIN_PROVIDERS.join(", ")}; loaded model plugins: ${plugins?.list().join(", ") || "(none)"}; a provider plugin goes in plugins/<name>/plugin.json`,
      );
  }
}
