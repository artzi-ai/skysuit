/**
 * THE ASSIST ACTION EXECUTOR: the assisted Mac's
 * hostd runs the actions an assister asked for, once the owner allowed them — on the
 * card ("Allow once") or for the rest of the session, per category.
 *
 * The app (skysuit-mac) owns the relay conversation: it polls the relay, draws the
 * approval card, answers it, and posts the result back. What it cannot do itself is
 * run a command or read the host's own tools — that is hostd's job. So the two talk
 * through two files in <data>, the same bridge shape the approval card uses:
 *
 *   <data>/assist-exec.json           the app: { at, actions: [{ id, category, ask }] }
 *                                     (every action the owner allowed and wants run)
 *   <data>/assist-results/<id>.json   hostd: { id, ok, result | error, at }
 *
 * hostd runs each action whose result file does not exist yet (idempotent: a restart
 * never runs the same action twice) and writes its result atomically. The app reads
 * the result files, posts each to POST /api/assist/request/:id/actions/:aid/result,
 * and removes them.
 *
 * Categories (first cut):
 *   shell        run one command (`/bin/zsh -lc`) with a timeout; stdout/stderr capped
 *   logs         `log show --last <window> --style compact` (default 2m), tailed
 *   screen-mac   the wire's own screenshot reading (`observe screenshot`)
 *   screen       alias of screen-mac
 */
import { spawn } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export const ASSIST_EXEC_FILE = "assist-exec.json";
export const ASSIST_RESULTS_DIR = "assist-results";
export const ASSIST_EXEC_TIMEOUT_MS = 20_000;
export const ASSIST_EXEC_MAX_CHARS = 6000;

export interface AssistExecAction {
  id: string;
  category: string;
  ask?: unknown;
}

export interface AssistExecResult {
  id: string;
  ok: boolean;
  result?: unknown;
  error?: string;
  at: string;
}

export interface AssistExecFile {
  at?: string;
  actions?: AssistExecAction[];
}

export interface AssistCapture {
  code: number | null;
  stdout: string;
  stderr: string;
  timedOut: boolean;
}

/** test seam: run one binary (default: spawn + capture, killed at the timeout) */
export type AssistExecRunner = (file: string, args: string[], timeoutMs: number) => Promise<AssistCapture>;

export interface AssistExecOptions {
  timeoutMs?: number;
  maxChars?: number;
  log?: (line: string) => void;
  /** test seam: the command runner */
  run?: AssistExecRunner;
  /** test seam: the wire `observe screenshot` reading (default: WireClient on wire.sock) */
  observe?: (kind: "screenshot") => Promise<Record<string, unknown>>;
}

/** Run one binary and capture its output, killed after `timeoutMs` (never a bare wait). */
export function spawnCapture(
  file: string,
  args: string[],
  timeoutMs: number = ASSIST_EXEC_TIMEOUT_MS,
  capChars: number = ASSIST_EXEC_MAX_CHARS * 4,
): Promise<AssistCapture> {
  return new Promise((resolve) => {
    let stdout = "";
    let stderr = "";
    let timedOut = false;
    let settled = false;
    const child = spawn(file, args, { stdio: ["ignore", "pipe", "pipe"] });
    const finish = (outcome: AssistCapture): void => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      resolve(outcome);
    };
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill("SIGKILL");
    }, timeoutMs);
    child.stdout?.on("data", (chunk: Buffer | string) => {
      if (stdout.length < capChars) stdout += String(chunk);
    });
    child.stderr?.on("data", (chunk: Buffer | string) => {
      if (stderr.length < capChars) stderr += String(chunk);
    });
    child.on("error", (err) => {
      finish({ code: null, stdout, stderr: `${stderr}${err.message}`, timedOut });
    });
    child.on("close", (code) => {
      finish({ code, stdout, stderr, timedOut });
    });
  });
}

/** Keep the head or the tail of a long text, marking the cut. */
export function truncateAssistText(text: string, maxChars: number, mode: "head" | "tail"): string {
  const value = String(text ?? "");
  if (value.length <= maxChars) return value;
  if (mode === "head") return `${value.slice(0, maxChars)}\n… (truncated ${value.length - maxChars} chars)`;
  return `… (truncated ${value.length - maxChars} chars)\n${value.slice(value.length - maxChars)}`;
}

/** The shell command an ask carries: a string, or an object with `command`. */
export function shellCommandFromAsk(ask: unknown): string | null {
  if (typeof ask === "string") {
    const trimmed = ask.trim();
    return trimmed ? trimmed : null;
  }
  if (ask && typeof ask === "object") {
    const obj = ask as Record<string, unknown>;
    if (typeof obj.command === "string" && obj.command.trim()) return obj.command.trim();
  }
  return null;
}

/** The `--last` window a logs ask names (a string like `5m`, or `{ window }`), default 2m. */
export function logsWindowFromAsk(ask: unknown): string {
  const ok = (value: unknown): string | null => {
    if (typeof value !== "string") return null;
    const trimmed = value.trim();
    return /^\d+[smhd]$/.test(trimmed) ? trimmed : null;
  };
  if (typeof ask === "string") return ok(ask) ?? "2m";
  if (ask && typeof ask === "object") return ok((ask as Record<string, unknown>).window) ?? "2m";
  return "2m";
}

/** A reading kept small enough to ride the relay's result body (8 KB cap). */
function boundReading(reading: Record<string, unknown>, maxChars: number): unknown {
  let json = "";
  try {
    json = JSON.stringify(reading);
  } catch {
    return { value: String(reading) };
  }
  if (json.length <= maxChars) return reading;
  const kept: Record<string, unknown> = {};
  for (const key of ["kind", "at", "path", "file", "width", "height", "w", "h", "display", "ok", "error"]) {
    if (reading[key] !== undefined) kept[key] = reading[key];
  }
  kept.truncated = true;
  return kept;
}

/**
 * Run ONE allowed assist action through the host's own hands.
 * Never throws — a failed action is `{ ok: false, error }` so the app can report it.
 */
export async function runAssistAction(
  action: AssistExecAction,
  opts: AssistExecOptions = {},
): Promise<{ ok: boolean; result?: unknown; error?: string }> {
  const timeoutMs = opts.timeoutMs ?? ASSIST_EXEC_TIMEOUT_MS;
  const maxChars = opts.maxChars ?? ASSIST_EXEC_MAX_CHARS;
  const run = opts.run ?? spawnCapture;
  const category = String(action.category ?? "").trim().toLowerCase();
  try {
    switch (category) {
      case "shell": {
        const command = shellCommandFromAsk(action.ask);
        if (!command) return { ok: false, error: "shell: the ask carries no command" };
        const started = Date.now();
        const out = await run("/bin/zsh", ["-lc", command], timeoutMs);
        return {
          ok: true,
          result: {
            command,
            exit: out.code,
            timedOut: out.timedOut,
            ms: Date.now() - started,
            stdout: truncateAssistText(out.stdout, maxChars, "head"),
            stderr: truncateAssistText(out.stderr, maxChars, "tail"),
          },
        };
      }
      case "logs": {
        const window = logsWindowFromAsk(action.ask);
        const out = await run("/usr/bin/log", ["show", "--last", window, "--style", "compact"], timeoutMs);
        const text = truncateAssistText(out.stdout, maxChars, "tail");
        return {
          ok: true,
          result: {
            window,
            exit: out.code,
            timedOut: out.timedOut,
            lines: text ? text.split("\n").length : 0,
            text,
            stderr: truncateAssistText(out.stderr, 1000, "tail"),
          },
        };
      }
      case "screen-mac":
      case "screen": {
        if (!opts.observe) return { ok: false, error: "screen-mac: no wire observe is wired" };
        const reading = await opts.observe("screenshot");
        return { ok: true, result: boundReading(reading ?? {}, maxChars) };
      }
      default:
        return { ok: false, error: `unsupported category: ${category || "(none)"}` };
    }
  } catch (err) {
    return { ok: false, error: err instanceof Error ? err.message : String(err) };
  }
}

/** An action id is 10 hex; keep it a plain file name whatever arrives. */
export function assistResultFileName(id: string): string {
  return `${String(id).replace(/[^A-Za-z0-9_.-]/g, "_")}.json`;
}

/**
 * One pass of the assist executor: read `<data>/assist-exec.json`, run every action
 * that has no result file yet, write `<data>/assist-results/<id>.json`. Returns how
 * many it ran. Never throws (a bridge failure must not take the daemon down).
 */
export async function syncAssistExec(dataDir: string, opts: AssistExecOptions = {}): Promise<number> {
  let parsed: AssistExecFile;
  try {
    parsed = JSON.parse(readFileSync(join(dataDir, ASSIST_EXEC_FILE), "utf8")) as AssistExecFile;
  } catch {
    return 0;
  }
  const actions = Array.isArray(parsed?.actions) ? parsed.actions : [];
  if (!actions.length) return 0;
  const resultsDir = join(dataDir, ASSIST_RESULTS_DIR);
  let ran = 0;
  for (const action of actions) {
    if (!action || typeof action.id !== "string" || !action.id) continue;
    const resultPath = join(resultsDir, assistResultFileName(action.id));
    if (existsSync(resultPath)) continue;
    const outcome = await runAssistAction(action, opts);
    const body: AssistExecResult = {
      id: action.id,
      ok: outcome.ok,
      ...(outcome.result !== undefined ? { result: outcome.result } : {}),
      ...(outcome.error ? { error: outcome.error } : {}),
      at: new Date().toISOString(),
    };
    try {
      mkdirSync(resultsDir, { recursive: true });
      const tmp = join(resultsDir, `.tmp-${process.pid}-${Date.now()}.json`);
      writeFileSync(tmp, `${JSON.stringify(body, null, 2)}\n`);
      renameSync(tmp, resultPath);
      ran += 1;
      opts.log?.(
        `assist: ${action.category} ${action.id} — ${outcome.ok ? "ok" : (outcome.error ?? "failed")}`,
      );
    } catch {
      // a result write failure must never take the daemon down
    }
  }
  return ran;
}
