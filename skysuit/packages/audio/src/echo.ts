import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import type { TranscriptEntry } from "@skysuit/contracts";

/**
 * ECHO MARKING: the suit's own voice heard back through the microphone is not
 * just ignored but marked as echo internally — it can still be shown in debug,
 * but never as input coming in from the microphone.
 *
 * The suit's own voice goes out of the speakers and the mic hears it back — a
 * ",  mic" utterance whose words are what we (or a replay) just said. Every
 * line the suit speaks is recorded in the spoken log
 * (`<data>/transcript/spoken.jsonl`, written by the Mac app's `SuitVoice`),
 * and this module matches a closed microphone utterance against the lines
 * that were playing during its window. A match is flagged on the entry
 * (`echo: true` + `echoOf` = the spoken line's `at`) so the screen, the wire
 * ledger and the agent can tell it apart from the wearer's own words — an
 * echo is never addressed and never marked will-act.
 */

export const SPOKEN_LOG_FILE = "spoken.jsonl";

/** One line the suit's own voice spoke (`<data>/transcript/spoken.jsonl`). */
export interface SpokenLine {
  /** ISO instant the speech started */
  at: string;
  /** the words spoken */
  text: string;
  /** the voice id, when the writer knew one */
  voice?: string;
  /** exact playback length in ms, when known (the karaoke /align timings) */
  durationMs?: number;
}

/** The spoken log path inside a transcript dir. */
export function spokenLogPath(dir: string): string {
  return join(dir, SPOKEN_LOG_FILE);
}

/** Read the spoken log's tail (the newest `maxLines` lines). A missing/unreadable file is empty. */
export function readSpokenLines(dir: string, maxLines = 200): SpokenLine[] {
  const file = spokenLogPath(dir);
  if (!existsSync(file)) return [];
  let raw: string;
  try {
    raw = readFileSync(file, "utf8");
  } catch {
    return [];
  }
  const out: SpokenLine[] = [];
  for (const line of raw.split("\n").slice(-maxLines)) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    try {
      const obj = JSON.parse(trimmed) as Partial<SpokenLine>;
      if (typeof obj?.at === "string" && typeof obj?.text === "string" && obj.text.trim()) {
        out.push({
          at: obj.at,
          text: obj.text,
          ...(typeof obj.voice === "string" ? { voice: obj.voice } : {}),
          ...(typeof obj.durationMs === "number" && Number.isFinite(obj.durationMs) && obj.durationMs > 0
            ? { durationMs: obj.durationMs }
            : {}),
        });
      }
    } catch {
      /* an unreadable line is skipped, never fatal */
    }
  }
  return out;
}

/** Word tokens for the echo comparison (lowercased alphanumerics). */
export function echoTokens(text: string): string[] {
  return text.toLowerCase().match(/[a-z0-9']+/g) ?? [];
}

/** How long the words take to play (ms) — the bridge speaks ~12 chars/s; a floor for short lines. */
export function speakDurationMs(text: string): number {
  return Math.max(1200, 400 + text.trim().length * 80);
}

/** How many distinct words the mic utterance and the spoken line must share. */
export const ECHO_MIN_SHARED = 3;
/** The share of the mic utterance's distinct words that must be in the spoken line. */
export const ECHO_MIN_COVERAGE = 0.5;
/**
 * How many of the spoken line's LAST words count as its TAIL for the short-row
 * tail-echo rule (see matchEcho): in one measured case the suit spoke an 11.9 s
 * line ending "…instead of holding one constant shape." and the mic row
 * "in shape ." was heard as the playback ended.
 */
export const ECHO_TAIL_TOKENS = 2;
/**
 * A MIXED row: the wearer's own words and our echo merged into one mic row.
 * Measured case: the suit spoke "Queue echo test one." and, 2 s later,
 * "Queue echo test two." while one ~15 s mic window was open, and the ASR
 * merged both lines with the wearer's own start of a sentence in ONE entry —
 * "Cue echo test one. Cue echo test two . - Okay, I also won the echo".
 * The echo's words are only
 * 3 of the row's 10 distinct words (coverage 0.30 < 0.5), so the classifier
 * missed it and the echo was routed as mic input; but 3 of the SPOKEN LINE's
 * 4 distinct words were heard back (line coverage 0.75). A line-coverage
 * match at or above this share is an echo too.
 */
export const ECHO_MIN_LINE_COVERAGE = 0.6;

export interface EchoMatch {
  echo: true;
  /** the spoken line's `at` (ISO instant of the speech start) */
  echoOf: string;
  /**
   * how strongly the row matched that line (0…1): the larger of the share of
   * the MIC row's distinct words found in the line and the share of the
   * LINE's distinct words heard back (the latter catches a mixed row)
   */
  coverage: number;
}

export type EchoCandidate = Pick<TranscriptEntry, "sourceKind" | "startedAt" | "endedAt" | "text" | "interim">;

/**
 * Match one microphone utterance against the suit's spoken lines: the line
 * must have been playing during (or at the edge of) the utterance's window,
 * and the words must overlap enough. Returns the best match or null.
 */
export function matchEcho(entry: EchoCandidate, spoken: readonly SpokenLine[]): EchoMatch | null {
  if (entry.sourceKind !== "microphone") return null;
  // an interim caption is classified too: the mic is hearing our own voice
  // while it plays, and the live caption must not read as the wearer either
  const micTokens = echoTokens(entry.text);
  if (micTokens.length === 0) return null;
  const micSet = new Set(micTokens);
  const micStart = Date.parse(entry.startedAt);
  const micEnd = Date.parse(entry.endedAt);
  if (!Number.isFinite(micStart) || !Number.isFinite(micEnd)) return null;

  let best: EchoMatch | null = null;
  for (const line of spoken) {
    const start = Date.parse(line.at);
    if (!Number.isFinite(start)) continue;
    // the playback window: the karaoke timings' own durationMs when the line
    // was played through /align, else the length estimate
    const end = start + (typeof line.durationMs === "number" && line.durationMs > 0 ? line.durationMs : speakDurationMs(line.text));
    // the spoken line must still be PLAYING when the mic utterance OPENS: a
    // line that has already ENDED cannot echo into a new utterance. Measured
    // over a 4-day transcript: the old 1500 ms pre-tolerance let 8 wearer rows
    // be stamped echo (mic started 64–1478 ms AFTER the line ended — e.g.
    // the wearer's reply to the suit's greeting), while all 161 true echoes
    // started >= 1223 ms BEFORE the line ended.
    // Nor can a line that only STARTS after the mic row CLOSED have been
    // heard inside the window: the old 2000 ms post-tolerance admitted one
    // wearer row (a ~4 s mic row matched the suit's ANSWER that started
    // after it — gap +1975 ms), while the 161 true echoes all start before
    // the mic closed (largest gap −769 ms). Same 4-day transcript.
    if (start > micEnd) continue;
    if (end < micStart) continue;
    const lineTokens = echoTokens(line.text);
    const lineSet = new Set(lineTokens);
    if (lineSet.size === 0) continue;
    let shared = 0;
    for (const token of micSet) if (lineSet.has(token)) shared += 1;
    // A SHORT spoken line — fewer distinct words than ECHO_MIN_SHARED — cannot
    // reach the shared-word floor by count. The app's own startup line is
    // one: "System starting..." (2 words, heard back ~1.7 s later as
    // "System Starting." — 2 distinct words < 3, so it slipped the
    // classifier and woke an agent run). Match by CONTAINMENT
    // instead: every distinct word the mic heard belongs to that line. The
    // playback window still bounds it, so a wearer's "starting" a minute
    // later is not echo, nor is a short row over a long spoken line.
    // A SHORT MIC ROW HEARD OFF THE TAIL OF A LONG LINE: measured case —
    // the mic row "in shape ." (2 distinct words <
    // ECHO_MIN_SHARED 3) is the last word of the line the suit was speaking
    // ("…one constant shape.") heard back as the playback ended; every word
    // the mic heard belongs to the line and its LAST word is in the line's own
    // tail, yet the shared-word floor rejected it so the echo routed as wearer
    // input and woke an agent run. Match by CONTAINMENT + TAIL: all the mic's
    // words in the line AND the mic's last word among the line's last
    // ECHO_TAIL_TOKENS words — the line must END on what was heard, so a
    // wearer's "all right" during a long reply that happens to mention both
    // words is not echo. A one-word mic row over a long line is NOT matched
    // here (too easy to hit by chance; the short-LINE rule below covers the
    // startup line's tails).
    const tail = new Set(lineTokens.slice(-ECHO_TAIL_TOKENS));
    const tailEcho = micSet.size >= 2 && shared === micSet.size && tail.has(micTokens[micTokens.length - 1]!);
    const shortLine = lineSet.size < ECHO_MIN_SHARED && shared === micSet.size;
    if (shared < ECHO_MIN_SHARED && !shortLine && !tailEcho) continue;
    const coverage = shared / micSet.size;
    const lineCoverage = shared / lineSet.size;
    if (!shortLine && !tailEcho && coverage < ECHO_MIN_COVERAGE && lineCoverage < ECHO_MIN_LINE_COVERAGE) continue;
    const score = Math.max(coverage, lineCoverage);
    if (!best || score > best.coverage) best = { echo: true, echoOf: line.at, coverage: score };
  }
  return best;
}

/**
 * The classifier `RoomListener` calls on each closed entry: reads the spoken
 * log (plus every line it has seen before — the file is a rolling log) and
 * stamps `echo: true` / `echoOf` on an echo. Non-mic entries pass through.
 */
export function echoClassifier(dir: string): (entry: TranscriptEntry) => TranscriptEntry {
  const seen = new Map<string, SpokenLine>();
  return (entry: TranscriptEntry): TranscriptEntry => {
    if (entry.sourceKind !== "microphone") return entry;
    for (const line of readSpokenLines(dir)) seen.set(line.at, line);
    const startedMs = Date.parse(entry.startedAt);
    if (Number.isFinite(startedMs)) {
      for (const [key, line] of seen) {
        const at = Date.parse(line.at);
        if (Number.isFinite(at) && at < startedMs - 120_000) seen.delete(key);
      }
    }
    const match = matchEcho(entry, [...seen.values()]);
    return match ? { ...entry, echo: true, echoOf: match.echoOf } : entry;
  };
}
