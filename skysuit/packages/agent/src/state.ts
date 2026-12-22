import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import type { Clock } from "./clock.js";

/**
 * STATE (floor 3): session jsonl + memory + action log — every entry dated.
 * Memory is capped in characters and keeps its TAIL (the newest lines), so
 * time compresses the way an agent's memory file does.
 */
export interface AgentRecord {
  at: string;
  kind: string;
  [key: string]: unknown;
}

export class AgentState {
  readonly dir: string;
  private readonly clock: Clock;
  private readonly memoryCapChars: number;

  constructor(options: { dir: string; clock: Clock; memoryCapChars: number }) {
    this.dir = options.dir;
    this.clock = options.clock;
    this.memoryCapChars = options.memoryCapChars;
    mkdirSync(this.dir, { recursive: true });
  }

  private get sessionFile(): string {
    return join(this.dir, "session.jsonl");
  }

  get memoryFile(): string {
    return join(this.dir, "memory.md");
  }

  private get wakeFile(): string {
    return join(this.dir, "wake.json");
  }

  /** The local action log (safety posture): every action the agent takes, dated. */
  get actionFile(): string {
    return join(this.dir, "actions.jsonl");
  }

  /** Append one dated record to the session journal. */
  append(record: Record<string, unknown>): AgentRecord {
    const entry: AgentRecord = { at: this.clock.now().toISOString(), ...record } as AgentRecord;
    appendFileSync(this.sessionFile, `${JSON.stringify(entry)}\n`);
    return entry;
  }

  /**
   * Append one dated line to the LOCAL ACTION LOG (`<data>/actions.jsonl`): every
   * action the agent takes — a tool call (name · family · risky · ok/error · ms),
   * a risky pause, a skip because STOP was pressed, the stop itself.
   */
  appendAction(record: Record<string, unknown>): AgentRecord {
    const entry: AgentRecord = { at: this.clock.now().toISOString(), ...record } as AgentRecord;
    appendFileSync(this.actionFile, `${JSON.stringify(entry)}\n`);
    return entry;
  }

  /** The action log written so far (newest last). */
  actions(): AgentRecord[] {
    if (!existsSync(this.actionFile)) return [];
    return readFileSync(this.actionFile, "utf8")
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line) as AgentRecord);
  }

  /** Every record written so far (bounded by what fits in the journal). */
  entries(): AgentRecord[] {
    if (!existsSync(this.sessionFile)) return [];
    return readFileSync(this.sessionFile, "utf8")
      .split("\n")
      .filter(Boolean)
      .map((line) => JSON.parse(line) as AgentRecord);
  }

  /** The last wake instant, or null on the first wake. */
  lastWakeAt(): string | null {
    if (!existsSync(this.wakeFile)) return null;
    try {
      return (JSON.parse(readFileSync(this.wakeFile, "utf8")) as { at?: string }).at ?? null;
    } catch {
      return null;
    }
  }

  setLastWake(at: string): void {
    writeFileSync(this.wakeFile, `${JSON.stringify({ at })}\n`);
  }

  readMemory(): string {
    return existsSync(this.memoryFile) ? readFileSync(this.memoryFile, "utf8") : "";
  }

  /** Append a dated memory line; if over the cap, drop the OLDEST lines until it fits. */
  appendMemory(note: string): { chars: number; trimmed: boolean } {
    const at = this.clock.now().toISOString();
    const line = `- ${at} — ${note.trim()}\n`;
    let body = this.readMemory() + line;
    let trimmed = false;
    if (body.length > this.memoryCapChars) {
      trimmed = true;
      const lines = body.split("\n").filter((l) => l.length > 0);
      while (lines.length > 1 && lines.join("\n").length + 1 > this.memoryCapChars) lines.shift();
      body = `${lines.join("\n")}\n`;
      if (body.length > this.memoryCapChars) body = body.slice(-this.memoryCapChars);
    }
    mkdirSync(dirname(this.memoryFile), { recursive: true });
    writeFileSync(this.memoryFile, body);
    return { chars: body.length, trimmed };
  }
}
