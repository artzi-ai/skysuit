/**
 * The audio models (listen + speak) — the catalog and the installer behind
 * `yarn skysuit audio …`.
 *
 * The app bundles the audio models to listen and speak; they are installable
 * via the CLI, and the app's UI triggers the same CLI call and follows its
 * progress to reflect it in the UI. For now the catalog holds the models known
 * to be good for this use case; later versions may offer additional/different
 * models for the wearer to select and quickly install from the app.
 *
 * The models land in `<root>/<directories.data>/models/audio/` and the ones
 * installed are recorded in `installed.json` there. For ASR the installer also
 * wires `audio.asr` in `config/skysuit.config.json` to the local whisper.cpp
 * (`whisper-cli`) backend so `yarn listen` transcribes with no separate server;
 * the TTS voices are recorded under `audio.tts` (engine: piper) — the Mac app
 * reads them from there.
 *
 * Everything here is plain node built-ins (the CLI is zero-dependency): node:http,
 * node:https, node:crypto, node:fs. Downloads stream to `<file>.part`, are verified
 * against the catalog's size + sha256, then renamed into place.
 *
 * The downloader does NOT assume a global `fetch`: the Mac app spawns whatever
 * `node` it finds on the machine, and a Node 16/17 has none — `options.fetchImpl ?? fetch`
 * then died as `ReferenceError: fetch is not defined`. A tiny node:https
 * fetch (status + streaming body, redirect-following) is the fallback.
 */
import { createHash } from "node:crypto";
import { get as httpGet, type IncomingMessage } from "node:http";
import { get as httpsGet } from "node:https";
import {
  accessSync,
  closeSync,
  constants,
  existsSync,
  mkdirSync,
  openSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  writeFileSync,
  writeSync,
} from "node:fs";
import { homedir } from "node:os";
import { dirname, join, relative, resolve } from "node:path";

export type AudioModelKind = "asr" | "tts";

export interface AudioModelFile {
  /** path inside `<data>/models/audio` */
  path: string;
  url: string;
  bytes: number;
  sha256: string;
}

export interface AudioModelSpec {
  /** catalog id (`skysuit audio install <id>`) */
  id: string;
  kind: AudioModelKind;
  label: string;
  description: string;
  /** the engine that runs it: whisper.cpp CLI / Piper CLI */
  engine: "whisper-cli" | "piper";
  license: string;
  /** the pick a bare `skysuit audio install` installs */
  default: boolean;
  files: AudioModelFile[];
  /** whisper: the `-l` language value for this model ("auto" = multilingual) */
  language?: string;
  /** piper: the voice id (the .onnx basename) the app names */
  voice?: string;
}

/**
 * The known-good picks, verified from source:
 *   - listen: mlx-whisper small (multilingual, auto language) — the same class
 *     as whisper.cpp `ggml-small.bin` (487.6 MB, MIT weights)
 *   - speak: Piper `en_US-amy-medium` (the English voice) + the Hebrew
 *     `he_IL-noa-medium` (CC-BY-4.0, thewh1teagle/piper-he-noa)
 * Sizes and sha256 are the Hugging Face LFS oids of the published files.
 */
export const AUDIO_MODELS: AudioModelSpec[] = [
  {
    id: "whisper-small",
    kind: "asr",
    label: "Whisper small — multilingual (whisper.cpp ggml)",
    description: "Local speech recognition, no server: English + Hebrew, auto language.",
    engine: "whisper-cli",
    license: "MIT (OpenAI Whisper weights)",
    default: true,
    language: "auto",
    files: [
      {
        path: "whisper/ggml-small.bin",
        url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin",
        bytes: 487601967,
        sha256: "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b",
      },
    ],
  },
  {
    id: "piper-en-amy",
    kind: "tts",
    label: "Piper English — amy (medium)",
    description: "Local English speech (22 kHz), Piper VITS medium.",
    engine: "piper",
    license: "Piper voice — see its MODEL_CARD (mimic3-voices dataset)",
    default: true,
    voice: "en_US-amy-medium",
    files: [
      {
        path: "piper/en_US-amy-medium.onnx",
        url: "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/amy/medium/en_US-amy-medium.onnx",
        bytes: 63221984,
        sha256: "cf9ccdec59f05adee47173f6fb4d89e8b0c5f30c178748d2572fe4efd1d2724c",
      },
      {
        path: "piper/en_US-amy-medium.onnx.json",
        url: "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/amy/medium/en_US-amy-medium.onnx.json",
        bytes: 6289,
        sha256: "27490c2197e3e7b566b051fc0b1dae21200e72b44c209731419effdbbe0789e5",
      },
    ],
  },
  {
    id: "piper-he-noa",
    kind: "tts",
    label: "Piper Hebrew — noa (medium)",
    description: "Local Hebrew speech (female, 22 kHz), the default Hebrew Piper voice.",
    engine: "piper",
    license: "CC-BY-4.0 (thewh1teagle/piper-he-noa)",
    default: true,
    voice: "he_IL-noa-medium",
    files: [
      {
        path: "piper/he_IL-noa-medium.onnx",
        url: "https://huggingface.co/thewh1teagle/piper-he-noa/resolve/main/he_IL-noa-medium.onnx",
        bytes: 77056101,
        sha256: "83b18c0b8fad6ac00fcea5c5bdf3c1fdbec182f9eadad9f97bc423ab4e22be7d",
      },
      {
        path: "piper/he_IL-noa-medium.onnx.json",
        url: "https://huggingface.co/thewh1teagle/piper-he-noa/resolve/main/he_IL-noa-medium.onnx.json",
        bytes: 5048,
        sha256: "109a7a2a0739061510f318d987e81c27ba81ca57c9303444298f712f71b1082c",
      },
    ],
  },
];

export function modelById(id: string): AudioModelSpec | undefined {
  return AUDIO_MODELS.find((m) => m.id === id);
}

/** The models a bare `skysuit audio install` installs. */
export function defaultAudioModels(): AudioModelSpec[] {
  return AUDIO_MODELS.filter((m) => m.default);
}

// ---- installed manifest ----------------------------------------------------

export interface InstalledAudioModelFile {
  path: string;
  bytes: number;
  sha256: string;
}

export interface InstalledAudioModel {
  id: string;
  kind: AudioModelKind;
  engine: string;
  installedAt: string;
  files: InstalledAudioModelFile[];
}

export interface AudioModelManifest {
  version: 1;
  models: Record<string, InstalledAudioModel>;
}

export const INSTALLED_FILENAME = "installed.json";

export function installedPath(modelsDir: string): string {
  return join(modelsDir, INSTALLED_FILENAME);
}

export function readInstalled(modelsDir: string): AudioModelManifest {
  const file = installedPath(modelsDir);
  if (!existsSync(file)) return { version: 1, models: {} };
  try {
    const raw = JSON.parse(readFileSync(file, "utf8")) as Partial<AudioModelManifest>;
    const models = raw && typeof raw.models === "object" && raw.models !== null ? raw.models : {};
    return { version: 1, models };
  } catch {
    // an unreadable manifest is not an installed model — start clean, the files are re-checked
    return { version: 1, models: {} };
  }
}

export function writeInstalled(modelsDir: string, manifest: AudioModelManifest): void {
  mkdirSync(modelsDir, { recursive: true });
  const file = installedPath(modelsDir);
  const tmp = `${file}.tmp-${process.pid}`;
  writeFileSync(tmp, `${JSON.stringify(manifest, null, 2)}\n`);
  renameSync(tmp, file);
}

// ---- state -----------------------------------------------------------------

export type AudioModelState = "installed" | "partial" | "missing";

export interface AudioModelStatus {
  id: string;
  kind: AudioModelKind;
  label: string;
  engine: string;
  /** installed = every file present at its catalog size */
  state: AudioModelState;
  bytes: number;
  totalBytes: number;
  /** files that are not on disk at the catalog size */
  missing: string[];
  default: boolean;
}

const fileSize = (path: string): number | null => {
  try {
    return statSync(path).size;
  } catch {
    return null;
  }
};

/** The state of a model from its files on disk (sizes, not a re-hash — the sha was checked at install). */
export function audioModelStatus(model: AudioModelSpec, modelsDir: string): AudioModelStatus {
  let totalBytes = 0;
  let bytes = 0;
  const missing: string[] = [];
  for (const file of model.files) {
    totalBytes += file.bytes;
    const size = fileSize(join(modelsDir, file.path));
    if (size === file.bytes) {
      bytes += size;
    } else {
      missing.push(file.path);
      if (size !== null) bytes += Math.min(size, file.bytes);
    }
  }
  const state: AudioModelState = missing.length === 0 ? "installed" : bytes > 0 ? "partial" : "missing";
  return {
    id: model.id,
    kind: model.kind,
    label: model.label,
    engine: model.engine,
    state,
    bytes,
    totalBytes,
    missing,
    default: model.default,
  };
}

// ---- install ---------------------------------------------------------------

export type AudioProgressEvent =
  | { event: "model-start"; model: string; kind: AudioModelKind; bytes: number }
  | { event: "file-start"; model: string; file: string; totalBytes: number }
  | { event: "file-progress"; model: string; file: string; bytes: number; totalBytes: number; percent: number }
  | { event: "file-skip"; model: string; file: string; bytes: number }
  | { event: "file-done"; model: string; file: string; bytes: number }
  | { event: "model-done"; model: string; kind: AudioModelKind }
  | { event: "model-error"; model: string; error: string };

/** What the downloader needs from a fetch: the status and a streaming body. */
export type AudioFetchResponse = {
  ok: boolean;
  status: number;
  body: { getReader(): { read(): Promise<{ done: boolean; value?: Uint8Array }> } } | null;
};

export type AudioFetch = (
  url: string,
  init?: { redirect?: "follow" | "manual" | "error" },
) => Promise<AudioFetchResponse>;

/** One pull-based reader over a node:http(s) IncomingMessage (the `.getReader()` shape downloadFile uses). */
function incomingReader(res: IncomingMessage): { read(): Promise<{ done: boolean; value?: Uint8Array }> } {
  const queue: Uint8Array[] = [];
  let ended = false;
  let failure: Error | null = null;
  let wake: (() => void) | null = null;
  const ping = (): void => {
    const w = wake;
    wake = null;
    w?.();
  };
  res.on("data", (chunk: Buffer) => {
    queue.push(chunk);
    ping();
  });
  res.on("end", () => {
    ended = true;
    ping();
  });
  res.on("error", (error: Error) => {
    failure = error;
    ping();
  });
  return {
    async read() {
      for (;;) {
        if (queue.length > 0) return { done: false, value: queue.shift()! };
        if (failure) throw failure;
        if (ended) return { done: true };
        await new Promise<void>((resolvePromise) => {
          wake = resolvePromise;
        });
      }
    },
  };
}

/**
 * A fetch built on node:http / node:https — status + streaming body, following up to
 * `hops` redirects. Used when the running node has no global fetch (Node < 18).
 */
export function nodeHttpsFetch(url: string, init?: { redirect?: "follow" | "manual" | "error" }, hops = 5): Promise<AudioFetchResponse> {
  return new Promise((resolvePromise, rejectPromise) => {
    const get = url.startsWith("https:") ? httpsGet : httpGet;
    const req = get(url, (res) => {
      const status = res.statusCode ?? 0;
      const location = res.headers.location;
      if (status >= 300 && status < 400 && location && init?.redirect !== "manual" && hops > 0) {
        res.resume();
        resolvePromise(nodeHttpsFetch(new URL(location, url).toString(), init, hops - 1));
        return;
      }
      resolvePromise({
        ok: status >= 200 && status < 300,
        status,
        body: { getReader: () => incomingReader(res) },
      });
    });
    req.on("error", rejectPromise);
  });
}

/** The runtime's global fetch when it has one, else our node:https fallback. */
function defaultFetch(): AudioFetch {
  const globalFetch = (globalThis as { fetch?: AudioFetch }).fetch;
  if (typeof globalFetch === "function") return globalFetch;
  return (url, init) => nodeHttpsFetch(url, init);
}

export interface InstallAudioModelOptions {
  model: AudioModelSpec;
  /** `<data>/models/audio` */
  modelsDir: string;
  fetchImpl?: AudioFetch;
  onProgress?: (event: AudioProgressEvent) => void;
  /** re-download even when the file is already there and valid */
  force?: boolean;
  /** clock seam (tests) */
  now?: () => Date;
  /** how often file-progress fires (ms) — default 200 */
  progressEveryMs?: number;
}

export class AudioModelError extends Error {}

async function sha256File(path: string): Promise<string> {
  const hash = createHash("sha256");
  const { createReadStream } = await import("node:fs");
  await new Promise<void>((resolvePromise, rejectPromise) => {
    const stream = createReadStream(path);
    stream.on("data", (chunk) => hash.update(chunk));
    stream.on("error", rejectPromise);
    stream.on("end", () => resolvePromise());
  });
  return hash.digest("hex");
}

async function downloadFile(
  url: string,
  target: string,
  expected: { bytes: number; sha256: string },
  opts: {
    fetchImpl: AudioFetch;
    onBytes?: (bytes: number) => void;
  },
): Promise<void> {
  const response = await opts.fetchImpl(url, { redirect: "follow" });
  if (!response.ok) throw new AudioModelError(`download failed: HTTP ${response.status} for ${url}`);
  const body = response.body;
  if (!body) throw new AudioModelError(`download failed: empty response body for ${url}`);
  mkdirSync(dirname(target), { recursive: true });
  const part = `${target}.part`;
  const hash = createHash("sha256");
  const fd = openSync(part, "w");
  let bytes = 0;
  try {
    const reader = body.getReader();
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value || value.byteLength === 0) continue;
      writeSync(fd, value);
      hash.update(value);
      bytes += value.byteLength;
      opts.onBytes?.(bytes);
    }
  } catch (error) {
    closeSync(fd);
    rmSync(part, { force: true });
    throw error instanceof AudioModelError ? error : new AudioModelError(`download failed for ${url}: ${(error as Error).message}`);
  }
  closeSync(fd);
  const digest = hash.digest("hex");
  if (bytes !== expected.bytes) {
    rmSync(part, { force: true });
    throw new AudioModelError(`${target}: size ${bytes} != expected ${expected.bytes} — download incomplete or changed upstream`);
  }
  if (digest !== expected.sha256) {
    rmSync(part, { force: true });
    throw new AudioModelError(`${target}: sha256 ${digest} != expected ${expected.sha256}`);
  }
  renameSync(part, target);
}

/**
 * Download + verify one model into the models dir and record it in the
 * manifest. A file already on disk at the catalog size AND sha256 is skipped
 * (unless `force`). Throws AudioModelError on a bad size/sha; the caller emits
 * `model-error`.
 */
export async function installAudioModel(options: InstallAudioModelOptions): Promise<InstalledAudioModel> {
  const { model, modelsDir } = options;
  const fetchImpl = options.fetchImpl ?? defaultFetch();
  const now = options.now ?? (() => new Date());
  const emit = options.onProgress ?? (() => {});
  const progressEveryMs = options.progressEveryMs ?? 200;
  const totalBytes = model.files.reduce((sum, f) => sum + f.bytes, 0);
  emit({ event: "model-start", model: model.id, kind: model.kind, bytes: totalBytes });

  const installedFiles: InstalledAudioModelFile[] = [];
  for (const file of model.files) {
    const target = join(modelsDir, file.path);
    const existing = fileSize(target);
    if (!options.force && existing === file.bytes) {
      const digest = await sha256File(target);
      if (digest === file.sha256) {
        emit({ event: "file-skip", model: model.id, file: file.path, bytes: file.bytes });
        installedFiles.push({ path: file.path, bytes: file.bytes, sha256: file.sha256 });
        continue;
      }
    }
    emit({ event: "file-start", model: model.id, file: file.path, totalBytes: file.bytes });
    let lastEmit = 0;
    await downloadFile(
      file.url,
      target,
      { bytes: file.bytes, sha256: file.sha256 },
      {
        fetchImpl,
        onBytes: (bytes) => {
          const at = Date.now();
          if (at - lastEmit < progressEveryMs && bytes < file.bytes) return;
          lastEmit = at;
          emit({
            event: "file-progress",
            model: model.id,
            file: file.path,
            bytes,
            totalBytes: file.bytes,
            percent: file.bytes > 0 ? Math.round((bytes / file.bytes) * 1000) / 10 : 0,
          });
        },
      },
    );
    emit({ event: "file-done", model: model.id, file: file.path, bytes: file.bytes });
    installedFiles.push({ path: file.path, bytes: file.bytes, sha256: file.sha256 });
  }

  const record: InstalledAudioModel = {
    id: model.id,
    kind: model.kind,
    engine: model.engine,
    installedAt: now().toISOString(),
    files: installedFiles,
  };
  const manifest = readInstalled(modelsDir);
  manifest.models[model.id] = record;
  writeInstalled(modelsDir, manifest);
  emit({ event: "model-done", model: model.id, kind: model.kind });
  return record;
}

// ---- config wiring ---------------------------------------------------------

/** `<root>/<data>/models/audio` */
export function audioModelsDir(root: string, dataDir: string): string {
  return resolve(root, dataDir, "models", "audio");
}

function configDataDir(root: string, configPath: string): string {
  if (!existsSync(configPath)) return "./data";
  try {
    const raw = JSON.parse(readFileSync(configPath, "utf8")) as { directories?: { data?: string } };
    return raw?.directories?.data ?? "./data";
  } catch {
    return "./data";
  }
}

function relativeToRoot(root: string, abs: string): string {
  const rel = relative(root, abs);
  return rel.startsWith(".") ? rel : `./${rel}`;
}

type Plain = Record<string, unknown>;
const isPlain = (v: unknown): v is Plain => typeof v === "object" && v !== null && !Array.isArray(v);

/** Write `audio.asr` / `audio.tts` into skysuit.config.json from the installed models. */
export function wireAudioConfig(opts: { root: string; configPath: string; modelsDir: string }): {
  changed: boolean;
  asr?: Plain;
  tts?: Plain;
} {
  const { root, configPath, modelsDir } = opts;
  const existing: Plain = existsSync(configPath)
    ? (() => {
        const raw: unknown = JSON.parse(readFileSync(configPath, "utf8"));
        if (!isPlain(raw)) throw new AudioModelError(`${configPath}: config must be a JSON object`);
        return raw;
      })()
    : { preset: "local" };
  const audio: Plain = isPlain(existing.audio) ? { ...existing.audio } : {};

  const installed = readInstalled(modelsDir);
  const asrSpec = AUDIO_MODELS.find((m) => m.kind === "asr" && installed.models[m.id]);
  const ttsSpecs = AUDIO_MODELS.filter((m) => m.kind === "tts" && installed.models[m.id]);

  if (asrSpec) {
    const file = asrSpec.files[0]!;
    // keep the user's spoken-language constraint across a re-wire
    const prevAsr = isPlain(audio.asr) ? audio.asr : {};
    const languages = Array.isArray(prevAsr.languages) ? prevAsr.languages : undefined;
    audio.asr = {
      engine: "whisper-cli",
      modelPath: relativeToRoot(root, join(modelsDir, file.path)),
      ...(asrSpec.language ? { language: asrSpec.language } : {}),
      ...(languages && languages.length ? { languages } : {}),
    };
  }
  if (ttsSpecs.length) {
    audio.tts = {
      engine: "piper",
      voices: ttsSpecs.map((m) => {
        const onnx = m.files.find((f) => f.path.endsWith(".onnx")) ?? m.files[0]!;
        const meta = m.files.find((f) => f.path.endsWith(".onnx.json"));
        return {
          id: m.voice ?? m.id,
          path: relativeToRoot(root, join(modelsDir, onnx.path)),
          ...(meta ? { config: relativeToRoot(root, join(modelsDir, meta.path)) } : {}),
        };
      }),
    };
  }

  const next: Plain = { ...existing, audio };

  const nextText = `${JSON.stringify(next, null, 2)}\n`;
  const prevText = existsSync(configPath) ? readFileSync(configPath, "utf8") : "";
  if (nextText === prevText) return { changed: false, ...(audio.asr ? { asr: audio.asr as Plain } : {}), ...(audio.tts ? { tts: audio.tts as Plain } : {}) };
  mkdirSync(dirname(configPath), { recursive: true });
  const tmp = `${configPath}.tmp-${process.pid}`;
  writeFileSync(tmp, nextText);
  renameSync(tmp, configPath);
  return { changed: true, ...(audio.asr ? { asr: audio.asr as Plain } : {}), ...(audio.tts ? { tts: audio.tts as Plain } : {}) };
}

// ---- engine binaries -------------------------------------------------------

export interface EngineBinaryStatus {
  whisperCli: string | null;
  piper: string | null;
}

function which(binary: string): string | null {
  const pathEnv = process.env.PATH ?? "";
  for (const dir of pathEnv.split(":")) {
    if (!dir) continue;
    const candidate = join(dir, binary);
    try {
      accessSync(candidate, constants.X_OK);
      return candidate;
    } catch {
      // not here
    }
  }
  return null;
}

/** Where the two engine binaries are, if they are installed on this machine. */
export function engineBinaryStatus(): EngineBinaryStatus {
  const home = process.env.HOME ?? "";
  const whisper = which("whisper-cli");
  const piper = which("piper") ?? (home && existsSync(join(home, "Library", "Python", "3.9", "bin", "piper")) ? join(home, "Library", "Python", "3.9", "bin", "piper") : null);
  return { whisperCli: whisper, piper };
}

// ---- helpers ---------------------------------------------------------------

export function formatBytes(n: number): string {
  if (n >= 1e9) return `${(n / 1e9).toFixed(2)} GB`;
  if (n >= 1e6) return `${(n / 1e6).toFixed(1)} MB`;
  if (n >= 1e3) return `${(n / 1e3).toFixed(0)} kB`;
  return `${n} B`;
}

/**
 * The user's private Skysuit home — `~/.skysuit` (SKYSUIT_HOME overrides). The Mac app keeps
 * its config, skins and data there when it runs from an app bundle (`SkysuitPaths.userHome()`).
 */
export function skysuitUserHome(env: Record<string, string | undefined> = process.env): string {
  const override = env.SKYSUIT_HOME;
  return override && override.trim() ? resolve(override) : join(homedir(), ".skysuit");
}

/**
 * Is `root` an app bundle's Resources (`Skysuit.app/Contents/Resources`) rather than a source
 * checkout? A bundle carries the shipped extras (`skysuit/packages/…`) and no package.json; a
 * checkout has both. Mirrors `SkysuitPaths.isBundledRoot` in the Mac app.
 */
export function isBundledSkysuitRoot(root: string): boolean {
  return existsSync(join(root, "skysuit", "packages")) && !existsSync(join(root, "package.json"));
}

/**
 * Where the audio models live. A source root keeps everything in place (`<root>/config/…`,
 * `<root>/data/models/audio`); an app-bundle root is read-only-ish, so config + data resolve
 * into the user's Skysuit home (`~/.skysuit`), which is where the Mac app reads them.
 */
export function resolveAudioPaths(opts: { root: string; configPath?: string }): {
  root: string;
  configPath: string;
  dataDir: string;
  modelsDir: string;
} {
  const given = resolve(opts.root);
  const root = isBundledSkysuitRoot(given) ? skysuitUserHome() : given;
  const configPath = resolve(opts.configPath ?? join(root, "config", "skysuit.config.json"));
  const dataDir = configDataDir(root, configPath);
  return { root, configPath, dataDir, modelsDir: audioModelsDir(root, dataDir) };
}
