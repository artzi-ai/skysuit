/**
 * THE TURN-DRIVER SEAM: the built-in `loop` (AgentHarness
 * + ModelProvider) is one turn engine; a provider CLI (codex, claude) is another.
 *
 * A driver owns one conversation: it takes an utterance, streams its items
 * (thinking · tools · replies) and surfaces approvals. `driver.adapter` in the
 * config stays the ScreenDriver — `agent.driver` picks the turn engine.
 */

export type DriverKind = "loop" | "pi" | "codex" | "claude";

export type DriverItemRole = "user" | "assistant" | "thinking" | "tool";

export interface DriverItem {
  id: string;
  role: DriverItemRole;
  text: string;
  /** thinking rows carry the same text as a summary */
  summary?: string;
  /** files the item changed, when the driver reports them */
  files?: Array<{ path: string; kind: "edited" }>;
}

export type ApprovalReach = "persistent" | "session";

export interface DriverApproval {
  id: string;
  /** the RPC method that asked (e.g. item/commandExecution/requestApproval) */
  kind: string;
  command?: string;
  reason?: string;
  cwd?: string;
  details?: string;
  /** how far a driver-level "always" reaches; null = no standing allow is possible */
  always?: ApprovalReach | null;
}

export interface DriverState {
  model?: string;
  items: DriverItem[];
  busy: boolean;
  streaming: boolean;
  /** a short activity label while busy (e.g. thinking · working) */
  activity?: string;
  error?: string;
  approvals: DriverApproval[];
}

/**
 * The shared identity every provider-CLI driver (codex · claude) hands its
 * child: the suit's own capabilities plus the reporting rule. One definition so
 * the two drivers cannot drift apart.
 */
export const DRIVER_IDENTITY_BASE =
  "You are the built-in agent of Skysuit on this Mac. Use the skysuit tools for the screen, pointer, keyboard, drawing and speech — they are the suit's own capabilities. Report only what a tool actually returned; never claim an observation or an action you did not take.";

export function driverInstructions(instructions: string): string {
  return instructions.trim() ? `${DRIVER_IDENTITY_BASE}\n${instructions}` : DRIVER_IDENTITY_BASE;
}

export interface TurnDriver {
  readonly kind: DriverKind;
  /** submit one utterance; resolves when the driver accepted it (not when the turn ends) */
  send(text: string, requestId: string, extra?: { origin?: string; continuation?: boolean }): Promise<void>;
  /** interrupt the active turn */
  stop(): Promise<void>;
  listModels(): Promise<{ id: string; name: string }[]>;
  setModel(model: string): Promise<void>;
  approve?(id: string, accept: boolean, always?: boolean): Promise<void>;
  close(): Promise<void>;
  /** subscribe to state patches; returns an unsubscribe function */
  onState(listener: (state: DriverState) => void): () => void;
}
