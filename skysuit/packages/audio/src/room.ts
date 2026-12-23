import type {
  AsrEngine,
  AsrResult,
  AudioCapture,
  AudioChunk,
  AudioSource,
  AudioSourceKind,
  Diarizer,
  SpeakerSegment,
  TranscriptEntry,
} from "@skysuit/contracts";
import type { Addresser } from "./address.js";
import { utteranceLanguage } from "./language.js";
import type { LiveTranscript } from "./live.js";
import { levelFromRms, type LiveLevel } from "./level.js";
import type { TranscriptStore } from "./transcript.js";
import type { VoiceIdResult, VoiceprintMatcher } from "./voiceprint.js";
import { mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { encodeWav, resamplePcm16, rms } from "./wav.js";

/**
 * HEAR THE ROOM — the listener that closes the audio loop:
 *
 *   AudioCapture (mic / system / media chunks)
 *     → per-source utterance buffer (frame RMS silence gate)
 *     → ASR (local whisper) on each closed utterance
 *     → a dated TranscriptEntry appended to the day's JSONL (TranscriptStore)
 *     → the live feed (LiveTranscript: <data>/transcript/live.json) — what the
 *       suit's bubble reads, with the Addresser's mark ("will act on this")
 *     → onEntry() — the host hook.
 *
 * Multiparty: every source keeps its own utterance buffer, so mic and
 * system audio never bleed into one entry; an optional Diarizer names the
 * speaker(s) over the utterance's own window.
 */

export interface RoomConfig {
  /** which source kinds to listen to (config.audio.inputs) */
  inputs: AudioSourceKind[];
  /** ASR sample rate — 16 kHz is what whisper takes */
  sampleRate: number;
  /** trailing silence that closes an utterance */
  silenceMs: number;
  /** discard an utterance whose voiced time is shorter than this */
  minSpeechMs: number;
  /** force-close an utterance that runs this long */
  maxUtteranceMs: number;
  /**
   * how often an utterance still in progress is re-transcribed into a live
   * interim caption (ms; 0 = no live partials, entry only when it closes —
   * the default; `yarn listen` turns it on at 600 ms)
   */
  partialEveryMs: number;
  /** new audio (ms) an open utterance must add before another interim is attempted */
  partialMinNewMs: number;
  /** frame length the voice/silence gate grades */
  frameMs: number;
  /** RMS threshold on Int16 samples (0..32767) — below is silence */
  speechRms: number;
  /**
   * When > 0, the gate's speech threshold becomes
   * `max(speechRms, noiseFloorRatio × noiseFloorRms)`, where `noiseFloorRms` is
   * the 5th percentile of the frame RMS over the last `noiseFloorWindowMs` of
   * audio for that source. That keeps a mic whose ambient floor sits above
   * `speechRms` from reading as permanent speech (the 15 s cap closing every
   * utterance). 0 = the fixed
   * `speechRms` gate; the window must fill once before the estimate takes
   * effect (so the first window behaves like the fixed gate).
   */
  noiseFloorRatio: number;
  /** how much audio the noise-floor estimate looks back over (ms) */
  noiseFloorWindowMs: number;
  /** spoken language passed to the ASR, if set */
  language?: string;
}

/** The low quantile of recent frame RMS that stands for the room's floor. */
export const NOISE_FLOOR_PERCENTILE = 0.05;

/** The estimate needs at least this much audio before it can raise the gate (ms). */
export const NOISE_FLOOR_MIN_MS = 1000;

/** Sorted-copy quantile of a numeric sample (0 when empty). */
export function quantile(values: readonly number[], q: number): number {
  if (values.length === 0) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const idx = Math.max(0, Math.min(sorted.length - 1, Math.floor(q * (sorted.length - 1))));
  return sorted[idx] ?? 0;
}

export const ROOM_DEFAULTS: RoomConfig = {
  inputs: ["microphone", "system", "media"],
  sampleRate: 16_000,
  silenceMs: 700,
  minSpeechMs: 250,
  maxUtteranceMs: 15_000,
  partialEveryMs: 0,
  partialMinNewMs: 400,
  frameMs: 30,
  speechRms: 220,
  noiseFloorRatio: 0,
  noiseFloorWindowMs: 15_000,
};

/** Why an utterance closed. */
export type CloseReason = "silence" | "cap" | "stop";

/**
 * One closed utterance's audio diagnostic: the numbers the gate saw.
 *
 * The gate's threshold is only as good as the room's measured floor, so every
 * close reports it — the floor estimate, the threshold applied, and the
 * utterance's frame-RMS distribution. It is a READING (no verdict, nothing
 * depends on it): written beside the audio dir, so a later run can set the
 * ratio/threshold from numbers instead of a guess.
 */
export interface UtteranceDiagnostic {
  at: string;
  sourceId: string;
  sourceKind: AudioSourceKind;
  startedAt: string;
  endedAt: string;
  durationMs: number;
  /** frame-voiced time under the gate the utterance ran with */
  voicedMs: number;
  closeReason: CloseReason;
  /** frames the gate graded in this utterance */
  frames: number;
  /** the gate's speech threshold at close */
  thresholdRms: number;
  /** the noise-floor estimate at close (5th percentile of the recent window) */
  floorRms: number;
  /** frame RMS over this utterance */
  p10Rms: number;
  p50Rms: number;
  p90Rms: number;
  maxRms: number;
  /** whether the utterance cleared minSpeechMs and went to the ASR */
  transcribed: boolean;
}

export interface RoomListenerOptions {
  capture: AudioCapture;
  asr: AsrEngine;
  store: TranscriptStore;
  diarizer?: Diarizer;
  /**
   * the enrolled voiceprint, when one exists: a microphone utterance is
   * graded wearer / not the wearer against it (`speaker` + `voiceprint` on the entry),
   * a non-match is never marked will-act, and a match is folded back into
   * the print (VoiceprintIdentifier.learn) so it follows a changed voice.
   */
  voiceprint?: VoiceprintMatcher;
  /**
   * when set, a voiceprint NON-match's microphone audio is saved here
   * (`<startedAt>.wav` + `<startedAt>.json` with its text + score) so a new
   * speaker can be enrolled from what they actually said
   * (`yarn voiceprint enroll --name <name> <wav>`); keeps the newest 200.
   */
  unmatchedAudioDir?: string;
  config?: Partial<RoomConfig>;
  /** the clock, injected (default: real time) */
  clock?: () => Date;
  /** decides whether the agent will act on an utterance (the mark the bubble highlights) */
  addresser?: Addresser;
  /**
   * optional classifier over each closed utterance, before the addresser runs
   * (e.g. `echoClassifier` flags the suit's own spoken audio heard back
   * through the mic: `echo: true`). An echo is never addressed.
   */
  classify?: (entry: TranscriptEntry) => TranscriptEntry;
  /** the live feed the suit's bubble reads — push each entry (with its mark) as it lands */
  live?: LiveTranscript;
  /** the live audio-level feed the skin paints from — published per metered frame (throttled by the feed) */
  level?: LiveLevel;
  /** each closed utterance's audio diagnostic (the floor, the threshold, the frame levels) */
  onUtteranceDiagnostic?: (diagnostic: UtteranceDiagnostic) => void;
  /** each new dated entry, as it lands in the store — the host hook */
  onEntry?: (entry: TranscriptEntry) => void;
  /** each live interim caption while an utterance is still open (live feed only) */
  onInterim?: (entry: TranscriptEntry) => void;
  onError?: (error: unknown, context: { sourceId?: string; stage: string }) => void;
}

interface SourceState {
  source: AudioSource;
  data: Int16Array;
  length: number;
  startMs: number | null;
  analyzed: number;
  voicedMs: number;
  lastVoicedEndMs: number;
  segments: SpeakerSegment[];
  pendingDiar: Promise<void>;
  /** increments every time the buffer resets — a late interim cannot land in the next utterance */
  uttId: number;
  /** elapsed ms of the utterance at the last interim attempt */
  lastPartialEndMs: number;
  /** elapsed ms of the utterance at the last interim attempt (same clock, kept for the min-new floor) */
  lastPartialLength: number;
  /** voiced time (ms) at the last interim attempt — no new speech, no new partial */
  lastPartialVoicedMs: number;
  partialInFlight: boolean;
  /** frame RMS over the last `noiseFloorWindowMs` of audio — persists across utterances */
  recentLevels: number[];
  /** frame RMS over the current utterance — cleared on reset */
  uttLevels: number[];
  /** the speech threshold the gate last applied for this source */
  thresholdRms: number;
}

function freshState(source: AudioSource): SourceState {
  return {
    source,
    data: new Int16Array(0),
    length: 0,
    startMs: null,
    analyzed: 0,
    voicedMs: 0,
    lastVoicedEndMs: 0,
    segments: [],
    pendingDiar: Promise.resolve(),
    uttId: 0,
    lastPartialEndMs: 0,
    lastPartialLength: 0,
    lastPartialVoicedMs: 0,
    partialInFlight: false,
    recentLevels: [],
    uttLevels: [],
    thresholdRms: 0,
  };
}

function resetState(state: SourceState): void {
  state.data = new Int16Array(0);
  state.length = 0;
  state.startMs = null;
  state.analyzed = 0;
  state.voicedMs = 0;
  state.lastVoicedEndMs = 0;
  state.segments = [];
  state.pendingDiar = Promise.resolve();
  state.uttId += 1;
  state.lastPartialEndMs = 0;
  state.lastPartialLength = 0;
  state.lastPartialVoicedMs = 0;
  state.partialInFlight = false;
  state.uttLevels = [];
  state.thresholdRms = 0;
}

function appendSamples(state: SourceState, part: Int16Array): void {
  if (part.length === 0) return;
  const needed = state.length + part.length;
  if (needed > state.data.length) {
    let capacity = Math.max(4800, state.data.length || 4800);
    while (capacity < needed) capacity *= 2;
    const next = new Int16Array(capacity);
    next.set(state.data.subarray(0, state.length));
    state.data = next;
  }
  state.data.set(part, state.length);
  state.length = needed;
}

function pickSpeakers(
  segments: SpeakerSegment[],
  startedAt: string,
  endedAt: string,
): { speaker?: string; speakers: string[] } {
  const from = Date.parse(startedAt);
  const to = Date.parse(endedAt);
  const overlap = new Map<string, number>();
  for (const segment of segments) {
    const s = Date.parse(segment.startedAt);
    const e = Date.parse(segment.endedAt);
    if (!Number.isFinite(s) || !Number.isFinite(e) || !segment.speaker) continue;
    const lo = Math.max(from, s);
    const hi = Math.min(to, e);
    if (hi > lo) overlap.set(segment.speaker, (overlap.get(segment.speaker) ?? 0) + (hi - lo));
  }
  const speakers = [...overlap.entries()].sort((a, b) => b[1] - a[1]).map(([name]) => name);
  const result: { speaker?: string; speakers: string[] } = { speakers };
  const top = speakers[0];
  if (top) result.speaker = top;
  return result;
}

export class RoomListener {
  private readonly capture: AudioCapture;
  private readonly asr: AsrEngine;
  private readonly store: TranscriptStore;
  private readonly diarizer?: Diarizer;
  private readonly voiceprint?: VoiceprintMatcher;
  private readonly unmatchedAudioDir?: string;
  private readonly config: RoomConfig;
  private readonly clock: () => Date;
  private readonly addresser?: Addresser;
  private readonly classify?: (entry: TranscriptEntry) => TranscriptEntry;
  private readonly live?: LiveTranscript;
  private readonly level?: LiveLevel;
  private readonly onEntry?: (entry: TranscriptEntry) => void;
  private readonly onInterim?: (entry: TranscriptEntry) => void;
  private readonly onError?: (error: unknown, context: { sourceId?: string; stage: string }) => void;
  private readonly onUtteranceDiagnostic?: (diagnostic: UtteranceDiagnostic) => void;

  private readonly states = new Map<string, SourceState>();
  private readonly stops = new Map<string, () => void>();
  private listened: AudioSource[] = [];
  private running = false;
  private queue: Promise<void> = Promise.resolve();
  /** closed utterances whose final transcription is queued or running (a partial behind one is stale) */
  private pendingFinals = 0;

  constructor(options: RoomListenerOptions) {
    this.capture = options.capture;
    this.asr = options.asr;
    this.store = options.store;
    if (options.diarizer) this.diarizer = options.diarizer;
    if (options.voiceprint) this.voiceprint = options.voiceprint;
    if (options.unmatchedAudioDir) this.unmatchedAudioDir = options.unmatchedAudioDir;
    this.config = { ...ROOM_DEFAULTS, ...(options.config ?? {}) };
    this.clock = options.clock ?? (() => new Date());
    if (options.addresser) this.addresser = options.addresser;
    if (options.classify) this.classify = options.classify;
    if (options.live) this.live = options.live;
    if (options.level) this.level = options.level;
    if (options.onEntry) this.onEntry = options.onEntry;
    if (options.onInterim) this.onInterim = options.onInterim;
    if (options.onError) this.onError = options.onError;
    if (options.onUtteranceDiagnostic) this.onUtteranceDiagnostic = options.onUtteranceDiagnostic;
  }

  get listening(): boolean {
    return this.running;
  }

  /** The sources started by `start()` (empty before start / after stop). */
  get sources(): AudioSource[] {
    return [...this.listened];
  }

  /** Resolves when every queued transcription has settled. */
  idle(): Promise<void> {
    return this.queue;
  }

  /**
   * Ask the capture backend for its sources, keep the configured kinds, and
   * start listening to each. Returns the sources actually started.
   */
  async start(): Promise<AudioSource[]> {
    if (this.running) throw new Error("RoomListener is already listening");
    const available = await this.capture.available();
    const wanted = available.filter((source) => this.config.inputs.includes(source.kind));
    this.running = true;
    try {
      for (const source of wanted) {
        this.states.set(source.id, freshState(source));
        const stop = await this.capture.start(source.id, (chunk) => this.handleChunk(source, chunk));
        this.stops.set(source.id, stop);
        this.listened.push(source);
      }
    } catch (error) {
      await this.stop();
      throw error;
    }
    return wanted;
  }

  /** Stop every capture, flush the open utterances, wait for the queue. */
  async stop(): Promise<void> {
    if (!this.running) return;
    this.running = false;
    for (const stop of this.stops.values()) {
      try {
        stop();
      } catch (error) {
        this.onError?.(error, { stage: "capture-stop" });
      }
    }
    this.stops.clear();
    for (const state of this.states.values()) {
      if (state.startMs !== null && state.length > 0) {
        this.close(state, state.lastVoicedEndMs > 0 ? state.lastVoicedEndMs : state.startMs, "stop");
      }
    }
    this.states.clear();
    this.listened = [];
    await this.queue;
  }

  private handleChunk(source: AudioSource, chunk: AudioChunk): void {
    const state = this.states.get(source.id);
    if (!state) return;
    const pcm = chunk.sampleRate === this.config.sampleRate
      ? chunk.pcm
      : resamplePcm16(chunk.pcm, chunk.sampleRate, this.config.sampleRate);
    if (state.startMs === null && pcm.length > 0) {
      const at = Date.parse(chunk.at);
      state.startMs = Number.isFinite(at) ? at : this.clock().getTime();
      state.lastVoicedEndMs = state.startMs;
    }
    appendSamples(state, pcm);

    const diarizer = this.diarizer;
    if (diarizer) {
      // Bind the promise to THIS utterance's segment bucket: resetState() swaps
      // state.segments on close, so a late feed must not land in the next one.
      const bucket = state.segments;
      state.pendingDiar = state.pendingDiar.then(async () => {
        try {
          const segments = await diarizer.feed(chunk);
          if (Array.isArray(segments)) bucket.push(...segments);
        } catch (error) {
          this.onError?.(error, { sourceId: source.id, stage: "diarizer" });
        }
      });
    }

    this.scanFrames(state);
    this.maybeClose(state);
    this.maybePartial(state);
  }

  /**
   * The RMS a frame must reach to count as voiced: `speechRms`, or — when
   * `noiseFloorRatio > 0` and the recent-level window has filled —
   * `max(speechRms, noiseFloorRatio × the window's 5th percentile)`.
   * Runs once per source across utterances, so the window survives a close.
   */
  private speechThreshold(state: SourceState): number {
    const ratio = this.config.noiseFloorRatio;
    if (!(ratio > 0)) return this.config.speechRms;
    const frameMs = (Math.max(1, Math.round((this.config.frameMs / 1000) * this.config.sampleRate)) * 1000) / this.config.sampleRate;
    const needed = Math.min(
      Math.max(1, Math.ceil(this.config.noiseFloorWindowMs / frameMs)),
      Math.max(1, Math.ceil(NOISE_FLOOR_MIN_MS / frameMs)),
    );
    if (state.recentLevels.length < needed) return this.config.speechRms; // warm-up: the fixed gate
    return Math.max(this.config.speechRms, quantile(state.recentLevels, NOISE_FLOOR_PERCENTILE) * ratio);
  }

  private scanFrames(state: SourceState): void {
    const rate = this.config.sampleRate;
    const frameLen = Math.max(1, Math.round((this.config.frameMs / 1000) * rate));
    const frameMs = (frameLen * 1000) / rate;
    const windowFrames = Math.max(1, Math.ceil(this.config.noiseFloorWindowMs / frameMs));
    while (state.length - state.analyzed >= frameLen) {
      const level = rms(state.data, state.analyzed, state.analyzed + frameLen);
      // the skin's audio level: the same frame RMS, on the 0…1 scale the app paints
      this.level?.push(levelFromRms(level), state.source.id);
      // the noise-floor window: every frame, whether or not the ratio is on —
      // the diagnostic reads it either way (a reading, not a verdict)
      state.recentLevels.push(level);
      if (state.recentLevels.length > windowFrames) state.recentLevels.shift();
      state.uttLevels.push(level);
      const threshold = this.speechThreshold(state);
      state.thresholdRms = threshold;
      const frameEndMs = (state.startMs ?? 0) + ((state.analyzed + frameLen) * 1000) / rate;
      if (level >= threshold) {
        state.voicedMs += frameMs;
        state.lastVoicedEndMs = frameEndMs;
      }
      state.analyzed += frameLen;
    }
  }

  private maybeClose(state: SourceState): void {
    if (state.startMs === null || state.length === 0) return;
    const rate = this.config.sampleRate;
    const endMs = state.startMs + (state.length * 1000) / rate;
    const tailMs = endMs - state.lastVoicedEndMs;
    const durationMs = endMs - state.startMs;

    if (state.voicedMs === 0 && tailMs >= this.config.silenceMs) {
      resetState(state);
      return;
    }
    if (tailMs >= this.config.silenceMs) {
      this.close(state, state.voicedMs > 0 ? state.lastVoicedEndMs : endMs, "silence");
    } else if (durationMs >= this.config.maxUtteranceMs) {
      this.close(state, state.voicedMs > 0 ? state.lastVoicedEndMs : endMs, "cap");
    }
  }

  /**
   * LIVE PARTIAL CAPTION — while an utterance is still open, re-transcribe
   * what has been said so far and upsert an `interim` entry into the live
   * feed, so the bubble shows the words being written out as soon as the
   * speaker says them. The final entry replaces it on close; the dated
   * store never sees an interim.
   */
  /** Stamp the voiceprint's verdict on an entry (speaker label + the score). */
  private withVoiceprint(entry: TranscriptEntry, id: VoiceIdResult | null): TranscriptEntry {
    if (!id) return entry;
    return {
      ...entry,
      speaker: id.speaker,
      voiceprint: { score: id.score, match: id.match },
    };
  }

  /**
   * SAVE AN UNRECOGNISED VOICE'S AUDIO (so another person's utterances can be
   * labelled as theirs from then on) — the listener
   * holds a non-matching utterance's PCM only until the ASR returns; writing it
   * to `<data>/voiceprint/inbox/` is what lets a later `yarn voiceprint enroll
   * --name <name> <wav>` turn that voice into an enrolled speaker. Best effort: a
   * failed write never takes the listener down. Keeps the newest 200.
   */
  private saveUnmatchedAudio(samples: Int16Array, startedAt: string, entry: TranscriptEntry, score: number): void {
    const dir = this.unmatchedAudioDir;
    if (!dir) return;
    try {
      mkdirSync(dir, { recursive: true });
      const stem = startedAt.replace(/[:.]/g, "-");
      const wav = join(dir, `${stem}.wav`);
      writeFileSync(wav, encodeWav(samples, this.config.sampleRate));
      writeFileSync(
        join(dir, `${stem}.json`),
        `${JSON.stringify({ at: entry.at, startedAt, endedAt: entry.endedAt, text: entry.text, score }, null, 2)}\n`,
        "utf8",
      );
      const wavs = readdirSync(dir).filter((f) => f.endsWith(".wav")).sort();
      for (const old of wavs.slice(0, Math.max(0, wavs.length - 200))) {
        const ostem = old.replace(/\.wav$/, "");
        try {
          rmSync(join(dir, old), { force: true });
          rmSync(join(dir, `${ostem}.json`), { force: true });
        } catch {
          // ignore a prune failure
        }
      }
    } catch {
      // a failed save must never take the listener down
    }
  }

  private maybePartial(state: SourceState): void {
    if (!this.live || !this.running || this.config.partialEveryMs <= 0) return;
    if (state.startMs === null || state.length === 0) return;
    if (state.partialInFlight) return;
    // a FINAL is queued or transcribing: a partial asked for now would run after
    // it and caption an utterance that has already closed; the final carries the words
    if (this.pendingFinals > 0) return;
    if (state.voicedMs < this.config.minSpeechMs) return;
    // no new speech since the last interim → nothing to re-transcribe (skip the
    // pause before the gate closes the utterance)
    if (state.voicedMs <= state.lastPartialVoicedMs) return;
    const rate = this.config.sampleRate;
    const elapsedMs = (state.length * 1000) / rate; // ms of audio in this utterance so far
    const tailMs = state.startMs + elapsedMs - state.lastVoicedEndMs;
    if (tailMs > this.config.silenceMs / 2) return; // the speaker has paused — let the gate close and the final transcribe
    const spacing = Math.max(this.config.partialEveryMs, this.config.partialMinNewMs);
    if (elapsedMs - state.lastPartialEndMs < spacing) return;

    state.lastPartialEndMs = elapsedMs;
    state.lastPartialLength = elapsedMs;
    state.lastPartialVoicedMs = state.voicedMs;
    state.partialInFlight = true;
    const uttId = state.uttId;
    const source = state.source;
    const startedAt = new Date(state.startMs).toISOString();
    const samples = state.data.slice(0, state.length);
    const language = this.config.language;

    void this.asr
      .transcribe(encodeWav(samples, rate), { ...(language ? { language } : {}), interim: true })
      .then((result) => {
        // the utterance may have closed (or been reset) while the ASR ran — drop a late interim
        if (!this.running || state.uttId !== uttId || state.startMs === null) return;
        const text = String(result?.text ?? "").replace(/\s+/g, " ").trim();
        if (!text) return;
        const at = this.clock().toISOString();
        const { speaker, speakers } = pickSpeakers(state.segments, startedAt, at);
        // THE LANGUAGE HEARD: the
        // ASR's answer when it has one, else the text's own script
        const heardLanguage = utteranceLanguage(text, result?.language);
        const entry: TranscriptEntry = {
          at: startedAt,
          sourceId: source.id,
          sourceKind: source.kind,
          startedAt,
          endedAt: at,
          ...(speaker ? { speaker } : {}),
          ...(speakers.length ? { speakers } : {}),
          ...(heardLanguage ? { language: heardLanguage } : {}),
          text,
          interim: true,
        };
        // classify the live caption too: an echo of our own voice must not
        // show as the wearer's mic input while it is still being spoken
        const base = this.classify ? this.classify(entry) : entry;
        // the voiceprint grades the live caption as well (no learning on a partial)
        const classified =
          this.voiceprint && source.kind === "microphone" && base.echo !== true && !base.event
            ? this.withVoiceprint(base, this.voiceprint.identify(samples, rate))
            : base;
        try {
          this.live?.put(`${startedAt}|${source.id}`, classified);
        } catch (error) {
          this.onError?.(error, { sourceId: source.id, stage: "live" });
          return;
        }
        this.onInterim?.(classified);
      })
      .catch((error) => {
        this.onError?.(error, { sourceId: source.id, stage: "asr-partial" });
      })
      .finally(() => {
        if (state.uttId === uttId) state.partialInFlight = false;
      });
  }

  private close(state: SourceState, endedAtMs: number, closeReason: CloseReason): void {
    const source = state.source;
    const startMs = state.startMs ?? endedAtMs;
    const voicedMs = state.voicedMs;
    const samples = state.data.slice(0, state.length);
    const segments = state.segments;
    const pendingDiar = state.pendingDiar;
    const startedAt = new Date(startMs).toISOString();
    const endedAt = new Date(Math.max(endedAtMs, startMs)).toISOString();
    const diagnostic: UtteranceDiagnostic = {
      at: this.clock().toISOString(),
      sourceId: source.id,
      sourceKind: source.kind,
      startedAt,
      endedAt,
      durationMs: Math.max(0, endedAtMs - startMs),
      voicedMs,
      closeReason,
      frames: state.uttLevels.length,
      thresholdRms: state.thresholdRms,
      floorRms: quantile(state.recentLevels, NOISE_FLOOR_PERCENTILE),
      p10Rms: quantile(state.uttLevels, 0.1),
      p50Rms: quantile(state.uttLevels, 0.5),
      p90Rms: quantile(state.uttLevels, 0.9),
      maxRms: state.uttLevels.reduce((max, level) => Math.max(max, level), 0),
      transcribed: voicedMs >= this.config.minSpeechMs,
    };
    resetState(state);
    try {
      this.onUtteranceDiagnostic?.(diagnostic);
    } catch {
      // a diagnostic hook must never take the listener down
    }
    if (voicedMs < this.config.minSpeechMs) return;

    const language = this.config.language;

    this.pendingFinals += 1;
    this.queue = this.queue.then(async () => {
      try {
        await pendingDiar;
        let result: AsrResult;
        try {
          result = await this.asr.transcribe(
            encodeWav(samples, this.config.sampleRate),
            language ? { language } : undefined,
          );
        } catch (error) {
          this.onError?.(error, { sourceId: source.id, stage: "asr" });
          return;
        }
        const text = String(result?.text ?? "").replace(/\s+/g, " ").trim();
        if (!text) return;

        const { speaker, speakers } = pickSpeakers(segments, startedAt, endedAt);
        const at = this.clock().toISOString();
        // THE LANGUAGE HEARD: the ASR's
        // answer when it has one, else the text's own script
        const heardLanguage = utteranceLanguage(text, result?.language);
        const draft: TranscriptEntry = {
          at,
          sourceId: source.id,
          sourceKind: source.kind,
          startedAt,
          endedAt,
          ...(speaker ? { speaker } : {}),
          ...(speakers.length ? { speakers } : {}),
          ...(heardLanguage ? { language: heardLanguage } : {}),
          text,
        };
        // classify FIRST (an echo of our own spoken audio is not the wearer's
        // words — it is never addressed and never marked will-act; nor is a
        // non-speech event like a cough: something that happened, not words)
        const base = this.classify ? this.classify(draft) : draft;
        // the voiceprint: is this the enrolled wearer's voice or someone else's?
        // A non-match (a `speaker` label other than the wearer) is never addressed
        // and never marked will-act (so another voice — e.g. a video playing in
        // the room — is not instantly acted upon); a match
        // is folded back into the print so the model follows a changed voice.
        const voiceId =
          this.voiceprint && source.kind === "microphone" && base.echo !== true && !base.event
            ? this.voiceprint.identify(samples, this.config.sampleRate)
            : null;
        const classified = voiceId ? this.withVoiceprint(base, voiceId) : base;
        if (voiceId?.match) this.voiceprint?.learn?.(samples, this.config.sampleRate);
        else if (voiceId && !voiceId.match) this.saveUnmatchedAudio(samples, startedAt, classified, voiceId.score);
        const decision = classified.echo === true || Boolean(classified.event) || classified.voiceprint?.match === false
          ? undefined
          : this.addresser?.({
              at,
              sourceId: source.id,
              sourceKind: source.kind,
              startedAt,
              endedAt,
              ...(classified.speaker ? { speaker: classified.speaker } : {}),
              ...(classified.speakers ? { speakers: classified.speakers } : {}),
              text: classified.text,
            });
        const entry: TranscriptEntry = {
          ...classified,
          ...(decision
            ? { mark: { act: decision.act, by: decision.by, ...(decision.reason ? { reason: decision.reason } : {}), at } }
            : {}),
        };
        try {
          this.store.append(entry);
        } catch (error) {
          this.onError?.(error, { sourceId: source.id, stage: "store" });
          return;
        }
        try {
          // the same key the open utterance's interim row was written under, so
          // the final replaces the partial in the ring instead of adding a row
          this.live?.put(`${startedAt}|${source.id}`, entry);
        } catch (error) {
          this.onError?.(error, { sourceId: source.id, stage: "live" });
        }
        this.onEntry?.(entry);
      } finally {
        this.pendingFinals -= 1;
      }
    });
  }
}
