import { createModels, type Api, type Context, type Message, type Model, type MutableModels } from "@earendil-works/pi-ai";
import { anthropicProvider } from "@earendil-works/pi-ai/providers/anthropic";
import { googleProvider } from "@earendil-works/pi-ai/providers/google";
import { openaiProvider } from "@earendil-works/pi-ai/providers/openai";
import { openrouterProvider } from "@earendil-works/pi-ai/providers/openrouter";
import type { ChatMessage, ModelProvider, ModelRequest, ModelResponse, ToolCall } from "@skysuit/contracts";

/** The pi-ai provider catalogues skysuit exposes as `pi-<name>` model providers. */
export type PiProviderName = "openrouter" | "google" | "openai" | "anthropic";

const ENV_VAR: Record<PiProviderName, string> = {
  openrouter: "OPENROUTER_API_KEY",
  google: "GEMINI_API_KEY",
  openai: "OPENAI_API_KEY",
  anthropic: "ANTHROPIC_API_KEY",
};

function providerFor(name: PiProviderName) {
  switch (name) {
    case "openrouter":
      return openrouterProvider();
    case "google":
      return googleProvider();
    case "openai":
      return openaiProvider();
    case "anthropic":
      return anthropicProvider();
  }
}

export interface PiProviderOptions {
  provider: PiProviderName;
  /** model id in the pi-ai catalogue, e.g. "deepseek/deepseek-v4.1-flash" */
  model: string;
  apiKey?: string;
  /** optional base-URL override (e.g. a regional OpenRouter endpoint) */
  baseUrl?: string;
  /** optional fetch override for the provider's HTTP requests (tests / proxies) */
  fetchImpl?: typeof fetch;
  /** test seam: a pre-built Models registry (e.g. with pi-ai's faux provider registered) */
  models?: MutableModels;
  /** test seam: clock for pi-ai message timestamps */
  now?: () => number;
}

const ZERO_USAGE = {
  input: 0,
  output: 0,
  cacheRead: 0,
  cacheWrite: 0,
  totalTokens: 0,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
};

/**
 * The pi-ai model seam: `@earendil-works/pi-ai` behind skysuit's
 * `ModelProvider` contract. pi-ai owns the provider catalogue and
 * the native tool-calling wire format; this adapter maps skysuit's ChatMessage
 * / ToolCall shapes onto pi-ai's Context / AssistantMessage blocks so the
 * built-in AgentHarness gets a real tool-calling turn on the Mac's own key.
 */
export function piProvider(o: PiProviderOptions): ModelProvider {
  const now = o.now ?? (() => Date.now());

  const resolveModels = (): MutableModels => {
    if (o.models) return o.models;
    const envName = ENV_VAR[o.provider];
    const key = o.apiKey;
    const models = createModels({
      authContext: {
        env: async (name) => (key !== undefined && name === envName ? key : undefined),
        fileExists: async () => false,
      },
    });
    models.setProvider(providerFor(o.provider));
    return models;
  };

  return {
    id: `pi-${o.provider}`,
    label: `Pi (${o.provider}: ${o.model})`,
    isConfigured: () => Boolean(o.models) || Boolean(o.apiKey),
    async complete(request: ModelRequest): Promise<ModelResponse> {
      if (!o.models && !o.apiKey) {
        throw new Error(`pi-${o.provider}: no API key — set ${ENV_VAR[o.provider]} in the environment`);
      }
      const models = resolveModels();
      const found = models.getModel(o.provider, o.model);
      if (!found) {
        const count = models.getModels(o.provider).length;
        throw new Error(`pi-${o.provider}: model '${o.model}' is not in the pi-ai ${o.provider} catalogue (${count} models bundled) — check the id`);
      }
      const model = (o.baseUrl ? { ...found, baseUrl: o.baseUrl } : found) as Model<Api>;
      const context = toPiContext(request, model, now());
      const message = await models.complete(model, context, {
        ...(request.maxTokens !== undefined ? { maxTokens: request.maxTokens } : {}),
        ...(request.temperature !== undefined ? { temperature: request.temperature } : {}),
        ...(o.fetchImpl ? { fetch: o.fetchImpl } : {}),
      });
      if (message.stopReason === "error" || message.stopReason === "aborted") {
        throw new Error(`pi-${o.provider}: ${message.errorMessage ?? message.stopReason}`);
      }
      const text: string[] = [];
      const toolCalls: ToolCall[] = [];
      for (const block of message.content) {
        if (block.type === "text") text.push(block.text);
        else if (block.type === "toolCall") {
          toolCalls.push({ id: block.id, name: block.name, arguments: (block.arguments ?? {}) as Record<string, unknown> });
        }
      }
      return {
        text: text.join(""),
        ...(toolCalls.length ? { toolCalls } : {}),
        usage: { inputTokens: message.usage.input, outputTokens: message.usage.output },
      };
    },
  };
}

/** Map the skysuit request (ChatMessage[], JSON-schema tools) onto pi-ai's Context. */
export function toPiContext(request: ModelRequest, model: Pick<Model<Api>, "api" | "provider" | "id">, now: number): Context {
  const system = request.messages
    .filter((m) => m.role === "system")
    .map((m) => m.content)
    .filter(Boolean)
    .join("\n\n");
  const messages: Message[] = [];
  for (const m of request.messages) {
    if (m.role === "system") continue;
    if (m.role === "user") {
      messages.push({ role: "user", content: m.content, timestamp: now });
      continue;
    }
    if (m.role === "assistant") {
      const content: Array<{ type: "text"; text: string } | { type: "toolCall"; id: string; name: string; arguments: Record<string, unknown> }> = [];
      if (m.content) content.push({ type: "text", text: m.content });
      for (const tc of m.toolCalls ?? []) {
        content.push({ type: "toolCall", id: tc.id, name: tc.name, arguments: tc.arguments });
      }
      messages.push({
        role: "assistant",
        content: content as never,
        api: model.api,
        provider: model.provider,
        model: model.id,
        usage: ZERO_USAGE,
        stopReason: m.toolCalls?.length ? "toolUse" : "stop",
        timestamp: now,
      });
      continue;
    }
    messages.push(toToolResult(m, messages.length, now));
  }
  return {
    ...(system ? { systemPrompt: system } : {}),
    messages,
    ...(request.tools?.length
      ? {
          tools: request.tools.map((t) => ({
            name: t.name,
            description: t.description,
            parameters: t.parameters,
          })),
        }
      : {}),
  };
}

function toToolResult(m: ChatMessage, index: number, now: number): Message {
  return {
    role: "toolResult",
    toolCallId: m.toolCallId ?? `call_${index}`,
    toolName: m.name ?? "tool",
    content: [{ type: "text", text: m.content }],
    isError: false,
    timestamp: now,
  } as Message;
}
