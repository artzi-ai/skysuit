/**
 * CLAUDE TURN DRIVER — an in-memory transcript plus session-id and
 * standing-rule persistence; the MCP server is the skysuit bridge (`mcp.ts`)
 * and its `approval` tool rides a Unix socket to this driver's approval cards.
 *
 *   claude -p (stream-json in/out)  →  one turn per stdin user line
 *   →  assistant / user(tool_result) / result events  →  DriverState
 *   →  permission prompts: mcp__skysuit__approval  ↔  approval door  ↔  approve()
 */

import { spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import { randomUUID } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer, type Server } from "node:net";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { agentChildEnv } from "../env.js";
import type { DriverApproval, DriverItem, DriverState, TurnDriver } from "../types.js";
import {
  CLAUDE_APPROVAL_TIMEOUT_MS,
  CLAUDE_MCP_SERVER,
  CLAUDE_TURN_IDLE_MS,
  claudeArgs,
  claudeBinary,
  claudeRuleFor,
  claudeRuleMatches,
  type ClaudePermissionMode,
} from "./args.js";

export type ClaudeApprovalDecision =
  | { behavior: "allow"; updatedInput: unknown }
  | { behavior: "deny"; message: string };

/** The skysuit MCP bridge entry (from `skysuitMcpServer()`); the driver adds `--approval-socket`. */
export interface ClaudeMcpServerEntry {
  command: string;
  args: string[];
}

export interface ClaudeDriverOptions {
  /** the directory the claude session runs in (cwd) */
  cwd: string;
  /** identity instructions appended to the CLI's own */
  instructions: string;
  model?: string;
  permissionMode?: ClaudePermissionMode;
  allowDanger?: boolean;
  /** the CLI's own host tools (default true); false ⇒ `--tools ""` — only the skysuit MCP tools */
  hostTools?: boolean;
  /** config.tools.enabled — the suit-tool families pre-allowed on the MCP bridge (omitted ⇒ all) */
  enabledFamilies?: string[];
  /** the skysuit MCP bridge command (the suit's tools + the approval gate) */
  mcpServer: ClaudeMcpServerEntry;
  /** persist the session id + standing permission rules (default: in-memory) */
  stateFile?: string;
  /** claude executable override (default resolver: CLAUDE_BIN → PATH → nvm → homebrew) */
  bin?: string;
  /** child env override (default: agentChildEnv().env, ANTHROPIC_* removed) */
  env?: Record<string, string>;
  /** journal sink — the host passes AgentState.append */
  journal?: (entry: Record<string, unknown>) => void;
  /** idle timeout for one turn (default CLAUDE_TURN_IDLE_MS) */
  idleTimeoutMs?: number;
  /** clock for tests */
  now?: () => string;
  /** spawn override for tests */
  spawn?: (bin: string, args: string[], options: { cwd: string; env: Record<string, string> }) => ChildProcessWithoutNullStreams;
  /** binary resolver override for tests */
  resolveBinary?: (option?: string) => string;
}

interface ClaudeStateFile {
  sessionId?: string;
  interrupted?: boolean;
  /** standing "always allow" rules (what the CLI cannot retain itself) */
  rules?: string[];
}

interface PendingApproval {
  approval: DriverApproval;
  input: unknown;
  settle: (decision: ClaudeApprovalDecision) => void;
  timer: ReturnType<typeof setTimeout>;
}

interface ActiveTurn {
  done: Promise<void>;
  finish: (error?: string) => void;
  assistantText: boolean;
  rearm: () => void;
}

function resultText(content: unknown): string {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  return content
    .map((block: any) => (block?.type === "text" ? block.text : `[${block?.type ?? "content"}]`))
    .join("\n");
}

export class ClaudeDriver implements TurnDriver {
  readonly kind = "claude" as const;
  private readonly options: ClaudeDriverOptions;
  private child?: ChildProcessWithoutNullStreams;
  private exited: Promise<void> = Promise.resolve();
  private sessionId: string | null = null;
  private queue: Promise<unknown> = Promise.resolve();
  private stopping: Promise<void> = Promise.resolve();
  private generation = 0;
  private admissions = 0;
  private seen = new Set<string>();
  private closed = false;
  private turn: ActiveTurn | undefined;
  private items: DriverItem[] = [];
  private activity = "thinking";
  private error: string | undefined;
  private model: string | undefined;
  private limits: unknown;
  private approvals = new Map<string, PendingApproval>();
  private rules: string[] = [];
  private listeners = new Set<(state: DriverState) => void>();
  private idleWaiters: Array<{ resolve: () => void; timer: NodeJS.Timeout }> = [];
  private tmpDir: string | null = null;
  private approvalSocketPath: string | null = null;
  private approvalServer: Server | null = null;
  private readonly idleTimeoutMs: number;
  private readonly now: () => string;

  constructor(options: ClaudeDriverOptions) {
    this.options = options;
    this.model = options.model;
    this.now = options.now ?? (() => new Date().toISOString());
    this.idleTimeoutMs = options.idleTimeoutMs ?? CLAUDE_TURN_IDLE_MS;
    const saved = this.loadState();
    this.sessionId = saved?.sessionId ?? null;
    this.rules = (saved?.rules ?? []).filter((rule): rule is string => typeof rule === "string");
    if (saved?.interrupted) this.error = "Previous turn was interrupted. Send a message to resume.";
    this.emit();
  }

  private get busy(): boolean {
    return !!this.turn || this.admissions > 0;
  }

  // MARK: state

  currentState(): DriverState {
    return {
      ...(this.model ? { model: this.model } : {}),
      items: [...this.items],
      busy: this.busy,
      streaming: false,
      ...(this.busy ? { activity: this.activity } : {}),
      ...(this.error ? { error: this.error } : {}),
      approvals: [...this.approvals.values()].map((pending) => pending.approval),
    };
  }

  onState(listener: (state: DriverState) => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private emit(): void {
    const state = this.currentState();
    for (const listener of this.listeners) listener(state);
    if (!this.busy && this.idleWaiters.length > 0) {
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

  private record(item: DriverItem): void {
    if (!item.text.trim()) return;
    this.upsert(item);
    this.options.journal?.({ kind: "item", role: item.role, text: item.text.slice(0, 4000) });
  }

  // MARK: persisted session + standing rules

  private loadState(): ClaudeStateFile | null {
    const file = this.options.stateFile;
    if (!file || !existsSync(file)) return null;
    try {
      return JSON.parse(readFileSync(file, "utf8")) as ClaudeStateFile;
    } catch {
      return null;
    }
  }

  private saveState(patch: Partial<ClaudeStateFile>): void {
    const file = this.options.stateFile;
    if (!file) return;
    const merged = { ...(this.loadState() ?? {}), ...patch };
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, `${JSON.stringify(merged, null, 2)}\n`);
  }

  private allowRules(): string[] {
    return this.rules;
  }

  private rememberRule(rule: string): void {
    if (this.rules.includes(rule)) return;
    this.rules = [...this.rules, rule];
    this.saveState({ rules: this.rules });
    this.record({ id: randomUUID(), role: "thinking", text: `Standing permission remembered: ${rule} — will not ask again.` });
  }

  // MARK: approvals

  /** The CLI's permission gate (called over the approval door by mcp.ts's `approval` tool). */
  requestApproval(request: { tool: string; input?: unknown; timeoutMs?: number }): Promise<ClaudeApprovalDecision> {
    const covered = this.allowRules().find((rule) => claudeRuleMatches(rule, request.tool, request.input));
    if (covered) return Promise.resolve({ behavior: "allow", updatedInput: request.input ?? {} });
    const id = `claude:${randomUUID()}`;
    const timeoutMs = request.timeoutMs && request.timeoutMs > 0 ? request.timeoutMs : CLAUDE_APPROVAL_TIMEOUT_MS;
    const seconds = Math.round(timeoutMs / 1000);
    return new Promise<ClaudeApprovalDecision>((resolve) => {
      const timer = setTimeout(
        () =>
          this.settleApproval(id, {
            behavior: "deny",
            message: `No approval arrived within ${seconds}s, so the call was refused. Ask the user in chat what they want instead, or try a narrower action.`,
          }),
        timeoutMs,
      );
      const stand = claudeRuleFor(request.tool, request.input);
      this.approvals.set(id, {
        approval: {
          id,
          kind: "claude/permission",
          command: request.tool,
          // The card's own buttons decide the scope — the reason states what was asked, never a promise
          // about a standing rule the card does not offer.
          reason:
            request.tool === "Bash"
              ? "Claude asked to run a command on this Mac."
              : `Claude asked to use ${request.tool} on this Mac.`,
          details: JSON.stringify(request.input ?? {}, null, 2),
          always: stand ? "persistent" : null,
        },
        input: request.input ?? {},
        settle: resolve,
        timer,
      });
      this.emit();
    });
  }

  async approve(id: string, accept: boolean, always = false): Promise<void> {
    const pending = this.approvals.get(id);
    if (!pending) throw Error("This approval is no longer pending");
    // A decline applies only to this call; "always" writes a standing rule when one is safe.
    if (accept && always) {
      const rule = claudeRuleFor(pending.approval.command ?? "", pending.input);
      if (rule) this.rememberRule(rule);
    }
    this.settleApproval(
      id,
      accept
        ? { behavior: "allow", updatedInput: pending.input }
        : { behavior: "deny", message: "The user declined this tool call." },
    );
  }

  private settleApproval(approvalId: string, decision: ClaudeApprovalDecision): void {
    const pending = this.approvals.get(approvalId);
    if (!pending) return;
    clearTimeout(pending.timer);
    this.approvals.delete(approvalId);
    this.emit();
    pending.settle(decision);
  }

  private denyAllPending(message: string): void {
    for (const id of [...this.approvals.keys()]) this.settleApproval(id, { behavior: "deny", message });
  }

  // MARK: child

  private ensureDoor(): string {
    if (this.approvalSocketPath) return this.approvalSocketPath;
    const dir = mkdtempSync(join(tmpdir(), "skc-"));
    this.tmpDir = dir;
    const socketPath = join(dir, "approval.sock");
    const server = createServer((conn) => {
      let buf = "";
      conn.setEncoding("utf8");
      conn.on("data", (chunk) => {
        buf += chunk;
        const nl = buf.indexOf("\n");
        if (nl < 0) return;
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        let request: { tool?: unknown; input?: unknown; timeoutMs?: unknown } = {};
        try {
          request = JSON.parse(line);
        } catch {
          conn.end();
          return;
        }
        const tool = typeof request.tool === "string" ? request.tool : "";
        void this.requestApproval({
          tool,
          input: request.input,
          ...(typeof request.timeoutMs === "number" ? { timeoutMs: request.timeoutMs } : {}),
        })
          .then((decision) => conn.end(`${JSON.stringify(decision)}\n`))
          .catch((err) => conn.end(`${JSON.stringify({ behavior: "deny", message: String(err) })}\n`));
      });
      conn.on("error", () => {});
    });
    server.on("error", () => {});
    server.listen(socketPath);
    this.approvalServer = server;
    this.approvalSocketPath = socketPath;
    return socketPath;
  }

  private childEnv(): Record<string, string> {
    const env = { ...(this.options.env ?? agentChildEnv().env) };
    // Claude auth is the local login (~/.claude.json); an env key would bill an API key instead.
    delete env.ANTHROPIC_API_KEY;
    delete env.ANTHROPIC_AUTH_TOKEN;
    delete env.CLAUDE_CODE_OAUTH_TOKEN;
    // The suit's MCP tools are a small fixed set already pre-allowed via --allowedTools;
    // the CLI's tool-search deferral only spends a model round trip re-discovering them
    // (fresh session: first tool call 2.5 s vs 1.44 s warm). Declare them in full instead.
    if (env.ENABLE_TOOL_SEARCH === undefined) env.ENABLE_TOOL_SEARCH = "false";
    return env;
  }

  private open(): ChildProcessWithoutNullStreams {
    if (this.child) return this.child;
    const saved = this.loadState()?.sessionId ?? this.sessionId;
    const session = saved ?? randomUUID();
    this.sessionId = session;
    const socketPath = this.ensureDoor();
    const mcpFile = join(this.tmpDir!, "mcp.json");
    writeFileSync(
      mcpFile,
      JSON.stringify({
        mcpServers: {
          [CLAUDE_MCP_SERVER]: {
            command: this.options.mcpServer.command,
            args: [...this.options.mcpServer.args, "--approval-socket", socketPath],
          },
        },
      }),
      { mode: 0o600 },
    );
    const args = claudeArgs({
      config: {
        ...(this.model ? { model: this.model } : {}),
        ...(this.options.permissionMode ? { permissionMode: this.options.permissionMode } : {}),
        ...(this.options.allowDanger !== undefined ? { allowDanger: this.options.allowDanger } : {}),
        ...(this.options.hostTools !== undefined ? { hostTools: this.options.hostTools } : {}),
        ...(this.options.enabledFamilies !== undefined ? { enabledFamilies: this.options.enabledFamilies } : {}),
      },
      session,
      resume: !!saved,
      mcpFile,
      instructions: this.options.instructions,
    });
    const bin = this.options.resolveBinary ? this.options.resolveBinary(this.options.bin) : claudeBinary(this.options.bin);
    const spawnChild = this.options.spawn ?? spawn;
    const child = spawnChild(bin, args, { cwd: this.options.cwd, env: this.childEnv() }) as ChildProcessWithoutNullStreams;
    this.child = child;

    let failure: string | undefined;
    child.stderr?.resume();
    child.on("error", (err: Error) => {
      failure = err.message;
    });
    child.stdin.on("error", (err: Error) => {
      failure = err.message;
      child.kill();
    });
    createInterface({ input: child.stdout }).on("line", (line) => {
      if (this.child !== child) return;
      let event: any;
      try {
        event = JSON.parse(line);
      } catch {
        return;
      }
      if (event?.session_id && this.sessionId && event.session_id !== this.sessionId) return;
      // Session activity resets the idle timeout so a long-running turn can keep producing output.
      if (event) this.turn?.rearm();
      if (event?.type === "system" && event.subtype === "init") {
        if (typeof event.session_id === "string" && event.session_id) {
          this.sessionId = event.session_id;
          this.saveState({ sessionId: event.session_id });
        }
        if (typeof event.model === "string" && event.model) this.model = event.model;
        this.emit();
        return;
      }
      this.onEvent(event);
    });
    this.exited = new Promise<void>((resolveExit) => {
      child.once("close", (code, signal) => {
        if (this.child === child) {
          this.child = undefined;
          this.turn?.finish(
            failure ?? `Claude Code exited (${signal ?? code}). Check the local Claude login and session.`,
          );
        }
        resolveExit();
      });
    });
    return child;
  }

  private onEvent(event: any): void {
    if (event.type === "rate_limit_event") {
      this.limits = event.rate_limit_info;
      return;
    }
    if (event.type === "system") {
      if (event.subtype === "permission_denied") {
        const name = event.tool_name ?? "Claude tool";
        this.record({
          id: event.tool_use_id ? `${event.tool_use_id}:denied` : randomUUID(),
          role: "tool",
          text: `Permission denied: ${name}${event.message ? ` — ${event.message}` : ""}`,
        });
        this.emit();
      }
      return;
    }
    if (!this.turn) return;
    if (event.type === "result") {
      const failed = event.is_error || event.subtype !== "success";
      if (!failed && !this.turn.assistantText && typeof event.result === "string" && event.result.trim())
        this.record({ id: randomUUID(), role: "assistant", text: event.result });
      for (const denial of event.permission_denials ?? [])
        this.record({
          id: denial.tool_use_id ? `${denial.tool_use_id}:denied` : randomUUID(),
          role: "tool",
          text: `Permission denied: ${denial.tool_name ?? "Claude tool"}`,
        });
      this.turn.finish(
        failed ? event.errors?.join("\n") || event.result || `Claude reported ${event.subtype}` : undefined,
      );
      return;
    }
    if (!["assistant", "user"].includes(event.type) || !Array.isArray(event.message?.content)) return;
    for (const block of event.message.content) {
      if (event.type === "assistant" && block.type === "thinking") {
        // A signed thinking block can have no visible text. record() skips the empty row.
        const text = String(block.thinking ?? block.text ?? "");
        this.record({ id: randomUUID(), role: "thinking", text, summary: text });
        this.activity = "thinking";
      } else if (event.type === "assistant" && block.type === "text") {
        this.record({ id: randomUUID(), role: "assistant", text: String(block.text ?? "") });
        this.turn.assistantText = true;
        this.activity = "thinking";
      } else if (event.type === "assistant" && block.type === "tool_use") {
        this.activity = "working";
        this.record({
          id: String(block.id ?? randomUUID()),
          role: "tool",
          text: `${block.name}\n${JSON.stringify(block.input ?? {})}`,
        });
      } else if (event.type === "user" && block.type === "tool_result") {
        const outcome = `${block.is_error ? "Tool error" : "Tool result"}\n${resultText(block.content)}`;
        const existing = this.items.find((item) => item.id === String(block.tool_use_id ?? ""));
        if (existing) {
          const merged = { ...existing, text: `${existing.text}\n${outcome}` };
          this.upsert(merged);
          this.options.journal?.({ kind: "item", role: "tool", text: merged.text.slice(0, 4000) });
        } else {
          this.record({
            id: `${block.tool_use_id ?? randomUUID()}:result`,
            role: "tool",
            text: `${outcome} (${block.tool_use_id ?? "?"})`,
          });
        }
        this.activity = "thinking";
      }
    }
    this.emit();
  }

  // MARK: turn

  send(text: string, requestId: string, extra: { origin?: string; continuation?: boolean } = {}): Promise<void> {
    const generation = this.generation;
    this.admissions++;
    const operation = this.queue
      .catch(() => {})
      .then(async () => {
        if (this.seen.has(requestId)) return;
        await this.turn?.done;
        await this.stopping;
        if (this.closed || this.generation !== generation) throw Error("Claude turn was interrupted");
        const child = this.open();
        this.error = undefined;
        this.activity = "thinking";
        let release!: () => void;
        const done = new Promise<void>((resolve) => {
          release = resolve;
        });
        let timer: ReturnType<typeof setTimeout> | undefined;
        let finished = false;
        const rearm = () => {
          if (finished) return;
          if (timer) clearTimeout(timer);
          timer = setTimeout(() => {
            void this.terminate(
              `Claude turn timed out after ${Math.round(this.idleTimeoutMs / 60_000)} minutes without a word from Claude`,
            );
          }, this.idleTimeoutMs);
        };
        rearm();
        this.turn = {
          done,
          assistantText: false,
          rearm,
          finish: (error?: string) => {
            if (finished) return;
            finished = true;
            if (timer) clearTimeout(timer);
            this.turn = undefined;
            this.denyAllPending("The turn ended before the user answered, so the call was refused.");
            this.error = error;
            this.saveState({ interrupted: !!error });
            this.emit();
            release();
          },
        };
        this.saveState({ interrupted: true });
        this.emit();
        try {
          await new Promise<void>((resolve, reject) => {
            const line = `${JSON.stringify({ type: "user", message: { role: "user", content: text } })}\n`;
            child.stdin.write(line, (err) => (err ? reject(err) : resolve()));
          });
        } catch (error) {
          await this.terminate(String(error));
          throw error;
        }
        if (!extra.continuation)
          this.record({
            id: requestId,
            role: "user",
            text,
            ...(extra.origin ? { summary: extra.origin } : {}),
          });
        this.seen.add(requestId);
        this.emit();
      })
      .catch((error) => {
        this.error = error instanceof Error ? error.message : String(error);
        this.emit();
        throw error;
      })
      .finally(() => {
        this.admissions--;
        this.emit();
      });
    this.queue = operation.catch(() => {});
    return operation;
  }

  private terminate(reason: string): Promise<void> {
    this.generation++;
    // Ending the turn invalidates its outstanding approval cards.
    this.denyAllPending("The turn ended before the user answered, so the call was refused.");
    const child = this.child;
    if (!child) return this.stopping;
    this.child = undefined;
    child.kill("SIGTERM");
    const timer = setTimeout(() => child.kill("SIGKILL"), 1500);
    this.stopping = this.exited.then(() => {
      clearTimeout(timer);
      this.turn?.finish(reason);
    });
    return this.stopping;
  }

  async stop(): Promise<void> {
    await this.terminate("Claude turn was interrupted. Send a message to resume.");
  }

  async close(): Promise<void> {
    if (this.closed) return;
    this.closed = true;
    await this.stop();
    this.approvalServer?.close();
    this.approvalServer = null;
    this.approvalSocketPath = null;
    if (this.tmpDir) {
      rmSync(this.tmpDir, { recursive: true, force: true });
      this.tmpDir = null;
    }
  }

  /** Resolves when the active turn has finished (idle + not streaming). */
  waitForIdle(timeoutMs = CLAUDE_TURN_IDLE_MS): Promise<void> {
    if (!this.busy) return Promise.resolve();
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.idleWaiters = this.idleWaiters.filter((w) => w.timer !== timer);
        reject(new Error(`claude turn did not finish within ${timeoutMs} ms`));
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

  rateLimits() {
    return this.limits;
  }

  async listModels(): Promise<{ id: string; name: string }[]> {
    return [...new Set(["sonnet", "opus", "fable", this.model, this.options.model].filter((id): id is string => !!id))].map(
      (id) => ({ id, name: id }),
    );
  }

  async setModel(model: string): Promise<void> {
    if (this.turn) throw Error("Conversation is busy");
    await this.terminate("Model changed");
    this.model = model;
    this.emit();
  }

  /** ISO instant helper for the caller (tests inject `now`). */
  nowIso(): string {
    return this.now();
  }
}
