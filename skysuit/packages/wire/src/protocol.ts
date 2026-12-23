import type { TranscriptEntry } from "@skysuit/contracts";

/**
 * THE WIRE, v0 — the suit's local JSON protocol.
 *
 * One unix-domain socket at `<root>/<directories.data>/wire.sock` (the Mac app
 * hosts it, `WireServer.swift`), newline-delimited JSON, ONE SEAT:
 *
 *   request   {"id":"1","method":"say","params":{"text":"hi"}}
 *   response  {"id":"1","ok":true,"result":{"said":"hi","at":"…"}}
 *   error     {"id":"1","ok":false,"error":"seat taken: built-in"}
 *   event     {"event":{"type":"utterance","at":"…","entry":{…}}}   (after `watch`)
 *
 * The same wire the built-in path speaks: every capability the built-in agent
 * has as an action (observe · draw · say · mark-handled · ledger) is a message
 * here — an external client (e.g. an external agent session) has no private door.
 */
export type WireMethod =
  | "ping"
  | "state"
  | "hello"
  | "bye"
  | "ledger"
  | "say"
  | "react"
  | "relate"
  | "stop"
  | "receipts"
  | "draw"
  | "observe"
  | "mark-handled"
  | "watch";

export interface WireRequest {
  id: string;
  method: WireMethod | string;
  params?: Record<string, unknown>;
}

export interface WireResponse<T = unknown> {
  id: string;
  ok: boolean;
  result?: T;
  error?: string;
}

/** A dated event pushed on a `watch` connection (context OUT). */
export interface WireEvent {
  event: {
    type: "utterance" | string;
    at: string;
    entry?: TranscriptEntry;
    [key: string]: unknown;
  };
}

/** `hello` / `state` — who holds the seat, and the app's version + data dir. */
export interface WireState {
  seat: string | null;
  version: string;
  dataDir: string;
  socket: string;
  at: string;
  granted?: boolean;
}

/** `ledger` — the transcript ring the suit's bubble reads (`<data>/transcript/live.json`). */
export interface WireLedger {
  entries: TranscriptEntry[];
  count: number;
  at: string;
}

/** `stop` — cut the line that is being said right now. */
export interface WireStopResult {
  stopped: boolean;
  at: string;
  /** the cut line's row id (messageId) */
  id: string;
  text: string;
}

/**
 * `receipts` — THE SPEECH RECEIPT: how each spoken line
 * ended — "complete" (read to the end) or "cut" (stopped early: `wire stop`,
 * or the app went away mid-line). On a cut, `word` is the index of the last
 * display word the karaoke reached and `spokenText` / `unspokenText` split
 * what the voice said from what it never got to.
 */
export interface SpeechReceiptEntry {
  /** the row's short id (TranscriptFeed.messageId) */
  id: string;
  /** ISO instant the line's speech started */
  at: string;
  /** ISO instant it ended (or was cut) */
  endedAt: string;
  /** "complete" · "cut" */
  state: "complete" | "cut" | string;
  text: string;
  durationMs?: number;
  playedMs?: number;
  /** index of the last display word the karaoke reached */
  word?: number;
  spokenWords?: number;
  totalWords: number;
  spokenText?: string;
  unspokenText?: string;
  /** what cut it, when not a plain finish: "stop" · "app-quit" */
  reason?: string;
  agent?: boolean;
  speaker?: string;
}

/** `receipts` — the newest speech receipts, oldest first. */
export interface WireReceipts {
  count: number;
  receipts: SpeechReceiptEntry[];
}

/** `react` — a reaction instead of a spoken line. */
export interface WireReactInput {
  /** the reaction glyph, e.g. "👍" */
  emoji: string;
  /** ISO instant of the wearer's message it answers (the mic row's `endedAt`) */
  askAt?: string;
  /** the row's message id, when the caller names it */
  messageId?: string;
}

export interface WireReactResult {
  reacted: string;
  at: string;
  askAt: string;
  messageId?: string;
}

/**
 * `relate` — RELATED MESSAGES: when the agent realizes that something the
 * wearer said relates to an earlier message on the screen, it marks a
 * connection between the two.
 *
 * `from` = the newer message, `to` = the earlier message it relates to; each
 * is a 6-char message id or the row's ISO instant (`endedAt` / `at`). The app
 * resolves both against the transcript feed + day history and stores the pair
 * in `<data>/transcript/relations.json`; the panel links the two rows.
 */
export interface WireRelateInput {
  from: string;
  to: string;
  /** optional short reason, e.g. "same run · SXU8" */
  note?: string;
}

export interface WireRelateResult {
  related: boolean;
  /** the newer message's resolved 6-char message id */
  from: string;
  /** the earlier message's resolved 6-char message id */
  to: string;
  at: string;
  note?: string;
}

export interface WireSayResult {
  said: string;
  at: string;
  /** how many lines were already queued ahead of this one (0 = started next) */
  queued?: number;
  /** false for a TEXT ONLY say (`speak: false`): the row is on screen, not spoken */
  spoken?: boolean;
  /** the chat row's short id (messageId), when the agent is on */
  id?: string;
  agent?: string;
  speaker?: string;
  voice?: string;
}

/** `draw` — an annotation appended to the drawings feed (`<data>/drawings/annotations.json`). */
export interface WireDrawInput {
  kind: "rect" | "circle" | "path" | "arrow" | "component" | "image" | string;
  id?: string;
  interaction?: "pass-through" | "callback" | "ui" | string;
  lifetime?: "momentary" | "persistent" | "tracking" | string;
  ttlMs?: number;
  style?: Record<string, unknown>;
  rect?: { x: number; y: number; width: number; height: number };
  centre?: { x: number; y: number };
  radius?: number;
  points?: Array<{ x: number; y: number }>;
  from?: { x: number; y: number };
  to?: { x: number; y: number };
  component?: string;
  props?: Record<string, unknown>;
  /** image: path to an image on disk (absolute, or file:// URL) drawn into rect */
  src?: string;
  [key: string]: unknown;
}

export interface WireDrawResult {
  id: string;
  kind: string;
  at: string;
}

/** `observe` — displays · screenshot · ax through plugins/screen-mac's helper. */
export interface WireObserveInput {
  kind?: "displays" | "screenshot" | "ax" | string;
  displayId?: string | number;
  limit?: number;
  depth?: number;
}

/** `mark-handled` — the agent's dated mark on an utterance (never a rewrite of the words). */
export interface WireMarkInput {
  at: string;
  sourceId: string;
  act?: boolean;
  /**
   * true — ACKNOWLEDGED: the agent took the utterance into account and will not
   * act on it (the row reads ACKNOWLEDGED instead of WILL ACT; e.g. a
   * retracted "never mind").
   */
  acknowledged?: boolean;
  by?: string;
  reason?: string;
}

export interface WireMarkResult {
  marked: boolean;
  at: string;
  sourceId: string;
  mark: { act: boolean; acknowledged?: boolean; by: string; reason?: string; at: string };
}
