import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { randomUUID } from "node:crypto";
import { availableParallelism, tmpdir } from "node:os";
import { join } from "node:path";
import type { AsrEngine, AsrResult } from "@skysuit/contracts";
import { normalizeLanguageCode, scriptLanguage } from "./language.js";

/**
 * The ASR seam (hear the room): an utterance WAV in, text out. Two local
 * backends ship here — whisper.cpp on the command line (self-contained, no
 * server) and an OpenAI-compatible /v1/audio/transcriptions endpoint (e.g.
 * WhisperLiveKit on :8001, or any compatible server).
 */

interface RunResult {
  code: number | null;
  stdout: string;
  stderr: string;
}

function run(binary: string, args: string[], timeoutMs: number): Promise<RunResult> {
  return new Promise((resolve, reject) => {
    const child = spawn(binary, args, { stdio: ["ignore", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error(`${binary} timed out after ${timeoutMs} ms`));
    }, timeoutMs);
    child.stdout.on("data", (part: Buffer) => {
      stdout += part.toString("utf8");
    });
    child.stderr.on("data", (part: Buffer) => {
      stderr += part.toString("utf8");
    });
    child.on("error", (error) => {
      clearTimeout(timer);
      reject(new Error(`cannot run ${binary}: ${error.message}`));
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({ code, stdout, stderr });
    });
  });
}

export interface WhisperCliOptions {
  /** path to a ggml whisper model, e.g. ~/.cache/.../ggml-small.en.bin */
  modelPath: string;
  /** the whisper.cpp CLI binary (default: whisper-cli, resolved on PATH) */
  binary?: string;
  /** spoken language passed to -l (default: en) */
  language?: string;
  /**
   * the spoken languages the listener accepts (ISO 639-1, e.g. ["en", "he"]).
   * Absent/empty ⇒ no constraint (whisper's own -l). One ⇒ passed to -l directly.
   * Several ⇒ auto-detect (`-l auto -oj`) and a detected language outside the set
   * is re-transcribed in an allowed one.
   */
  languages?: string[];
  threads?: number;
  /** kill a slow transcription after this long (default 60 s) */
  timeoutMs?: number;
  /** how long a live partial caption may take before it is killed (default 15 s — a partial is stale long before the final's 60 s) */
  interimTimeoutMs?: number;
  /**
   * how many whisper-cli children may run at once (default 1). A 15 s-capped
   * utterance every 15 s needs ONE worker; five stacked children on a 9-vCPU
   * VM oversubscribed it 25-27 load and made transcripts land 2 m 34 s late
   * — the rest queue, and an interim drops.
   */
  maxConcurrent?: number;
  tmpDir?: string;
}

/**
 * The allowed language list: lowercase ISO 639-1 codes, no duplicates; the
 * literal "auto" and empty entries drop out (an unconstrained setting).
 */
export function normalizeLanguages(languages: readonly string[] | undefined): string[] {
  const out: string[] = [];
  for (const raw of languages ?? []) {
    const code = normalizeLanguageCode(String(raw ?? "").trim());
    if (!code) continue;
    if (!out.includes(code)) out.push(code);
  }
  return out;
}

/** The languages written in Latin script — the fallback pick reads the transcript's script. */
const LATIN_SCRIPT_LANGUAGES = new Set([
  "en", "es", "fr", "de", "it", "pt", "nl", "sv", "no", "nb", "nn", "da", "fi", "is",
  "pl", "cs", "sk", "hu", "ro", "hr", "sl", "ca", "eu", "gl", "af", "sw", "tl", "vi",
  "id", "ms", "tr", "et", "lv", "lt", "cy", "ga", "sq", "bs",
]);

/**
 * Which allowed language to re-transcribe in when whisper's auto-detected
 * language is outside the allowed set: the allowed language matching the
 * transcript's own script first (Hebrew letters → he), else a Latin-script
 * allowed language (an English clip mis-detected as Russian comes back
 * Cyrillic; re-running in `en` is the cure), else the first allowed one.
 */
export function pickAllowedLanguage(text: string, allowed: readonly string[]): string {
  const script = scriptLanguage(text);
  if (script && allowed.includes(script)) return script;
  const latin = allowed.find((l) => LATIN_SCRIPT_LANGUAGES.has(l));
  return latin ?? allowed[0] ?? "en";
}

/** Local ASR through the whisper.cpp CLI — no server, a model file per install. */
export class WhisperCliAsr implements AsrEngine {
  readonly id = "whisper-cli";
  private readonly binary: string;
  private readonly modelPath: string;
  private readonly language?: string;
  private readonly languages: string[];
  private readonly threads?: number;
  private readonly timeoutMs: number;
  private readonly interimTimeoutMs: number;
  private readonly maxConcurrent: number;
  private readonly tmpDir: string;
  /** whisper-cli children running now, and the finals waiting for a slot */
  private active = 0;
  private readonly waiters: Array<() => void> = [];

  constructor(options: WhisperCliOptions) {
    if (!options?.modelPath || !options.modelPath.trim()) {
      throw new Error("WhisperCliAsr needs a modelPath (a ggml whisper model, e.g. ggml-small.en.bin)");
    }
    this.modelPath = options.modelPath;
    this.binary = options.binary ?? "whisper-cli";
    this.language = options.language;
    this.languages = normalizeLanguages(options.languages);
    if (options.threads !== undefined) this.threads = options.threads;
    this.timeoutMs = options.timeoutMs ?? 60_000;
    this.interimTimeoutMs = options.interimTimeoutMs ?? 15_000;
    this.maxConcurrent = Math.max(1, Math.floor(options.maxConcurrent ?? 1));
    this.tmpDir = options.tmpDir ?? tmpdir();
  }

  /** Take a whisper slot; resolves when the slot is this call's to use. */
  private async acquire(): Promise<void> {
    if (this.active < this.maxConcurrent) {
      this.active += 1;
      return;
    }
    await new Promise<void>((resolve) => this.waiters.push(resolve));
  }

  /** Free a slot, handing it straight to the next waiter (or letting it go). */
  private release(): void {
    const next = this.waiters.shift();
    if (next) next();
    else this.active = Math.max(0, this.active - 1);
  }

  async transcribe(wav: Uint8Array, options?: { language?: string; interim?: boolean }): Promise<AsrResult> {
    const interim = options?.interim === true;
    // A LIVE PARTIAL DOES NOT QUEUE: every whisper slot is busy, so a slot-freed
    // partial lands after the utterance already moved on (or closed) — drop it
    // now; the next tick of the open utterance (or its final) carries the words.
    // The check is synchronous with the mkdtemp/write/spawn below (no await in
    // between), so it cannot race another acquire.
    if (interim && this.active >= this.maxConcurrent) return { text: "" };
    const dir = mkdtempSync(join(this.tmpDir, "skysuit-asr-"));
    try {
      const wavPath = join(dir, `utterance-${randomUUID()}.wav`);
      writeFileSync(wavPath, wav);
      const requested = options?.language?.trim() || this.language?.trim() || undefined;
      // an explicit, fixed language (options or config) always wins and passes straight to -l
      const fixed = requested && requested.toLowerCase() !== "auto" ? requested : undefined;
      if (fixed) return await this.transcribeFixed(wavPath, fixed, interim);
      if (this.languages.length === 1) return await this.transcribeFixed(wavPath, this.languages[0]!, interim);
      if (this.languages.length > 1) return await this.transcribeConstrained(wavPath, this.languages, dir, interim);
      return await this.transcribeFixed(wavPath, requested ?? "en", interim);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  }

  private async runWhisper(wavPath: string, language: string, extra: string[] = [], interim = false): Promise<string> {
    const args = ["-m", this.modelPath, "-f", wavPath, "-nt", "-np", "-l", language, ...extra];
    const threads = this.threadsValue();
    if (threads !== undefined) args.push("-t", String(threads));
    await this.acquire();
    let result: RunResult;
    try {
      const timeout = interim ? Math.min(this.timeoutMs, this.interimTimeoutMs) : this.timeoutMs;
      result = await run(this.binary, args, timeout);
    } finally {
      this.release();
    }
    if (result.code !== 0) {
      throw new Error(`whisper-cli exited ${result.code}: ${result.stderr.trim().slice(-300)}`);
    }
    return result.stdout
      .replace(/\r/g, "")
      .split("\n")
      .map((line) => line.trim())
      .filter(Boolean)
      .join(" ")
      .replace(/\s+/g, " ")
      .trim();
  }

  /**
   * whisper's own default is min(4, cpus); with the children capped at one, the
   * remaining cores are free — use them unless the config pins `threads`.
   */
  private threadsValue(): number | undefined {
    if (this.threads !== undefined) return this.threads;
    return Math.max(1, Math.min(8, availableParallelism() - 1));
  }

  private async transcribeFixed(wavPath: string, language: string, interim = false): Promise<AsrResult> {
    const text = await this.runWhisper(wavPath, language, [], interim);
    return { text, language };
  }

  /**
   * Several allowed languages: auto-detect with `-oj` (its JSON carries the
   * detected language), accept a detected language inside the set, and
   * re-transcribe in an allowed one when it lands outside (whisper-cli takes
   * ONE `-l` per call — `-l auto` once mis-read short clips as Russian).
   */
  private async transcribeConstrained(
    wavPath: string,
    allowed: string[],
    dir: string,
    interim = false,
  ): Promise<AsrResult> {
    const jsonBase = join(dir, "detect");
    const text = await this.runWhisper(wavPath, "auto", ["-oj", "-of", jsonBase], interim);
    let detected: string | undefined;
    try {
      const body = JSON.parse(readFileSync(`${jsonBase}.json`, "utf8")) as { result?: { language?: unknown } };
      detected = normalizeLanguageCode(body?.result?.language);
    } catch {
      detected = undefined;
    }
    if (detected && allowed.includes(detected)) return { text, language: detected };
    const pick = pickAllowedLanguage(text, allowed);
    const second = await this.runWhisper(wavPath, pick, [], interim);
    return { text: second, language: pick };
  }
}

export interface HttpAsrOptions {
  /** transcription endpoint (default: a local WhisperLiveKit REST door) */
  url?: string;
  /** optional `model` form field */
  model?: string;
  language?: string;
  /** bearer token, for a cloud OpenAI-compatible endpoint */
  apiKey?: string;
  headers?: Record<string, string>;
  timeoutMs?: number;
  /** test seam */
  fetch?: typeof fetch;
}

/** ASR over an OpenAI-compatible /v1/audio/transcriptions endpoint (multipart WAV). */
export class OpenAiCompatibleAsr implements AsrEngine {
  readonly id: string;
  private readonly url: string;
  private readonly model?: string;
  private readonly language?: string;
  private readonly apiKey?: string;
  private readonly headers: Record<string, string>;
  private readonly timeoutMs: number;
  private readonly fetchImpl: typeof fetch;

  constructor(options: HttpAsrOptions = {}, id = "whisper-http") {
    this.id = id;
    this.url = options.url ?? "http://127.0.0.1:8001/v1/audio/transcriptions";
    if (options.model !== undefined) this.model = options.model;
    if (options.language !== undefined) this.language = options.language;
    if (options.apiKey !== undefined) this.apiKey = options.apiKey;
    this.headers = options.headers ?? {};
    this.timeoutMs = options.timeoutMs ?? 30_000;
    this.fetchImpl = options.fetch ?? fetch;
  }

  async transcribe(wav: Uint8Array, options?: { language?: string }): Promise<AsrResult> {
    const form = new FormData();
    form.append("file", new Blob([wav], { type: "audio/wav" }), "utterance.wav");
    if (this.model) form.append("model", this.model);
    const language = options?.language ?? this.language;
    if (language) form.append("language", language);
    const headers: Record<string, string> = { ...this.headers };
    if (this.apiKey) headers.authorization = `Bearer ${this.apiKey}`;
    const response = await this.fetchImpl(this.url, {
      method: "POST",
      body: form,
      headers,
      signal: AbortSignal.timeout(this.timeoutMs),
    });
    if (!response.ok) {
      const detail = (await response.text()).slice(0, 200);
      throw new Error(`ASR ${response.status}: ${detail}`);
    }
    const body = (await response.json()) as { text?: unknown };
    return { text: String(body?.text ?? "").trim(), ...(language ? { language } : {}) };
  }
}

/** The empty engine — refuses by name with the two remedies. */
export class NullAsr implements AsrEngine {
  readonly id = "null";

  async transcribe(): Promise<never> {
    throw new Error(
      "no ASR engine configured — use WhisperCliAsr (local whisper-cli + a ggml model) or OpenAiCompatibleAsr (/v1/audio/transcriptions)",
    );
  }
}
