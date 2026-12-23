import type { ModelProvider } from "@skysuit/contracts";
import { openAiCompatibleProvider } from "./openai-compatible.js";

export interface OpenAiOptions {
  model: string;
  apiKey?: string;
  baseUrl?: string;
  fetchImpl?: typeof fetch;
}

/** OpenAI provider — key from OPENAI_API_KEY; OpenAI's own chat-completions API. */
export function openAiProvider(o: OpenAiOptions): ModelProvider {
  return openAiCompatibleProvider({
    id: "openai",
    label: `OpenAI (${o.model})`,
    baseUrl: o.baseUrl ?? "https://api.openai.com/v1",
    model: o.model,
    apiKey: o.apiKey,
    requiresKey: true,
    keyEnv: "OPENAI_API_KEY",
    fetchImpl: o.fetchImpl,
  });
}
