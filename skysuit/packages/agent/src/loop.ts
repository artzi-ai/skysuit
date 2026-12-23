import type {
  AgentConfig,
  AgentTool,
  Annotation,
  ChatMessage,
  ModelProvider,
  SettleRecord,
} from "@skysuit/contracts";
import { systemClock, wakeStamp, type Clock } from "./clock.js";
import { assembleContext, safeTranscriptDrop } from "./context.js";
import { screenshotScaleNote } from "./image-shrink.js";
import { AgentState } from "./state.js";
import type { StatusFeed } from "./status.js";
import type { StopSignal } from "./stop.js";

export interface HarnessOptions {
  agent: AgentConfig;
  state: AgentState;
  provider: ModelProvider;
  tools: AgentTool[];
  clock?: Clock;
  /** the host keeps drawn annotations on screen */
  onAnnotation?: (annotation: Annotation) => void;
  /** the suit's live status feed (`<data>/status.json`) — the bubble + skin read it */
  status?: StatusFeed;
  /** the always-on STOP signal (`<data>/stop.json`) — Escape twice / the STOP button */
  stop?: StopSignal;
  /** pause this many ms before a `risky` action (0 = off) */
  pauseBeforeRiskyMs?: number;
  /** injectable sleep (tests use a no-op or a short one) */
  sleep?: (ms: number) => Promise<void>;
}

/** The model id a provider's label carries in parentheses: "Gemini (gemini-2.5-flash)". */
function modelFromProviderLabel(label: string): string | undefined {
  const m = /\(([^()]+)\)\s*$/.exec(label);
  return m ? m[1] : undefined;
}

function isAnnotation(value: unknown): value is Annotation {
  if (typeof value !== "object" || value === null) return false;
  const v = value as Partial<Annotation>;
  return typeof v.id === "string" && typeof v.kind === "string" && typeof v.createdAt === "string";
}

/**
 * Split a tool result into the text the transcript carries and any image
 * payloads a vision model should see (`image` base64 string or `images` array —
 * `screen.screenshot` with model.vision on). The image never JSON-stringifies
 * into the text: a png as numeric keys is thousands of characters of nothing.
 */
export function toolResultPayload(result: unknown): { content: string; images: string[] } {
  if (typeof result === "object" && result !== null && !Array.isArray(result)) {
    const obj = result as Record<string, unknown>;
    const images: string[] = [];
    if (typeof obj.image === "string" && obj.image) images.push(obj.image);
    if (Array.isArray(obj.images)) for (const v of obj.images) if (typeof v === "string" && v) images.push(v);
    if (images.length) {
      const rest = { ...obj };
      delete rest.image;
      delete rest.images;
      return { content: JSON.stringify(rest), images };
    }
  }
  return { content: JSON.stringify(result), images: [] };
}

/**
 * THE TURN: utterance → sense → assemble → model → act/draw → observe →
 * settle. A wake is one pass; a STOP interrupts between steps.
 *
 * The harness also provides:
 *  - the live status feed (`status`: thinking · acting · paused · stopped · idle),
 *  - the always-on STOP signal (`stop`: checked between steps and during a pause),
 *  - the safety posture: pause `pauseBeforeRiskyMs` before a `risky` tool,
 *  - the local action log (`state.appendAction`): every action dated.
 */
export class AgentHarness {
  private readonly clock: Clock;
  private readonly opts: HarnessOptions;
  private stopRequested = false;
  private stopRecorded = false;
  private turnCount = 0;
  private transcript: ChatMessage[] = [];

  constructor(options: HarnessOptions) {
    this.opts = options;
    this.clock = options.clock ?? systemClock;
  }

  requestStop(): void {
    this.stopRequested = true;
  }

  /** Check both STOP paths (in-process requestStop + the on-disk signal) and journal once. */
  private checkStop(wakeMs: number): boolean {
    let source: string | null = null;
    if (!this.stopRequested && this.opts.stop?.requestedSince(wakeMs)) {
      this.stopRequested = true;
      source = "signal";
    } else if (this.stopRequested) {
      source = "harness";
    }
    if (this.stopRequested && !this.stopRecorded) {
      this.stopRecorded = true;
      this.opts.state.append({ kind: "stop", source: source ?? "harness" });
      this.opts.state.appendAction({ kind: "stop", source: source ?? "harness" });
    }
    return this.stopRequested;
  }

  /** Wait `ms` before a risky action, checking STOP every 100 ms. Runs only when not stopped. */
  private async pauseBeforeRisky(ms: number, wakeMs: number): Promise<boolean> {
    const sleep = this.opts.sleep ?? ((d: number) => new Promise<void>((r) => setTimeout(r, d)));
    let left = ms;
    while (left > 0) {
      if (this.checkStop(wakeMs)) return false;
      const slice = Math.min(100, left);
      await sleep(slice);
      left -= slice;
    }
    return !this.checkStop(wakeMs);
  }

  async wake(utterance?: string): Promise<SettleRecord> {
    const t0 = Date.now();
    const wakeMs = t0;
    this.stopRequested = false;
    this.stopRecorded = false;
    this.turnCount += 1;
    const turn = this.turnCount;
    const status = this.opts.status;
    status?.write("thinking", {
      turn,
      ...(utterance !== undefined ? { utterance: utterance.slice(0, 120) } : {}),
      note: `thinking — turn ${turn}`,
    });

    const stamp = wakeStamp(this.clock, this.opts.state.lastWakeAt());
    this.opts.state.setLastWake(stamp.at);
    this.opts.state.append({
      kind: "wake",
      utterance: utterance ?? null,
      ...(stamp.sinceLastMs !== undefined ? { sinceLastMs: stamp.sinceLastMs } : {}),
    });

    const turns: ChatMessage[] = [...this.transcript];
    if (utterance !== undefined) {
      turns.push({ role: "user", content: utterance });
      this.opts.state.append({ kind: "utterance", chars: utterance.length });
    }

    const annotations: Annotation[] = [];
    const toolCalls: SettleRecord["toolCalls"] = [];
    let reply: string | undefined;

    for (let step = 0; step < this.opts.agent.limits.maxTurnsPerWake; step++) {
      if (this.checkStop(wakeMs)) break;

      const ctx = assembleContext({
        name: this.opts.agent.name,
        persona: this.opts.agent.persona,
        memory: this.opts.state.readMemory(),
        turns,
        tools: this.opts.tools,
        stamp,
        budgetChars: this.opts.agent.limits.contextBudgetChars,
      });
      this.opts.state.append({
        kind: "assemble",
        messages: ctx.messages.length,
        chars: ctx.messages.reduce((n, m) => n + m.content.length, 0),
      });

      const modelStartedMs = Date.now();
      const res = await this.opts.provider.complete({
        messages: ctx.messages,
        tools: this.opts.tools.map((t) => ({ name: t.name, description: t.description, parameters: t.parameters })),
      });
      const modelLabel = modelFromProviderLabel(this.opts.provider.label);
      this.opts.state.append({
        kind: "model",
        text: res.text.slice(0, 500),
        toolCalls: res.toolCalls?.length ?? 0,
        provider: this.opts.provider.id,
        // per-step timing for the debug view (the runner-terminal-like stream)
        ms: Date.now() - modelStartedMs,
        ...(modelLabel ? { model: modelLabel } : {}),
        ...(res.usage?.inputTokens !== undefined ? { inputTokens: res.usage.inputTokens } : {}),
        ...(res.usage?.outputTokens !== undefined ? { outputTokens: res.usage.outputTokens } : {}),
      });

      if (res.text || res.toolCalls?.length) {
        turns.push({
          role: "assistant",
          content: res.text,
          ...(res.toolCalls?.length ? { toolCalls: res.toolCalls } : {}),
        });
        if (res.text) reply = res.text;
      }
      if (!res.toolCalls?.length) break;

      for (const call of res.toolCalls) {
        if (this.checkStop(wakeMs)) break;
        const tool = this.opts.tools.find((t) => t.name === call.name);
        if (!tool) {
          this.opts.state.append({ kind: "tool", name: call.name, error: "unknown tool" });
          turns.push({ role: "tool", name: call.name, toolCallId: call.id, content: JSON.stringify({ error: `unknown tool ${call.name}` }) });
          continue;
        }

        // Safety posture: pause before a risky action so the user can STOP first.
        const risky = tool.risky === true;
        const pauseMs = this.opts.pauseBeforeRiskyMs ?? 0;
        if (risky && pauseMs > 0) {
          status?.write("paused", {
            turn,
            tool: tool.name,
            note: `pausing ${pauseMs} ms before ${tool.name}`,
          });
          this.opts.state.appendAction({ kind: "pause", tool: tool.name, ms: pauseMs });
          const allowed = await this.pauseBeforeRisky(pauseMs, wakeMs);
          if (!allowed) {
            this.opts.state.appendAction({ kind: "skip", tool: tool.name, reason: "stopped" });
            turns.push({ role: "tool", name: call.name, toolCallId: call.id, content: JSON.stringify({ skipped: "stopped before the action ran" }) });
            break;
          }
        }

        status?.write("acting", { turn, tool: tool.name, note: `acting — ${tool.name}` });
        const startedMs = Date.now();
        // a tool's own journal line (a screenshot names itself before it captures)
        // is buffered and flushed at completion with the call's `ms` attached — the
        // debug view shows a timing per step 
        const recorded: Record<string, unknown>[] = [];
        try {
          const result = await tool.run(call.arguments, {
            config: this.opts.agent,
            now: stamp.at,
            ...(stamp.sinceLastMs !== undefined ? { sinceLastMs: stamp.sinceLastMs } : {}),
            record: (entry) => {
              recorded.push(entry);
            },
          });
          const ms = Date.now() - startedMs;
          for (const entry of recorded) this.opts.state.append({ ...entry, ms });
          toolCalls.push({ name: call.name, args: call.arguments });
          this.opts.state.appendAction({
            kind: "action",
            tool: tool.name,
            family: tool.family,
            risky,
            ok: true,
            ms: Date.now() - startedMs,
          });
          if (isAnnotation(result)) {
            annotations.push(result);
            this.opts.onAnnotation?.(result);
          }
          const payload = toolResultPayload(result);
          turns.push({ role: "tool", name: call.name, toolCallId: call.id, content: payload.content });
          // a screenshot's pixels ride as an image part on a following user
          // message — tool messages stay text, which every provider accepts
          if (payload.images.length) {
            // the screen is a live view: only the LATEST screenshot rides the
            // transcript (older frames are stale and their vision tokens cost
            // every later model call)
            for (const m of turns) if (m.images) delete m.images;
            const shot = result as { imageScale?: unknown; imageWidth?: unknown; imageHeight?: unknown; width?: unknown; height?: unknown };
            const note =
              typeof shot?.imageScale === "number" && shot.imageScale > 1
                ? screenshotScaleNote(call.name, {
                    width: Number(shot.width),
                    height: Number(shot.height),
                    imageWidth: Number(shot.imageWidth),
                    imageHeight: Number(shot.imageHeight),
                    scale: shot.imageScale,
                  })
                : `[${call.name} image]`;
            turns.push({ role: "user", content: note, images: payload.images });
          }
        } catch (err) {
          const message = err instanceof Error ? err.message : String(err);
          const ms = Date.now() - startedMs;
          for (const entry of recorded) this.opts.state.append({ ...entry, ms });
          this.opts.state.append({ kind: "tool", name: call.name, error: message, ms });
          this.opts.state.appendAction({
            kind: "action",
            tool: tool.name,
            family: tool.family,
            risky,
            ok: false,
            error: message.slice(0, 200),
            ms: Date.now() - startedMs,
          });
          turns.push({ role: "tool", name: call.name, toolCallId: call.id, content: JSON.stringify({ error: message }) });
        }
        status?.write("thinking", { turn, note: `thinking — turn ${turn}` });
      }
    }

    // keep the rolling transcript bounded; memory is the durable store. Trim on
    // a TURN BOUNDARY: a leading tool result is a Gemini 3+/4 400 ("function
    // response turn comes immediately after a function call turn") — the
    // turn-2 failure seen with gemini-4.
    if (turns.length > 24) turns.splice(0, safeTranscriptDrop(turns, turns.length - 24));
    this.transcript = turns;

    const settle: SettleRecord = {
      at: this.clock.now().toISOString(),
      utterance: utterance ?? "",
      ...(reply !== undefined ? { reply } : {}),
      annotations,
      toolCalls,
      stopRequested: this.stopRequested,
      elapsedMs: Date.now() - t0,
    };
    this.opts.state.append({
      kind: "settle",
      reply: reply ?? null,
      annotations: annotations.length,
      toolCalls: toolCalls.length,
      stopRequested: this.stopRequested,
    });
    status?.write(this.stopRequested ? "stopped" : "idle", {
      turn,
      note: this.stopRequested ? "stopped" : "idle",
    });
    return settle;
  }

  /** The transcript a later wake continues from. */
  get history(): ChatMessage[] {
    return [...this.transcript];
  }
}
