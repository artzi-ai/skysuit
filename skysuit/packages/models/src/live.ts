import { execFileSync } from "node:child_process";
import { appendFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { WebSocket } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { ModelProvider, ModelRequest, ModelResponse, ToolCall } from "@skysuit/contracts";

/**
 * GEMINI LIVE (gemini-live-1 · gemini-live-duplex-1) — a ModelProvider over the
 * Live Interactions API (WebSocket: wss://…/v1beta/interactions/live).
 *
 * These two models are NOT reachable through generateContent ("only available
 * through the Interactions API"). The session is stateful: one interaction is
 * created for the whole wake, the agent's tools are declared as custom
 * functions, and every `complete()` call maps the loop's new messages onto wire
 * events:
 *
 *   first call        → interaction.create (system_instruction + tools) + the
 *                       utterance (gemini-live-1: an `input` text turn;
 *                       gemini-live-duplex-1: 16 kHz PCM audio streamed in real
 *                       time + a continuous zero-PCM keepalive)
 *   after tool calls  → input.video.append (the screenshot, JPEG ≤1280 px) and
 *                       one function_result per tool message
 *   turn end          → status_update `requires_action` (tool calls collected
 *                       into ModelResponse.toolCalls) or `idle` (no calls)
 *
 * The session is finished (interaction.complete) when the model's response
 * carries no tool calls, so the next wake starts a fresh interaction.
 */

export interface GeminiLiveOptions {
  /** `gemini-live-1` (turn-based) or `gemini-live-duplex-1` (full-duplex AV) */
  model: string;
  apiKey?: string;
  /** REST host (default https://generativelanguage.googleapis.com) */
  baseUrl?: string;
  /** generation_config.thinking_level — live-1: minimal|low|medium|high · duplex: low|medium|high */
  thinkingLevel?: string;
  /** speech_config voice (default Fola) */
  voice?: string;
  /** TTS → 16 kHz mono s16le PCM for the duplex input stream (default: macOS `say` + ffmpeg) */
  speech?: (text: string) => Buffer;
  /** base64 PNG screenshot → base64 JPEG frame ≤1280 px (default: macOS `sips`) */
  frame?: (pngBase64: string) => string | null;
  /** one-line diagnostics sink (default: none) */
  log?: (line: string) => void;
}

/** The two Live API models this provider serves (both need the Interactions API). */
export function isLiveGeminiModel(model: string): boolean {
  return /^gemini-live-/.test(model);
}

type LiveEvent = Record<string, unknown> & { event_type?: string };

/** ModelRequest tools → the Interactions API function declarations. */
export function liveToolDeclarations(
  tools: ModelRequest["tools"],
): Array<Record<string, unknown>> {
  return (tools ?? []).map((t) => ({
    type: "function",
    name: t.name,
    description: t.description,
    parameters: t.parameters,
  }));
}

/** One function_result payload: the tool message's JSON object, trimmed when huge. */
export function functionResultOf(content: string): { result: unknown; isError: boolean } {
  const MAX = 48_000;
  let parsed: unknown = content;
  try {
    parsed = JSON.parse(content);
  } catch {
    /* plain text result */
  }
  let isError = false;
  if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
    const obj = parsed as Record<string, unknown>;
    const keys = Object.keys(obj);
    if (keys.length === 1 && keys[0] === "error") isError = true;
  }
  let result: unknown = parsed;
  if (typeof parsed === "string") result = { text: parsed.length > MAX ? `${parsed.slice(0, MAX)}…[truncated]` : parsed };
  else if (parsed !== null && typeof parsed === "object") {
    const text = JSON.stringify(parsed);
    if (text.length > MAX) result = { truncated: true, preview: text.slice(0, MAX) };
  }
  return { result, isError };
}

/** macOS `say` → ffmpeg → 16 kHz mono s16le PCM (the duplex input stream format). */
export function speechPcm(text: string, voice = "Daniel"): Buffer {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-live-speech-"));
  try {
    const aiff = join(dir, "utt.aiff");
    const pcm = join(dir, "utt.pcm");
    execFileSync("say", ["-v", voice, "-o", aiff, text], { timeout: 60_000 });
    execFileSync(
      "ffmpeg",
      ["-y", "-hide_banner", "-loglevel", "error", "-i", aiff, "-ar", "16000", "-ac", "1", "-f", "s16le", "-acodec", "pcm_s16le", pcm],
      { timeout: 60_000 },
    );
    return readFileSync(pcm);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/** base64 PNG → base64 JPEG ≤ maxEdge px (sips — macOS). null when the encode fails. */
export function jpegFrame(pngBase64: string, maxEdge = 1280): string | null {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-live-frame-"));
  try {
    const png = join(dir, "in.png");
    const jpg = join(dir, "out.jpg");
    writeFileSync(png, Buffer.from(pngBase64, "base64"));
    execFileSync(
      "sips",
      ["-s", "format", "jpeg", "-s", "formatOptions", "80", "-Z", String(maxEdge), png, "--out", jpg],
      { timeout: 30_000, stdio: "ignore" },
    );
    return readFileSync(jpg).toString("base64");
  } catch {
    return null;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const AUDIO_CHUNK = 3200; // 100 ms of 16 kHz mono s16le
const AUDIO_MS = 100;

class GeminiLiveProvider implements ModelProvider {
  readonly id = "gemini-live";
  readonly label: string;
  private readonly o: GeminiLiveOptions;
  private readonly duplex: boolean;
  private ws: WebSocket | null = null;
  private opened = false;
  private events: LiveEvent[] = [];
  private cursor = 0;
  private waiters: Array<() => void> = [];
  private wsClosed = false;
  private finished = false;
  private audioTimer: ReturnType<typeof setInterval> | null = null;
  private audioPcm: Buffer | null = null;
  private audioOff = 0;
  // one live interaction spans MULTIPLE wakes (one long-lived host): what has
  // already been sent on the wire is tracked so a new wake sends only its delta.
  private seenUtterances = new Set<string>();
  private seenToolIds = new Set<string>();
  private seenImages = 0;
  /** screenshot calls answered through an `input` image turn — their function_result follows late */
  private pendingImageCalls: Array<{ id: string; name: string; content: string }> = [];

  constructor(options: GeminiLiveOptions) {
    this.o = options;
    this.duplex = /duplex/.test(options.model);
    this.label = `Gemini Live (${options.model})`;
  }

  isConfigured(): boolean {
    return Boolean(this.o.apiKey);
  }

  private log(line: string): void {
    this.o.log?.(line);
    if (process.env.SKYSUIT_LIVE_DEBUG) {
      const file = process.env.SKYSUIT_LIVE_DEBUG_FILE;
      if (file) {
        try {
          appendFileSync(file, `${new Date().toISOString()} LOG ${line}\n`);
        } catch {
          /* debug only */
        }
      }
    }
  }

  private push(ev: LiveEvent): void {
    if (process.env.SKYSUIT_LIVE_DEBUG) {
      const line = `${new Date().toISOString()} EV ${String(ev.event_type)} ${JSON.stringify(ev).slice(0, 240)}\n`;
      const file = process.env.SKYSUIT_LIVE_DEBUG_FILE;
      if (file) {
        try {
          appendFileSync(file, line);
        } catch {
          /* debug only */
        }
      } else {
        process.stderr.write(line);
      }
    }
    this.events.push(ev);
    const w = this.waiters;
    this.waiters = [];
    for (const f of w) f();
  }

  private send(payload: Record<string, unknown>): void {
    if (!this.ws || this.ws.readyState !== 1) throw new Error("gemini-live: socket is not open");
    this.ws.send(JSON.stringify(payload));
  }

  /** Next unread server event (waits for one; throws when the socket closed). */
  private async next(): Promise<LiveEvent> {
    for (;;) {
      if (this.cursor < this.events.length) return this.events[this.cursor++]!;
      if (this.wsClosed) throw new Error("gemini-live: connection closed before the turn ended");
      await new Promise<void>((resolve) => this.waiters.push(resolve));
    }
  }

  private generationConfig(): Record<string, unknown> {
    const thinking = this.o.thinkingLevel ?? (this.duplex ? "low" : "minimal");
    return {
      thinking_level: thinking,
      speech_config: [{ voice: this.o.voice ?? "Fola", language: "en-US" }],
      audio_config: {
        input_stream: "audio/pcm;rate=16000",
        ...(this.duplex ? {} : { vad_mode: "auto" }),
      },
    };
  }

  private async openSession(systemInstruction: string, tools: ModelRequest["tools"]): Promise<void> {
    if (!this.o.apiKey) throw new Error("gemini-live: no API key — set GEMINI_API_KEY");
    const host = (this.o.baseUrl ?? "https://generativelanguage.googleapis.com").replace(/^http/, "ws").replace(/\/$/, "");
    const url = `${host}/v1beta/interactions/live?key=${encodeURIComponent(this.o.apiKey)}`;
    const ws = new WebSocket(url);
    this.ws = ws;
    ws.addEventListener("message", (ev: MessageEvent) => {
      void (async () => {
        try {
          const data = ev.data as unknown;
          const text =
            typeof data === "string"
              ? data
              : data instanceof ArrayBuffer
                ? Buffer.from(data).toString("utf8")
                : await (data as Blob).text();
          this.push(JSON.parse(text) as LiveEvent);
        } catch (err) {
          this.push({ event_type: "error", error: { message: String(err) } });
        }
      })();
    });
    ws.addEventListener("close", () => {
      this.wsClosed = true;
      const w = this.waiters;
      this.waiters = [];
      for (const f of w) f();
    });
    ws.addEventListener("error", () => {
      /* a close event follows */
    });
    await new Promise<void>((resolve, reject) => {
      ws.addEventListener("open", () => resolve(), { once: true });
      ws.addEventListener(
        "error",
        (e: Event) => {
          const detail = (e as { message?: string; error?: { message?: string } }).message ?? (e as { error?: { message?: string } }).error?.message ?? "";
          reject(new Error(`gemini-live: websocket connect failed${detail ? ` — ${detail}` : ""}`));
        },
        { once: true },
      );
    });
    this.send({
      event_type: "interaction.create",
      model: this.o.model,
      store: false,
      system_instruction: systemInstruction,
      tools: liveToolDeclarations(tools),
      generation_config: this.generationConfig(),
    });
    for (;;) {
      const ev = await this.next();
      if (ev.event_type === "interaction.created") {
        this.opened = true;
        this.log(`interaction created ${String(ev.interaction_id ?? "")}`);
        return;
      }
      if (ev.event_type === "error") throw new Error(`gemini-live: ${this.errorMessage(ev)}`);
    }
  }

  private errorMessage(ev: LiveEvent): string {
    const e = ev.error as { message?: string; code?: string } | undefined;
    return e?.message ?? JSON.stringify(ev).slice(0, 400);
  }

  private startAudio(pcm: Buffer): void {
    if (this.audioTimer) clearInterval(this.audioTimer);
    this.audioPcm = pcm;
    this.audioOff = 0;
    this.audioDone = false;
    const silence = Buffer.alloc(AUDIO_CHUNK);
    const tick = () => {
      if (!this.ws || this.ws.readyState !== 1) return;
      let chunk: Buffer;
      if (this.audioPcm && this.audioOff < this.audioPcm.length) {
        chunk = this.audioPcm.subarray(this.audioOff, Math.min(this.audioOff + AUDIO_CHUNK, this.audioPcm.length));
        this.audioOff += AUDIO_CHUNK;
      } else {
        chunk = silence;
        if (!this.audioDone) {
          this.audioDone = true;
          this.log("utterance audio sent; zero-PCM keepalive");
        }
      }
      try {
        this.send({ event_type: "input.audio.append", data: chunk.toString("base64") });
      } catch {
        /* socket closed — the turn will fail on next() */
      }
    };
    tick();
    this.audioTimer = setInterval(tick, AUDIO_MS);
    this.audioTimer.unref?.();
  }

  private audioDone = false;

  private stopAudio(): void {
    if (this.audioTimer) clearInterval(this.audioTimer);
    this.audioTimer = null;
    this.audioPcm = null;
  }

  /** Answer a screenshot call late — its image already went in an `input` turn. */
  private flushPendingImageCalls(): void {
    for (const c of this.pendingImageCalls.splice(0)) {
      const { result, isError } = functionResultOf(c.content);
      this.send({ event_type: "function_result", call_id: c.id, name: c.name, is_error: isError, result });
    }
  }

  /** Send anything the loop has appended since the last complete() call. */
  private sendDelta(messages: ModelRequest["messages"]): void {
    const frameOf = this.o.frame ?? jpegFrame;

    // 1) a new utterance (text, no image) — the first wake's or a later one's
    for (const m of messages) {
      if (m.role !== "user" || (m.images && m.images.length)) continue;
      if (this.seenUtterances.has(m.content)) continue;
      this.seenUtterances.add(m.content);
      if (this.duplex) {
        const pcm = (this.o.speech ?? speechPcm)(m.content);
        this.log(`utterance speech ${(pcm.length / 2 / 16000).toFixed(1)} s → PCM stream`);
        this.startAudio(pcm);
      } else {
        this.send({ event_type: "input", content: [{ type: "text", text: m.content }] });
        this.log("utterance text sent (input)");
      }
    }

    // 2) pair each image message with the screenshot tool call it answers
    const notes = new Map<string, string>();
    const shots = new Map<string, string[]>();
    for (let i = 0; i < messages.length; i += 1) {
      const m = messages[i]!;
      if (m.role !== "user" || !m.images?.length) continue;
      const prev = messages[i - 1];
      if (prev?.role === "tool" && prev.toolCallId) {
        notes.set(prev.toolCallId, m.content);
        shots.set(prev.toolCallId, m.images);
      }
    }

    // 3) new tool results. gemini-live-1 does not show a model an image carried by
    //    a function_result or a mid-turn video.append (the model
    //    answered a hallucinated screen, then re-called the tool) — the screenshot's
    //    result rides an `input` turn (text + inline image) instead, and its
    //    function_result follows late when the model is done responding.
    const newTools = messages.filter((m) => m.role === "tool" && m.toolCallId && !this.seenToolIds.has(m.toolCallId));
    for (const m of newTools) this.seenToolIds.add(m.toolCallId!);

    if (this.duplex) {
      const imageMsgs = messages.filter((m) => m.role === "user" && m.images?.length);
      if (imageMsgs.length < this.seenImages) this.seenImages = 0;
      const newImages = imageMsgs.slice(this.seenImages);
      this.seenImages = imageMsgs.length;
      for (const m of newImages) {
        for (const png of m.images ?? []) {
          const jpg = frameOf(png);
          if (jpg) this.send({ event_type: "input.video.append", mime_type: "image/jpeg", data: jpg });
        }
      }
      let n = 0;
      for (const m of newTools) {
        const { result, isError } = functionResultOf(m.content);
        this.send({ event_type: "function_result", call_id: m.toolCallId!, name: m.name ?? "", is_error: isError, result });
        n += 1;
      }
      if (n) this.log(`${n} function_result(s) sent`);
      return;
    }

    const imageTools = newTools.filter((m) => shots.has(m.toolCallId!));
    const plainTools = newTools.filter((m) => !shots.has(m.toolCallId!));
    for (const m of plainTools) {
      const { result, isError } = functionResultOf(m.content);
      this.send({ event_type: "function_result", call_id: m.toolCallId!, name: m.name ?? "", is_error: isError, result });
    }
    if (plainTools.length) this.log(`${plainTools.length} function_result(s) sent`);
    imageTools.forEach((m, i) => {
      const pngs = shots.get(m.toolCallId!) ?? [];
      const note = notes.get(m.toolCallId!) ?? "[screenshot image]";
      if (i < imageTools.length - 1) {
        // older screenshots in one batch: the result text only (the newest image follows)
        const { result, isError } = functionResultOf(m.content);
        this.send({ event_type: "function_result", call_id: m.toolCallId!, name: m.name ?? "", is_error: isError, result });
        return;
      }
      const content: Array<Record<string, unknown>> = [{ type: "text", text: `${m.content}\n${note}` }];
      for (const png of pngs) {
        const jpg = frameOf(png);
        if (jpg) content.push({ type: "image", mime_type: "image/jpeg", data: jpg });
      }
      this.pendingImageCalls.push({ id: m.toolCallId!, name: m.name ?? "", content: m.content });
      this.send({ event_type: "input", content });
      this.log(`screenshot → input image turn (${content.length - 1} image)`);
    });
  }

  /** Read events until the model asks for action (tool calls) or goes idle. */
  private async collectTurn(): Promise<ModelResponse> {
    const calls: ToolCall[] = [];
    const chunks: Record<string, string> = {};
    const textOf = () => Object.values(chunks).join("");
    // live-1 (turn-based) can end a tool-less model reply with requires_action instead of idle
    // (measured: audio.stop → in_progress → requires_action, then silence — the provider
    // waited for an idle that never came). In duplex this status arrives MID-SPEECH
    // (audio keeps streaming after it), so only turn-based may end on it.
    let outputEnded = false;
    for (;;) {
      const ev = await this.next();
      const type = ev.event_type;
      if (type === "output.audio.stop" || type === "output.transcript.stop") {
        outputEnded = true;
      } else if (type === "output.transcript.delta") {
        const t = ev.text;
        // the user's own transcript arrives too (duplex) — only the model's lines are the reply
        if (typeof t === "string" && ev.transcription_type !== "interim" && ev.source !== "user") {
          const id = String(ev.transcript_id ?? "_");
          chunks[id] = (chunks[id] ?? "") + t;
        }
      } else if (type === "function_call") {
        outputEnded = false;
        calls.push({
          id: String(ev.call_id ?? ""),
          name: String(ev.name ?? ""),
          arguments: (ev.arguments ?? {}) as Record<string, unknown>,
        });
      } else if (type === "interaction.status_update") {
        if (ev.status === "requires_action") {
          if (this.pendingImageCalls.length) {
            // the pending screenshot call was answered through the input turn: close it
            this.flushPendingImageCalls();
            if (!calls.length) continue; // the model still owes its reaction to the image
          }
          if (calls.length) {
            const text = textOf();
            return { text, toolCalls: calls };
          }
          // turn-based: a requires_action with nothing to call after the reply's output has stopped
          // is the end of the turn (the model is done and awaits the next user input).
          if (!this.duplex && outputEnded) {
            return { text: textOf() };
          }
          // a requires_action that follows the one we already returned on (the server's
          // trailing usage copy) — not a new ask; keep waiting for the real response
          continue;
        }
        if (ev.status === "idle") {
          this.flushPendingImageCalls();
          const text = textOf();
          return { text, ...(calls.length ? { toolCalls: calls } : {}) };
        }
        if (ev.status === "failed" || ev.status === "cancelled") {
          throw new Error(`gemini-live: interaction ${String(ev.status)}`);
        }
      } else if (type === "interaction.completed" || type === "interaction.cancelled") {
        const text = textOf();
        return { text, ...(calls.length ? { toolCalls: calls } : {}) };
      } else if (type === "error") {
        throw new Error(`gemini-live: ${this.errorMessage(ev)}`);
      }
    }
  }

  /** Drop server events queued since the last response ended — trailing status/billing copies. */
  private drainEvents(): void {
    const left = this.events.length - this.cursor;
    if (left > 0) {
      this.events = [];
      this.cursor = 0;
      this.log(`drained ${left} stale event(s)`);
    }
  }

  async complete(request: ModelRequest): Promise<ModelResponse> {
    if (this.finished) throw new Error("gemini-live: the interaction is already complete");
    try {
      if (!this.opened) {
        const system = request.messages.find((m) => m.role === "system")?.content ?? "";
        await this.openSession(system, request.tools);
      }
      // anything still buffered belongs to the previous response (its trailing usage/idle copies);
      // reading it as THIS response's ending returns an empty turn in 0 ms (measured)
      this.drainEvents();
      this.sendDelta(request.messages);
      return await this.collectTurn();
    } catch (err) {
      this.teardown();
      throw err;
    }
  }

  /** interaction.complete → wait for interaction.completed (bounded) → close. */
  async close(): Promise<void> {
    if (this.finished) return;
    this.finished = true;
    this.stopAudio();
    try {
      if (this.opened && this.ws && this.ws.readyState === 1 && !this.wsClosed) {
        this.send({ event_type: "interaction.complete" });
        const deadline = Date.now() + 2_000;
        while (Date.now() < deadline) {
          const ev = await Promise.race([
            this.next(),
            new Promise<LiveEvent>((resolve) => setTimeout(() => resolve({ event_type: "__timeout" }), deadline - Date.now())),
          ]);
          if (ev.event_type === "interaction.completed" || ev.event_type === "interaction.cancelled") break;
          if (ev.event_type === "__timeout") break;
        }
      }
    } catch {
      /* the session is ending anyway */
    }
    this.teardown();
  }

  private teardown(): void {
    this.stopAudio();
    try {
      this.ws?.close();
    } catch {
      /* already closed */
    }
    this.wsClosed = true;
  }
}

export function geminiLiveProvider(options: GeminiLiveOptions): ModelProvider {
  return new GeminiLiveProvider(options);
}
