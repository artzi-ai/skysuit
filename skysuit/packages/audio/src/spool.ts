import { existsSync, mkdirSync, readFileSync, readdirSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import type {
  AudioCapture,
  AudioChunk,
  AudioSource,
  SkysuitConfig,
  SpoolSourceManifest,
} from "@skysuit/contracts";
import { audioDirectory } from "./level.js";

/**
 * THE SPOOL — the app → listener transport for hearing the room (a file-based
 * transport, used until audio moves onto the single wire).
 *
 * The Mac app's capture backend (skysuit/apps/skysuit-mac/Sources/SkysuitApp/Audio/AudioCapture.swift)
 * writes what it hears as plain files; this class reads them back as the `AudioCapture`
 * the `RoomListener` already knows:
 *
 *   <data>/audio/spool/sources.json
 *     { at, sampleRate: 16000, sources: [{ id: "mic", kind: "microphone", label }, ...] }
 *   <data>/audio/spool/<sourceId>/<seq>@<epochMs>.pcm
 *     raw little-endian Int16 PCM, mono, 16 kHz; `<seq>` zero-padded so name order is
 *     arrival order; `<epochMs>` is the instant the chunk BEGAN (the entry's startedAt).
 *
 * A chunk is written atomically (tmp → rename) by the writer and DELETED after it has
 * been handed on. A gap in the wall clock (mute, sleep) is bridged with a bounded
 * silence chunk, so the listener's RMS gate closes an utterance that was open when the
 * mic went quiet instead of gluing it to the next thing said minutes later.
 */

export const SPOOL_SAMPLE_RATE = 16_000;
export const SPOOL_MANIFEST_FILE = "sources.json";

/** `<root>/<directories.data>/audio/spool`. */
export function spoolDirectory(config: Pick<SkysuitConfig, "directories">, root: string = process.cwd()): string {
  return join(audioDirectory(config, root), "spool");
}

/** The chunk file name for one chunk: `<seq>@<epochMs>.pcm` (seq zero-padded to 9). */
export function chunkFilename(seq: number, atMs: number): string {
  return `${String(seq).padStart(9, "0")}@${Math.round(atMs)}.pcm`;
}

/** Parse a chunk file name; null when it is not one of ours. */
export function parseChunkFilename(name: string): { seq: number; atMs: number } | null {
  const m = /^(\d+)@(\d+)\.pcm$/.exec(name);
  if (!m) return null;
  const seq = Number(m[1]);
  const atMs = Number(m[2]);
  if (!Number.isFinite(seq) || !Number.isFinite(atMs)) return null;
  return { seq, atMs };
}

/** Read the spool manifest; null when the app has not written one (nothing is listening). */
export function readSpoolManifest(dir: string): SpoolSourceManifest | null {
  const file = join(dir, SPOOL_MANIFEST_FILE);
  if (!existsSync(file)) return null;
  try {
    const parsed = JSON.parse(readFileSync(file, "utf8")) as SpoolSourceManifest;
    if (!parsed || typeof parsed !== "object" || !Array.isArray(parsed.sources)) return null;
    return parsed;
  } catch {
    return null;
  }
}

/** Little-endian Int16 bytes → Int16Array (a copy: the caller owns it). */
export function pcmFromBytes(bytes: Uint8Array): Int16Array {
  const samples = Math.floor(bytes.byteLength / 2);
  const out = new Int16Array(samples);
  for (let i = 0; i < samples; i++) {
    const lo = bytes[i * 2]!;
    const hi = bytes[i * 2 + 1]!;
    out[i] = ((hi << 8) | lo) << 16 >> 16;
  }
  return out;
}

export interface SpoolAudioCaptureOptions {
  /** the spool directory (`<data>/audio/spool`) */
  dir: string;
  /** how often the spool is polled, ms (default 100) */
  pollMs?: number;
  /** a wall-clock gap longer than this (ms) is bridged with a silence chunk (default: the room's silenceMs) */
  gapMs?: number;
  /** cap for the bridging silence chunk, ms (default 2000) */
  maxGapMs?: number;
  /** the sample rate the chunks carry (default: the manifest's, else 16000) */
  sampleRate?: number;
}

export class SpoolAudioCapture implements AudioCapture {
  readonly dir: string;
  private readonly pollMs: number;
  private readonly gapMs: number;
  private readonly maxGapMs: number;
  private readonly configuredRate?: number;

  constructor(options: SpoolAudioCaptureOptions) {
    this.dir = options.dir;
    this.pollMs = Math.max(10, Math.floor(options.pollMs ?? 100));
    this.gapMs = Math.max(0, Math.floor(options.gapMs ?? 700));
    this.maxGapMs = Math.max(this.gapMs, Math.floor(options.maxGapMs ?? 2000));
    if (options.sampleRate !== undefined) this.configuredRate = options.sampleRate;
  }

  private sampleRateOf(manifest: SpoolSourceManifest | null): number {
    if (this.configuredRate !== undefined) return this.configuredRate;
    if (manifest && Number.isFinite(manifest.sampleRate) && manifest.sampleRate > 0) return manifest.sampleRate;
    return SPOOL_SAMPLE_RATE;
  }

  async available(): Promise<AudioSource[]> {
    const manifest = readSpoolManifest(this.dir);
    return manifest ? [...manifest.sources] : [];
  }

  async start(sourceId: string, onChunk: (chunk: AudioChunk) => void): Promise<() => void> {
    const manifest = readSpoolManifest(this.dir);
    const manifestSource = manifest?.sources.find((s) => s.id === sourceId);
    if (!manifestSource) {
      throw new Error(`spool has no source "${sourceId}" — is the Mac app listening? (no ${SPOOL_MANIFEST_FILE} in ${this.dir})`);
    }
    const sampleRate = this.sampleRateOf(manifest);
    const sourceDir = join(this.dir, sourceId);
    mkdirSync(sourceDir, { recursive: true });

    let stopped = false;
    let scanning = false;
    let timer: ReturnType<typeof setInterval> | null = null;
    let lastEndMs: number | null = null;
    /** wall-clock ms when the last real chunk was consumed (the idle-gap clock) */
    let lastChunkSeenAtMs: number | null = null;
    /** true once the current chunkless gap has been bridged with silence */
    let idleBridged = false;

    const poll = () => {
      if (stopped || scanning) return;
      scanning = true;
      try {
        if (!existsSync(sourceDir)) return;
        // Order by the chunk's own `at` instant, never by `seq` alone: the Mac
        // app's writer restarts its sequence at 1 on every launch, so a seq-
        // ordered reader goes DEAF after the app restarts (the listener would
        // skip every new chunk after an app relaunch, so nothing showed live).
        // Tie-break on seq, then name.
        const chunks = readdirSync(sourceDir)
          .filter((name) => name.endsWith(".pcm"))
          .map((name) => ({ name, parsed: parseChunkFilename(name) }))
          .filter((c): c is { name: string; parsed: { seq: number; atMs: number } } => c.parsed !== null)
          .sort((a, b) => a.parsed.atMs - b.parsed.atMs || a.parsed.seq - b.parsed.seq || a.name.localeCompare(b.name));
        for (const { name, parsed } of chunks) {
          if (stopped) break;
          const file = join(sourceDir, name);
          // stale: a chunk that ends before what we have already consumed (left
          // behind by an earlier writer run whose seq restarted, or a replay)
          // — drop it instead of gluing old audio onto the live stream.
          if (lastEndMs !== null && parsed.atMs < lastEndMs) {
            try {
              unlinkSync(file);
            } catch {
              /* already gone */
            }
            continue;
          }
          let bytes: Buffer;
          try {
            bytes = readFileSync(file);
          } catch {
            continue; // a writer may be mid-rename; the next poll sees it
          }
          const pcm = pcmFromBytes(bytes);
          try {
            unlinkSync(file);
          } catch {
            /* another reader raced us — keep the bytes we already have */
          }
          if (pcm.length === 0) continue;
          // a gap in the wall clock (mute / sleep): bridge it with silence so an open
          // utterance closes at the RMS gate rather than gluing onto later speech.
          if (lastEndMs !== null && parsed.atMs - lastEndMs > this.gapMs) {
            const gap = Math.min(parsed.atMs - lastEndMs, this.maxGapMs);
            const silence = new Int16Array(Math.round((gap / 1000) * sampleRate));
            if (silence.length > 0) {
              onChunk({ sourceId, pcm: silence, sampleRate, at: new Date(lastEndMs).toISOString() });
            }
          }
          onChunk({ sourceId, pcm, sampleRate, at: new Date(parsed.atMs).toISOString() });
          lastEndMs = parsed.atMs + (pcm.length * 1000) / sampleRate;
          lastChunkSeenAtMs = Date.now();
          idleBridged = false;
        }
        // an IDLE source: the wall clock runs on even when no chunk arrives (the
        // Mac app muted, the capture stopped, the writer quit). A gap is silence
        // whether or not a later chunk ever comes — bridge it ONCE when it
        // elapses, so an open utterance closes and its LIVE interim caption is
        // replaced by the final instead of staying LIVE forever (the LIVE
        // caption would linger long after the wearer finished speaking — the
        // previous bridge only fired when the NEXT chunk arrived, so a mute left
        // the open utterance and its interim stranded in live.json).
        if (
          lastEndMs !== null &&
          lastChunkSeenAtMs !== null &&
          !idleBridged &&
          Date.now() - lastChunkSeenAtMs > this.gapMs
        ) {
          idleBridged = true;
          const idleMs = Date.now() - lastChunkSeenAtMs;
          const bridgeMs = Math.min(Math.max(idleMs, this.gapMs), this.maxGapMs);
          const silence = new Int16Array(Math.round((bridgeMs / 1000) * sampleRate));
          if (silence.length > 0) {
            onChunk({ sourceId, pcm: silence, sampleRate, at: new Date(lastEndMs).toISOString() });
            lastEndMs += (silence.length * 1000) / sampleRate;
          }
        }
      } finally {
        scanning = false;
      }
    };

    poll();
    timer = setInterval(poll, this.pollMs);

    return () => {
      stopped = true;
      if (timer) clearInterval(timer);
      timer = null;
    };
  }
}
