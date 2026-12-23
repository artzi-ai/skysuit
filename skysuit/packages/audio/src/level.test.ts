import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AsrEngine, AsrResult, AudioCapture, AudioChunk, AudioSource, AudioLevelFeed } from "@skysuit/contracts";
import { LiveLevel, levelFromRms, liveLevelPath } from "./level.js";
import { RoomListener } from "./room.js";
import { TranscriptStore } from "./transcript.js";
import { tonePcm } from "./wav.js";

const RATE = 48_000;
const T0 = Date.parse("2026-12-15T10:00:00.000Z");

function tmpDir(): string {
  return mkdtempSync(join(tmpdir(), "audio-level-"));
}

test("levelFromRms maps silence to 0 and loud speech near 1", () => {
  assert.equal(levelFromRms(0), 0);
  assert.ok(levelFromRms(10) < 0.05, "near-silence is ~0");
  // 220 = the default speechRms gate — clearly above zero
  assert.ok(levelFromRms(220) > 0.1 && levelFromRms(220) < 0.5, `speech gate → ${levelFromRms(220)}`);
  // a full-scale tone is loud
  assert.ok(levelFromRms(32768) >= 0.99);
  // monotonic
  assert.ok(levelFromRms(1000) > levelFromRms(200));
});

test("LiveLevel writes ONE level.json atomically and throttles", () => {
  const dir = tmpDir();
  try {
    let now = 1000;
    const live = new LiveLevel({ dir, clock: () => new Date(now), minWriteMs: 50 });
    assert.equal(live.path, liveLevelPath(dir));
    assert.equal(existsSync(live.path), false);

    assert.equal(live.push(0.25, "mic"), true);
    assert.equal(live.push(0.4, "mic"), false); // inside the 50 ms window
    now = 1040;
    assert.equal(live.push(0.9, "mic"), false); // still inside
    now = 1051;
    assert.equal(live.push(0.75, "sys"), true);

    const feed = JSON.parse(readFileSync(live.path, "utf8")) as AudioLevelFeed;
    assert.equal(feed.level, 0.75);
    assert.equal(feed.sourceId, "sys");
    assert.equal(feed.at, new Date(1051).toISOString());
    // clamped 0…1
    now = 2000;
    live.push(4);
    assert.equal(live.read()!.level, 1);
    now = 3000;
    live.push(-1);
    assert.equal(live.read()!.level, 0);
    // no temp file left behind
    assert.deepEqual(readdirSync(dir).filter((name) => name.includes(".tmp-")), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("RoomListener publishes the frame level while it hears a tone", async () => {
  const dir = tmpDir();
  let emit: (chunk: AudioChunk) => void = () => {};
  const capture: AudioCapture = {
    async available(): Promise<AudioSource[]> {
      return [{ id: "mic", kind: "microphone", label: "Mac microphone" }];
    },
    async start(_sourceId: string, onChunk: (chunk: AudioChunk) => void): Promise<() => void> {
      emit = onChunk;
      return () => {};
    },
  };
  const asr: AsrEngine = {
    id: "fake",
    async transcribe(): Promise<AsrResult> {
      return { text: "" };
    },
  };
  let now = 5000;
  const level = new LiveLevel({ dir, clock: () => new Date(now), minWriteMs: 0 });
  const listener = new RoomListener({
    capture,
    asr,
    store: new TranscriptStore({ dir: join(dir, "transcript") }),
    level,
    clock: () => new Date(T0),
  });
  try {
    await listener.start();
    const pcm = tonePcm(500, RATE, 8000);
    const per = Math.round(0.1 * RATE);
    for (let i = 0; i < pcm.length; i += per) {
      emit({
        sourceId: "mic",
        pcm: pcm.subarray(i, Math.min(i + per, pcm.length)),
        sampleRate: RATE,
        at: new Date(T0 + Math.round((i / RATE) * 1000)).toISOString(),
      });
      now += 60;
    }
    const feed = level.read();
    assert.ok(feed, "a level file was written");
    assert.equal(feed!.sourceId, "mic");
    assert.ok(feed!.level > 0.1, `a tone is loud enough to move the skin: ${feed!.level}`);
  } finally {
    await listener.stop();
    rmSync(dir, { recursive: true, force: true });
  }
});
