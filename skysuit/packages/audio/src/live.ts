import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import type { LiveTranscriptFeed, SkysuitConfig, TranscriptEntry, TranscriptMark } from "@skysuit/contracts";

/**
 * THE LIVE TRANSCRIPT: show transcribed content in real time under the notch
 * bubble as it is heard, and mark/highlight the entries the agent wants to
 * act on.
 *
 * The listener appends each utterance to the dated store (the ledger); the
 * Mac app's bubble cannot read an appending JSONL cheaply, so this class keeps
 * the NEWEST few entries — each with its optional `mark` — in ONE small JSON
 * file, rewritten atomically (`<dir>/.tmp-<pid>` → rename) on every change:
 *
 *   <data>/transcript/live.json = { at, entries: [...] }
 *
 * The Mac app watches that directory (FSEvents) and paints the entries under
 * the mute bubble; an entry whose `mark.act` is true is highlighted as "the
 * agent will act on this".
 */

export const LIVE_TRANSCRIPT_FILE = "live.json";

/** The live feed path inside a transcript dir. */
export function liveTranscriptPath(dir: string): string {
  return join(dir, LIVE_TRANSCRIPT_FILE);
}

/** The transcript dir for a config (`<root>/<directories.data>/transcript`) — the same one the app reads. */
export function transcriptDirectory(config: Pick<SkysuitConfig, "directories">, root: string = process.cwd()): string {
  return resolve(root, config.directories.data, "transcript");
}

/** The identity of an entry in the live ring: one utterance from one source at one instant. */
export function entryKey(entry: Pick<TranscriptEntry, "at" | "sourceId">): string {
  return `${entry.at}|${entry.sourceId}`;
}

export interface LiveMarkInput {
  act: boolean;
  /** true — ACKNOWLEDGED: taken into account, not acted on (the row reads ACKNOWLEDGED) */
  acknowledged?: boolean;
  by: string;
  reason?: string;
}

export interface LiveTranscriptOptions {
  /** the transcript dir (transcriptDirectory(config) or config.directories.data + /transcript) */
  dir: string;
  /** how many entries the live ring keeps (default 48 — enough for the
   * chat's last-ten floor: the ring also carries echo rows and interims,
   * and 10 consecutive non-echo utterances spanned up to 42 entries) */
  limit?: number;
  clock?: () => Date;
}

export class LiveTranscript {
  readonly dir: string;
  readonly limit: number;
  private readonly clock: () => Date;
  private entries: TranscriptEntry[];
  /**
   * Entry keys this listener replaced under a DIFFERENT key (an interim put
   * under `startedAt|source` replaced by a final whose own key is `at|source`):
   * their stale disk rows must never be adopted as foreign entries.
   */
  private readonly superseded = new Set<string>();

  constructor(options: LiveTranscriptOptions) {
    this.dir = options.dir;
    this.limit = Math.max(1, Math.floor(options.limit ?? 48));
    this.clock = options.clock ?? (() => new Date());
    mkdirSync(this.dir, { recursive: true });
    // A restart keeps the ring that is already on disk (the feed is not a draft),
    // except an interim caption: its utterance died with the old listener and no
    // final is coming, so a restart drops it instead of leaving a frozen partial.
    // Dropping it in memory is not enough: the Mac app reads the FILE, so a
    // stranded LIVE row would stay on screen until the next utterance — rewrite
    // the feed with the cleaned ring.
    const onDisk = LiveTranscript.read(this.dir);
    this.entries = onDisk.filter((entry) => entry.interim !== true).slice(-this.limit);
    // the stranded interims are dropped from memory AND from the file: mark
    // their keys superseded so the merge cannot adopt them back from disk
    for (const entry of onDisk) if (entry.interim === true) this.superseded.add(entryKey(entry));
    if (onDisk.some((entry) => entry.interim === true)) this.write();
  }

  get path(): string {
    return liveTranscriptPath(this.dir);
  }

  /** Append one entry (bounded ring, oldest dropped past `limit`) and write the feed. */
  push(entry: TranscriptEntry): TranscriptEntry {
    const copy: TranscriptEntry = { ...entry };
    this.superseded.delete(entryKey(copy));
    this.entries.push(copy);
    if (this.entries.length > this.limit) this.entries = this.entries.slice(-this.limit);
    this.write();
    return copy;
  }

  /**
   * Upsert one entry by key: replace the entry already in the ring with that
   * key (the open utterance's interim caption), else append it like push().
   * This is how a live partial grows in place instead of adding a row per
   * update, and how the closed utterance's final entry replaces its interim.
   */
  put(key: string, entry: TranscriptEntry): TranscriptEntry {
    const copy: TranscriptEntry = { ...entry };
    this.superseded.delete(entryKey(copy));
    const index = this.entries.findIndex((existing) => entryKey(existing) === key);
    if (index >= 0) {
      // the row replaced under `key` may carry a DIFFERENT own key (an interim
      // keyed startedAt|source, replaced by a final keyed at|source): remember
      // the old key so its stale disk row is not adopted back as a foreign entry
      if (entryKey(copy) !== key) this.superseded.add(key);
      this.entries[index] = copy;
    } else {
      this.entries.push(copy);
      if (this.entries.length > this.limit) this.entries = this.entries.slice(-this.limit);
    }
    this.write();
    return copy;
  }

  /**
   * Set (or replace) the mark on an entry already in the ring — e.g. the agent
   * decided after the fact it will act on an utterance. Returns false when the
   * key is no longer in the ring (the ring is bounded; nothing was written).
   */
  mark(key: string, input: LiveMarkInput): boolean {
    const index = this.entries.findIndex((entry) => entryKey(entry) === key);
    if (index < 0) return false;
    const target = this.entries[index]!;
    const mark: TranscriptMark = {
      act: input.act,
      ...(input.acknowledged ? { acknowledged: true } : {}),
      by: input.by,
      ...(input.reason ? { reason: input.reason } : {}),
      at: this.clock().toISOString(),
    };
    this.entries[index] = { ...target, mark };
    this.write();
    return true;
  }

  /** The ring, oldest first. */
  read(): TranscriptEntry[] {
    return this.entries.map((entry) => ({ ...entry }));
  }

  snapshot(): LiveTranscriptFeed {
    return { at: this.clock().toISOString(), entries: this.read() };
  }

  clear(): void {
    this.entries = [];
    this.write();
  }

  private write(): void {
    this.mergeDiskEntries();
    mkdirSync(this.dir, { recursive: true });
    const tmp = `${this.path}.tmp-${process.pid}`;
    writeFileSync(tmp, `${JSON.stringify(this.snapshot(), null, 2)}\n`);
    renameSync(tmp, this.path);
  }

  /**
   * Adopt MARKS and foreign ENTRIES from the on-disk feed before rewriting it.
   *
   * Marks: the Mac app's wire (`mark-handled`) marks an utterance in live.json
   * directly; this listener holds its own ring in memory, so a blind rewrite
   * would clobber that mark on the next `put` (measured: the agent's WILL ACT
   * mark landed and was gone 1 s later). Read the disk feed and take
   * any UNKNOWN mark this process does not yet carry for the same entry key — a
   * mark this listener set itself stays as it is.
   *
   * Foreign entries (the iOS duplex): the link
   * door's `POST /say` appends the phone's utterance straight into live.json
   * (the phone's own line, stamped with its device); a blind rewrite would drop
   * it before the Mac app or the agent's watcher ever saw it. Any entry on disk
   * that this listener does not carry is adopted into the ring (kept in time
   * order, bounded by `limit`).
   *
   * The point: the wearer's utterances the agent is going to act on get marked.
   */
  private mergeDiskEntries(): void {
    const disk = LiveTranscript.read(this.dir);
    if (disk.length === 0) return;
    for (let i = 0; i < this.entries.length; i += 1) {
      const e = this.entries[i]!;
      const sameKey = disk.filter((d) => entryKey(d) === entryKey(e));
      // AN EDIT from disk (the link's `POST /edit`:
      // the wearer taps a chat bubble and corrects the STT words): the corrected
      // `text` + `edited: { original, at }` ride the row. Adopt the newest edit
      // this listener does not carry, so the next write never clobbers it.
      let next = e;
      const editedRow = sameKey.find(
        (d) =>
          d.edited &&
          (!e.edited || Date.parse(d.edited.at) > Date.parse(e.edited.at)) &&
          typeof d.text === "string" &&
          d.text.length > 0
      );
      if (editedRow?.edited) next = { ...e, text: editedRow.text, edited: editedRow.edited };
      // same key AND same words — a fixed test clock can give two entries the
      // same at|sourceId, and a mark belongs to one utterance, not to a key.
      // A LATER mark wins (the wire can re-mark a row: WILL ACT, then
      // ACKNOWLEDGED); a mark this listener set stays unless disk is newer.
      const marked = sameKey.find((d) => d.text === next.text);
      if (marked?.mark && !(next.mark && !(Date.parse(marked.mark.at) > Date.parse(next.mark.at)))) {
        next = { ...next, mark: marked.mark };
      }
      this.entries[i] = next;
    }
    // by KEY only: a same-key row with different words is this listener's own
    // upsert (an interim replaced by its final), never a foreign row
    const have = new Set(this.entries.map((e) => entryKey(e)));
    const foreign = disk.filter((d) => !have.has(entryKey(d)) && !this.superseded.has(entryKey(d)));
    if (foreign.length > 0) {
      this.entries = [...this.entries, ...foreign].sort(
        (a, b) => (Date.parse(a.at) || 0) - (Date.parse(b.at) || 0)
      );
      if (this.entries.length > this.limit) this.entries = this.entries.slice(-this.limit);
    }
  }

  /** The entries in a live feed on disk (missing or unreadable = empty). */
  static read(dir: string): TranscriptEntry[] {
    const feed = LiveTranscript.readFeed(dir);
    return feed?.entries ?? [];
  }

  static readFeed(dir: string): LiveTranscriptFeed | null {
    const file = liveTranscriptPath(dir);
    if (!existsSync(file)) return null;
    try {
      const parsed = JSON.parse(readFileSync(file, "utf8")) as Partial<LiveTranscriptFeed>;
      if (!parsed || !Array.isArray(parsed.entries)) return null;
      return { at: typeof parsed.at === "string" ? parsed.at : "", entries: parsed.entries as TranscriptEntry[] };
    } catch {
      return null;
    }
  }
}
