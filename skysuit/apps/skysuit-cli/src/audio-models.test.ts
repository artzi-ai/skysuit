import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import {
  AUDIO_MODELS,
  AudioModelError,
  audioModelStatus,
  defaultAudioModels,
  installAudioModel,
  nodeHttpsFetch,
  isBundledSkysuitRoot,
  modelById,
  readInstalled,
  resolveAudioPaths,
  skysuitUserHome,
  wireAudioConfig,
  writeInstalled,
  type AudioModelSpec,
  type AudioProgressEvent,
} from "./audio-models.js";
import { audioCommand, audioInstallEmitter, parseArgs } from "./cli.js";

const sha = (text: string): string => createHash("sha256").update(text).digest("hex");

function tempDir(prefix: string): string {
  return mkdtempSync(join(tmpdir(), prefix));
}

/** A fetch that serves one body for any URL, counting calls. */
function bodyFetch(body: string): { fetchImpl: typeof fetch; calls: () => number } {
  let calls = 0;
  const impl = (async () => {
    calls++;
    const stream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(new TextEncoder().encode(body));
        controller.close();
      },
    });
    return new Response(stream, { status: 200 });
  }) as typeof fetch;
  return { fetchImpl: impl, calls: () => calls };
}

const tinySpec = (body: string, id = "tiny-asr"): AudioModelSpec => ({
  id,
  kind: "asr",
  label: "Tiny test model",
  description: "test only",
  engine: "whisper-cli",
  license: "test",
  default: false,
  language: "auto",
  files: [
    { path: "whisper/tiny.bin", url: "https://example.test/tiny.bin", bytes: Buffer.byteLength(body), sha256: sha(body) },
  ],
});

test("catalog: the default picks are whisper-small + two Piper voices, ids unique, files carry url/size/sha", () => {
  const ids = AUDIO_MODELS.map((m) => m.id);
  assert.equal(new Set(ids).size, ids.length);
  assert.deepEqual(
    defaultAudioModels().map((m) => m.id),
    ["whisper-small", "piper-en-amy", "piper-he-noa"],
  );
  for (const m of AUDIO_MODELS) {
    assert.ok(m.files.length > 0, `${m.id} has files`);
    for (const f of m.files) {
      assert.match(f.sha256, /^[0-9a-f]{64}$/, `${m.id}:${f.path} sha256`);
      assert.ok(f.bytes > 0);
      assert.match(f.url, /^https:\/\//);
    }
  }
  assert.equal(modelById("whisper-small")?.kind, "asr");
  assert.equal(modelById("piper-he-noa")?.voice, "he_IL-noa-medium");
  assert.equal(modelById("nope"), undefined);
});

test("installAudioModel: downloads, verifies sha256, records the manifest; a second run skips the file", async () => {
  const dir = tempDir("skysuit-audio-models-");
  try {
    const modelsDir = join(dir, "models", "audio");
    const body = "hello audio model bytes";
    const spec = tinySpec(body);
    const { fetchImpl, calls } = bodyFetch(body);
    const events: AudioProgressEvent[] = [];
    const record = await installAudioModel({
      model: spec,
      modelsDir,
      fetchImpl,
      progressEveryMs: 0,
      onProgress: (e) => events.push(e),
      now: () => new Date("2026-12-21T00:00:00.000Z"),
    });
    assert.equal(calls(), 1);
    assert.equal(readFileSync(join(modelsDir, "whisper", "tiny.bin"), "utf8"), body);
    assert.equal(existsSync(join(modelsDir, "whisper", "tiny.bin.part")), false);
    assert.equal(record.installedAt, "2026-12-21T00:00:00.000Z");
    assert.deepEqual(readInstalled(modelsDir).models[spec.id], record);
    assert.deepEqual(
      events.map((e) => e.event).filter((e, i, a) => i === 0 || e !== a[i - 1]),
      ["model-start", "file-start", "file-progress", "file-done", "model-done"],
    );

    // second run: no download, skipped
    const again: AudioProgressEvent[] = [];
    await installAudioModel({ model: spec, modelsDir, fetchImpl, onProgress: (e) => again.push(e) });
    assert.equal(calls(), 1);
    assert.ok(again.some((e) => e.event === "file-skip"));
    // --force re-downloads
    await installAudioModel({ model: spec, modelsDir, fetchImpl, force: true });
    assert.equal(calls(), 2);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("installAudioModel: a sha256 mismatch throws AudioModelError and leaves no file behind", async () => {
  const dir = tempDir("skysuit-audio-models-bad-");
  try {
    const modelsDir = join(dir, "models", "audio");
    const spec = tinySpec("expected body");
    const { fetchImpl } = bodyFetch("tampered body");
    await assert.rejects(
      () => installAudioModel({ model: spec, modelsDir, fetchImpl }),
      (err: unknown) => err instanceof AudioModelError && /sha256/.test((err as Error).message),
    );
    assert.equal(existsSync(join(modelsDir, "whisper", "tiny.bin")), false);
    assert.equal(existsSync(join(modelsDir, "whisper", "tiny.bin.part")), false);
    assert.deepEqual(readInstalled(modelsDir).models, {});
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("audioModelStatus: missing → partial → installed from the files' sizes", () => {
  const dir = tempDir("skysuit-audio-status-");
  try {
    const modelsDir = join(dir, "models", "audio");
    const spec: AudioModelSpec = {
      ...tinySpec("abc"),
      files: [
        { path: "piper/a.onnx", url: "https://example.test/a", bytes: 3, sha256: sha("abc") },
        { path: "piper/a.onnx.json", url: "https://example.test/a.json", bytes: 3, sha256: sha("abc") },
      ],
    };
    assert.equal(audioModelStatus(spec, modelsDir).state, "missing");
    mkdirSync(join(modelsDir, "piper"), { recursive: true });
    writeFileSync(join(modelsDir, "piper", "a.onnx"), "abc");
    const partial = audioModelStatus(spec, modelsDir);
    assert.equal(partial.state, "partial");
    assert.deepEqual(partial.missing, ["piper/a.onnx.json"]);
    writeFileSync(join(modelsDir, "piper", "a.onnx.json"), "abc");
    const installed = audioModelStatus(spec, modelsDir);
    assert.equal(installed.state, "installed");
    assert.equal(installed.missing.length, 0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("wireAudioConfig: writes audio.asr (whisper-cli) + audio.tts (piper voices), keeps the rest, idempotent", () => {
  const dir = tempDir("skysuit-audio-config-");
  try {
    const root = dir;
    const configPath = join(root, "config", "skysuit.config.json");
    const modelsDir = join(root, "data", "models", "audio");
    writeInstalled(modelsDir, {
      version: 1,
      models: {
        "whisper-small": {
          id: "whisper-small",
          kind: "asr",
          engine: "whisper-cli",
          installedAt: "2026-12-21T00:00:00.000Z",
          files: [{ path: "whisper/ggml-small.bin", bytes: 1, sha256: sha("x") }],
        },
        "piper-en-amy": {
          id: "piper-en-amy",
          kind: "tts",
          engine: "piper",
          installedAt: "2026-12-21T00:00:00.000Z",
          files: [
            { path: "piper/en_US-amy-medium.onnx", bytes: 1, sha256: sha("x") },
            { path: "piper/en_US-amy-medium.onnx.json", bytes: 1, sha256: sha("x") },
          ],
        },
      },
    });
    // an existing config: audio.asr is a local endpoint, identity must survive
    mkdirSync(join(root, "config"), { recursive: true });
    writeFileSync(
      configPath,
      JSON.stringify({ preset: "local", identity: { name: "Skysuit", skin: "skysuit" }, audio: { asr: { engine: "endpoint", url: "http://127.0.0.1:8001/v1/audio/transcriptions" } } }, null, 2),
    );
    const first = wireAudioConfig({ root, configPath, modelsDir });
    assert.equal(first.changed, true);
    const written = JSON.parse(readFileSync(configPath, "utf8"));
    assert.deepEqual(written.identity, { name: "Skysuit", skin: "skysuit" });
    assert.deepEqual(written.audio.asr, {
      engine: "whisper-cli",
      modelPath: "./data/models/audio/whisper/ggml-small.bin",
      language: "auto",
    });
    assert.deepEqual(written.audio.tts, {
      engine: "piper",
      voices: [
        {
          id: "en_US-amy-medium",
          path: "./data/models/audio/piper/en_US-amy-medium.onnx",
          config: "./data/models/audio/piper/en_US-amy-medium.onnx.json",
        },
      ],
    });
    const second = wireAudioConfig({ root, configPath, modelsDir });
    assert.equal(second.changed, false);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("audioInstallEmitter: the done list is filled under --json too; human mode logs the line", () => {
  const lines: string[] = [];
  const errors: string[] = [];
  const sink = { log: (l: string) => lines.push(l), write: () => {}, error: (l: string) => errors.push(l) };

  // --json is what the Mac app spawns: `done` must grow or the done event and
  // the skysuit.config.json wiring after the loop never run (a regression guard).
  const json = audioInstallEmitter({ json: true, ...sink });
  json.emit({ event: "model-start", model: "whisper-small", kind: "asr", bytes: 10 });
  json.emit({ event: "model-done", model: "whisper-small", kind: "asr" });
  json.emit({ event: "model-done", model: "piper-en-amy", kind: "tts" });
  assert.deepEqual(json.done, ["whisper-small", "piper-en-amy"]);
  assert.equal(lines.length, 3);
  assert.deepEqual(JSON.parse(lines[1]!), { event: "model-done", model: "whisper-small", kind: "asr" });

  const human = audioInstallEmitter({ json: false, ...sink });
  human.emit({ event: "model-done", model: "piper-he-noa", kind: "tts" });
  assert.deepEqual(human.done, ["piper-he-noa"]);
  assert.equal(lines[3], "  ✓ piper-he-noa installed");

  const bad = audioInstallEmitter({ json: true, ...sink });
  bad.emit({ event: "model-error", model: "x", error: "boom" });
  assert.deepEqual(bad.done, []);
  assert.equal(errors.length, 0);
});

test("skysuit audio list --json prints the catalog states; an unknown install id exits 2", async () => {
  const dir = tempDir("skysuit-audio-cli-");
  try {
    const lines: string[] = [];
    const errors: string[] = [];
    const io = { log: (l: string) => lines.push(l), error: (l: string) => errors.push(l) };
    const rc = await audioCommand(parseArgs(["audio", "list", "--json", "--root", dir]), io);
    assert.equal(rc, 0);
    const parsed = JSON.parse(lines[0]!);
    assert.equal(parsed.models.length, AUDIO_MODELS.length);
    assert.equal(parsed.models[0].state, "missing");
    assert.ok(parsed.modelsDir.startsWith(dir));
    assert.equal(parsed.configPath, join(dir, "config", "skysuit.config.json"));

    const bad = await audioCommand(parseArgs(["audio", "install", "nope", "--root", dir]), io);
    assert.equal(bad, 2);
    assert.match(errors[0]!, /unknown audio model 'nope'/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("resolveAudioPaths: an app-bundle root resolves to the user's Skysuit home; a source root stays in place", () => {
  const bundle = tempDir("skysuit-bundle-root-");
  const source = tempDir("skysuit-source-root-");
  const home = tempDir("skysuit-home-");
  const prevHome = process.env.SKYSUIT_HOME;
  process.env.SKYSUIT_HOME = home;
  try {
    // a bundle's Resources: the shipped extras, no package.json
    mkdirSync(join(bundle, "skysuit", "packages"), { recursive: true });
    assert.equal(isBundledSkysuitRoot(bundle), true);
    const bundled = resolveAudioPaths({ root: bundle });
    assert.equal(bundled.root, home);
    assert.equal(bundled.configPath, join(home, "config", "skysuit.config.json"));
    assert.equal(bundled.modelsDir, join(home, "data", "models", "audio"));

    // a source checkout carries package.json + skysuit/packages ⇒ everything in place
    mkdirSync(join(source, "skysuit", "packages"), { recursive: true });
    writeFileSync(join(source, "package.json"), "{}\n");
    assert.equal(isBundledSkysuitRoot(source), false);
    const dev = resolveAudioPaths({ root: source });
    assert.equal(dev.root, source);
    assert.equal(dev.configPath, join(source, "config", "skysuit.config.json"));
    assert.equal(dev.modelsDir, join(source, "data", "models", "audio"));

    // an explicit --config is honoured even from a bundle
    const explicit = resolveAudioPaths({ root: bundle, configPath: join(bundle, "my.json") });
    assert.equal(explicit.configPath, join(bundle, "my.json"));

    assert.equal(skysuitUserHome({}), join(homedir(), ".skysuit"));
  } finally {
    if (prevHome === undefined) delete process.env.SKYSUIT_HOME;
    else process.env.SKYSUIT_HOME = prevHome;
    for (const d of [bundle, source, home]) rmSync(d, { recursive: true, force: true });
  }
});

test("installAudioModel works on a node with no global fetch — node:https fallback, follows a redirect ", async () => {
  const dir = tempDir("skysuit-audio-nofetch-");
  const body = "hello from a node without fetch";
  const server = createServer((req, res) => {
    if (req.url === "/redirect") {
      res.writeHead(302, { location: "/tiny.bin" });
      res.end();
      return;
    }
    if (req.url === "/tiny.bin") {
      res.writeHead(200, { "content-type": "application/octet-stream" });
      res.end(body);
      return;
    }
    res.writeHead(404);
    res.end();
  });
  await new Promise<void>((done) => server.listen(0, "127.0.0.1", () => done()));
  const { port } = server.address() as AddressInfo;
  const savedFetch = globalThis.fetch;
  try {
    // the shape that crashed: an old node has no global fetch at all
    (globalThis as { fetch?: unknown }).fetch = undefined;
    const modelsDir = join(dir, "models", "audio");
    const spec: AudioModelSpec = {
      ...tinySpec(body),
      files: [
        {
          path: "whisper/tiny.bin",
          url: `http://127.0.0.1:${port}/redirect`,
          bytes: Buffer.byteLength(body),
          sha256: sha(body),
        },
      ],
    };
    const record = await installAudioModel({ model: spec, modelsDir });
    assert.equal(readFileSync(join(modelsDir, "whisper", "tiny.bin"), "utf8"), body);
    assert.equal(record.id, spec.id);
    assert.equal(existsSync(join(modelsDir, "whisper", "tiny.bin.part")), false);

    // the fallback itself: status is real (404 is not ok), a dead host rejects
    const miss = await nodeHttpsFetch(`http://127.0.0.1:${port}/nope`);
    assert.equal(miss.ok, false);
    assert.equal(miss.status, 404);
    await assert.rejects(() => nodeHttpsFetch("http://127.0.0.1:1/none"));
  } finally {
    (globalThis as { fetch?: unknown }).fetch = savedFetch;
    await new Promise<void>((done) => server.close(() => done()));
    rmSync(dir, { recursive: true, force: true });
  }
});
