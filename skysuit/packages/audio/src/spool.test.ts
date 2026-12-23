import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AudioChunk } from "@skysuit/contracts";
import { chunkFilename, parseChunkFilename, pcmFromBytes, readSpoolManifest, SpoolAudioCapture, spoolDirectory } from "./spool.js";

function tempDir(): string {
  return mkdtempSync(join(tmpdir(), "skysuit-spool-"));
}

function writeManifest(spool: string, sources: { id: string; kind: string; label: string }[] = [
  { id: "mic", kind: "microphone", label: "Microphone" },
  { id: "system", kind: "system", label: "System audio" },
]): void {
  mkdirSync(spool, { recursive: true });
  writeFileSync(join(spool, "sources.json"), JSON.stringify({ at: new Date().toISOString(), sampleRate: 16_000, sources }));
}

function writeChunk(spool: string, sourceId: string, seq: number, atMs: number, samples: number[]): string {
  const dir = join(spool, sourceId);
  mkdirSync(dir, { recursive: true });
  const bytes = Buffer.alloc(samples.length * 2);
  samples.forEach((s, i) => bytes.writeInt16LE(s, i * 2));
  const file = join(dir, chunkFilename(seq, atMs));
  writeFileSync(file, bytes);
  return file;
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

test("chunk file names round-trip and sort in arrival order", () => {
  const a = chunkFilename(2, 1765800000000);
  const b = chunkFilename(10, 1765800000500);
  assert.equal(a, "000000002@1765800000000.pcm");
  assert.deepEqual(parseChunkFilename(a), { seq: 2, atMs: 1765800000000 });
  assert.ok(a < b, "zero-padded seq keeps name order = arrival order");
  assert.equal(parseChunkFilename("not-a-chunk.txt"), null);
  assert.equal(parseChunkFilename("0@pcm"), null);
});

test("pcmFromBytes decodes little-endian Int16 including negatives", () => {
  const bytes = Buffer.alloc(6);
  bytes.writeInt16LE(1000, 0);
  bytes.writeInt16LE(-2, 2);
  bytes.writeInt16LE(32767, 4);
  assert.deepEqual([...pcmFromBytes(bytes)], [1000, -2, 32767]);
});

test("spoolDirectory follows directories.data", () => {
  const root = "/tmp/skysuit-root";
  assert.equal(spoolDirectory({ directories: { data: "./data" } } as never, root), join(root, "data", "audio", "spool"));
  assert.equal(spoolDirectory({ directories: { data: "/var/skysuit" } } as never, root), "/var/skysuit/audio/spool");
  assert.equal(readSpoolManifest(tempDir()), null);
});

test("SpoolAudioCapture lists the manifest's sources and refuses an unknown one", async () => {
  const spool = tempDir();
  assert.deepEqual(await new SpoolAudioCapture({ dir: spool }).available(), []);
  writeManifest(spool);
  const capture = new SpoolAudioCapture({ dir: spool });
  assert.deepEqual((await capture.available()).map((s) => s.id), ["mic", "system"]);
  await assert.rejects(() => capture.start("nope", () => {}), /spool has no source "nope"/);
});

test("SpoolAudioCapture hands chunks on in order, with their at + samples, and deletes them", async () => {
  const spool = tempDir();
  writeManifest(spool);
  const at1 = 1765800000000;
  const at2 = at1 + 500;
  const f1 = writeChunk(spool, "mic", 1, at1, [100, 200, 300]);
  const f2 = writeChunk(spool, "mic", 2, at2, [400, 500]);

  const got: AudioChunk[] = [];
  const capture = new SpoolAudioCapture({ dir: spool, pollMs: 20 });
  const stop = await capture.start("mic", (c) => got.push(c));
  await sleep(80);
  stop();

  assert.equal(got.length, 2);
  assert.equal(got[0]!.sourceId, "mic");
  assert.equal(got[0]!.sampleRate, 16_000);
  assert.equal(got[0]!.at, new Date(at1).toISOString());
  assert.deepEqual([...got[0]!.pcm], [100, 200, 300]);
  assert.equal(got[1]!.at, new Date(at2).toISOString());
  assert.deepEqual([...got[1]!.pcm], [400, 500]);
  assert.equal(existsSync(f1), false, "a consumed chunk is deleted");
  assert.equal(existsSync(f2), false);
});

test("a wall-clock gap is bridged with a bounded silence chunk so an open utterance closes", async () => {
  const spool = tempDir();
  writeManifest(spool);
  const at1 = 1765800000000;
  const at2 = at1 + 3000; // 2.5 s of silence between the chunks (past the 700 ms gate)
  writeChunk(spool, "mic", 1, at1, [100, 100]);
  writeChunk(spool, "mic", 2, at2, [200, 200]);

  const got: AudioChunk[] = [];
  const capture = new SpoolAudioCapture({ dir: spool, pollMs: 20, gapMs: 700, maxGapMs: 2000 });
  const stop = await capture.start("mic", (c) => got.push(c));
  await sleep(80);
  stop();

  assert.equal(got.length, 3);
  assert.deepEqual([...got[1]!.pcm], new Array(16_000 * 2).fill(0), "2 s bounded silence at 16 kHz");
  assert.equal(got[1]!.at, new Date(at1 + (2 * 1000) / 16_000).toISOString());
  assert.equal(got[2]!.at, new Date(at2).toISOString());
});

test("a source that has not written yet is watched, not an error", async () => {
  const spool = tempDir();
  writeManifest(spool);
  const got: AudioChunk[] = [];
  const capture = new SpoolAudioCapture({ dir: spool, pollMs: 20 });
  const stop = await capture.start("system", (c) => got.push(c));
  await sleep(60);
  writeChunk(spool, "system", 1, 1765800000000, [7, 7]);
  await sleep(80);
  stop();
  assert.equal(got.length, 1);
  assert.deepEqual(readdirSync(join(spool, "system")), []);
});

test("a writer restart that resets seq to 1 still streams, and stale leftovers are dropped", async () => {
  const spool = tempDir();
  writeManifest(spool);
  const at1 = 1765800000000;
  const got: AudioChunk[] = [];
  // wide gapMs: this test feeds chunks ~1 s apart and does not want a silence bridge
  const capture = new SpoolAudioCapture({ dir: spool, pollMs: 20, gapMs: 5000, maxGapMs: 5000 });
  const stop = await capture.start("mic", (c) => got.push(c));

  writeChunk(spool, "mic", 1, at1, [1, 2]);
  await sleep(60);
  // the Mac app relaunches: its seq starts at 1 again, with a later `at`
  writeChunk(spool, "mic", 1, at1 + 1000, [3, 4]);
  await sleep(60);
  // a leftover chunk from an interrupted earlier run: older `at`, higher seq
  writeChunk(spool, "mic", 7, at1 + 500, [9, 9]);
  await sleep(60);
  stop();

  assert.deepEqual(got.map((c) => [...c.pcm]), [[1, 2], [3, 4]], "the new run's seq-1 chunk is delivered");
  assert.deepEqual(readdirSync(join(spool, "mic")), [], "consumed and stale chunks are both deleted");
});

test("an idle source is bridged with silence even when no later chunk arrives (a mute closes the open utterance)", async () => {
  const spool = tempDir();
  writeManifest(spool);
  const at1 = 1765800000000;
  writeChunk(spool, "mic", 1, at1, [100, 100]);

  const got: AudioChunk[] = [];
  const capture = new SpoolAudioCapture({ dir: spool, pollMs: 10, gapMs: 120, maxGapMs: 400 });
  const stop = await capture.start("mic", (c) => got.push(c));
  await sleep(60);
  assert.equal(got.length, 1, "the real chunk lands first");
  await sleep(300);
  const afterBridge = got.length;
  await sleep(200); // more idle time: the bridge is emitted ONCE, not every poll
  stop();

  assert.equal(afterBridge, 2, "an idle gap emits one silence chunk with no later chunk to trigger it");
  assert.equal(got.length, 2, "idle silence is bridged once, never repeated");
  assert.ok(got[1]!.pcm.length >= 0.12 * 16_000, "the bridge is at least gapMs of silence");
  assert.ok(got[1]!.pcm.every((s) => s === 0), "the bridge is silence");
  assert.equal(got[1]!.at, new Date(at1 + (2 * 1000) / 16_000).toISOString());
});
