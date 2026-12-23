import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { TranscriptCorrection, TranscriptEdit, TranscriptEntry } from "@skysuit/contracts";

/**
 * THE WEARER'S EDIT OF A CHAT BUBBLE: the wearer clicks a chat bubble (the
 * live message or one said earlier) and edits its text; the change shows to
 * both the wearer and the agent, so both sides agree on what was said versus
 * what STT caught — and the corrections can improve STT over time.
 *
 * One edit touches three files, all under `<data>/transcript/`:
 *
 *   live.json           the row's `text` becomes the corrected words and the
 *                       row carries `edited: { original, at, by }` — the live
 *                       feed the Mac app, the agent's watcher and the phone read
 *   <day>.jsonl         the same row in the dated ledger (the durable record)
 *   corrections.jsonl   ONE appended line per edit: `original` (the STT words)
 *                       against `corrected` — the corpus for improving STT
 *
 * The link adds no second transcript: it edits the same rows the listener
 * writes. The listener's `LiveTranscript.mergeDiskEntries` adopts this edit
 * from disk (same key) on its next write, exactly as it adopts marks, so the
 * corrected text is not clobbered by the next utterance.
 */

/** The identity of a transcript row on both ends of an edit: `<at>|<sourceId>`. */
export function editKey(entry: Pick<TranscriptEntry, "at" | "sourceId">): string {
  return `${entry.at}|${entry.sourceId}`;
}

function localDay(date: Date): string {
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

function writeAtomic(path: string, text: string): void {
  mkdirSync(join(path, ".."), { recursive: true });
  const tmp = `${path}.tmp-${process.pid}-${Math.random().toString(36).slice(2, 8)}`;
  writeFileSync(tmp, text);
  renameSync(tmp, path);
}

function livePath(dataDir: string): string {
  return join(dataDir, "transcript", "live.json");
}

function agentPath(dataDir: string): string {
  return join(dataDir, "transcript", "agent.json");
}

export function correctionsPath(dataDir: string): string {
  return join(dataDir, "transcript", "corrections.jsonl");
}

function ledgerPath(dataDir: string, at: string): string | null {
  const ms = Date.parse(at);
  if (!Number.isFinite(ms)) return null;
  return join(dataDir, "transcript", `${localDay(new Date(ms))}.jsonl`);
}

function readFeed(path: string): { at?: string; entries?: TranscriptEntry[] } | null {
  if (!existsSync(path)) return null;
  try {
    const parsed = JSON.parse(readFileSync(path, "utf8")) as { at?: string; entries?: TranscriptEntry[] };
    if (!parsed || !Array.isArray(parsed.entries)) return null;
    return parsed;
  } catch {
    return null;
  }
}

export interface EditResult {
  entry: TranscriptEntry;
  correction: TranscriptCorrection;
}

/**
 * Edit one transcript row's text. Returns null when the row is not in the live
 * ring (the ring is bounded — a row older than the ring cannot be corrected
 * through the link, the phone only shows rows that are in it).
 *
 * `original` is the FIRST STT text: editing a row a second time keeps the
 * original words for the corpus, while the row's `text` is the newest edit.
 */
export function editEntry(input: {
  dataDir: string;
  /** the row's own `at` instant */
  at: string;
  /** narrow to one source when two rows share an `at` (optional — the phone sends it) */
  sourceId?: string;
  text: string;
  by?: string;
  now?: Date;
}): EditResult | null {
  const now = input.now ?? new Date();
  const corrected = input.text.trim();
  if (!corrected || !input.at) return null;

  // the row lives in the heard ring (live.json) or the agent's own ring (agent.json)
  let feed: { at?: string; entries?: TranscriptEntry[] } | null = null;
  let feedPath = "";
  for (const path of [livePath(input.dataDir), agentPath(input.dataDir)]) {
    const candidate = readFeed(path);
    if (candidate?.entries?.some((e) => e.at === input.at && (!input.sourceId || e.sourceId === input.sourceId))) {
      feed = candidate;
      feedPath = path;
      break;
    }
  }
  if (!feed?.entries) return null;
  const index = feed.entries.findIndex(
    (e) => e.at === input.at && (!input.sourceId || e.sourceId === input.sourceId)
  );
  if (index < 0) return null;

  const target = feed.entries[index]!;
  const original = target.edited?.original ?? target.text;
  const edit: TranscriptEdit = {
    original,
    at: now.toISOString(),
    ...(input.by ? { by: input.by } : {}),
  };
  const updated: TranscriptEntry = { ...target, text: corrected, edited: edit };
  const entries = [...feed.entries];
  entries[index] = updated;
  const at = now.toISOString();
  writeAtomic(feedPath, `${JSON.stringify({ at, entries }, null, 2)}\n`);

  // the dated ledger: rewrite the one matching line, keep every other byte
  const ledger = ledgerPath(input.dataDir, target.at);
  if (ledger && existsSync(ledger)) {
    const lines = readFileSync(ledger, "utf8").split("\n");
    let changed = false;
    for (let i = 0; i < lines.length; i += 1) {
      const line = lines[i]!;
      if (!line.trim()) continue;
      try {
        const row = JSON.parse(line) as TranscriptEntry;
        if (row.at === target.at && row.sourceId === target.sourceId) {
          lines[i] = JSON.stringify(updated);
          changed = true;
        }
      } catch {
        /* leave a torn line as it is */
      }
    }
    if (changed) writeAtomic(ledger, `${lines.join("\n")}`);
  }

  // the STT-correction corpus (append-only)
  const correction: TranscriptCorrection = {
    at: target.at,
    sourceId: target.sourceId,
    startedAt: target.startedAt,
    endedAt: target.endedAt,
    original,
    corrected,
    editedAt: edit.at,
    ...(input.by ? { by: input.by } : {}),
    ...(target.device ? { device: target.device } : {}),
    ...(target.language ? { language: target.language } : {}),
  };
  mkdirSync(join(input.dataDir, "transcript"), { recursive: true });
  appendFileSync(correctionsPath(input.dataDir), `${JSON.stringify(correction)}\n`);

  return { entry: updated, correction };
}

/** Every stored correction, oldest first (missing or unreadable = empty). */
export function readCorrections(dataDir: string): TranscriptCorrection[] {
  const path = correctionsPath(dataDir);
  if (!existsSync(path)) return [];
  const out: TranscriptCorrection[] = [];
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (!line.trim()) continue;
    try {
      const c = JSON.parse(line) as TranscriptCorrection;
      if (c && typeof c.corrected === "string" && typeof c.original === "string") out.push(c);
    } catch {
      /* skip a torn line */
    }
  }
  return out;
}
