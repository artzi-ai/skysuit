import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import type { TranscriptEntry } from "@skysuit/contracts";

/**
 * The dated transcript store (hear the room): one JSONL file per LOCAL day,
 * `<dir>/YYYY-MM-DD.jsonl`, every line one `TranscriptEntry` stamped `at`.
 * A day file's existence is the day — the same shape as a daily logbook.
 */

/** The local calendar day (YYYY-MM-DD) of an instant. */
export function localDay(value: string | Date): string {
  const date = typeof value === "string" ? new Date(value) : value;
  if (Number.isNaN(date.getTime())) throw new Error(`not an instant: ${String(value)}`);
  const y = date.getFullYear();
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

export interface TranscriptStoreOptions {
  /** the transcript directory (config.directories.data + /transcript) */
  dir: string;
}

export class TranscriptStore {
  readonly dir: string;

  constructor(options: TranscriptStoreOptions) {
    this.dir = options.dir;
    mkdirSync(this.dir, { recursive: true });
  }

  dayFile(day: string): string {
    return join(this.dir, `${day}.jsonl`);
  }

  /** Append one dated entry to the day file of its `at` instant. */
  append(entry: TranscriptEntry): void {
    mkdirSync(this.dir, { recursive: true });
    appendFileSync(this.dayFile(localDay(entry.at)), `${JSON.stringify(entry)}\n`);
  }

  /** Every entry recorded on a local day, oldest first. A missing day is empty. */
  readDay(day: string): TranscriptEntry[] {
    const file = this.dayFile(day);
    if (!existsSync(file)) return [];
    return readFileSync(file, "utf8")
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line) as TranscriptEntry);
  }

  /** The day files on disk, oldest first. */
  days(): string[] {
    if (!existsSync(this.dir)) return [];
    return readdirSync(this.dir)
      .filter((name) => /^\d{4}-\d{2}-\d{2}\.jsonl$/.test(name))
      .map((name) => name.slice(0, 10))
      .sort();
  }

  /** The newest `limit` entries across days (oldest first within the result). */
  recent(limit = 20): TranscriptEntry[] {
    const out: TranscriptEntry[] = [];
    for (const day of this.days().reverse()) {
      const entries = this.readDay(day);
      out.unshift(...entries);
      if (out.length >= limit) break;
    }
    return out.slice(-limit);
  }
}
