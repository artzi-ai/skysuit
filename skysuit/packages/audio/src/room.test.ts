import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type {
  AsrEngine,
  AsrResult,
  AudioCapture,
  AudioChunk,
  AudioSource,
  Diarizer,
  SpeakerSegment,
} from "@skysuit/contracts";
import { RoomListener, type UtteranceDiagnostic } from "./room.js";
import type { Addresser } from "./address.js";
import type { VoiceprintMatcher } from "./voiceprint.js";
import { TranscriptStore, localDay } from "./transcript.js";
import { silencePcm, tonePcm } from "./wav.js";

const RATE = 48_000;
const T0 = Date.parse("2026-12-15T10:00:00.000Z");
const NOW = new Date("2026-12-15T10:05:00.000Z");

class FakeCapture implements AudioCapture {
  started: string[] = [];
  private handlers = new Map<string, (chunk: AudioChunk) => void>();
  constructor(private readonly sources: AudioSource[]) {}
  async available(): Promise<AudioSource[]> {
    return this.sources;
  }
  async start(sourceId: string, onChunk: (chunk: AudioChunk) => void): Promise<() => void> {
    this.started.push(sourceId);
    this.handlers.set(sourceId, onChunk);
    return () => {
      this.handlers.delete(sourceId);
    };
  }
  emit(sourceId: string, chunk: AudioChunk): void {
    this.handlers.get(sourceId)?.(chunk);
  }
}

class FakeAsr implements AsrEngine {
  readonly id = "fake";
  calls: Uint8Array[] = [];
  failNext = false;
  constructor(private readonly text: string | ((wav: Uint8Array) => string) = "hello room") {}
  async transcribe(wav: Uint8Array): Promise<AsrResult> {
    this.calls.push(wav);
    if (this.failNext) {
      this.failNext = false;
      throw new Error("asr exploded");
    }
    return { text: typeof this.text === "function" ? this.text(wav) : this.text };
  }
}

function wavInfo(wav: Uint8Array): { riff: string; sampleRate: number; channels: number; bits: number; dataBytes: number; durationMs: number } {
  const view = new DataView(wav.buffer, wav.byteOffset, wav.byteLength);
  const riff = String.fromCharCode(wav[0]!, wav[1]!, wav[2]!, wav[3]!);
  const sampleRate = view.getUint32(24, true);
  const channels = view.getUint16(22, true);
  const bits = view.getUint16(34, true);
  const dataBytes = view.getUint32(40, true);
  return { riff, sampleRate, channels, bits, dataBytes, durationMs: (dataBytes / (sampleRate * channels * (bits / 8))) * 1000 };
}

function feed(capture: FakeCapture, sourceId: string, pcm: Int16Array, startMs: number, stepMs = 100): void {
  const per = Math.round((stepMs / 1000) * RATE);
  for (let i = 0; i < pcm.length; i += per) {
    const part = pcm.subarray(i, Math.min(i + per, pcm.length));
    const at = new Date(startMs + Math.round((i / RATE) * 1000)).toISOString();
    capture.emit(sourceId, { sourceId, pcm: part, sampleRate: RATE, at });
  }
}

const MIC: AudioSource = { id: "mic", kind: "microphone", label: "Mac microphone" };
const SYS: AudioSource = { id: "sys", kind: "system", label: "Computer audio" };

function rig(options: {
  sources?: AudioSource[];
  text?: string;
  config?: ConstructorParameters<typeof RoomListener>[0]["config"];
  diarizer?: Diarizer;
  voiceprint?: VoiceprintMatcher;
  unmatchedAudioDir?: string;
  addresser?: Addresser;
  onUtteranceDiagnostic?: (diagnostic: UtteranceDiagnostic) => void;
} = {}) {
  const dir = mkdtempSync(join(tmpdir(), "room-listener-"));
  const capture = new FakeCapture(options.sources ?? [MIC]);
  const asr = new FakeAsr(options.text);
  const store = new TranscriptStore({ dir });
  const listener = new RoomListener({
    capture,
    asr,
    store,
    config: options.config,
    ...(options.diarizer ? { diarizer: options.diarizer } : {}),
    ...(options.voiceprint ? { voiceprint: options.voiceprint } : {}),
    ...(options.unmatchedAudioDir ? { unmatchedAudioDir: options.unmatchedAudioDir } : {}),
    ...(options.addresser ? { addresser: options.addresser } : {}),
    ...(options.onUtteranceDiagnostic ? { onUtteranceDiagnostic: options.onUtteranceDiagnostic } : {}),
    clock: () => NOW,
  });
  return { dir, capture, asr, store, listener, cleanup: () => rmSync(dir, { recursive: true, force: true }) };
}

/**
 * Deterministic white noise whose RMS AFTER the 48 k → 16 k block-average
 * resample is `targetRms` (the averaging divides an independent noise's RMS
 * by √3, hence the ×√3 amplitude).
 */
function noisePcm(ms: number, sampleRate: number, targetRms: number): Int16Array {
  const n = Math.round((ms / 1000) * sampleRate);
  const out = new Int16Array(n);
  const amp = targetRms * Math.sqrt(3) * Math.sqrt(3); // pre-resample RMS = target × √3
  let seed = 123456789;
  for (let i = 0; i < n; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    const u = (seed / 0x7fffffff) * 2 - 1; // uniform −1..1 (RMS 1/√3)
    out[i] = Math.round(u * amp);
  }
  return out;
}

test("an ambient floor above speechRms closes on silence once the window fills — the adaptive noise-floor gate", async () => {
  // red-before: the FIXED gate (noiseFloorRatio 0) treats the ~400 RMS ambient
  // floor as speech (speechRms 220) — every frame voiced, nothing closes by
  // silence (today's 15 s-cap behaviour).
  {
    const { capture, store, listener, cleanup } = rig({ config: { noiseFloorRatio: 0, noiseFloorWindowMs: 3000 } });
    try {
      await listener.start();
      feed(capture, "mic", noisePcm(3200, RATE, 400), T0);
      feed(capture, "mic", tonePcm(1000, RATE, 8000), T0 + 3200);
      feed(capture, "mic", noisePcm(1200, RATE, 400), T0 + 4200);
      await listener.idle();
      assert.equal(store.days().length, 0, "the fixed gate never closed — the ambient floor reads as speech");
    } finally {
      await listener.stop();
      cleanup();
    }
  }
  // cured: the same audio with the adaptive gate closes 700 ms after the tone
  const diags: UtteranceDiagnostic[] = [];
  const { capture, store, listener, cleanup } = rig({
    config: { noiseFloorRatio: 2, noiseFloorWindowMs: 3000 },
    onUtteranceDiagnostic: (d) => diags.push(d),
  });
  try {
    await listener.start();
    feed(capture, "mic", noisePcm(3200, RATE, 400), T0);
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0 + 3200);
    feed(capture, "mic", noisePcm(1200, RATE, 400), T0 + 4200);
    await listener.idle();

    const entries = store.readDay(localDay(NOW.toISOString()));
    // two closes: the ambient-floor warm-up utterance (first ~1.7 s, once the
    // estimate lands) and the tone utterance — both by silence
    assert.equal(entries.length, 2);
    assert.equal(entries[1]!.text, "hello room");
    assert.equal(diags.length, 2);
    for (const d of diags) {
      assert.equal(d.closeReason, "silence");
      assert.equal(d.sourceId, "mic");
      assert.ok(d.floorRms > 220 && d.floorRms < 700, `floor ${d.floorRms}`);
      assert.equal(d.thresholdRms, Math.max(220, d.floorRms * 2));
    }
    const speech = diags[1]!;
    assert.equal(speech.transcribed, true);
    assert.ok(speech.p90Rms > speech.p50Rms, `levels p50 ${speech.p50Rms} p90 ${speech.p90Rms}`);
    // the speech utterance ended where the tone stopped (T0+4200 + ~700 ms tail), not at a cap
    const endedAtMs = Date.parse(speech.endedAt);
    assert.ok(endedAtMs >= T0 + 4200 && endedAtMs <= T0 + 4200 + 1000, `endedAt ${speech.endedAt}`);
    assert.equal(speech.durationMs, endedAtMs - Date.parse(speech.startedAt));
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("the adaptive gate leaves a quiet room unchanged: the floor is zero, the threshold is speechRms", async () => {
  const diags: UtteranceDiagnostic[] = [];
  const { capture, store, listener, cleanup } = rig({
    config: { noiseFloorRatio: 2, noiseFloorWindowMs: 3000 },
    onUtteranceDiagnostic: (d) => diags.push(d),
  });
  try {
    await listener.start();
    feed(capture, "mic", silencePcm(3200, RATE), T0);
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0 + 3200);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 4200);
    await listener.idle();

    const entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 1);
    assert.equal(diags.length, 1);
    const d = diags[0]!;
    assert.equal(d.closeReason, "silence");
    assert.equal(d.floorRms, 0);
    assert.equal(d.thresholdRms, 220);
    assert.equal(d.voicedMs, 1020); // 33 full 30 ms frames + the mixed frame that carries the last 25 ms of tone
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("one utterance → one dated transcript entry, WAV at whisper's 16 kHz", async () => {
  const { capture, asr, store, listener, cleanup } = rig();
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await listener.idle();

    assert.equal(asr.calls.length, 1);
    const info = wavInfo(asr.calls[0]!);
    assert.equal(info.riff, "RIFF");
    assert.equal(info.sampleRate, 16_000);
    assert.equal(info.channels, 1);
    assert.equal(info.bits, 16);
    assert.ok(info.durationMs >= 1000 && info.durationMs <= 2000, `duration ${info.durationMs}`);

    const entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 1);
    const entry = entries[0]!;
    assert.equal(entry.at, NOW.toISOString());
    assert.equal(entry.text, "hello room");
    assert.equal(entry.sourceId, "mic");
    assert.equal(entry.sourceKind, "microphone");
    assert.equal(entry.startedAt, new Date(T0).toISOString());
    assert.equal(entry.endedAt, new Date(T0 + 1020).toISOString()); // 33 voiced 30 ms frames + the mixed frame that carries the last 10 ms
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("a non-English utterance is stamped with its language; English carries none", async () => {
  // the ASR here reports no language (a WhisperLiveKit REST door says "unknown"
  // on auto-detect), so the text's own script names it.
  const hebrew = rig({ text: "שלום, אתה יודע עברית?" });
  try {
    await hebrew.listener.start();
    feed(hebrew.capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(hebrew.capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await hebrew.listener.idle();
    const entry = hebrew.store.readDay(localDay(NOW.toISOString()))[0]!;
    assert.equal(entry.language, "he");
  } finally {
    await hebrew.listener.stop();
    hebrew.cleanup();
  }
  const english = rig();
  try {
    await english.listener.start();
    feed(english.capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(english.capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await english.listener.idle();
    const entry = english.store.readDay(localDay(NOW.toISOString()))[0]!;
    assert.equal(entry.language, undefined);
  } finally {
    await english.listener.stop();
    english.cleanup();
  }
});

test("multiparty — each source keeps its own entry and its own kind", async () => {
  const { capture, store, listener, cleanup } = rig({ sources: [MIC, SYS] });
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(800, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 800);
    feed(capture, "sys", tonePcm(800, RATE, 8000), T0 + 3000);
    feed(capture, "sys", silencePcm(900, RATE), T0 + 3800);
    await listener.idle();

    const entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 2);
    assert.deepEqual(entries.map((e) => [e.sourceId, e.sourceKind]), [
      ["mic", "microphone"],
      ["sys", "system"],
    ]);
    assert.equal(entries[1]!.startedAt, new Date(T0 + 3000).toISOString());
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("config.audio.inputs filters which sources are started", async () => {
  const { capture, listener, cleanup } = rig({ sources: [MIC, SYS], config: { inputs: ["system"] } });
  try {
    const started = await listener.start();
    assert.deepEqual(started.map((s) => s.id), ["sys"]);
    assert.deepEqual(capture.started, ["sys"]);
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("a short blip is discarded, not transcribed", async () => {
  const { capture, asr, store, listener, cleanup } = rig();
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(100, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(1000, RATE), T0 + 100);
    await listener.idle();
    assert.equal(asr.calls.length, 0);
    assert.equal(store.days().length, 0);
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("a long utterance is split at maxUtteranceMs and flushed at stop()", async () => {
  const { capture, asr, store, listener, cleanup } = rig({ config: { maxUtteranceMs: 2000, frameMs: 20 } });
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(5000, RATE, 8000), T0);
    await listener.stop();
    await listener.idle();

    assert.equal(asr.calls.length, 3);
    const entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 3);
    assert.equal(entries[0]!.startedAt, new Date(T0).toISOString());
    assert.equal(entries[0]!.endedAt, new Date(T0 + 2000).toISOString());
    assert.equal(entries[1]!.startedAt, new Date(T0 + 2000).toISOString());
    assert.equal(entries[2]!.startedAt, new Date(T0 + 4000).toISOString());
    assert.equal(entries[2]!.endedAt, new Date(T0 + 5000).toISOString());
  } finally {
    cleanup();
  }
});

test("a diarizer names the speaker(s) over the utterance window", async () => {
  const diarizer: Diarizer = {
    id: "fake-diar",
    async feed(): Promise<SpeakerSegment[]> {
      return [
        { speaker: "Ana", sourceId: "mic", startedAt: new Date(T0).toISOString(), endedAt: new Date(T0 + 400).toISOString() },
        { speaker: "Ben", sourceId: "mic", startedAt: new Date(T0 + 400).toISOString(), endedAt: new Date(T0 + 990).toISOString() },
      ];
    },
  };
  const { capture, store, listener, cleanup } = rig({ diarizer });
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await listener.idle();

    const entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 1);
    assert.equal(entries[0]!.speaker, "Ben");
    assert.deepEqual(entries[0]!.speakers, ["Ben", "Ana"]);
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("an ASR failure is reported through onError and does not kill the listener", async () => {
  const errors: Array<{ stage: string }> = [];
  const dir = mkdtempSync(join(tmpdir(), "room-listener-"));
  try {
    const capture = new FakeCapture([MIC]);
    const asr = new FakeAsr();
    asr.failNext = true;
    const store = new TranscriptStore({ dir });
    const listener = new RoomListener({
      capture,
      asr,
      store,
      clock: () => NOW,
      onError: (_error, context) => errors.push({ stage: context.stage }),
    });
    await listener.start();
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await listener.idle();
    assert.deepEqual(errors, [{ stage: "asr" }]);
    assert.equal(store.days().length, 0);

    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0 + 5000);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 6000);
    await listener.idle();
    assert.equal(store.readDay(localDay(NOW.toISOString())).length, 1);
    await listener.stop();
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});


test("voiceprint: a non-match is labelled not Ava and is never marked will-act; a match is Ava and learns", async () => {
  let verdict = { speaker: "not Ava", score: -0.4, match: false };
  const learned: number[] = [];
  const matcher: VoiceprintMatcher = {
    identify: () => verdict,
    learn: () => {
      learned.push(1);
    },
  };
  const { capture, store, listener, cleanup } = rig({
    voiceprint: matcher,
    addresser: () => ({ act: true, by: "test" }),
  });
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await listener.idle();
    let entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 1);
    assert.equal(entries[0]!.speaker, "not Ava");
    assert.deepEqual(entries[0]!.voiceprint, { score: -0.4, match: false });
    assert.equal(entries[0]!.mark, undefined, "a not-Ava utterance is not marked will-act");
    assert.equal(learned.length, 0, "a non-match is never learned");

    // the same voice grading as a match: labelled Ava, marked will-act, learned
    verdict = { speaker: "Ava", score: 0.5, match: true };
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0 + 10_000);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 11_000);
    await listener.idle();
    entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 2);
    assert.equal(entries[1]!.speaker, "Ava");
    assert.deepEqual(entries[1]!.voiceprint, { score: 0.5, match: true });
    assert.equal(entries[1]!.mark?.act, true);
    assert.equal(learned.length, 1);
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("voiceprint: a system-audio utterance is not voiceprint-graded (only the mic is the wearer's)", async () => {
  const seen: string[] = [];
  const matcher: VoiceprintMatcher = {
    identify: (_pcm, _rate) => {
      seen.push("called");
      return { speaker: "not Ava", score: -1, match: false };
    },
  };
  const { capture, store, listener, cleanup } = rig({ sources: [SYS], voiceprint: matcher });
  try {
    await listener.start();
    feed(capture, "sys", tonePcm(1000, RATE, 8000), T0);
    feed(capture, "sys", silencePcm(900, RATE), T0 + 1000);
    await listener.idle();
    const entries = store.readDay(localDay(NOW.toISOString()));
    assert.equal(entries.length, 1);
    assert.equal(entries[0]!.voiceprint, undefined);
    assert.equal(seen.length, 0);
  } finally {
    await listener.stop();
    cleanup();
  }
});

test("voiceprint: a non-match's audio is saved to the inbox (wav + its text) so the voice can be enrolled", async () => {
  const matcher: VoiceprintMatcher = {
    identify: () => ({ speaker: "not Ava", score: -0.4, match: false }),
    learn: () => {},
  };
  const inbox = mkdtempSync(join(tmpdir(), "voiceprint-inbox-"));
  const { capture, listener, cleanup } = rig({ voiceprint: matcher, unmatchedAudioDir: inbox, text: "My name is Tal" });
  try {
    await listener.start();
    feed(capture, "mic", tonePcm(1000, RATE, 8000), T0);
    feed(capture, "mic", silencePcm(900, RATE), T0 + 1000);
    await listener.idle();
    const wavs = readdirSync(inbox).filter((f) => f.endsWith(".wav"));
    assert.equal(wavs.length, 1, "one wav for the unmatched utterance");
    const sidecar = JSON.parse(readFileSync(join(inbox, wavs[0]!.replace(/\.wav$/, ".json")), "utf8")) as {
      text: string;
      score: number;
    };
    assert.equal(sidecar.text, "My name is Tal");
    assert.equal(sidecar.score, -0.4);
  } finally {
    await listener.stop();
    rmSync(inbox, { recursive: true, force: true });
    cleanup();
  }
});
