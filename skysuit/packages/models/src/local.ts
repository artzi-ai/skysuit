import type { ModelProvider } from "@skysuit/contracts";
import { openAiCompatibleProvider } from "./openai-compatible.js";

export interface LocalOptions {
  model: string;
  /** any OpenAI-compatible endpoint — Ollama, llama.cpp, LM Studio */
  baseUrl?: string;
  apiKey?: string;
  fetchImpl?: typeof fetch;
  /** OpenAI-compatible `reasoning_effort` pass-through (e.g. "none" for a thinking model) */
  reasoningEffort?: string;
}

/** Local provider: no key, OpenAI-compatible endpoint. */
export function localProvider(o: LocalOptions): ModelProvider {
  return openAiCompatibleProvider({
    id: "local",
    label: `Local (${o.model})`,
    baseUrl: o.baseUrl ?? "http://127.0.0.1:11434/v1",
    model: o.model,
    apiKey: o.apiKey,
    requiresKey: false,
    fetchImpl: o.fetchImpl,
    ...(o.reasoningEffort ? { reasoningEffort: o.reasoningEffort } : {}),
  });
}
