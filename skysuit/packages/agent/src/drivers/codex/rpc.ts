/**
 * CODEX APP-SERVER RPC.
 *
 * Spawns `node <@openai/codex>/bin/codex.js app-server` (the codex binary is NOT
 * assumed on PATH — it is resolved from the npm package) and
 * speaks newline-delimited JSON-RPC over stdio: requests carry `id`, server
 * notifications carry `method` with no `id`.
 */

import { spawn, type ChildProcessWithoutNullStreams } from "node:child_process";
import { createInterface } from "node:readline";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";

export type Rpc = { request(method: string, params: any): Promise<any> };

/** The path to the codex CLI entry, from the installed @openai/codex package. */
export function codexCliPath(): string {
  const require = createRequire(import.meta.url);
  const pkg = require.resolve("@openai/codex/package.json");
  return join(dirname(pkg), "bin", "codex.js");
}

export interface CodexRpcOptions {
  /** child env (the scrubbed set — never process.env with secrets) */
  env?: Record<string, string>;
  onMessage: (message: any) => void;
  onExit: (error: Error) => void;
  /** CLI entry path override (tests use a fake server) */
  cliPath?: string;
  /** extra argv after the entry (default: ["app-server"]) */
  args?: string[];
  /** per-request timeout (ms, default 60 000) */
  timeoutMs?: number;
}

export class CodexRpc implements Rpc {
  private child: ChildProcessWithoutNullStreams;
  private next = 0;
  private pending = new Map<
    number,
    {
      resolve: (value: any) => void;
      reject: (error: Error) => void;
      timer: NodeJS.Timeout;
    }
  >();
  private closed = false;
  private readonly timeoutMs: number;

  constructor(options: CodexRpcOptions) {
    const cli = options.cliPath ?? codexCliPath();
    this.timeoutMs = options.timeoutMs ?? 60_000;
    this.child = spawn(process.execPath, [cli, ...(options.args ?? ["app-server"])], {
      env: (options.env ?? process.env) as NodeJS.ProcessEnv,
      stdio: "pipe",
    });
    createInterface({ input: this.child.stdout }).on("line", (line) => {
      let message: any;
      try {
        message = JSON.parse(line);
      } catch {
        return;
      }
      if (message.id !== undefined && !message.method) {
        const p = this.pending.get(message.id);
        if (!p) return;
        clearTimeout(p.timer);
        this.pending.delete(message.id);
        if (message.error) p.reject(new Error(message.error.message));
        else p.resolve(message.result);
      } else options.onMessage(message);
    });
    // Raw diagnostics can expose process configuration.
    this.child.stderr.on("data", () => {});
    const fail = (error: Error) => {
      for (const p of this.pending.values()) {
        clearTimeout(p.timer);
        p.reject(error);
      }
      this.pending.clear();
      if (!this.closed) {
        this.closed = true;
        options.onExit(error);
      }
    };
    this.child.on("error", fail);
    this.child.on("exit", (code) =>
      fail(new Error(`Codex app server exited (${code}). Restart skysuit to reconnect.`)),
    );
  }

  request(method: string, params: any): Promise<any> {
    if (this.closed) return Promise.reject(Error("Codex app server is closed"));
    const id = ++this.next;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(Error(`Codex ${method} timed out`));
      }, this.timeoutMs);
      this.pending.set(id, { resolve, reject, timer });
      this.send({ id, method, params });
    });
  }

  send(message: any) {
    if (!this.closed) this.child.stdin.write(JSON.stringify(message) + "\n");
  }

  async open() {
    await this.request("initialize", {
      clientInfo: { name: "skysuit", title: "Skysuit", version: "0.0.1" },
      capabilities: { experimentalApi: true },
    });
    this.send({ method: "initialized", params: {} });
  }

  close() {
    this.closed = true;
    for (const p of this.pending.values()) {
      clearTimeout(p.timer);
      p.reject(Error("Codex app server closed"));
    }
    this.pending.clear();
    this.child.kill("SIGTERM");
  }
}

/** A turn can finish before steering arrives. Starting a turn is safe once none is active. */
export async function submitCodexInput(
  rpc: Rpc,
  threadId: string,
  turnId: string | undefined,
  text: string,
  requestId: string,
  model?: string,
) {
  const input = [{ type: "text", text, text_elements: [] }];
  if (turnId) {
    try {
      return await rpc.request("turn/steer", {
        threadId,
        expectedTurnId: turnId,
        input,
        clientUserMessageId: requestId,
      });
    } catch (error) {
      if (
        !/no active turn|not active|expected.*turn|mismatch|not.*in.progress/i.test(
          String(error),
        )
      )
        throw error;
      const { thread } = await rpc.request("thread/read", {
        threadId,
        includeTurns: true,
      });
      if (thread.turns?.some((t: any) => t.status === "inProgress"))
        throw error;
    }
  }
  const result = await rpc.request("turn/start", {
    threadId,
    input,
    clientUserMessageId: requestId,
    ...(model ? { model } : {}),
  });
  return { turnId: result.turn.id as string };
}

/** Empty native threads may have no saved rollout until their first turn. */
export async function openCodexThread(
  rpc: Rpc,
  saved: string | undefined,
  params: any,
  hasHistory: boolean,
) {
  try {
    return await rpc.request(
      saved ? "thread/resume" : "thread/start",
      saved ? { ...params, threadId: saved, excludeTurns: true } : params,
    );
  } catch (error) {
    if (saved && !hasHistory && /no rollout found for thread id/i.test(String(error)))
      return rpc.request("thread/start", params);
    throw error;
  }
}
