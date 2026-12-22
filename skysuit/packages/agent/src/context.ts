import type { AgentTool, AssembledContext, ChatMessage } from "@skysuit/contracts";
import { clockLine, type WakeStamp } from "./clock.js";

export interface AssembleInput {
  name: string;
  persona?: string;
  /** dated memory (newest last), already capped */
  memory: string;
  /** conversation turns, oldest first */
  turns: ChatMessage[];
  tools: AgentTool[];
  stamp: WakeStamp;
  budgetChars: number;
}

/**
 * Whether a message may lead a request's turns (the first non-system message).
 * A `user` utterance and an `assistant` message are turn boundaries; a `tool`
 * result is the second half of an assistant tool call, and a user message that
 * carries images is the screenshot note that belongs to the tool result before
 * it. A request whose head is a toolResult is a Gemini 3+/4 400: "Please ensure
 * that function response turn comes immediately after a function call turn".
 */
function isSafeTranscriptHead(m: ChatMessage | undefined): boolean {
  if (!m) return false;
  if (m.role === "assistant") return true;
  if (m.role === "user") return (m.images?.length ?? 0) === 0;
  return false;
}

/**
 * The index to trim the transcript to when AT LEAST `minDrop` leading messages
 * must go: the first turn boundary at or after `minDrop` (or `turns.length`
 * when the remainder has none). Both trims (the loop's 24-message cap and the
 * budget drop below) call this so a trim never splits an assistant tool call
 * from its tool results.
 */
export function safeTranscriptDrop(turns: ChatMessage[], minDrop: number): number {
  let drop = Math.max(0, Math.min(minDrop, turns.length));
  while (drop < turns.length && !isSafeTranscriptHead(turns[drop])) drop += 1;
  return drop;
}

/**
 * ASSEMBLE (floor 3, step 3): the system block carries identity, the injected
 * clock, dated memory and the enabled tools; the turns follow. Oldest turns are
 * dropped to stay under the character budget (on a safe turn boundary).
 */
export function assembleContext(input: AssembleInput): AssembledContext {
  const toolLines = input.tools.map((t) => `- ${t.name} [${t.family}]: ${t.description}`).join("\n");
  const systemParts = [
    `You are ${input.name}.`,
    input.persona?.trim() ?? "",
    `Clock — ${clockLine(input.stamp)}. You are woken afresh each turn; never assume an earlier session's "now".`,
    input.memory.trim() ? `Memory (dated, newest last — capped, so old lines are gone):\n${input.memory.trim()}` : "Memory: (empty)",
    toolLines ? `Tools:\n${toolLines}` : "Tools: (none enabled)",
  ].filter(Boolean);
  const system: ChatMessage = { role: "system", content: systemParts.join("\n\n") };

  const turns = [...input.turns];
  let total = system.content.length + turns.reduce((n, m) => n + m.content.length, 0);
  while (total > input.budgetChars && turns.length > 1) {
    const dropped = turns.splice(0, safeTranscriptDrop(turns, 1));
    total -= dropped.reduce((n, m) => n + m.content.length, 0);
  }
  return {
    messages: [system, ...turns],
    clock: { at: input.stamp.at, ...(input.stamp.sinceLastMs !== undefined ? { sinceLastMs: input.stamp.sinceLastMs } : {}) },
  };
}
