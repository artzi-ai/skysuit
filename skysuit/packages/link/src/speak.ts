import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { SkinVoice } from "@skysuit/contracts";

/**
 * THE PHONE'S MOUTH IN THE MAC'S VOICE — the iPhone speaks the agent's lines
 * in the same voice configured on the computer:
 *
 * The phone used `AVSpeechSynthesizer` with the stock en-US voice, which is NOT
 * the voice the Mac speaks the agent's lines in (the Mac's `say` — the system
 * Spoken Content voice, a Siri voice iOS does not expose to apps). So the Mac
 * renders the line with the SAME argv the Mac app's `SuitVoice` uses
 * (`sayArguments`: `-v <say>`, `-r <rate>`, `[[pbas N]]` pitch) and the phone
 * plays the returned WAV.
 *
 * The speech text is the SPOKEN form: the Mac app's `spokenForm` — the
 * pronunciation aliases (config identity.pronunciations) applied on word
 * boundaries (a possessive `<name>'s` is aliased too; a longer word that merely
 * starts with the name is untouched), the same the Mac voice hears.
 */

export type PronunciationAlias = { written: string; spoken: string };

/** The text handed to the voice: word-boundary pronunciation aliases (config identity.pronunciations). */
export function spokenForm(text: string, aliases: PronunciationAlias[] = []): string {
  let out = text;
  for (const alias of aliases) {
    const re = new RegExp(`\\b${alias.written.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\b`, "gi");
    out = out.replace(re, alias.spoken);
  }
  return out;
}

/**
 * `say` argv for a skin's voice — the same shape as `sayArguments()` in
 * `skysuit/packages/host/src/impls.ts` and `SuitVoice.sayArguments` in the Mac app:
 * `-v <voice>`, `-r <rate>` and a `[[pbas N]]` pitch-base prefix on the text.
 * An empty voice = plain `say`.
 */
export function sayArguments(text: string, voice?: SkinVoice | null): string[] {
  const args: string[] = [];
  if (voice?.say) args.push("-v", voice.say);
  if (typeof voice?.rate === "number" && Number.isFinite(voice.rate) && voice.rate > 0) {
    args.push("-r", String(Math.round(voice.rate)));
  }
  const pitch = voice?.pitch;
  args.push(typeof pitch === "number" && Number.isFinite(pitch) ? `[[pbas ${Math.round(pitch)}]] ${text}` : text);
  return args;
}

const BRIDGE_DEFAULT_URL = "http://127.0.0.1:8991";
const BRIDGE_DEFAULT_VOICE = "en_US-ryan-high";
const CHATTERBOX_DEFAULT_URL = "http://127.0.0.1:10301";

/** macOS `say` → a WAV buffer (bounded: a hung `say` is killed at `timeoutMs`). */
export function renderSay(text: string, voice?: SkinVoice | null, timeoutMs = 20_000): Promise<Buffer> {
  if (process.platform !== "darwin") {
    return Promise.reject(new Error("the Mac's say is only available on macOS"));
  }
  return new Promise((resolve, reject) => {
    const dir = mkdtempSync(join(tmpdir(), "skysuit-say-"));
    const out = join(dir, "line.wav");
    const cleanup = (): void => {
      try {
        rmSync(dir, { recursive: true, force: true });
      } catch {
        // best-effort temp cleanup
      }
    };
    const child = spawn(
      "/usr/bin/say",
      ["-o", out, "--file-format=WAVE", "--data-format=LEI16@22050", ...sayArguments(text, voice)],
      { stdio: "ignore" }
    );
    let settled = false;
    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      child.kill("SIGKILL");
      cleanup();
      reject(new Error(`say timed out after ${timeoutMs} ms`));
    }, timeoutMs);
    child.on("error", (err) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      cleanup();
      reject(err);
    });
    child.on("exit", (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (code !== 0) {
        cleanup();
        reject(new Error(`say exited ${String(code)}`));
        return;
      }
      try {
        const wav = readFileSync(out);
        cleanup();
        resolve(wav);
      } catch (err) {
        cleanup();
        reject(err instanceof Error ? err : new Error(String(err)));
      }
    });
  });
}

/**
 * The Mac's voice for a skin's voice block → a WAV buffer. `engine: "say"`
 * (the default) is macOS `say`; `engine: "bridge"` posts `{ text, voice }` to
 * the local voice bridge (`<url>/say`); `engine: "chatterbox"` posts `{ text }`
 * to `<url>/tts`. Each mirrors the Mac app's `SuitVoice` path.
 */
export async function renderLineVoice(text: string, voice?: SkinVoice | null): Promise<Buffer> {
  const engine = (voice?.engine ?? "say").toLowerCase();
  if (engine === "bridge") {
    const base = (voice?.url || BRIDGE_DEFAULT_URL).replace(/\/+$/, "");
    const voiceId = voice?.voice || BRIDGE_DEFAULT_VOICE;
    const res = await fetch(`${base}/say`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ text, voice: voiceId }),
    });
    if (!res.ok) throw new Error(`voice bridge refused ${res.status}`);
    return Buffer.from(await res.arrayBuffer());
  }
  if (engine === "chatterbox") {
    const base = (voice?.url || CHATTERBOX_DEFAULT_URL).replace(/\/+$/, "");
    const res = await fetch(`${base}/tts`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ text }),
    });
    if (!res.ok) throw new Error(`chatterbox refused ${res.status}`);
    return Buffer.from(await res.arrayBuffer());
  }
  return renderSay(text, voice);
}

/** One word's position in the rendered audio (ms from the start of that audio). */
export interface AlignedWordSpan {
  startMs: number;
  endMs: number;
}

/** A line rendered WITH its per-word offsets — what the phone's karaoke lights. */
export interface AlignedLine {
  wav: Buffer;
  words: AlignedWordSpan[];
  durationMs: number;
}

/**
 * THE KARAOKE REQUEST BODY — the same shape as the Mac app's
 * `AlignedSpeech.alignBody` (skysuit/apps/skysuit-mac/Sources/SkysuitApp/Transcript/Karaoke.swift):
 *
 *   engine "say" (default) → the local voice bridge renders through
 *       `/usr/bin/say` (`engine: "say"`, plus the skin's say/rate/pitch) and
 *       answers the WAV with energy-measured word spans;
 *   engine "bridge"        → the bridge's own Piper voice (`voice` id).
 *
 * `null` for an engine the bridge cannot align (chatterbox) — the phone then
 * falls back to the plain `/speak` WAV and lights no words.
 */
export function alignBody(text: string, voice?: SkinVoice | null): Record<string, unknown> | null {
  const engine = (voice?.engine ?? "say").toLowerCase();
  if (engine === "say") {
    const body: Record<string, unknown> = { text, engine: "say", audio: "base64", asr: "off" };
    if (voice?.say) body.say = voice.say;
    if (typeof voice?.rate === "number" && Number.isFinite(voice.rate) && voice.rate > 0) body.rate = voice.rate;
    if (typeof voice?.pitch === "number" && Number.isFinite(voice.pitch)) body.pitch = voice.pitch;
    return body;
  }
  if (engine === "bridge") {
    return {
      text,
      voice: voice?.voice || BRIDGE_DEFAULT_VOICE,
      audio: "base64",
      asr: "off",
    };
  }
  return null;
}

/**
 * THE PHONE'S KARAOKE RENDER — the agent's spoken words light up on the
 * iPhone: ask the local voice bridge's `POST /align` for the line rendered in
 * the Mac's voice TOGETHER with the per-word offsets (ms from the start of
 * that audio) — the phone plays the returned WAV and its own player clock
 * lights the words, exactly as the Mac's AlignedSpeech does.
 */
export async function renderAlignedLine(
  text: string,
  voice?: SkinVoice | null,
  timeoutMs = 60_000
): Promise<AlignedLine> {
  const body = alignBody(text, voice);
  if (!body) throw new Error(`no aligned render for voice engine ${voice?.engine ?? "say"}`);
  const base = (voice?.url || BRIDGE_DEFAULT_URL).replace(/\/+$/, "");
  const res = await fetch(`${base}/align`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(timeoutMs),
  });
  if (!res.ok) throw new Error(`voice bridge refused ${res.status}`);
  const json = (await res.json()) as {
    audioB64?: unknown;
    durationMs?: unknown;
    words?: Array<{ startMs?: unknown; endMs?: unknown }>;
  };
  if (typeof json.audioB64 !== "string" || json.audioB64.length === 0) {
    throw new Error("voice bridge returned no audio");
  }
  const wav = Buffer.from(json.audioB64, "base64");
  const words: AlignedWordSpan[] = (Array.isArray(json.words) ? json.words : [])
    .filter(
      (w) =>
        typeof w?.startMs === "number" &&
        Number.isFinite(w.startMs) &&
        typeof w?.endMs === "number" &&
        Number.isFinite(w.endMs)
    )
    .map((w) => ({ startMs: Math.round(w.startMs as number), endMs: Math.round(w.endMs as number) }));
  const durationMs =
    typeof json.durationMs === "number" && Number.isFinite(json.durationMs) && json.durationMs > 0
      ? Math.round(json.durationMs)
      : 0;
  return { wav, words, durationMs };
}
