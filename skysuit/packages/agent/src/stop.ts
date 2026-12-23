import { existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

/**
 * THE ALWAYS-ON STOP SIGNAL: the suit writes one
 * small file when the user hits STOP (Escape twice, the bubble's STOP button, or
 * `skysuit --stop`) —
 *
 *   <data>/stop.json = { at: <epoch ms>, by: "escape-twice" | "button" | "cli" }
 *
 * The harness checks it between steps and inside the pause before a risky
 * action (`AgentHarness` → `StopSignal.requestedSince(wakeStartMs)`). A signal
 * older than the current wake is stale and ignored, so a stop never leaks into
 * the next turn. The signal is written atomically (tmp → rename).
 */
export interface StopRequest {
  /** epoch milliseconds when STOP was pressed */
  at: number;
  /** who pressed it (escape-twice · button · cli) */
  by?: string;
}

export class StopSignal {
  readonly file: string;

  constructor(file: string) {
    this.file = file;
  }

  /** The stop instant on disk in epoch ms, or null when there is no signal. */
  requestedAt(): number | null {
    if (!existsSync(this.file)) return null;
    try {
      const raw = JSON.parse(readFileSync(this.file, "utf8")) as { at?: number | string };
      if (typeof raw.at === "number" && Number.isFinite(raw.at)) return raw.at;
      if (typeof raw.at === "string") {
        const ms = Date.parse(raw.at);
        return Number.isFinite(ms) ? ms : null;
      }
      return null;
    } catch {
      return null;
    }
  }

  /** True when STOP was pressed at or after `sinceMs` (the wake's start, epoch ms). */
  requestedSince(sinceMs: number): boolean {
    const at = this.requestedAt();
    return at !== null && at >= sinceMs;
  }

  /** Write a STOP request (the suit's path); returns what was written. */
  request(nowMs: number = Date.now(), by = "user"): StopRequest {
    const req: StopRequest = { at: nowMs, by };
    mkdirSync(dirname(this.file), { recursive: true });
    const tmp = `${this.file}.tmp-${process.pid}`;
    writeFileSync(tmp, `${JSON.stringify(req, null, 2)}\n`);
    renameSync(tmp, this.file);
    return req;
  }

  /** Remove the signal (after a stop was consumed). */
  clear(): void {
    if (existsSync(this.file)) unlinkSync(this.file);
  }
}
