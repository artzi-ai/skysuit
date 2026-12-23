import type { ChatMessage, ModelProvider, ModelRequest, ModelResponse } from "@skysuit/contracts";

export interface GeminiOptions {
  model: string;
  apiKey?: string;
  baseUrl?: string;
  fetchImpl?: typeof fetch;
}

interface GeminiResponse {
  candidates?: Array<{
    content?: { parts?: Array<{ text?: string }> };
  }>;
  usageMetadata?: { promptTokenCount?: number; candidatesTokenCount?: number };
}

/** Google Gemini provider — key from GEMINI_API_KEY. */
export function geminiProvider(o: GeminiOptions): ModelProvider {
  const fetchFn = o.fetchImpl ?? fetch;
  return {
    id: "gemini",
    label: `Gemini (${o.model})`,
    isConfigured: () => Boolean(o.apiKey),
    async complete(request: ModelRequest): Promise<ModelResponse> {
      if (!o.apiKey) throw new Error("gemini: no API key — set GEMINI_API_KEY in the environment");
      const base = o.baseUrl ?? "https://generativelanguage.googleapis.com/v1beta";
      const url = `${base.replace(/\/$/, "")}/models/${encodeURIComponent(o.model)}:generateContent`;
      const system = request.messages.filter((m) => m.role === "system").map((m) => m.content).join("\n\n");
      const contents = request.messages.filter((m) => m.role !== "system").map(toGeminiContent);
      const res = await fetchFn(url, {
        method: "POST",
        headers: { "content-type": "application/json", "x-goog-api-key": o.apiKey },
        body: JSON.stringify({
          ...(system ? { systemInstruction: { parts: [{ text: system }] } } : {}),
          contents,
          ...(request.maxTokens !== undefined ? { generationConfig: { maxOutputTokens: request.maxTokens } } : {}),
        }),
      });
      const text = await res.text();
      if (!res.ok) throw new Error(`gemini: HTTP ${res.status} — ${text.slice(0, 300)}`);
      const data = JSON.parse(text) as GeminiResponse;
      const parts = data.candidates?.[0]?.content?.parts ?? [];
      return {
        text: parts.map((p) => p.text ?? "").join(""),
        usage: {
          inputTokens: data.usageMetadata?.promptTokenCount,
          outputTokens: data.usageMetadata?.candidatesTokenCount,
        },
      };
    },
  };
}

function toGeminiContent(m: ChatMessage): { role: "user" | "model"; parts: Array<{ text: string }> } {
  return { role: m.role === "assistant" ? "model" : "user", parts: [{ text: m.content }] };
}
