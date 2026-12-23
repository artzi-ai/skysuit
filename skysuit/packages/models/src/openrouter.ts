import type { ModelProvider } from "@skysuit/contracts";
import { openAiCompatibleProvider } from "./openai-compatible.js";

export interface OpenRouterOptions {
  model: string;
  apiKey?: string;
  baseUrl?: string;
  fetchImpl?: typeof fetch;
}

/** OpenRouter provider — key from OPENROUTER_API_KEY. */
export function openRouterProvider(o: OpenRouterOptions): ModelProvider {
  return openAiCompatibleProvider({
    id: "openrouter",
    label: `OpenRouter (${o.model})`,
    baseUrl: o.baseUrl ?? "https://openrouter.ai/api/v1",
    model: o.model,
    apiKey: o.apiKey,
    requiresKey: true,
    fetchImpl: o.fetchImpl,
  });
}
