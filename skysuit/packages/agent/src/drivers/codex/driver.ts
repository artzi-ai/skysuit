/**
 * CODEX TURN DRIVER — an in-memory transcript plus optional thread-id
 * persistence; the wire/MCP bridge is the caller's `mcpServers`.
 *
 *   codex app-server (CodexRpc)  →  thread/start|resume  →  turn/start|steer
 *   →  item/* notifications  →  DriverState (items · busy · approvals · error)
 */

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { agentChildEnv } from "../env.js";
import { codexSandboxConfig } from "./sandbox.js";
import { CodexRpc, openCodexThread, submitCodexInput, type Rpc } from "./rpc.js";
import { approvalReach, approvalResponse, approvalView } from "./approvals.js";
import { driverInstructions, type DriverApproval, type DriverItem, type DriverState, type TurnDriver } from "../types.js";

export interface CodexRpcLike extends Rpc {
  open(): Promise<void>;
  send(message: any): void;
  close(): void;
}

export interface CodexDriverOptions {
  /** the directory the codex thread runs in (cwd) */
  cwd: string;
  /** developer instructions appended to codex's own */
  instructions: string;
  model?: string;
  /** sandbox policy for the thread (default: workspace-write) */
  sandbox?: "workspace-write" | "read-only" | "danger-full-access";
  /** extra MCP servers handed to the codex thread (name → mcp_servers entry) */
  mcpServers?: Record<string, unknown>;
  /** persist the thread id (default: in-memory) */
  stateFile?: string;
  /** RPC override for tests (default: CodexRpc over `@openai/codex`'s bin/codex.js) */
  rpc?: CodexRpcLike;
  /** child env override (default: agentChildEnv({ allow: ["OPENAI_API_KEY"] }).env) */
  env?: Record<string, string>;
  /** journal sink — the host passes AgentState.append */
  journal?: (entry: Record<string, unknown>) => void;
  /** clock for item dates (tests) */
  now?: () => string;
}

interface PendingApproval {
  id: string | number;
  method: string;
  params: any;
}

interface CodexStateFile {
  threadId?: string;
  interrupted?: boolean;
}

const APPROVAL_METHODS = [
  "item/commandExecution/requestApproval",
  "item/fileChange/requestApproval",
  "item/permissions/requestApproval",
];

export function codexInstructions(instructions: string): string {
  return driverInstructions(instructions);
}

/** Deltas and completion share one transcript row. Final aggregate output supersedes streamed chunks. */
function commandItem(method: string, p: any, previous: DriverItem | undefined): DriverItem | undefined {
  const id = `${p.turnId}:${p.item?.id || p.itemId}`;
  if ((method === "item/started" || method === "item/completed") && p.item?.type === "commandExecution") {
    const it = p.item;
    const prevCommand = previous?.text.split("\n")[0] ?? "";
    const command = it.command ?? prevCommand;
    const output = it.aggregatedOutput ?? "";
    return { id, role: "tool", text: `${command}\n${output}` };
  }
  if (method === "item/commandExecution/outputDelta") {
    const old = previous?.text ?? "";
    const nl = old.indexOf("\n");
    const command = nl >= 0 ? old.slice(0, nl) : old;
    const output = (nl >= 0 ? old.slice(nl + 1) : "") + (p.delta ?? "");
    return { id, role: "tool", text: `${command}\n${output}` };
  }
  return undefined;
}

export class CodexDriver implements TurnDriver {
  readonly kind = "codex" as const;
  private readonly options: CodexDriverOptions;
  private rpc: CodexRpcLike | null = null;
  private threadId = "";
  private turnId: string | undefined;
  private items: DriverItem[] = [];
  private approvals = new Map<string, PendingApproval>();
  private admission: Promise<unknown> = Promise.resolve();
  private completed = new Set<string>();
  private seen = new Set<string>();
  private busy = false;
  private streaming = false;
  private activity: string | undefined;
  private error: string | undefined;
  private model: string | undefined;
  private ready: Promise<void>;
  private listeners = new Set<(state: DriverState) => void>();
  private idleWaiters: Array<{ resolve: () => void; timer: NodeJS.Timeout }> = [];
  private closed = false;
  private readonly now: () => string;

  constructor(options: CodexDriverOptions) {
    this.options = options;
    this.model = options.model;
    this.now = options.now ?? (() => new Date().toISOString());
    const saved = this.loadState();
    if (saved?.interrupted)
      this.error = "Previous turn was interrupted. Send a message to resume.";
    const rpc = options.rpc ?? this.spawnRpc();
    this.rpc = rpc;
    this.ready = this.open();
    this.ready.catch((e) => {
      this.error = e instanceof Error ? e.message : String(e);
      this.emit();
    });
    this.emit();
  }

  private spawnRpc(): CodexRpcLike {
    // Codex needs the operator's API key when it uses API-key authentication.
    const env = this.options.env ?? agentChildEnv({ allow: ["OPENAI_API_KEY"] }).env;
    return new CodexRpc({
      env,
      onMessage: (m) => this.onMessage(m),
      onExit: (e) => {
        this.busy = false;
        this.approvals.clear();
        this.error = e.message;
        this.emit();
      },
    });
  }

  private loadState(): CodexStateFile | null {
    const file = this.options.stateFile;
    if (!file || !existsSync(file)) return null;
    try {
      return JSON.parse(readFileSync(file, "utf8")) as CodexStateFile;
    } catch {
      return null;
    }
  }

  private saveState(patch: Partial<CodexStateFile>): void {
    const file = this.options.stateFile;
    if (!file) return;
    const merged = { ...(this.loadState() ?? {}), ...patch };
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, `${JSON.stringify(merged, null, 2)}\n`);
  }

  private async open(): Promise<void> {
    const rpc = this.rpc as CodexRpcLike;
    await rpc.open();
    const saved = this.loadState()?.threadId;
    const params = {
      cwd: this.options.cwd,
      approvalPolicy: "on-request",
      approvalsReviewer: "user",
      sandbox: this.options.sandbox ?? "workspace-write",
      ...(this.model ? { model: this.model } : {}),
      developerInstructions: codexInstructions(this.options.instructions),
      config: {
        ...codexSandboxConfig(),
        ...(this.options.mcpServers ? { mcp_servers: this.options.mcpServers } : {}),
      },
    };
    const result: any = await openCodexThread(rpc, saved, params, this.items.length > 0);
    if (typeof result?.model === "string" && result.model) this.model = result.model;
    this.threadId = String(result?.thread?.id ?? "");
    if (this.threadId) this.saveState({ threadId: this.threadId });
    this.emit();
  }

  // MARK: state

  currentState(): DriverState {
    return {
      ...(this.model ? { model: this.model } : {}),
      items: [...this.items],
      busy: this.busy,
      streaming: this.streaming,
      ...(this.activity ? { activity: this.activity } : {}),
      ...(this.error ? { error: this.error } : {}),
      approvals: [...this.approvals.values()].map((m) => ({
        id: String(m.id),
        kind: m.method,
        ...approvalView(m.method, m.params, this.items),
        always: approvalReach(m.method, m.params),
      })) as DriverApproval[],
    };
  }

  onState(listener: (state: DriverState) => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private emit(): void {
    const state = this.currentState();
    for (const listener of this.listeners) listener(state);
    if (!this.busy && !this.streaming && this.idleWaiters.length > 0) {
      const waiters = this.idleWaiters;
      this.idleWaiters = [];
      for (const w of waiters) {
        clearTimeout(w.timer);
        w.resolve();
      }
    }
  }

  private upsert(item: DriverItem): void {
    const index = this.items.findIndex((i) => i.id === item.id);
    if (index < 0) this.items.push(item);
    else this.items[index] = item;
  }

  private onMessage(message: any): void {
    const { method, params: p = {} } = message;
    if (p.threadId && this.threadId && p.threadId !== this.threadId) return;
    if (message.id !== undefined) {
      if (APPROVAL_METHODS.includes(method)) {
        this.approvals.set(String(message.id), { id: message.id, method, params: p });
        this.emit();
      } else {
        this.rpc?.send({
          id: message.id,
          error: { code: -32601, message: "This interaction is not supported. Skysuit surfaces approvals only." },
        });
      }
      return;
    }
    if (method === "turn/started") {
      this.activity = "thinking";
      this.turnId = p.turn.id;
      this.busy = true;
      this.streaming = false;
      this.error = undefined;
      this.saveState({ interrupted: true });
    }
    if (method === "turn/completed") {
      this.completed.add(p.turn.id);
      if (p.turn.id === this.turnId) this.turnId = undefined;
      this.busy = false;
      this.streaming = false;
      this.approvals.clear();
      this.error = p.turn.error?.message;
      this.saveState({ interrupted: p.turn.status !== "completed" });
    }
    if (method === "error" && !p.willRetry) this.error = p.error?.message || "Codex reported an error";

    const id = `${p.turnId}:${p.item?.id || p.itemId}`;
    const executionItem = commandItem(method, p, this.items.find((item) => item.id === id));
    if (method === "item/started" || method === "item/completed") {
      const it = p.item;
      if (method === "item/started" && it.type === "commandExecution") this.activity = "working";
      if (method === "item/started" && it.type === "mcpToolCall") this.activity = "working";
      if (method === "item/started" && it.type === "fileChange") this.activity = "files";
      if (it.type === "userMessage") return;
      const role: DriverItem["role"] =
        it.type === "agentMessage" ? "assistant" : it.type === "reasoning" ? "thinking" : "tool";
      const text =
        it.type === "reasoning"
          ? (it.summary || []).join("\n")
          : (it.text ??
            (it.type === "commandExecution"
              ? `${it.command}\n${it.aggregatedOutput || ""}`
              : it.type === "mcpToolCall"
                ? `${it.tool} · ${it.status}\n${JSON.stringify(it.arguments, null, 2)}\n${it.error?.message || JSON.stringify((it.result?.content || []).map((part: any) => (part.type === "image" ? { type: "image", text: "Image received; shared screen snapshots appear in the conversation gallery" } : part)))}`
                : JSON.stringify(it, null, 2)));
      const files =
        method === "item/completed" && it.type === "fileChange" && it.status === "completed"
          ? (it.changes || [])
              .filter((change: any) => typeof change.path === "string")
              .map((change: any) => ({ path: change.path as string, kind: "edited" as const }))
          : undefined;
      this.upsert(
        executionItem ?? {
          id,
          role,
          text,
          ...(role === "thinking" ? { summary: text } : {}),
          ...(files ? { files } : {}),
        },
      );
      if (it.type === "agentMessage" || it.type === "reasoning") this.streaming = method === "item/started";
      if (method === "item/completed" && text.trim()) {
        this.options.journal?.({ kind: "item", role, text: text.slice(0, 4000) });
      }
    } else if (
      method === "item/agentMessage/delta" ||
      method === "item/reasoning/summaryTextDelta" ||
      method === "item/commandExecution/outputDelta"
    ) {
      this.streaming = method !== "item/commandExecution/outputDelta";
      const old = this.items.find((i) => i.id === id);
      this.upsert(
        executionItem ?? {
          id,
          role: old?.role || (method.includes("reasoning") ? "thinking" : "assistant"),
          text: (old?.text || "") + (p.delta ?? ""),
          ...(method === "item/reasoning/summaryTextDelta"
            ? { summary: (old?.summary || "") + (p.delta ?? "") }
            : old?.summary
              ? { summary: old.summary }
              : {}),
        },
      );
    }
    if (method?.startsWith("turn/") || method?.startsWith("item/") || method === "error") this.emit();
  }

  // MARK: turn

  send(text: string, requestId: string, extra: { origin?: string; continuation?: boolean } = {}): Promise<void> {
    const operation = this.admission
      .catch(() => {})
      .then(async () => {
        await this.ready;
        if (this.seen.has(requestId)) return;
        // The author distinguishes another agent's message from one typed by the user.
        const item: DriverItem = { id: requestId, role: "user", text, ...(extra.origin ? { summary: extra.origin } : {}) };
        // A continuation replays input without adding a duplicate user message to history.
        if (!extra.continuation) this.items.push(item);
        this.error = undefined;
        this.emit();
        try {
          const result = await submitCodexInput(
            this.rpc as CodexRpcLike,
            this.threadId,
            this.turnId,
            text,
            requestId,
            this.model,
          );
          this.turnId = this.completed.has(result.turnId) ? undefined : result.turnId;
          this.busy = !!this.turnId;
          if (!this.busy) this.streaming = false;
          this.seen.add(requestId);
          this.saveState({ interrupted: this.busy });
          this.emit();
        } catch (e) {
          if (!extra.continuation) this.items = this.items.filter((i) => i !== item);
          this.error = e instanceof Error ? e.message : String(e);
          this.emit();
          throw e;
        }
      });
    this.admission = operation;
    return operation;
  }

  /** Resolves when the active turn has finished (idle + not streaming). */
  waitForIdle(timeoutMs = 600_000): Promise<void> {
    if (!this.busy && !this.streaming) return Promise.resolve();
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.idleWaiters = this.idleWaiters.filter((w) => w.timer !== timer);
        reject(new Error(`codex turn did not finish within ${timeoutMs} ms`));
      }, timeoutMs);
      this.idleWaiters.push({ resolve, timer });
    });
  }

  /** The newest assistant reply text in the transcript. */
  lastReply(): string | undefined {
    for (let i = this.items.length - 1; i >= 0; i--) {
      const item = this.items[i]!;
      if (item.role === "assistant" && item.text.trim()) return item.text;
    }
    return undefined;
  }

  itemsSnapshot(): DriverItem[] {
    return [...this.items];
  }

  async rateLimits() {
    await this.ready;
    const rpc = this.rpc as CodexRpcLike;
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      return await Promise.race([
        rpc.request("account/rateLimits/read", {}),
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(Error("Allowance request timed out")), 8000);
        }),
      ]);
    } finally {
      clearTimeout(timer!);
    }
  }

  async listModels(): Promise<{ id: string; name: string }[]> {
    await this.ready;
    const rpc = this.rpc as CodexRpcLike;
    const models: { id: string; name: string }[] = [];
    let cursor: string | undefined;
    do {
      const page: any = await rpc.request("model/list", { limit: 100, ...(cursor ? { cursor } : {}) });
      models.push(...page.data.map((m: any) => ({ id: m.model, name: m.displayName || m.model })));
      cursor = page.nextCursor || undefined;
    } while (cursor);
    return models;
  }

  async setModel(model: string): Promise<void> {
    const operation = this.admission.catch(() => {}).then(async () => {
      await this.ready;
      if (this.busy) throw Error("Wait for this conversation to finish before changing its model");
      this.model = model;
      this.emit();
    });
    this.admission = operation;
    await operation;
  }

  async approve(id: string, accept: boolean, always = false): Promise<void> {
    const m = this.approvals.get(id);
    if (!m) throw Error("This approval is no longer pending");
    // `always` is a BOOLEAN at the door: "false" must not grant one.
    (this.rpc as CodexRpcLike).send({
      id: m.id,
      result: approvalResponse(m.method, accept === true, always === true, m.params),
    });
    this.approvals.delete(id);
    this.emit();
  }

  async stop(): Promise<void> {
    await this.ready;
    if (this.turnId)
      await (this.rpc as CodexRpcLike).request("turn/interrupt", {
        threadId: this.threadId,
        turnId: this.turnId,
      });
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    const rpc = this.rpc as CodexRpcLike | null;
    rpc?.close?.();
  }

  /** ISO instant helper for the caller (tests inject `now`). */
  nowIso(): string {
    return this.now();
  }
}
