import type { ChatMessage, ModelProvider, ModelRequest, ModelResponse, ToolCall } from "@skysuit/contracts";

export interface AnthropicOptions {
  model: string;
  /** key from ANTHROPIC_API_KEY */
  apiKey?: string;
  /** optional base-URL override (default https://api.anthropic.com) */
  baseUrl?: string;
  fetchImpl?: typeof fetch;
}

/** The Anthropic messages API requires `max_tokens`; use this when the request names none. */
const DEFAULT_MAX_TOKENS = 4096;
const API_VERSION = "2023-06-01";

interface AnthropicContentBlock {
  type?: string;
  text?: string;
  id?: string;
  name?: string;
  input?: Record<string, unknown>;
}

interface AnthropicResponse {
  content?: AnthropicContentBlock[];
  usage?: { input_tokens?: number; output_tokens?: number };
}

type AnthropicBlock = Record<string, unknown>;

/**
 * Anthropic (Claude) provider — key from ANTHROPIC_API_KEY. The wire format is the
 * Messages API (`POST /v1/messages`): the system prompt is a top-level field,
 * tool calls are `tool_use` blocks and tool results are `tool_result` blocks in a
 * user turn.
 */
export function anthropicProvider(o: AnthropicOptions): ModelProvider {
  const fetchFn = o.fetchImpl ?? fetch;
  return {
    id: "anthropic",
    label: `Anthropic (${o.model})`,
    isConfigured: () => Boolean(o.apiKey),
    async complete(request: ModelRequest): Promise<ModelResponse> {
      if (!o.apiKey) {
        throw new Error("anthropic: no API key — set ANTHROPIC_API_KEY in the environment");
      }
      const base = (o.baseUrl ?? "https://api.anthropic.com").replace(/\/$/, "");
      const url = /\/v1$/.test(base) ? `${base}/messages` : `${base}/v1/messages`;
      const system = request.messages
        .filter((m) => m.role === "system")
        .map((m) => m.content)
        .filter(Boolean)
        .join("\n\n");
      const res = await fetchFn(url, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": o.apiKey,
          "anthropic-version": API_VERSION,
        },
        body: JSON.stringify({
          model: o.model,
          max_tokens: request.maxTokens ?? DEFAULT_MAX_TOKENS,
          ...(system ? { system } : {}),
          messages: toAnthropicMessages(request.messages),
          ...(request.tools?.length
            ? {
                tools: request.tools.map((t) => ({
                  name: t.name,
                  description: t.description,
                  input_schema: t.parameters,
                })),
              }
            : {}),
          ...(request.temperature !== undefined ? { temperature: request.temperature } : {}),
        }),
      });
      const text = await res.text();
      if (!res.ok) throw new Error(`anthropic: HTTP ${res.status} — ${text.slice(0, 300)}`);
      const data = JSON.parse(text) as AnthropicResponse;
      const blocks = data.content ?? [];
      const reply = blocks
        .filter((b) => b.type === "text")
        .map((b) => b.text ?? "")
        .join("");
      const toolCalls: ToolCall[] = blocks
        .filter((b) => b.type === "tool_use")
        .map((b, i) => ({
          id: b.id ?? `toolu_${i}`,
          name: b.name ?? "unknown",
          arguments: b.input ?? {},
        }));
      return {
        text: reply,
        ...(toolCalls.length ? { toolCalls } : {}),
        usage: { inputTokens: data.usage?.input_tokens, outputTokens: data.usage?.output_tokens },
      };
    },
  };
}

/**
 * Map skysuit's ChatMessage[] onto the Messages API's alternating turns. A tool
 * result rides in a user turn; consecutive same-role messages are merged (the API
 * expects alternating roles, and an assistant tool_use must be answered in the
 * following user turn).
 */
export function toAnthropicMessages(
  messages: ChatMessage[],
): Array<{ role: "user" | "assistant"; content: AnthropicBlock[] }> {
  const out: Array<{ role: "user" | "assistant"; content: AnthropicBlock[] }> = [];
  const push = (role: "user" | "assistant", blocks: AnthropicBlock[]) => {
    if (!blocks.length) return;
    const last = out[out.length - 1];
    if (last && last.role === role) last.content.push(...blocks);
    else out.push({ role, content: blocks });
  };
  for (const m of messages) {
    if (m.role === "system") continue;
    if (m.role === "assistant") {
      const blocks: AnthropicBlock[] = [];
      if (m.content) blocks.push({ type: "text", text: m.content });
      for (const tc of m.toolCalls ?? []) {
        blocks.push({ type: "tool_use", id: tc.id, name: tc.name, input: tc.arguments });
      }
      push("assistant", blocks);
      continue;
    }
    if (m.role === "tool") {
      push("user", [
        { type: "tool_result", tool_use_id: m.toolCallId ?? "", content: m.content },
      ]);
      continue;
    }
    const blocks: AnthropicBlock[] = [];
    if (m.content) blocks.push({ type: "text", text: m.content });
    for (const b64 of m.images ?? []) {
      blocks.push({ type: "image", source: { type: "base64", media_type: "image/png", data: b64 } });
    }
    push("user", blocks);
  }
  return out;
}
