/**
 * TRIGGERS (floor 3 VARIABLES): the clock wakes the agent — a quiet-state tick
 * on an interval, and a wake-on-speak path. The trigger only says WHEN; the
 * harness decides what a wake does.
 */
export interface TickSchedule {
  intervalMs: number;
  /** the next instant the tick is due, strictly after `after` */
  nextAt(after: Date): Date;
  /** true when a wake is due: no previous tick, or `intervalMs` have passed since it */
  due(now: Date, lastTickAt?: string | null): boolean;
}

export function tickSchedule(intervalMs: number, anchor: Date): TickSchedule {
  if (!Number.isFinite(intervalMs) || intervalMs <= 0) throw new Error("tickSchedule: intervalMs must be positive");
  const anchorMs = anchor.getTime();
  return {
    intervalMs,
    nextAt(after: Date): Date {
      const n = Math.floor((after.getTime() - anchorMs) / intervalMs) + 1;
      return new Date(anchorMs + n * intervalMs);
    },
    due(now: Date, lastTickAt?: string | null): boolean {
      if (!lastTickAt) return true;
      const last = Date.parse(lastTickAt);
      return !Number.isNaN(last) && now.getTime() - last >= intervalMs;
    },
  };
}
