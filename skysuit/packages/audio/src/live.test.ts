import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AsrEngine, AsrResult, AudioCapture, AudioChunk, AudioSource, LiveTranscriptFeed, TranscriptEntry } from "@skysuit/contracts";
import { RoomListener } from "./room.js";
import { TranscriptStore, localDay } from "./transcript.js";
import { silencePcm, tonePcm } from "./wav.js";
import { LiveTranscript, entryKey, liveTranscriptPath, transcriptDirectory } from "./live.js";
import { nameAddresser } from "./address.js";
import { SpoolAudioCapture, chunkFilename } from "./spool.js";
import { nameAddresser as nameAddresserFromIndex } from "./index.js";

const NOW = new Date("2026-12-15T10:05:00.000Z");

function entry(at: string, sourceId: string, text: string): TranscriptEntry {
  return {
    at,
    sourceId,
    sourceKind: sourceId === "mic" ? "microphone" : "system",
    startedAt: at,
    endedAt: at,
    text,
  };
}

function tmpDir(): string {
  return mkdtempSync(join(tmpdir(), "live-transcript-"));
}

test("LiveTranscript keeps a bounded ring and writes ONE live.json atomically", () => {
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, limit: 2, clock: () => NOW });
    assert.equal(live.path, liveTranscriptPath(dir));
    assert.equal(existsSync(live.path), false);

    live.push(entry("2026-12-15T10:00:00.000Z", "mic", "one"));
    live.push(entry("2026-12-15T10:00:01.000Z", "mic", "two"));
    live.push(entry("2026-12-15T10:00:02.000Z", "sys", "three"));

    assert.deepEqual(live.read().map((e) => e.text), ["two", "three"]);
    const feed = JSON.parse(readFileSync(live.path, "utf8")) as LiveTranscriptFeed;
    assert.equal(feed.at, NOW.toISOString());
    assert.deepEqual(feed.entries.map((e) => e.text), ["two", "three"]);
    // the atomic write leaves no temp file behind
    assert.deepEqual(readdirSync(dir).filter((name) => name.includes(".tmp-")), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("the default live ring holds room for the chat's last-ten floor", () => {
  // The wearer should see at least the last ten utterances, not just four —
  // the transcript panel keeps the newest ten closed rows on screen, so the ring must carry at least ten non-echo rows (and
  // the echo rows / interims that ride beside them: the longest observed span
  // of ten consecutive non-echo utterances was 42 entries).
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, clock: () => NOW });
    assert.ok(live.limit >= 48, "default ring must carry ten visible rows plus echo/interim headroom");
    for (let i = 0; i < 60; i++) {
      const at = new Date(NOW.getTime() - (60 - i) * 1000).toISOString();
      live.push(entry(at, "mic", `utterance ${i}`));
    }
    assert.equal(live.read().length, live.limit);
    assert.equal(live.read().at(-1)!.text, "utterance 59");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("LiveTranscript reads an existing feed back on construction and marks by key", () => {
  const dir = tmpDir();
  try {
    const first = new LiveTranscript({ dir, limit: 4, clock: () => NOW });
    const a = entry("2026-12-15T10:00:00.000Z", "mic", "Skysuit, draw a box around the button");
    const b = entry("2026-12-15T10:00:01.000Z", "mic", "lovely day");
    first.push(a);
    first.push(b);

    // a restart keeps the ring
    const second = new LiveTranscript({ dir, limit: 4, clock: () => NOW });
    assert.deepEqual(second.read().map((e) => e.text), [a.text, b.text]);

    // a later mark (e.g. the agent decided after the fact) lands on the right entry
    const later = new Date("2026-12-15T10:05:30.000Z");
    const stamped = new LiveTranscript({ dir, limit: 4, clock: () => later });
    assert.equal(stamped.mark(entryKey(a), { act: true, by: "agent", reason: "named the suit" }), true);
    assert.equal(stamped.mark("2026-12-15T10:00:59.000Z|mic", { act: true, by: "agent" }), false);

    const feed = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    assert.equal(feed.entries.length, 2);
    assert.equal(feed.entries[0]!.mark?.act, true);
    assert.equal(feed.entries[0]!.mark?.by, "agent");
    assert.equal(feed.entries[0]!.mark?.reason, "named the suit");
    assert.equal(feed.entries[0]!.mark?.at, later.toISOString());
    assert.equal(feed.entries[1]!.mark, undefined);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("LiveTranscript keeps a mark the wire wrote to live.json (never clobbered by the next put)", () => {
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, limit: 4, clock: () => NOW });
    const a = entry("2026-12-15T10:00:00.000Z", "mic", "draw a box on my screen");
    live.push(a);

    // the Mac app's wire (mark-handled) writes the mark straight into live.json
    const feed = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    feed.entries[0]!.mark = { act: true, by: "desk · skysuit", reason: "taking", at: NOW.toISOString() };
    writeFileSync(liveTranscriptPath(dir), `${JSON.stringify(feed, null, 2)}\n`);

    // the next utterance rewrites the feed — the wire's mark must survive it
    const second = entry("2026-12-15T10:00:02.000Z", "mic", "second");
    live.put(entryKey(second), second);
    const after = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    assert.equal(after.entries.length, 2);
    assert.equal(after.entries[0]!.mark?.act, true);
    assert.equal(after.entries[0]!.mark?.by, "desk · skysuit");
    assert.equal(after.entries[1]!.mark, undefined);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("a NEWER wire mark replaces the listener's own mark (WILL ACT → ACKNOWLEDGED)", () => {
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, limit: 4, clock: () => NOW });
    const a = entry("2026-12-15T10:00:00.000Z", "mic", "Never mind");
    live.push(a);
    // the route mark the watcher set: WILL ACT
    assert.equal(live.mark(entryKey(a), { act: true, by: "desk · skysuit", reason: "taking" }), true);

    // the wire re-marks the same row ACKNOWLEDGED a second later
    const feed = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    feed.entries[0]!.mark = {
      act: false,
      acknowledged: true,
      by: "desk · skysuit",
      reason: "acknowledged",
      at: new Date(NOW.getTime() + 1000).toISOString(),
    };
    writeFileSync(liveTranscriptPath(dir), `${JSON.stringify(feed, null, 2)}\n`);

    // the next utterance rewrites the feed — the newer ACKNOWLEDGED mark must win
    const second = entry("2026-12-15T10:00:02.000Z", "mic", "second");
    live.put(entryKey(second), second);
    const after = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    assert.equal(after.entries[0]!.mark?.act, false);
    assert.equal(after.entries[0]!.mark?.acknowledged, true);
    assert.equal(after.entries[0]!.mark?.reason, "acknowledged");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("nameAddresser — whole-word, case-insensitive, tolerates an ASR-split name", () => {
  const addresser = nameAddresser({ names: ["Skysuit"] });
  assert.equal(typeof nameAddresserFromIndex, "function");
  const yes = addresser(entry("2026-12-15T10:00:00.000Z", "mic", "hey skysuit, draw a box"));
  assert.deepEqual(yes, { act: true, by: "name", reason: 'heard "skysuit"' });
  // whisper writes the compound name as two words ("Sky suit") — still heard
  assert.deepEqual(addresser(entry("2026-12-15T10:00:00.000Z", "mic", "Sky suit. Draw a box.")), {
    act: true,
    by: "name",
    reason: 'heard "Skysuit" (ASR-split)',
  });
  assert.equal(addresser(entry("2026-12-15T10:00:00.000Z", "mic", "what a lovely day")), undefined);
  assert.equal(addresser(entry("2026-12-15T10:00:00.000Z", "mic", "the space is walkable")), undefined);
  assert.throws(() => nameAddresser({ names: [] }), /at least one name/);
});

test("transcriptDirectory resolves <root>/<directories.data>/transcript", () => {
  assert.equal(
    transcriptDirectory({ directories: { data: "./data", plugins: "./plugins", skins: "./skins" } }, "/repo"),
    "/repo/data/transcript",
  );
  assert.equal(
    transcriptDirectory({ directories: { data: "./state", plugins: "./plugins", skins: "./skins" } }, "/repo"),
    "/repo/state/transcript",
  );
});

class FakeCapture implements AudioCapture {
  private handlers = new Map<string, (chunk: AudioChunk) => void>();
  constructor(private readonly sources: AudioSource[]) {}
  async available(): Promise<AudioSource[]> {
    return this.sources;
  }
  async start(sourceId: string, onChunk: (chunk: AudioChunk) => void): Promise<() => void> {
    this.handlers.set(sourceId, onChunk);
    return () => {
      this.handlers.delete(sourceId);
    };
  }
  emit(sourceId: string, chunk: AudioChunk): void {
    this.handlers.get(sourceId)?.(chunk);
  }
}

class QueuedAsr implements AsrEngine {
  readonly id = "queued";
  constructor(private readonly texts: string[]) {}
  async transcribe(): Promise<AsrResult> {
    return { text: this.texts.shift() ?? "" };
  }
}

const RATE = 48_000;
const MIC: AudioSource = { id: "mic", kind: "microphone", label: "Mac microphone" };

function feed(capture: FakeCapture, sourceId: string, pcm: Int16Array, startMs: number): void {
  const per = Math.round(0.1 * RATE);
  for (let i = 0; i < pcm.length; i += per) {
    const part = pcm.subarray(i, Math.min(i + per, pcm.length));
    const at = new Date(startMs + Math.round((i / RATE) * 1000)).toISOString();
    capture.emit(sourceId, { sourceId, pcm: part, sampleRate: RATE, at });
  }
}

test("RoomListener marks addressed utterances in the store AND pushes the live feed", async () => {
  const dir = tmpDir();
  try {
    const capture = new FakeCapture([MIC]);
    const asr = new QueuedAsr(["Skysuit, draw a box around the button", "what a lovely day"]);
    const store = new TranscriptStore({ dir });
    const live = new LiveTranscript({ dir, limit: 8, clock: () => NOW });
    const listener = new RoomListener({
      capture,
      asr,
      store,
      live,
      addresser: nameAddresser({ names: ["Skysuit"] }),
      clock: () => NOW,
    });
    await listener.start();

    // utterance 1 — names the agent → marked
    feed(capture, "mic", tonePcm(1000, RATE, 8000), Date.parse("2026-12-15T10:00:00.000Z"));
    feed(capture, "mic", silencePcm(900, RATE), Date.parse("2026-12-15T10:00:00.000Z") + 1000);
    await listener.idle();
    // utterance 2 — no name → no mark
    feed(capture, "mic", tonePcm(1000, RATE, 8000), Date.parse("2026-12-15T10:00:10.000Z"));
    feed(capture, "mic", silencePcm(900, RATE), Date.parse("2026-12-15T10:00:10.000Z") + 1000);
    await listener.idle();
    await listener.stop();

    const stored = store.readDay(localDay(NOW.toISOString()));
    assert.equal(stored.length, 2);
    assert.equal(stored[0]!.text, "Skysuit, draw a box around the button");
    assert.equal(stored[0]!.mark?.act, true);
    assert.equal(stored[0]!.mark?.by, "name");
    assert.equal(stored[0]!.mark?.at, NOW.toISOString());
    assert.equal(stored[1]!.text, "what a lovely day");
    assert.equal(stored[1]!.mark, undefined);

    const feedOnDisk = LiveTranscript.readFeed(dir);
    assert.ok(feedOnDisk);
    assert.deepEqual(feedOnDisk!.entries.map((e) => [e.text, e.mark?.act ?? null]), [
      ["Skysuit, draw a box around the button", true],
      ["what a lovely day", null],
    ]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("LiveTranscript.put upserts by key, and a restart drops a stranded interim", () => {
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, limit: 4, clock: () => NOW });
    const key = "2026-12-15T10:00:00.000Z|mic";
    const first = { ...entry("2026-12-15T10:00:00.000Z", "mic", "hel"), interim: true };
    live.put(key, first);
    live.put(key, { ...first, text: "hello roo" });
    assert.equal(live.read().length, 1);
    assert.equal(live.read()[0]!.text, "hello roo");
    assert.equal(live.read()[0]!.interim, true);

    // the closed utterance's final replaces the interim row under the same key
    const final = entry("2026-12-15T10:00:03.000Z", "mic", "hello room");
    live.put(key, final);
    assert.equal(live.read().length, 1);
    assert.equal(live.read()[0]!.text, "hello room");
    assert.equal(live.read()[0]!.interim, undefined);

    // an interim left on disk by a dead listener is dropped on restart (no final is coming)
    live.put("2026-12-15T10:00:10.000Z|mic", { ...entry("2026-12-15T10:00:10.000Z", "mic", "half a thought"), interim: true });
    assert.equal(live.read().length, 2);
    const restarted = new LiveTranscript({ dir, limit: 4, clock: () => NOW });
    assert.deepEqual(restarted.read().map((e) => e.text), ["hello room"]);
    // and the FILE is rewritten too — the app reads the file, so a stranded
    // LIVE row would otherwise stay on screen until the next utterance
    assert.deepEqual(LiveTranscript.readFeed(dir)!.entries.map((e) => e.interim ?? false), [false]);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("RoomListener writes an interim live caption while the utterance is open, and the final replaces it", async () => {
  const dir = tmpDir();
  try {
    const capture = new FakeCapture([MIC]);
    const asr = new QueuedAsr(["hello", "hello room"]);
    const store = new TranscriptStore({ dir });
    const live = new LiveTranscript({ dir, limit: 8, clock: () => NOW });
    const listener = new RoomListener({
      capture,
      asr,
      store,
      live,
      config: { partialEveryMs: 600, partialMinNewMs: 400 },
      clock: () => NOW,
    });
    await listener.start();
    const start = Date.parse("2026-12-15T10:00:00.000Z");
    // 700 ms of speech in 100 ms chunks — one interim lands at 600 ms while still open
    for (let i = 0; i < 7; i++) {
      capture.emit("mic", {
        sourceId: "mic",
        pcm: tonePcm(100, RATE, 8000),
        sampleRate: RATE,
        at: new Date(start + i * 100).toISOString(),
      });
      await new Promise((resolve) => setTimeout(resolve, 0));
    }
    const mid = live.read();
    assert.equal(mid.length, 1);
    assert.equal(mid[0]!.interim, true);
    assert.equal(mid[0]!.text, "hello");
    assert.equal(mid[0]!.startedAt, new Date(start).toISOString());
    assert.equal(store.days().length, 0); // an interim never touches the dated store

    feed(capture, "mic", silencePcm(900, RATE), start + 700);
    await listener.idle();
    await listener.stop();

    const after = LiveTranscript.readFeed(dir)!.entries;
    assert.equal(after.length, 1); // the final replaced the interim row — no duplicate
    assert.equal(after[0]!.text, "hello room");
    assert.equal(after[0]!.interim, undefined);
    const stored = store.readDay(localDay(NOW.toISOString()));
    assert.equal(stored.length, 1);
    assert.equal(stored[0]!.interim, undefined);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("a muted source closes the open utterance on the wall clock, so the LIVE interim becomes the final", async () => {
  const dir = tmpDir();
  const spool = tmpDir();
  try {
    writeFileSync(join(spool, "sources.json"), JSON.stringify({
      at: new Date().toISOString(),
      sampleRate: 16_000,
      sources: [{ id: "mic", kind: "microphone", label: "Microphone" }],
    }));
    mkdirSync(join(spool, "mic"), { recursive: true });
    const atMs = Date.now() - 500;
    const pcm = tonePcm(600, 16_000, 8000);
    const bytes = Buffer.alloc(pcm.length * 2);
    pcm.forEach((s, i) => bytes.writeInt16LE(s, i * 2));
    writeFileSync(join(spool, "mic", chunkFilename(1, atMs)), bytes);

    const asr = new QueuedAsr(["happy face", "happy face yay"]);
    const store = new TranscriptStore({ dir });
    const live = new LiveTranscript({ dir, limit: 8, clock: () => NOW });
    const capture = new SpoolAudioCapture({ dir: spool, pollMs: 10, gapMs: 200, maxGapMs: 400 });
    const listener = new RoomListener({
      capture,
      asr,
      store,
      live,
      config: { partialEveryMs: 100, partialMinNewMs: 100, silenceMs: 200 },
      clock: () => NOW,
    });
    await listener.start();
    // the app writes one utterance chunk, then goes MUTED — no further chunk,
    // so no RMS silence ever reaches the gate; only the wall clock can close it
    let interimSeen = false;
    for (let i = 0; i < 120; i++) {
      await new Promise((resolve) => setTimeout(resolve, 20));
      const rows = live.read();
      if (rows[0]?.interim === true) interimSeen = true;
      if (interimSeen && rows[0]?.interim === undefined) break;
    }
    // read the feed BEFORE stop(): stop() flushes an open utterance, and the
    // report is that a MUTED app never gets that chance — the wall clock must
    // close it while the listener keeps running
    const after = LiveTranscript.readFeed(dir)!.entries;
    await listener.idle();
    await listener.stop();

    assert.equal(interimSeen, true, "the interim landed while the utterance was open");
    assert.equal(after.length, 1);
    assert.equal(after[0]!.interim, undefined, "the idle bridge closed the utterance — no stranded LIVE row");
    assert.equal(after[0]!.text, "happy face yay");
    assert.equal(store.readDay(localDay(NOW.toISOString())).length, 1);
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(spool, { recursive: true, force: true });
  }
});

test("LiveTranscript adopts a FOREIGN entry another writer appended to live.json (the link's phone utterance)", () => {
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, limit: 8, clock: () => NOW });
    const heard = entry("2026-12-15T10:00:00.000Z", "mic", "heard on the Mac");
    live.push(heard);

    // the link door's POST /say appends the phone's utterance straight into
    // live.json (read-modify-write, its own writer — not this listener)
    const feed = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    const phone: TranscriptEntry = {
      at: "2026-12-15T10:00:02.000Z",
      sourceId: "ios-AAA",
      sourceKind: "device",
      startedAt: "2026-12-15T10:00:02.000Z",
      endedAt: "2026-12-15T10:00:02.000Z",
      text: "said on the phone",
      device: { id: "ios-AAA", name: "iPhone 18 Pro", role: "companion", platform: "iOS" },
    };
    feed.entries.push(phone);
    writeFileSync(liveTranscriptPath(dir), `${JSON.stringify(feed, null, 2)}\n`);

    // the listener's next write must NOT clobber the foreign row — it adopts it
    const next = entry("2026-12-15T10:00:04.000Z", "mic", "next on the Mac");
    live.put(entryKey(next), next);
    const after = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    assert.deepEqual(after.entries.map((e) => e.text), ["heard on the Mac", "said on the phone", "next on the Mac"]);
    assert.equal(after.entries[1]!.device?.id, "ios-AAA");
    assert.equal(after.entries[1]!.sourceKind, "device");

    // adopted once, not duplicated on the next write
    live.push(entry("2026-12-15T10:00:06.000Z", "mic", "and another"));
    const again = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    assert.equal(again.entries.filter((e) => e.text === "said on the phone").length, 1);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("LiveTranscript adopts an EDIT another writer made to live.json (the link's POST /edit) — never clobbered", () => {
  const dir = tmpDir();
  try {
    const live = new LiveTranscript({ dir, limit: 8, clock: () => NOW });
    const heard = entry("2026-12-15T10:00:00.000Z", "mic", "the sill came in");
    live.push(heard);

    // the link's POST /edit corrects the row straight in live.json: the
    // corrected text + the STT original (`edited`)
    const feed = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    feed.entries[0]!.text = "the SILL came in?";
    feed.entries[0]!.edited = { original: "the sill came in", at: NOW.toISOString(), by: "ios-AAA" };
    writeFileSync(liveTranscriptPath(dir), `${JSON.stringify(feed, null, 2)}\n`);

    // the next utterance rewrites the feed — the correction must survive it
    const second = entry("2026-12-15T10:00:02.000Z", "mic", "second");
    live.put(entryKey(second), second);
    const after = JSON.parse(readFileSync(liveTranscriptPath(dir), "utf8")) as LiveTranscriptFeed;
    assert.equal(after.entries[0]!.text, "the SILL came in?");
    assert.equal(after.entries[0]!.edited?.original, "the sill came in");
    assert.equal(after.entries[0]!.edited?.by, "ios-AAA");
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

// — / a partial must not be asked for while a final is still queued or transcribing

test("no live partial is asked for while a final transcription is queued or running", async () => {
  const dir = tmpDir();
  try {
    let releaseFinal!: () => void;
    const gate = new Promise<void>((resolve) => {
      releaseFinal = resolve;
    });
    const calls: boolean[] = [];
    const asr: AsrEngine = {
      id: "gated",
      async transcribe(_wav: Uint8Array, options?: { language?: string; interim?: boolean }): Promise<AsrResult> {
        calls.push(options?.interim === true);
        if (options?.interim !== true) await gate;
        return { text: "words" };
      },
    };
    const capture = new FakeCapture([MIC]);
    const store = new TranscriptStore({ dir });
    const live = new LiveTranscript({ dir, limit: 8, clock: () => NOW });
    const listener = new RoomListener({
      capture,
      asr,
      store,
      live,
      // 800 ms spacing: utterance 1 (400 ms speech + 700 ms silence) asks for no partial — its
      // silence tail sits past silenceMs/2 before the spacing is met; utterance 2 (800 ms) would
      config: { partialEveryMs: 800, partialMinNewMs: 800 },
      clock: () => NOW,
    });
    await listener.start();
    const start = Date.parse("2026-12-15T10:00:00.000Z");
    feed(capture, "mic", tonePcm(400, RATE, 8000), start);
    feed(capture, "mic", silencePcm(900, RATE), start + 400);
    await new Promise((resolve) => setTimeout(resolve, 60));
    assert.deepEqual(calls, [false], "utterance 1 closed → its final is in flight");

    feed(capture, "mic", tonePcm(800, RATE, 8000), start + 5000);
    await new Promise((resolve) => setTimeout(resolve, 120));
    assert.deepEqual(calls, [false], "no partial asked while the final is still pending");

    releaseFinal();
    await listener.idle();
    // more speech on the still-open utterance 2 — now that no final is pending, a partial is asked
    feed(capture, "mic", tonePcm(200, RATE, 8000), start + 6000);
    await new Promise((resolve) => setTimeout(resolve, 60));
    assert.equal(calls.slice(1).some((interim) => interim), true, "a free listener asks for the live partial again");

    await listener.stop();
    const stored = store.readDay(localDay(NOW.toISOString()));
    assert.ok(stored.length >= 1);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
