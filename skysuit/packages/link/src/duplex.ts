import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { TranscriptDevice, TranscriptEntry } from "@skysuit/contracts";

/**
 * DUPLEX — the two halves the iOS companion was missing: the suit marks which
 * device each utterance came from, so the agent can answer the right device.
 *
 * Before this, the phone only READ: `GET /state` + a heartbeat. The suit had
 * no way to hear a phone, and no agent line was addressed to a device.
 *
 *   UPLINK   `POST /say`    { id: <deviceId>, text } -> a wearer utterance in
 *                           the suit's own transcript, stamped `device` = the
 *                           phone it came from (live ring + the dated day file)
 *   DOWNLINK `POST /reply`  { device, text, askAt? } -> an agent line addressed
 *                           TO a device, in `<data>/replies.jsonl`; `GET /state`
 *                           carries the newest reply for the asking device
 *
 * The transcript is the suit's own store (`<data>/transcript/live.json` ring +
 * `<data>/transcript/<day>.jsonl` ledger) — the agent's local request watcher
 * reads the ring, the Mac app reads it too. The link adds no second transcript: it
 * appends to the same files the listener writes.
 */

/** The live ring's bound — the same 48 the listener keeps (`LiveTranscript`). */
export const LIVE_RING_LIMIT = 48;

export interface LinkReply {
  /** ISO instant the reply was stored */
  at: string;
  /** the device the agent is answering (the device id it came from) */
  device: string;
  text: string;
  /** the ask instant the reply answers, when the agent named it */
  askAt?: string;
  /** who said it (e.g. the agent's name), when named */
  speaker?: string;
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

/**
 * Append a phone's utterance to the suit's transcript: the dated ledger
 * (`<transcript>/<day>.jsonl`) and the live ring (`<transcript>/live.json`,
 * read-modify-write so the listener's newer entries and marks are kept).
 *
 * The entry is the wearer's own words from that device: `sourceKind: "device"`,
 * `sourceId` = the device id, `device` = the registry row's identity.
 */
export function appendDeviceUtterance(input: {
  dataDir: string;
  device: TranscriptDevice;
  text: string;
  now?: Date;
}): TranscriptEntry {
  const now = input.now ?? new Date();
  const at = now.toISOString();
  const entry: TranscriptEntry = {
    at,
    sourceId: input.device.id,
    sourceKind: "device",
    startedAt: at,
    endedAt: at,
    text: input.text,
    device: {
      id: input.device.id,
      ...(input.device.name ? { name: input.device.name } : {}),
      ...(input.device.role ? { role: input.device.role } : {}),
      ...(input.device.platform ? { platform: input.device.platform } : {}),
    },
  };
  const dir = join(input.dataDir, "transcript");
  mkdirSync(dir, { recursive: true });
  appendFileSync(join(dir, `${localDay(now)}.jsonl`), `${JSON.stringify(entry)}\n`);

  // the live ring: read the disk copy NOW (not a cached one) so nothing the
  // listener wrote since is clobbered, append, keep the ring bounded, write
  // atomically (tmp + rename — the Mac app watches this file by FSEvents).
  const livePath = join(dir, "live.json");
  let feed: { at?: string; entries?: TranscriptEntry[] } = { entries: [] };
  if (existsSync(livePath)) {
    try {
      const parsed = JSON.parse(readFileSync(livePath, "utf8")) as { at?: string; entries?: TranscriptEntry[] };
      if (parsed && Array.isArray(parsed.entries)) feed = parsed;
    } catch {
      /* a half-written feed: start from the entries we have (the new one) */
    }
  }
  const entries = [...(feed.entries ?? []), entry].slice(-LIVE_RING_LIMIT);
  writeAtomic(livePath, `${JSON.stringify({ at, entries }, null, 2)}\n`);
  return entry;
}

/**
 * THE PHONE'S LIVE RECOGNIZED SPEECH — the interim caption the phone sends
 * BEFORE its phrase is final: while the iPhone's mic is recognizing speech,
 * the in-flight caption shows on both the iPhone and the Mac, even when the
 * Mac's own microphone is off.
 *
 * `POST /live { id, text }` upserts ONE open interim row per phone into
 * `<data>/transcript/phone-live.json` (sourceKind "device", `interim: true`).
 * It is a SEPARATE file from the listener's `live.json` ring on purpose: that
 * ring is the listener's in-memory store — `LiveTranscript.mergeDiskEntries`
 * adopts a foreign row by key and never forgets it, so a partial rewritten in
 * place would keep the listener's stale copy and a cleared row would come back
 * on the listener's next write. The Mac app reads phone-live.json beside
 * live.json and draws the phone's live caption from it; an empty text (or
 * `on: false`) removes the row, and the final `POST /say` clears it too.
 */
export const PHONE_LIVE_FILENAME = "phone-live.json";

export interface PhoneLiveFeed {
  at?: string;
  entries?: TranscriptEntry[];
}

/** `<data>/transcript/phone-live.json` — the phones' open interim rows. */
export function phoneLivePath(dataDir: string): string {
  return join(dataDir, "transcript", PHONE_LIVE_FILENAME);
}

/** Every open interim row in the phone-live feed (missing or unreadable = empty). */
export function readPhoneLive(dataDir: string): TranscriptEntry[] {
  const path = phoneLivePath(dataDir);
  if (!existsSync(path)) return [];
  try {
    const parsed = JSON.parse(readFileSync(path, "utf8")) as PhoneLiveFeed;
    return Array.isArray(parsed.entries) ? parsed.entries : [];
  } catch {
    return [];
  }
}

function writePhoneLive(dataDir: string, entries: TranscriptEntry[], now: Date): void {
  const path = phoneLivePath(dataDir);
  mkdirSync(join(path, ".."), { recursive: true });
  const tmp = `${path}.tmp-${process.pid}-${Math.random().toString(36).slice(2, 8)}`;
  writeFileSync(tmp, `${JSON.stringify({ at: now.toISOString(), entries }, null, 2)}\n`);
  renameSync(tmp, path);
}

/**
 * Upsert one phone's open interim row (its live recognized speech). The row's
 * `at` + `startedAt` stay the instant the phrase opened, so the Mac app draws
 * ONE live row whose text grows as the recognizer revises it; `endedAt` is
 * the last update (the Mac app ages a stale row out on its own window).
 */
export function upsertPhoneLive(input: {
  dataDir: string;
  device: TranscriptDevice;
  text: string;
  now?: Date;
}): TranscriptEntry {
  const now = input.now ?? new Date();
  const at = now.toISOString();
  const entries = readPhoneLive(input.dataDir);
  const i = entries.findIndex((e) => e.sourceId === input.device.id && e.interim === true);
  const entry: TranscriptEntry =
    i >= 0
      ? { ...entries[i]!, text: input.text, endedAt: at }
      : {
          at,
          sourceId: input.device.id,
          sourceKind: "device",
          startedAt: at,
          endedAt: at,
          text: input.text,
          interim: true,
          device: {
            id: input.device.id,
            ...(input.device.name ? { name: input.device.name } : {}),
            ...(input.device.role ? { role: input.device.role } : {}),
            ...(input.device.platform ? { platform: input.device.platform } : {}),
          },
        };
  if (i >= 0) entries[i] = entry;
  else entries.push(entry);
  writePhoneLive(input.dataDir, entries, now);
  return entry;
}

/** Remove one phone's open interim row (text cleared · mic off · final sent · device gone). */
export function clearPhoneLive(dataDir: string, deviceId: string, now: Date = new Date()): boolean {
  const entries = readPhoneLive(dataDir);
  const next = entries.filter((e) => e.sourceId !== deviceId);
  if (next.length === entries.length) return false;
  writePhoneLive(dataDir, next, now);
  return true;
}

/** `<data>/replies.jsonl` — the agent's device-addressed lines (append-only, newest last). */
export function repliesPath(dataDir: string): string {
  return join(dataDir, "replies.jsonl");
}

/** Every stored reply, oldest first (missing or unreadable = empty). */
export function readReplies(dataDir: string): LinkReply[] {
  const path = repliesPath(dataDir);
  if (!existsSync(path)) return [];
  const out: LinkReply[] = [];
  for (const line of readFileSync(path, "utf8").split("\n")) {
    if (!line.trim()) continue;
    try {
      const r = JSON.parse(line) as LinkReply;
      if (r && typeof r.text === "string" && typeof r.at === "string") out.push(r);
    } catch {
      /* skip a torn line */
    }
  }
  return out;
}

/** Store one agent reply addressed to a device. Returns the stored record. */
export function appendReply(input: {
  dataDir: string;
  device: string;
  text: string;
  askAt?: string;
  speaker?: string;
  now?: Date;
}): LinkReply {
  const now = input.now ?? new Date();
  const reply: LinkReply = {
    at: now.toISOString(),
    device: input.device,
    text: input.text,
    ...(input.askAt ? { askAt: input.askAt } : {}),
    ...(input.speaker ? { speaker: input.speaker } : {}),
  };
  mkdirSync(input.dataDir, { recursive: true });
  appendFileSync(repliesPath(input.dataDir), `${JSON.stringify(reply)}\n`);
  return reply;
}

/**
 * The newest reply for ONE asking device: addressed to that device id, or to
 * `"*"` (all devices). `since` (ISO instant) limits to replies newer than the
 * instant the phone last showed — the phone passes what it has seen so a
 * reply is not re-spoken on every poll. Without `since`, the newest overall.
 */
export function latestReplyFor(replies: LinkReply[], deviceId?: string, since?: string): LinkReply | null {
  const sinceMs = since ? Date.parse(since) : Number.NaN;
  let newest: LinkReply | null = null;
  for (const r of replies) {
    if (deviceId && r.device !== deviceId && r.device !== "*") continue;
    if (Number.isFinite(sinceMs)) {
      const at = Date.parse(r.at);
      if (!Number.isFinite(at) || at <= sinceMs) continue;
    }
    if (!newest || Date.parse(r.at) >= Date.parse(newest.at)) newest = r;
  }
  return newest;
}

/**
 * The device's recent replies, OLDEST FIRST (`at` ascending) — the queue the
 * phone drains one line at a time: a new reply must not cut off the one being
 * spoken; it plays after the current line finishes. `limit` bounds the list
 * (newest kept).
 */
export function latestRepliesFor(replies: LinkReply[], deviceId?: string, limit = 8): LinkReply[] {
  const mine = replies
    .filter((r) => !deviceId || r.device === deviceId || r.device === "*")
    .slice()
    .sort((a, b) => Date.parse(a.at) - Date.parse(b.at));
  return mine.slice(-Math.max(1, limit));
}

/**
 * THE LINE THE PHONE SPOKE — into the suit's SPOKEN LOG (`<data>/transcript/spoken.jsonl`,
 * the Mac's `SpokenLog` format: `{at, text, voice?, durationMs?}`), beside the lines the
 * Mac's own voice wrote.
 *
 * "Every line the suit's own voice put into the room" — a reply the phone plays through its
 * own speaker IS the suit's voice in the room (the phone speaks in the Mac's voice,
 * `GET /speak`). Without this row the Mac's echo matchers (`WireServer.interimIsEcho` /
 * the listener's echo classifier) could not tell the phone's mic hearing that reply from
 * the wearer's own words — a phone partial that was really the reply the phone had just
 * played would be counted as the wearer and cut the Mac's line.
 */
export function appendSpokenLine(
  dataDir: string,
  text: string,
  opts: { at?: Date; durationMs?: number; voice?: string } = {},
): void {
  const trimmed = text.trim();
  if (!trimmed) return;
  const dir = join(dataDir, "transcript");
  mkdirSync(dir, { recursive: true });
  const obj: Record<string, unknown> = { at: (opts.at ?? new Date()).toISOString(), text: trimmed };
  if (opts.voice) obj.voice = opts.voice;
  if (typeof opts.durationMs === "number" && Number.isFinite(opts.durationMs) && opts.durationMs > 0) {
    obj.durationMs = Math.round(opts.durationMs);
  }
  appendFileSync(join(dir, "spoken.jsonl"), `${JSON.stringify(obj)}\n`);
}

/** The playback length of a rendered WAV (ms), from its own fmt/data chunks — nil when unknown. */
export function wavDurationMs(wav: Buffer): number | undefined {
  if (wav.length < 44 || wav.toString("ascii", 0, 4) !== "RIFF") return undefined;
  let byteRate = 0;
  let dataSize = 0;
  let off = 12;
  while (off + 8 <= wav.length) {
    const id = wav.toString("ascii", off, off + 4);
    const size = wav.readUInt32LE(off + 4);
    if (id === "fmt " && off + 8 + 12 <= wav.length) byteRate = wav.readUInt32LE(off + 8 + 8);
    if (id === "data") {
      dataSize = Math.min(size, wav.length - (off + 8));
      break;
    }
    off += 8 + size + (size % 2);
  }
  if (!byteRate || !dataSize) return undefined;
  return Math.round((dataSize / byteRate) * 1000);
}
