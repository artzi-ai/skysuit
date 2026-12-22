/**
 * THE CLOCK IS INJECTED AT EVERY WAKE, NEVER REMEMBERED.
 * A session is fresh; a process may have been asleep for hours. So every wake
 * stamps `at` (ISO) and — when there was a previous wake — `sinceLastMs`.
 * The lesson carried from the agent harness.
 */
export interface Clock {
  now(): Date;
}

export const systemClock: Clock = { now: () => new Date() };

export function fixedClock(iso: string): Clock {
  const fixed = new Date(iso);
  return { now: () => new Date(fixed.getTime()) };
}

export interface WakeStamp {
  /** ISO instant of this wake */
  at: string;
  /** milliseconds since the previous wake, when one exists */
  sinceLastMs?: number;
}

export function wakeStamp(clock: Clock, lastWakeAt?: string | null): WakeStamp {
  const at = clock.now().toISOString();
  if (!lastWakeAt) return { at };
  const prev = Date.parse(lastWakeAt);
  if (Number.isNaN(prev)) return { at };
  return { at, sinceLastMs: Math.max(0, Date.parse(at) - prev) };
}

/** Human line handed to the model in the context block. */
export function clockLine(stamp: WakeStamp): string {
  if (stamp.sinceLastMs === undefined) return `time: ${stamp.at} (first wake; no previous wake)`;
  return `time: ${stamp.at} (${Math.round(stamp.sinceLastMs / 1000)}s since the previous wake)`;
}
