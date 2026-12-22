import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import type { AgentStatus, AgentStatusState } from "@skysuit/contracts";
import { systemClock, type Clock } from "./clock.js";

/**
 * THE SUIT'S LIVE AGENT STATUS: one small JSON file
 * the Mac app's bubble + skin read —
 *
 *   <data>/status.json = { at, state, since, turn?, utterance?, tool?, note? }
 *
 * `state` is idle · thinking · acting · paused (pausing before a risky action)
 * · stopped (STOP was requested). The bubble paints the skin's thinking arc
 * while `thinking`, the acting reticle while `acting`, and offers STOP while
 * paused; the app watches the file with FSEvents (same clock as the transcript
 * and drawing feeds) — rewritten atomically on every change.
 */
export class StatusFeed {
  readonly file: string;
  private readonly clock: Clock;
  private since: { state: AgentStatusState; at: string } | null = null;

  constructor(options: { file: string; clock?: Clock }) {
    this.file = options.file;
    this.clock = options.clock ?? systemClock;
  }

  /** Write the current state (atomic: tmp → rename). `since` moves only on a state change. */
  write(
    state: AgentStatusState,
    extra: Omit<Partial<AgentStatus>, "at" | "state" | "since"> = {},
  ): AgentStatus {
    const at = this.clock.now().toISOString();
    if (!this.since || this.since.state !== state) this.since = { state, at };
    const status: AgentStatus = { at, state, since: this.since.at, ...extra };
    mkdirSync(dirname(this.file), { recursive: true });
    const tmp = `${this.file}.tmp-${process.pid}`;
    writeFileSync(tmp, `${JSON.stringify(status, null, 2)}\n`);
    renameSync(tmp, this.file);
    return status;
  }

  /** The status on disk now, or null when no turn has run yet. */
  read(): AgentStatus | null {
    if (!existsSync(this.file)) return null;
    try {
      return JSON.parse(readFileSync(this.file, "utf8")) as AgentStatus;
    } catch {
      return null;
    }
  }
}
