/** The model seam: plug-and-play, swappable. */
export type ChatRole = "system" | "user" | "assistant" | "tool";

export interface ChatMessage {
  role: ChatRole;
  content: string;
  /**
   * Base64 image payloads (PNG, no `data:` prefix) a vision model sees beside
   * the text — the built-in loop's screenshot rides here (`screen.screenshot`'s
   * `image` field is moved off the JSON text onto a following user message).
   */
  images?: string[];
  name?: string;
  /**
   * `tool` role: the id of the tool call this message answers (links the result
   * to the assistant message that asked for it — required by every provider
   * that carries tool calls natively).
   */
  toolCallId?: string;
  /**
   * `assistant` role: the tool calls the model asked for in this turn, kept on
   * the message so the next request can present the complete exchange.
   */
  toolCalls?: ToolCall[];
}

export interface ToolCall {
  id: string;
  name: string;
  arguments: Record<string, unknown>;
}

export interface ModelRequest {
  messages: ChatMessage[];
  /** JSON-schema tool specs the provider may offer to the model */
  tools?: Array<{
    name: string;
    description: string;
    parameters: Record<string, unknown>;
  }>;
  maxTokens?: number;
  temperature?: number;
}

export interface ModelResponse {
  text: string;
  toolCalls?: ToolCall[];
  usage?: { inputTokens?: number; outputTokens?: number };
}

export interface ModelProvider {
  readonly id: string;
  readonly label: string;
  /** true when the provider has the credential/config it needs to run */
  isConfigured(): boolean;
  complete(request: ModelRequest): Promise<ModelResponse>;
}

/** What a model plugin module exports. */
export interface ModelPluginModule {
  id: string;
  create(options?: Record<string, unknown>): ModelProvider;
}
