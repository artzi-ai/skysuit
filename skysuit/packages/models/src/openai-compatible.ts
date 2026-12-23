import type { ChatMessage, ModelProvider, ModelRequest, ModelResponse, ToolCall } from "@skysuit/contracts";

interface ChatCompletionResponse {
  choices?: Array<{
    message?: {
      content?: string | null;
      tool_calls?: Array<{ id?: string; function?: { name?: string; arguments?: string } }>;
    };
  }>;
  usage?: { prompt_tokens?: number; completion_tokens?: number };
}

/**
 * Shared OpenAI-compatible chat-completions caller: OpenRouter is one of these,
 * and so is every local server (Ollama, llama.cpp, LM Studio). One request
 * shape, one response mapper.
 */
export interface OpenAiCompatibleOptions {
  id: string;
  label: string;
  baseUrl: string;
  model: string;
  apiKey?: string;
  requiresKey: boolean;
  /** the environment variable named in the missing-key refusal (default: derived from id) */
  keyEnv?: string;
  headers?: Record<string, string>;
  fetchImpl?: typeof fetch;
  /** OpenAI-compatible `reasoning_effort` (e.g. "none" turns a thinking model's reasoning off) */
  reasoningEffort?: string;
}

export function openAiCompatibleProvider(o: OpenAiCompatibleOptions): ModelProvider {
  const fetchFn = o.fetchImpl ?? fetch;
  return {
    id: o.id,
    label: o.label,
    isConfigured: () => !o.requiresKey || Boolean(o.apiKey),
    async complete(request: ModelRequest): Promise<ModelResponse> {
      if (o.requiresKey && !o.apiKey) {
        const env = o.keyEnv ?? (o.id === "openrouter" ? "OPENROUTER_API_KEY" : "the provider key");
        throw new Error(`${o.id}: no API key — set ${env} in the environment`);
      }
      const url = `${o.baseUrl.replace(/\/$/, "")}/chat/completions`;
      const res = await fetchFn(url, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          ...(o.apiKey ? { authorization: `Bearer ${o.apiKey}` } : {}),
          ...o.headers,
        },
        body: JSON.stringify({
          model: o.model,
          messages: toOpenAiMessages(request.messages),
          ...(request.tools?.length
            ? {
                tools: request.tools.map((t) => ({
                  type: "function",
                  function: { name: t.name, description: t.description, parameters: t.parameters },
                })),
              }
            : {}),
          ...(o.reasoningEffort ? { reasoning_effort: o.reasoningEffort } : {}),
          ...(request.maxTokens !== undefined ? { max_tokens: request.maxTokens } : {}),
          ...(request.temperature !== undefined ? { temperature: request.temperature } : {}),
        }),
      });
      const text = await res.text();
      if (!res.ok) throw new Error(`${o.id}: HTTP ${res.status} — ${text.slice(0, 300)}`);
      const data = JSON.parse(text) as ChatCompletionResponse;
      const message = data.choices?.[0]?.message;
      const toolCalls: ToolCall[] = (message?.tool_calls ?? []).map((tc, i) => ({
        id: tc.id ?? `call_${i}`,
        name: tc.function?.name ?? "unknown",
        arguments: parseArgs(tc.function?.arguments),
      }));
      return {
        text: message?.content ?? "",
        ...(toolCalls.length ? { toolCalls } : {}),
        usage: { inputTokens: data.usage?.prompt_tokens, outputTokens: data.usage?.completion_tokens },
      };
    },
  };
}

function toOpenAiMessages(messages: ChatMessage[]): Array<Record<string, unknown>> {
  return messages.map((m) => {
    // an assistant turn that called tools must carry the calls back, or the
    // tool result has nothing to answer (OpenAI-compatible 400s on an orphan)
    if (m.role === "assistant" && m.toolCalls?.length) {
      return {
        role: "assistant",
        content: m.content || null,
        tool_calls: m.toolCalls.map((tc) => ({
          id: tc.id,
          type: "function",
          function: { name: tc.name, arguments: JSON.stringify(tc.arguments) },
        })),
      };
    }
    if (m.role === "tool") {
      return {
        role: "tool",
        ...(m.toolCallId !== undefined ? { tool_call_id: m.toolCallId } : {}),
        content: m.content,
      };
    }
    if (m.images?.length) {
      return {
        role: m.role,
        ...(m.name !== undefined ? { name: m.name } : {}),
        content: [
          ...(m.content ? [{ type: "text", text: m.content }] : []),
          ...m.images.map((b64) => ({ type: "image_url", image_url: { url: `data:image/png;base64,${b64}` } })),
        ],
      };
    }
    return { role: m.role, content: m.content, ...(m.name !== undefined ? { name: m.name } : {}) };
  });
}

function parseArgs(raw: string | undefined): Record<string, unknown> {
  if (!raw) return {};
  try {
    const parsed: unknown = JSON.parse(raw);
    return typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : {};
  } catch {
    return { raw };
  }
}
