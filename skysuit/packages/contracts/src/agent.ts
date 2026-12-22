import type { Annotation } from "./overlay.js";
import type { ChatMessage } from "./model.js";

/**
 * The agent harness (Skysuit comes with an agent of its own: HARNESS ·
 * VARIABLES · CONFIGURATIONS · THE TURN).
 */

/** The tool families: see · act · draw · speak · remember · hand off · feedback · skins. */
export type ToolFamily = "see" | "act" | "draw" | "speak" | "remember" | "handoff" | "feedback" | "skins" | "update";

export interface AgentToolContext {
  config: AgentConfig;
  /** ISO instant of this wake — the clock is injected, never remembered */
  now: string;
  /** milliseconds since the previous wake, when there was one */
  sinceLastMs?: number;
  /** append one dated record to the session journal */
  record(entry: Record<string, unknown>): void;
}

export interface AgentTool {
  name: string;
  family: ToolFamily;
  description: string;
  parameters: Record<string, unknown>;
  /**
   * An action that can change the user's apps or files (a click, a keystroke, typed text).
   * The harness PAUSES `safety.pauseBeforeRiskyMs` before running it, so the user can
   * STOP (Escape twice) before anything happens (the safety posture).
   */
  risky?: boolean;
  run(args: Record<string, unknown>, ctx: AgentToolContext): Promise<unknown>;
}

/** What a tool plugin module exports: id + create(options?) → one AgentTool or an array of them. */
export interface ToolPluginModule {
  id: string;
  create(options?: Record<string, unknown>): AgentTool | AgentTool[];
}

export interface AgentConfig {
  name: string;
  persona?: string;
  skin: string;
  limits: {
    maxTurnsPerWake: number;
    contextBudgetChars: number;
  };
  memory: {
    /** cap in characters — time compresses because memory is capped and dated */
    capChars: number;
  };
}

/**
 * The suit's live agent status — what the bubble + skin paint.
 * Written to `<data>/status.json` by the harness (`StatusFeed`) and read by the Mac app.
 */
export type AgentStatusState = "idle" | "thinking" | "acting" | "paused" | "stopped";

export interface AgentStatus {
  /** when this status was written (ISO) */
  at: string;
  state: AgentStatusState;
  /** ISO instant this state began */
  since: string;
  /** 1-based wake counter */
  turn?: number;
  /** the utterance being handled (bounded) */
  utterance?: string;
  /** the tool the agent is acting with, or paused before */
  tool?: string;
  /** a short human line for the bubble */
  note?: string;
}

/** One turn through the loop ("THE TURN"): utterance → sense → assemble → model → act/draw → observe → settle. */
export interface TurnRecord {
  at: string;
  kind: "wake" | "utterance" | "assemble" | "model" | "tool" | "draw" | "settle" | "stop";
  [key: string]: unknown;
}

export interface SettleRecord {
  at: string;
  utterance: string;
  reply?: string;
  annotations: Annotation[];
  toolCalls: Array<{ name: string; args: Record<string, unknown> }>;
  stopRequested: boolean;
  elapsedMs: number;
}

export interface AssembledContext {
  /** the messages handed to the model */
  messages: ChatMessage[];
  /** the clock line — injected at every wake, never remembered */
  clock: { at: string; sinceLastMs?: number };
}
