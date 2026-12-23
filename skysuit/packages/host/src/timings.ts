/**
 * LOCAL TIMINGS — the timings HUD's feed on a machine with no other
 * timings writer.
 *
 * On a Mac with a separate timings writer the TIMINGS panel
 * (`Panels/TimingsPanel.swift`) reads `<data>/timings.json`. A machine with only
 * the app + its in-app agent host (`hostd`) has no such writer — so the panel
 * read `empty`. `hostd` writes the same feed itself, from the files it already
 * keeps beside the app:
 *
 *   utterance   <data>/transcript/live.json   the wearer's row (at, endedAt, sourceId)
 *   wake/settle <data>/session.jsonl          hostd's turn journal (AgentState.append)
 *   reply row   <data>/transcript/agent.json  the reply the chat shows (sayAt)
 *   voice       <data>/transcript/spoken.jsonl  the line as it began to play (at, durationMs)
 *
 * THE LEGS:
 *
 *   catch    = utterance.at − utterance.endedAt   (mic finalise; NULL for a typed line — no ASR)
 *   wait     = wake.at − utterance.at             (utterance → hostd wake)
 *   reply    = settle.at − wake.at                (wake → settle)
 *   render   = voice.at − settle.at               (settle → voice starts)
 *   total    = voice end (voice.at + voiceMs, else settle.at) − utterance.at
 *
 * `bootAt` is the wake instant and `sayAt` the settle (or the agent.json reply row)
 * — the local machine's own boot and say instants. A field the files
 * do not hold yet is `null`, never a zero — the HUD prints `—` for a missing leg
 * (a turn fills in as its legs land).
 *
 * THE COST BLOCK + THE SPARKLINE — the COST rows and burn/token graph;
 * on an app-only machine the host measures them its own way:
 *
 *   tokensPerHour  the agent's own journal `<data>/session.jsonl` `kind: "model"`
 *                  rows carry inputTokens/outputTokens — summed per clock hour,
 *                  the last 24 buckets (the running hour included)
 *   burnUsdPerHour + cost  the agent's OpenRouter key usage (`GET /api/v1/key`,
 *                  free; `sampleKeyUsage` appends a reading to
 *                  `<data>/cost-ledger.jsonl` after a turn) — dollars from the
 *                  key's own lifetime `usage` deltas: $/h, last 1 / 3 / 24 h and
 *                  `leftUsd` = the key's monthly cap remaining
 *
 * A local model (Ollama) has no key and no bill: no COST block, only tokens.
 */
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { providerKeyName, withAgentKey, withApiKeys } from "@skysuit/config";

/** `<data>/timings.json` — the file the TIMINGS panel reads. */
export const TIMINGS_FILE = "timings.json";

export interface TimingsLegs {
  catchMs: number | null;
  waitMs: number | null;
  replyMs: number | null;
  renderMs: number | null;
  totalMs: number | null;
}

export type TimingsState = "waiting" | "booted" | "replied" | "spoken";

export interface TimingsTurn {
  key: string;
  text: string;
  at: string;
  endedAt: string | null;
  bootAt: string | null;
  sayAt: string | null;
  voiceAt: string | null;
  voiceMs: number | null;
  state: TimingsState;
  legs: TimingsLegs;
}

export interface TimingsAvg {
  n: number;
  catchMs: number | null;
  waitMs: number | null;
  replyMs: number | null;
  renderMs: number | null;
  totalMs: number | null;
}

export interface LocalTimingsFeed {
  at: string;
  turns: TimingsTurn[];
  avg: TimingsAvg;
  cost?: LocalTimingsCost;
  sparkline?: LocalTimingsSparkline;
  queue?: LocalTimingsQueue;
  working?: LocalTimingsWorking;
}

export interface LocalTimingsCost {
  at: string;
  leftUsd: number | null;
  hourlyUsd: number | null;
  hourlyHours: number | null;
  last1hUsd: number | null;
  last3hUsd: number | null;
  last24hUsd: number | null;
}

/** The selectable SPARK windows: day · hour · minute · second. */
export type SparkWindowKey = "day" | "hour" | "minute" | "second";

/** One SPARK window: `buckets` buckets of `bucketMs`, oldest first, the RUNNING bucket last. */
export interface LocalTimingsSparkWindow {
  bucketMs: number;
  buckets: number;
  /** $ spent IN each bucket (per bucket — per hour / per minute / per second, as `bucketMs` says) */
  burnUsdPerHour: Array<number | null>;
  tokensPerHour: Array<number | null>;
}

export interface LocalTimingsSparkline {
  at: string;
  bucketMs: number;
  hours: number;
  burnUsdPerHour: Array<number | null>;
  tokensPerHour: Array<number | null>;
  /** the same series over the selectable windows; `hour` mirrors the top-level fields */
  windows?: Record<SparkWindowKey, LocalTimingsSparkWindow>;
}

/** `<data>/cost-ledger.jsonl` — the agent key's own usage readings (one JSON row each). */
export const COST_LEDGER_FILE = "cost-ledger.jsonl";

/** One entry of the live ring / the agent chat feed (`live.json`, `agent.json`). */
interface FeedEntry {
  at?: unknown;
  endedAt?: unknown;
  startedAt?: unknown;
  sourceId?: unknown;
  sourceKind?: unknown;
  text?: unknown;
  mark?: unknown;
  interim?: unknown;
  echo?: unknown;
  event?: unknown;
}

/** THE QUEUE: the addressed utterances still waiting for the local
 *  host — the same set hostd acts on (mark.act + not acknowledged, never an interim,
 *  an echo, a stage direction, or the agent's own row). */
export interface LocalTimingsQueueItem {
  id: string | null;
  code: string;
  at: string | null;
  text: string;
  priority: string;
}

export interface LocalTimingsQueue {
  at: string;
  waiting: number;
  running: number;
  oldestAt: string | null;
  oldestMs: number | null;
  items: LocalTimingsQueueItem[];
}

/** THE WORKING: the one host turn in flight (hostd runs one at a time),
 *  its ask as `text` and its latest step as `detail` — the local analogue of a
 *  running task's `doing` row. */
export interface LocalTimingsWorkingItem {
  id: string;
  code: string;
  at: string | null;
  text: string;
  detail?: string;
  short: string;
  priority: string;
}

export interface LocalTimingsWorking {
  at: string;
  count: number;
  allowed: number;
  items: LocalTimingsWorkingItem[];
}

interface SpokenRow {
  at?: unknown;
  text?: unknown;
  durationMs?: unknown;
}

/** One wake→settle turn out of `<data>/session.jsonl`. */
export interface JournalTurn {
  wakeAt: string;
  utterance: string | null;
  settleAt: string | null;
  reply: string | null;
}

const MAX_TURNS = 30;
const VOICE_MATCH_WINDOW_MS = 60_000;

const msOf = (iso: unknown): number | null => {
  if (typeof iso !== "string" || !iso) return null;
  const t = Date.parse(iso);
  return Number.isFinite(t) ? t : null;
};

const isoOf = (t: number | null): string | null => (t === null ? null : new Date(t).toISOString());

const diff = (a: number | null, b: number | null): number | null => (a === null || b === null ? null : Math.round(a - b));

function readJsonLines(file: string): Array<Record<string, unknown>> {
  if (!existsSync(file)) return [];
  try {
    return readFileSync(file, "utf8")
      .split("\n")
      .filter((line) => line.trim().length > 0)
      .flatMap((line) => {
        try {
          const parsed = JSON.parse(line) as unknown;
          return parsed && typeof parsed === "object" ? [parsed as Record<string, unknown>] : [];
        } catch {
          return [];
        }
      });
  } catch {
    return [];
  }
}

function readFeedEntries(file: string): FeedEntry[] {
  try {
    const raw = JSON.parse(readFileSync(file, "utf8")) as { entries?: unknown };
    return Array.isArray(raw?.entries) ? (raw.entries as FeedEntry[]) : [];
  } catch {
    return [];
  }
}

/**
 * Pair the turn journal (`<data>/session.jsonl`: `wake` … `settle`) into turns.
 * A wake with no settle yet is an open turn (state `booted`); the settle closes
 * the open turn when one exists (a provider-CLI turn, or a loop turn).
 */
export function journalTurns(records: Array<Record<string, unknown>>): JournalTurn[] {
  const turns: JournalTurn[] = [];
  for (const record of records) {
    const kind = record.kind;
    const at = typeof record.at === "string" ? record.at : null;
    if (!at) continue;
    if (kind === "wake") {
      turns.push({
        wakeAt: at,
        utterance: typeof record.utterance === "string" && record.utterance.trim() ? record.utterance : null,
        settleAt: null,
        reply: null,
      });
    } else if (kind === "settle") {
      const open = [...turns].reverse().find((t) => t.settleAt === null);
      if (!open) continue;
      open.settleAt = at;
      open.reply = typeof record.reply === "string" ? record.reply : null;
    }
  }
  return turns;
}

/**
 * A TYPED chat line is written by `ChatOutbox.appendUtterance` with no audio behind
 * it: `sourceKind: "device"` and one instant for `at`, `startedAt`, `endedAt`. A
 * spoken utterance (mic, phone) has its own start/end span, so there is no ASR catch
 * to measure for the typed one (a host writer's `catchMs` is a mic leg).
 */
function isTypedEntry(entry: FeedEntry): boolean {
  if (entry.sourceKind !== "device") return false;
  const at = msOf(entry.at);
  return at !== null && msOf(entry.startedAt) === at && msOf(entry.endedAt) === at;
}

const squash = (text: string): string => text.trim().replace(/\s+/g, " ").slice(0, 120);

/** the 3-char disc of an id for the HUD's 4-char badge (one type letter + 3 chars) */
const disc3 = (id: string): string =>
  String(id || "")
    .replace(/[^a-z0-9]/gi, "")
    .slice(0, 3)
    .toUpperCase()
    .padEnd(3, "0");

/** The HUD's priority scale, inferred from the ask's own words (ported for the local host):
 *  P1 screen change ·
 *  P2 other ask · P3 chatter/filler. Pure, no I/O. */
const PRIORITY_CHATTER =
  /^(?:(?:ok|okay|alright|all right|right|yeah|yep|yes|no|nope|nah|hi|hey|hello|thanks|thank you|super|cool|nice|great|awesome|perfect|love it|i do|i did|i know|sure|fine|good|hmm+|hm+|um+|uh+|eh+|ah+|oh+|well|so|and|but|like|wow|huh)[\s,.!?…-]*)+$/i;
const PRIORITY_PURE_QUESTION = /^(?:what|what's|whats|how|how's|where|when|why|who|who's|which|is|are|was|were|do|does|did|have|has|will)\b/i;
const PRIORITY_SCREEN_WORDS =
  /\b(?:screens?|huds?|panels?|overlays?|displays?|draw(?:n|ing)?|arrows?|sparklines?|timings?|queues?|cameras?|webcams?|lens|skins?|fonts?|colou?rs?|layouts?|windows?|widgets?|chips?|bubbles?|banners?|rings?|hal|icons?|buttons?|resize|positions?|visible|hide|marked|labels?|pointers?|graphs?|charts?|full[- ]?screen|zoom|avatar)\b/i;
const PRIORITY_CHANGE_VERB =
  /\b(?:show|shows|showing|draw|drawing|point|points|put|puts|add|adds|adding|remove|removes|change|changes|changing|move|moves|moving|update|updates|updating|close|closes|closing|quit|open|opens|opening|launch|launches|hide|hides|hiding|display|displays|make|makes|give|gives|use|uses|write|writes|mark|marks|marking|set|sets|turn|turns|fix|fixes|resize|switch|bring|take|delete|kill|start|starts|want|wants|need|needs|let's|lets|please)\b/i;
function priorityOf(text: unknown): string {
  const t = String(text ?? "").replace(/[“”",]/g, " ").replace(/\s+/g, " ").trim();
  if (!t) return "P2";
  if (PRIORITY_CHATTER.test(t)) return "P3";
  if (PRIORITY_PURE_QUESTION.test(t)) return "P2";
  if (PRIORITY_SCREEN_WORDS.test(t) && PRIORITY_CHANGE_VERB.test(t)) return "P1";
  return "P2";
}
const priorityRank = (p: string): number => (p === "P1" ? 1 : p === "P3" ? 3 : 2);

/** A 2–3 word label (the avatar chip) from an ask's words. */
function shortWords(text: string): string {
  const ws = text
    .replace(/[^\p{L}\p{N}' ]+/gu, " ")
    .split(/\s+/)
    .filter((w) => w.length > 0)
    .slice(0, 3);
  return ws.join(" ").slice(0, 24) || "working";
}

/** The live-ring entries the local host will act on: marked `act` by the name
 *  addresser and not yet acknowledged — never an interim, an echo, a stage
 *  direction (`event`), or the agent's own row (hostd's own addressedEntries). */
function addressedEntriesOf(entries: FeedEntry[]): FeedEntry[] {
  return entries.filter((entry) => {
    const mark = entry.mark as { act?: unknown; acknowledged?: unknown } | undefined;
    if (!mark || mark.act !== true || mark.acknowledged === true) return false;
    if (entry.interim === true || entry.echo === true || entry.event !== undefined) return false;
    if ((entry.sourceKind as string) === "agent") return false;
    return typeof entry.text === "string" && entry.text.trim().length > 0;
  });
}

/** The one host turn in flight (a `hostd` turn-start with no settle/failure after it)
 *  plus the latest step inside it (`assemble`/`model` → thinking, a `tool` row → its name). */
interface OpenHostTurn {
  at: string;
  text: string;
  step: string;
}
function openHostTurn(records: Array<Record<string, unknown>>): OpenHostTurn | null {
  let open: OpenHostTurn | null = null;
  for (const r of records) {
    const at = typeof r.at === "string" ? r.at : null;
    if (r.kind === "hostd") {
      if (r.event === "turn-start" && at) {
        open = { at, text: typeof r.text === "string" ? r.text : "", step: "thinking" };
      } else if (r.event === "settle" || r.event === "turn-failed") {
        open = null;
      }
      continue;
    }
    if (!open) continue;
    if (r.kind === "tool" && typeof r.name === "string" && r.name) {
      open.step = r.error ? `tool ${r.name} (failed)` : `tool ${r.name}`;
    } else if (r.kind === "model") {
      const calls = typeof r.toolCalls === "number" ? r.toolCalls : 0;
      open.step = calls > 0 ? "thinking" : "replying";
    } else if (r.kind === "assemble") {
      open.step = "thinking";
    }
  }
  return open;
}

/** THE QUEUE of the local host: the addressed ring entries waiting for a turn, and
 *  whether one is running (the oldest addressed entry is the running one while a
 *  hostd turn is open — hostd acknowledges the ring entry only when the turn settles). */
function computeLocalQueue(records: Array<Record<string, unknown>>, live: FeedEntry[], nowMs: number): LocalTimingsQueue {
  const addressed = addressedEntriesOf(live)
    .filter((e) => msOf(e.at) !== null)
    .slice()
    .sort((a, b) => (msOf(a.at) ?? 0) - (msOf(b.at) ?? 0));
  const open = openHostTurn(records);
  const running = open ? 1 : 0;
  const waitingEntries = open ? addressed.slice(1) : addressed;
  const items: LocalTimingsQueueItem[] = waitingEntries.slice(0, 4).map((e) => {
    const at = typeof e.at === "string" ? e.at : null;
    const id = `${at ?? ""}|${String(e.sourceId ?? "")}`;
    return {
      id,
      code: `Q${disc3(id)}`,
      at,
      text: squash(String(e.text ?? "")),
      priority: priorityOf(e.text),
    };
  });
  // the HUD counts thoughts (the local host has one lane): the waiting entries are the
  // waiting count; the running turn's own entry is the running count
  const oldest = waitingEntries.slice().sort((a, b) => (msOf(a.at) ?? 0) - (msOf(b.at) ?? 0))[0];
  const oldestAt = oldest && typeof oldest.at === "string" ? oldest.at : null;
  return {
    at: new Date(nowMs).toISOString(),
    waiting: waitingEntries.length,
    running,
    oldestAt,
    oldestMs: oldestAt !== null ? Math.max(0, nowMs - (msOf(oldestAt) ?? nowMs)) : null,
    items: items.slice().sort((a, b) => priorityRank(a.priority) - priorityRank(b.priority) || (msOf(a.at) ?? 0) - (msOf(b.at) ?? 0)),
  };
}

/** THE WORKING block of the local host: the single hostd turn in flight (allowed = 1). */
function computeLocalWorking(records: Array<Record<string, unknown>>, nowMs: number): LocalTimingsWorking {
  const open = openHostTurn(records);
  if (!open) return { at: new Date(nowMs).toISOString(), count: 0, allowed: 1, items: [] };
  const text = open.text.trim().slice(0, 160);
  const item: LocalTimingsWorkingItem = {
    id: open.at,
    code: `S${disc3(open.at)}`,
    at: open.at,
    text,
    ...(open.step ? { detail: open.step } : {}),
    short: shortWords(text),
    priority: priorityOf(text),
  };
  return { at: new Date(nowMs).toISOString(), count: 1, allowed: 1, items: [item] };
}

/** The live-ring entry an utterance belongs to: the newest one with the same text, stamped at/just before the wake. */
function utteranceFor(live: FeedEntry[], utterance: string | null, wakeT: number): FeedEntry | null {
  if (utterance === null) return null;
  const want = utterance.trim();
  let best: FeedEntry | null = null;
  let bestT = -Infinity;
  for (const e of live) {
    if (typeof e.text !== "string" || e.text.trim() !== want) continue;
    const t = msOf(e.at);
    if (t === null || t > wakeT) continue;
    if (t > bestT) {
      best = e;
      bestT = t;
    }
  }
  return best;
}

export interface ComputeTimingsOptions {
  /** the `<data>` dir: session.jsonl, transcript/live.json, transcript/agent.json, transcript/spoken.jsonl */
  dataDir: string;
  now?: Date;
  maxTurns?: number;
  sparkHours?: number;
}

const SPARK_DAY_MS = 86_400_000;
const SPARK_DAYS = 14;
const SPARK_HOUR_MS = 3_600_000;
const SPARK_HOURS = 24;
const SPARK_MINUTE_MS = 60_000;
const SPARK_SECOND_MS = 1_000;
const SPARK_MINUTE_BUCKETS = 60;
const SPARK_SECOND_BUCKETS = 60;
const COST_MIN_H = 0.25;
const round2 = (x: number): number => Math.round(x * 100) / 100;
const round4 = (x: number): number => Math.round(x * 10_000) / 10_000;

interface CostRow {
  t: number;
  usage: number;
  left: number | null;
}

/** Read `<data>/cost-ledger.jsonl` (`{ at, usage, limitRemaining }` rows), sorted by instant. */
export function readCostLedger(dataDir: string): CostRow[] {
  const file = join(dataDir, COST_LEDGER_FILE);
  if (!existsSync(file)) return [];
  let text = "";
  try {
    text = readFileSync(file, "utf8");
  } catch {
    return [];
  }
  const rows: CostRow[] = [];
  for (const line of text.split("\n")) {
    if (!line.trim()) continue;
    let r: { at?: unknown; usage?: unknown; limitRemaining?: unknown };
    try {
      r = JSON.parse(line) as typeof r;
    } catch {
      continue;
    }
    const t = typeof r?.at === "string" ? Date.parse(r.at) : NaN;
    const usage = typeof r?.usage === "number" ? r.usage : NaN;
    if (!Number.isFinite(t) || !Number.isFinite(usage) || usage < 0) continue;
    const left = typeof r.limitRemaining === "number" && Number.isFinite(r.limitRemaining) ? r.limitRemaining : null;
    rows.push({ t, usage, left });
  }
  rows.sort((a, b) => a.t - b.t);
  return rows;
}

/** usage at instant t, linearly interpolated between readings (null before the first; clamps after the last). */
function usageAt(rows: CostRow[], t: number): number | null {
  if (!rows.length || t < rows[0]!.t) return null;
  const last = rows[rows.length - 1]!;
  if (t >= last.t) return last.usage;
  for (let i = rows.length - 1; i > 0; i--) {
    const a = rows[i - 1]!;
    const b = rows[i]!;
    if (t >= a.t && t <= b.t) {
      const w = b.t === a.t ? 0 : (t - a.t) / (b.t - a.t);
      return a.usage + (b.usage - a.usage) * w;
    }
  }
  return rows[0]!.usage;
}

/** The COST block from the key's reading ledger (the computeCost shape: spend = usage deltas, never left). */
export function computeLocalCost(rows: CostRow[]): LocalTimingsCost | null {
  if (rows.length < 2) return null;
  const last = rows[rows.length - 1]!;
  const spent = (ms: number): number | null => {
    const u0 = usageAt(rows, last.t - ms);
    if (u0 === null) return null;
    return Math.max(0, last.usage - u0);
  };
  let rate: { perHour: number; hours: number } | null = null;
  for (let i = rows.length - 2; i >= 0; i--) {
    const h = (last.t - rows[i]!.t) / 3_600_000;
    if (h >= COST_MIN_H) {
      rate = { perHour: (last.usage - rows[i]!.usage) / h, hours: h };
      break;
    }
  }
  const one = spent(3_600_000);
  const three = spent(3 * 3_600_000);
  const day = spent(24 * 3_600_000);
  return {
    at: new Date(last.t).toISOString(),
    leftUsd: last.left === null ? null : round2(last.left),
    hourlyUsd: rate ? round2(rate.perHour) : null,
    hourlyHours: rate ? round2(rate.hours) : null,
    last1hUsd: one === null ? null : round2(one),
    last3hUsd: three === null ? null : round2(three),
    last24hUsd: day === null ? null : round2(day),
  };
}

/** One SPARK window: `buckets` buckets of `bucketMs`, oldest first, the running bucket last. */
export function computeSparkWindow(
  records: Array<Record<string, unknown>>,
  ledger: CostRow[],
  now: number,
  bucketMs: number,
  buckets: number,
  /** ms added to an instant before flooring — the DAY window passes the local tz offset */
  shift = 0,
): LocalTimingsSparkWindow {
  const nowBucket = Math.floor((now + shift) / bucketMs);
  const firstBucket = nowBucket - (buckets - 1);
  const windowStart = firstBucket * bucketMs - shift;
  const tok = new Map<number, number>();
  for (const r of records) {
    if (r.kind !== "model") continue;
    const t = typeof r.at === "string" ? Date.parse(r.at) : NaN;
    if (!Number.isFinite(t) || t < windowStart) continue;
    const input = typeof r.inputTokens === "number" && Number.isFinite(r.inputTokens) ? r.inputTokens : 0;
    const output = typeof r.outputTokens === "number" && Number.isFinite(r.outputTokens) ? r.outputTokens : 0;
    const total = input + output;
    if (total <= 0) continue;
    const h = Math.floor((t + shift) / bucketMs);
    tok.set(h, (tok.get(h) ?? 0) + total);
  }
  // dollars are only read when the key ledger has a reading INSIDE this window — a stale
  // ledger must not paint a flat zero across a minute/second window it never measured
  const hasLedger = ledger.length >= 2 && ledger.some((row) => row.t >= windowStart && row.t <= now);
  // THE LEDGER'S LAST READING IS THE EDGE OF WHAT IS KNOWN: a bucket that STARTS
  // at/after the newest reading has no reading behind it — `usageAt`
  // answers the last total for any instant past it, which would draw those buckets as a flat 0
  // (a fake zero, the opposite of 'no reading = null').
  const lastReading = ledger.length ? ledger[ledger.length - 1]!.t : -Infinity;
  // a per-second bucketed dollar is ~1e-3: round to 4 places below an hour (2 would zero it)
  const round = bucketMs < SPARK_HOUR_MS ? round4 : round2;
  const burnUsdPerHour: Array<number | null> = [];
  const tokensPerHour: Array<number | null> = [];
  for (let i = 0; i < buckets; i++) {
    const h = firstBucket + i;
    const start = h * bucketMs - shift;
    const end = Math.min(start + bucketMs, now);
    let b: number | null = null;
    if (hasLedger && start < lastReading) {
      const u0 = usageAt(ledger, start);
      const u1 = usageAt(ledger, end);
      if (u0 !== null && u1 !== null) b = round(Math.max(0, u1 - u0));
    }
    burnUsdPerHour.push(b);
    const used = tok.get(h);
    // a bucket with no usage record is 0, never null — one continuous token line
    // dipping to the baseline
    tokensPerHour.push(used === undefined ? 0 : Math.round(used));
  }
  return { bucketMs, buckets, burnUsdPerHour, tokensPerHour };
}

/**
 * The SPARKLINE: the last 24 clock hours (oldest first, the running hour IN the graph) —
 * tokens from the journal, burn from the key ledger — plus the same series over the
 * selectable minute (last 60 minutes, 1 bucket/min) and second (last 60 seconds, 1
 * bucket/sec) windows in `windows`. Top-level fields stay the hour window.
 */
export function computeLocalSparkline(
  records: Array<Record<string, unknown>>,
  ledger: CostRow[],
  now: number,
  hours: number = SPARK_HOURS,
): LocalTimingsSparkline {
  // the DAY window: 14 buckets of one LOCAL calendar day
  const dayShift = -new Date(now).getTimezoneOffset() * 60_000;
  const day = computeSparkWindow(records, ledger, now, SPARK_DAY_MS, SPARK_DAYS, dayShift);
  const hour = computeSparkWindow(records, ledger, now, SPARK_HOUR_MS, hours);
  const minute = computeSparkWindow(records, ledger, now, SPARK_MINUTE_MS, SPARK_MINUTE_BUCKETS);
  const second = computeSparkWindow(records, ledger, now, SPARK_SECOND_MS, SPARK_SECOND_BUCKETS);
  return {
    at: new Date(now).toISOString(),
    bucketMs: SPARK_HOUR_MS,
    hours,
    burnUsdPerHour: hour.burnUsdPerHour,
    tokensPerHour: hour.tokensPerHour,
    windows: { day, hour, minute, second },
  };
}

function sparklineHasData(sp: LocalTimingsSparkline): boolean {
  return sp.burnUsdPerHour.some((v) => v !== null) || sp.tokensPerHour.some((v) => v !== null);
}

/**
 * Sample the active agent's OpenRouter key usage (`GET /api/v1/key`, free) into
 * `<data>/cost-ledger.jsonl` — the reading `computeLocalCost` / the burn buckets
 * are built from. Skips when the provider is not an OpenRouter family, when no
 * key resolves (env → api-keys.json → the agent's own agent-keys.json), or when
 * the newest reading is younger than `minIntervalMs` (a turn burst must not
 * hammer the endpoint). Never throws: a failed sample is no reading.
 */
export async function sampleKeyUsage(options: {
  dataDir: string;
  provider: string;
  env?: Record<string, string | undefined>;
  now?: Date;
  fetchImpl?: typeof fetch;
  baseUrl?: string;
  minIntervalMs?: number;
}): Promise<{ at: string; usage: number; limitRemaining: number | null } | null> {
  if (providerKeyName(options.provider) !== "OPENROUTER_API_KEY") return null;
  const env = withAgentKey(withApiKeys(options.env ?? process.env, options.dataDir), options.dataDir, options.provider);
  const key = env.OPENROUTER_API_KEY;
  if (!key) return null;
  const nowMs = (options.now ?? new Date()).getTime();
  const minInterval = options.minIntervalMs ?? 30_000;
  const rows = readCostLedger(options.dataDir);
  const newest = rows[rows.length - 1];
  if (newest && nowMs - newest.t < minInterval) return null;
  const fetchFn = options.fetchImpl ?? fetch;
  const baseUrl = (options.baseUrl ?? "https://openrouter.ai/api/v1").replace(/\/$/, "");
  try {
    const res = await fetchFn(`${baseUrl}/key`, {
      headers: { authorization: `Bearer ${key}` },
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) return null;
    const body = (await res.json()) as { data?: { usage?: unknown; limit_remaining?: unknown } };
    const data = body?.data ?? {};
    if (typeof data.usage !== "number" || !Number.isFinite(data.usage)) return null;
    const sample = {
      at: new Date(nowMs).toISOString(),
      usage: data.usage,
      limitRemaining:
        typeof data.limit_remaining === "number" && Number.isFinite(data.limit_remaining) ? data.limit_remaining : null,
    };
    mkdirSync(options.dataDir, { recursive: true });
    appendFileSync(join(options.dataDir, COST_LEDGER_FILE), `${JSON.stringify(sample)}\n`);
    return sample;
  } catch {
    return null;
  }
}

/** Build the local TimingsFeed from the files in `<data>` (pure read — never writes). */
export function computeLocalTimings(options: ComputeTimingsOptions): LocalTimingsFeed {
  const dataDir = options.dataDir;
  const transcriptDir = join(dataDir, "transcript");
  const records = readJsonLines(join(dataDir, "session.jsonl"));
  const live = readFeedEntries(join(transcriptDir, "live.json"));
  const agent = readFeedEntries(join(transcriptDir, "agent.json"));
  const spoken = readJsonLines(join(transcriptDir, "spoken.jsonl"));

  const journal = journalTurns(records);
  const recent = journal.slice(-(options.maxTurns ?? MAX_TURNS));

  // the transcript day files too — the live ring is bounded (48 entries), so an
  // utterance that has rolled off it this evening is still the turn's own row.
  const liveAll: FeedEntry[] = [...live];
  // the day files are named by the LOCAL day (TranscriptFeed.localDay), so a turn near
  // midnight is read from the day before/after its UTC day too
  const days = new Set<string>();
  const addDay = (t: number): void => {
    const d = new Date(t);
    days.add(d.toISOString().slice(0, 10));
    days.add(`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`);
  };
  addDay((options.now ?? new Date()).getTime());
  for (const turn of recent) {
    const t = msOf(turn.wakeAt);
    if (t === null) continue;
    addDay(t);
    addDay(t - 24 * 3600 * 1000);
    addDay(t + 24 * 3600 * 1000);
  }
  for (const day of days) liveAll.push(...(readJsonLines(join(transcriptDir, `${day}.jsonl`)) as FeedEntry[]));

  const usedSpoken = new Set<SpokenRow>();
  const out: TimingsTurn[] = [];

  for (const turn of recent) {
    const wakeT = msOf(turn.wakeAt);
    if (wakeT === null) continue;
    const settleT = msOf(turn.settleAt);
    const utterance = utteranceFor(liveAll, turn.utterance, wakeT);
    const utterAt = utterance ? msOf(utterance.at) : null;
    const utterEnd = utterance ? msOf(utterance.endedAt) ?? msOf(utterance.startedAt) ?? utterAt : null;

    // the reply row the chat shows (agent.json) — its instant is `sayAt` when present
    let agentRow: FeedEntry | null = null;
    const replyText = turn.reply?.trim() ?? "";
    if (replyText && settleT !== null) {
      for (const e of agent) {
        if (typeof e.text !== "string" || e.text.trim() !== replyText) continue;
        const t = msOf(e.at);
        if (t === null || t < settleT - 500) continue;
        if (agentRow === null || t < (msOf(agentRow.at) ?? Infinity)) agentRow = e;
      }
    }
    const sayT = msOf(agentRow?.at) ?? settleT;

    // the voice: a spoken.jsonl row for the reply, written when the audio began
    let voice: SpokenRow | null = null;
    const anchor = settleT ?? sayT;
    if (replyText && anchor !== null) {
      for (const s of spoken) {
        if (usedSpoken.has(s)) continue;
        const t = msOf(s.at);
        if (t === null || t < anchor - 500 || t - anchor > VOICE_MATCH_WINDOW_MS) continue;
        if (typeof s.text !== "string" || s.text.trim() !== replyText) continue;
        voice = s;
        break;
      }
      if (voice) usedSpoken.add(voice);
    }
    const voiceT = voice ? msOf(voice.at) : null;
    const voiceMs = voice && typeof voice.durationMs === "number" && Number.isFinite(voice.durationMs) ? voice.durationMs : null;

    const typed = utterance !== null && isTypedEntry(utterance);
    const catchMs = utterance === null || typed ? null : diff(utterAt, utterEnd);
    const waitMs = diff(wakeT, utterAt);
    const replyMs = diff(settleT, wakeT);
    const renderMs = diff(voiceT, settleT);
    const totalMs = diff(voiceT !== null ? voiceT + (voiceMs ?? 0) : settleT, utterAt);
    const state: TimingsState = voiceT !== null ? "spoken" : sayT !== null ? "replied" : "booted";

    out.push({
      key: utterance && typeof utterance.at === "string" ? `${utterance.at}|${String(utterance.sourceId ?? "")}` : `${turn.wakeAt}|hostd`,
      text: squash(turn.utterance ?? (typeof utterance?.text === "string" ? utterance.text : "")),
      at: (utterance && typeof utterance.at === "string" ? utterance.at : null) ?? turn.wakeAt,
      endedAt: isoOf(utterEnd),
      bootAt: turn.wakeAt,
      sayAt: isoOf(sayT),
      voiceAt: isoOf(voiceT),
      voiceMs,
      state,
      legs: { catchMs, waitMs, replyMs, renderMs, totalMs },
    });
  }

  // newest first, the way the HUD prints them
  out.reverse();

  const done = out.filter((t) => typeof t.legs.totalMs === "number");
  const avgOf = (k: keyof TimingsLegs): number | null => {
    const xs = done.map((t) => t.legs[k]).filter((v): v is number => typeof v === "number");
    if (!xs.length) return null;
    return Math.round(xs.reduce((a, b) => a + b, 0) / xs.length);
  };
  const avg: TimingsAvg = {
    n: done.length,
    catchMs: avgOf("catchMs"),
    waitMs: avgOf("waitMs"),
    replyMs: avgOf("replyMs"),
    renderMs: avgOf("renderMs"),
    totalMs: avgOf("totalMs"),
  };

  const nowMs = (options.now ?? new Date()).getTime();
  const ledger = readCostLedger(dataDir);
  const spark = computeLocalSparkline(records, ledger, nowMs, options.sparkHours ?? SPARK_HOURS);
  const cost = computeLocalCost(ledger);

  return {
    at: (options.now ?? new Date()).toISOString(),
    turns: out,
    avg,
    ...(sparklineHasData(spark) ? { sparkline: spark } : {}),
    ...(cost ? { cost } : {}),
    queue: computeLocalQueue(records, live, nowMs),
    working: computeLocalWorking(records, nowMs),
  };
}

/**
 * Write `<data>/timings.json` for the local machine (atomic tmp + rename).
 *
 * On an APP-ONLY machine (no other writer) this is the HUD's feed: the local
 * writer replaces `at`, `turns`, `avg` and its own local `queue` + `working`
 * blocks.
 *
 * A feed written by another writer is NOT ours to touch: the local host's `turns`
 * come from its own journal, so overwriting them made the HUD alternate between
 * the two feeds — the TIMINGS numbers flipping every second. Such a feed already
 * carries its own `cost`, `sparkline`, `queue`, `working` and `finished`, so
 * there is nothing to add.
 */
export function writeLocalTimings(
  dataDir: string,
  options: { now?: Date; maxTurns?: number } = {},
): LocalTimingsFeed | null {
  const file = join(dataDir, TIMINGS_FILE);
  const payload = computeLocalTimings({ dataDir, ...options });
  let keep: Record<string, unknown> = {};
  let otherFeed = false;
  try {
    if (existsSync(file)) {
      const existing = JSON.parse(readFileSync(file, "utf8")) as unknown;
      if (existing && typeof existing === "object" && !Array.isArray(existing)) {
        const { at: _at, turns: _turns, avg: _avg, ...rest } = existing as Record<string, unknown>;
        keep = rest;
        // a feed written by another writer — its cost/sparkline are that writer's,
        // never ours to overwrite from the local journal. Its `queue` carries `groups`/
        // `utterances` and it writes `finished`; the local host writes neither (both
        // writers emit a `queue` + `working`, so their presence alone proves nothing).
        const q = rest.queue as Record<string, unknown> | null | undefined;
        otherFeed = "finished" in rest || (!!q && ("groups" in q || "utterances" in q));
      }
    }
  } catch {
    keep = {};
  }
  // the other writer owns the file — leave it alone 
  if (otherFeed) return payload;
  try {
    mkdirSync(dirname(file), { recursive: true });
    const tmp = join(dirname(file), `.tmp-timings-${process.pid}-${Date.now()}.json`);
    const body = { ...keep, ...payload };
    writeFileSync(tmp, `${JSON.stringify(body, null, 2)}\n`);
    renameSync(tmp, file);
    return payload;
  } catch {
    return null;
  }
}
