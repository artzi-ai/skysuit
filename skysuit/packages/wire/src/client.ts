import { connect as netConnect, type Socket } from "node:net";
import { join, resolve } from "node:path";
import { CONFIG_FILENAME, loadConfig } from "@skysuit/config";
import type { TranscriptEntry } from "@skysuit/contracts";
import type {
  WireDrawInput,
  WireDrawResult,
  WireEvent,
  WireLedger,
  WireMarkInput,
  WireMarkResult,
  WireObserveInput,
  WireRequest,
  WireReceipts,
  WireResponse,
  WireSayResult,
  WireReactInput,
  WireReactResult,
  WireRelateInput,
  WireRelateResult,
  WireState,
  WireStopResult,
} from "./protocol.js";

/**
 * The socket path for a repo root: `<root>/<directories.data>/wire.sock` — the
 * same rule the Mac app's WireServer uses (`AgentStatusFile.dataDir(root:)` +
 * `wire.sock`). The data dir comes from config/skysuit.config.json (else the
 * preset's `./data`).
 */
export function wireSocketPath(root: string = process.cwd()): string {
  const loaded = loadConfig(resolve(root, "config", CONFIG_FILENAME));
  const data = loaded.config.directories.data;
  const dir = data.startsWith("/") ? data : resolve(root, data);
  return join(dir, "wire.sock");
}

export interface WireClientOptions {
  /** repo root — used to resolve the socket path from the config */
  root?: string;
  /** explicit socket path (overrides root) */
  socketPath?: string;
  /** how long one request waits before rejecting (default 15 000 ms) */
  timeoutMs?: number;
}

interface Pending {
  resolve: (value: unknown) => void;
  reject: (error: Error) => void;
  timer: NodeJS.Timeout;
}

/**
 * WireClient — the thin client on top of the suit's local socket.
 *
 *   const client = new WireClient({ root });       // <root>/data/wire.sock
 *   await client.hello("my agent");                 // take the ONE seat
 *   const { entries } = await client.ledger();      // what the room said
 *   await client.say("on it");                      // speak
 *   await client.draw({ kind: "rect", rect: {...} }); // draw on the screen
 *   await client.markHandled({ at, sourceId });     // the dated mark on an utterance
 *   await client.observe("screenshot");             // the screen, as the agent sees it
 *   client.watch((ev) => …);                        // context OUT: the dated event stream
 *   await client.bye();                             // give the seat back
 */
export class WireClient {
  readonly socketPath: string;
  private readonly timeoutMs: number;
  private socket: Socket | null = null;
  private buffer = "";
  private nextId = 1;
  private pending = new Map<string, Pending>();
  private listeners: Array<(ev: WireEvent) => void> = [];
  private connecting: Promise<void> | null = null;

  constructor(options: WireClientOptions = {}) {
    this.socketPath = options.socketPath ?? wireSocketPath(options.root ?? process.cwd());
    this.timeoutMs = options.timeoutMs ?? 15_000;
  }

  /** Open the connection (idempotent). */
  connect(): Promise<void> {
    if (this.socket) return Promise.resolve();
    if (this.connecting) return this.connecting;
    this.connecting = new Promise<void>((resolvePromise, rejectPromise) => {
      const socket = netConnect(this.socketPath);
      let settled = false;
      socket.setEncoding("utf8");
      socket.on("connect", () => {
        settled = true;
        this.socket = socket;
        this.connecting = null;
        resolvePromise();
      });
      socket.on("data", (chunk: string) => this.onData(chunk));
      socket.on("error", (err) => {
        if (!settled) {
          settled = true;
          this.connecting = null;
          rejectPromise(
            new Error(
              `wire: could not connect to ${this.socketPath} (${err.message}) — is Skysuit.app running with the wire?`
            )
          );
        }
        this.failAll(new Error(`wire: connection error — ${err.message}`));
        this.socket = null;
      });
      socket.on("close", () => {
        this.socket = null;
        this.failAll(new Error("wire: connection closed"));
      });
    });
    return this.connecting;
  }

  /** Close the connection; rejects anything still waiting. */
  close(): void {
    const socket = this.socket;
    this.socket = null;
    this.connecting = null;
    this.failAll(new Error("wire: client closed"));
    if (socket) socket.destroy();
  }

  private failAll(error: Error): void {
    for (const [id, p] of this.pending) {
      clearTimeout(p.timer);
      p.reject(error);
      this.pending.delete(id);
    }
  }

  private onData(chunk: string): void {
    this.buffer += chunk;
    let index: number;
    while ((index = this.buffer.indexOf("\n")) >= 0) {
      const line = this.buffer.slice(0, index).trim();
      this.buffer = this.buffer.slice(index + 1);
      if (!line) continue;
      let parsed: unknown;
      try {
        parsed = JSON.parse(line);
      } catch {
        continue;
      }
      const obj = parsed as Record<string, unknown>;
      if (typeof obj.id === "string" && this.pending.has(obj.id)) {
        const p = this.pending.get(obj.id)!;
        this.pending.delete(obj.id);
        clearTimeout(p.timer);
        const resp = obj as unknown as WireResponse;
        if (resp.ok) p.resolve(resp.result);
        else p.reject(new Error(resp.error ?? "wire: request failed"));
      } else if (obj.event && typeof obj.event === "object") {
        for (const listener of this.listeners) listener(obj as unknown as WireEvent);
      }
    }
  }

  /** One request/response line (the method-level API below wraps this). */
  async request<T = unknown>(method: string, params: Record<string, unknown> = {}): Promise<T> {
    await this.connect();
    const id = String(this.nextId++);
    const req: WireRequest = { id, method, params };
    return new Promise<T>((resolvePromise, rejectPromise) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        rejectPromise(new Error(`wire: ${method} timed out after ${this.timeoutMs} ms`));
      }, this.timeoutMs);
      this.pending.set(id, {
        resolve: (value) => resolvePromise(value as T),
        reject: rejectPromise,
        timer,
      });
      this.socket!.write(JSON.stringify(req) + "\n");
    });
  }

  // ---- the methods of the wire ----

  ping(): Promise<{ pong: boolean; at: string }> {
    return this.request("ping");
  }

  state(): Promise<WireState> {
    return this.request("state");
  }

  /** Take the ONE seat (refused by name while another holder lives). */
  hello(name: string): Promise<WireState> {
    return this.request("hello", { name });
  }

  /** Give the seat back. */
  bye(name?: string): Promise<{ seat: null; at: string }> {
    return this.request("bye", name ? { name } : {});
  }

  /** The transcript ledger ring — what the room said (`<data>/transcript/live.json`). */
  ledger(params: { since?: string; limit?: number } = {}): Promise<WireLedger> {
    return this.request("ledger", params);
  }

  /**
   * Speak (bounded by the app). Spoken says queue and play one line at a
   * time; the next waits until the wearer has finished speaking.
   * `{ speak: false }` = TEXT ONLY: the row is pulled up on screen without
   * being spoken.
   * `{ askAt }` = the instant the ask being answered was raised (the wearer's
   * utterance end) — stored on the agent row so the panel can draw the TURN
   * TIME next to the message.
   * `{ askAts }` = one instant per original message that caused the reply
   * (one message or a list of messages); the panel draws the message(s)
   * beside the reply. `askAt` is the first of them.
   */
  say(
    text: string,
    options: { speak?: boolean; askAt?: string; askAts?: string[] } = {},
  ): Promise<WireSayResult> {
    const params: Record<string, unknown> = { text };
    if (options.speak === false) params.speak = false;
    if (options.askAt) params.askAt = options.askAt;
    if (options.askAts?.length) params.askAts = options.askAts;
    return this.request("say", params);
  }

  /**
   * React on the wearer's message instead of speaking: the small avatar
   * plays the emoji and it is stamped on the wearer's message row — a bare acknowledgement's answer, no spoken line.
   */
  react(input: WireReactInput): Promise<WireReactResult> {
    return this.request("react", input as unknown as Record<string, unknown>);
  }

  /**
   * Mark a connection between a message and an earlier message it relates
   * to: `from` is the newer message,
   * `to` the earlier one (a message id or an ISO instant); the panel links
   * the two rows.
   */
  relate(input: WireRelateInput): Promise<WireRelateResult> {
    return this.request("relate", input as unknown as Record<string, unknown>);
  }

  /**
   * Cut the line that is being said right now. The voice
   * stops mid-sentence and the line's receipt records the exact word the
   * karaoke reached; lines still waiting in the queue keep their place.
   */
  stop(): Promise<WireStopResult> {
    return this.request("stop", {});
  }

  /**
   * The speech receipts: how each spoken line ended —
   * complete, or cut at word N with the words said and the words not said.
   */
  receipts(params: { id?: string; limit?: number } = {}): Promise<WireReceipts> {
    return this.request("receipts", params as Record<string, unknown>);
  }

  /** Draw an annotation on the screen (written to the drawings feed the layer paints). */
  draw(annotation: WireDrawInput): Promise<WireDrawResult> {
    return this.request("draw", annotation);
  }

  /** Observe: displays · screenshot · ax (through plugins/screen-mac's helper). */
  observe(input: WireObserveInput | string = "displays"): Promise<Record<string, unknown>> {
    const params = typeof input === "string" ? { kind: input } : input;
    return this.request("observe", params as Record<string, unknown>);
  }

  /** The agent's dated mark on an utterance (never a rewrite of the words). */
  markHandled(input: WireMarkInput): Promise<WireMarkResult> {
    return this.request("mark-handled", input as unknown as Record<string, unknown>);
  }

  /** Context OUT — subscribe to the dated event stream: the current ring, then one event per change. */
  async watch(onEvent: (ev: WireEvent) => void): Promise<WireLedger & { watching: boolean }> {
    this.listeners.push(onEvent);
    return this.request("watch");
  }

  /** A typed accessor for the entries a claim/auth handshake is not needed to read. */
  async entries(): Promise<TranscriptEntry[]> {
    return (await this.ledger()).entries;
  }
}
