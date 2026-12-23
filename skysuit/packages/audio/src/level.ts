import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import type { AudioLevelFeed, SkysuitConfig } from "@skysuit/contracts";

/**
 * THE AUDIO LEVEL FEED — the listener meters what it hears so a skin can react
 * to it (a ring that glows and changes shape while the user speaks, a centre
 * glow that flickers).
 *
 * The listener meters each frame it hears and republishes ONE small JSON file,
 * rewritten atomically (`<dir>/.tmp-<pid>` → rename), throttled so the disk
 * sees at most one write per `minWriteMs`:
 *
 *   <data>/audio/level.json = { at, level, sourceId? }
 *
 * The Mac app watches that directory (`LevelController` in AudioLevel.swift)
 * and paints the skin's face from it. A file older than 1.5 s reads as
 * silence (the app's own staleness check) — a stopped listener never leaves
 * the face frozen at its last loud value.
 */

export const LIVE_LEVEL_FILE = "level.json";

/** The live level feed path inside an audio dir. */
export function liveLevelPath(dir: string): string {
  return join(dir, LIVE_LEVEL_FILE);
}

/** The audio dir for a config (`<root>/<directories.data>/audio`) — the same one the app reads. */
export function audioDirectory(config: Pick<SkysuitConfig, "directories">, root: string = process.cwd()): string {
  return resolve(root, config.directories.data, "audio");
}

/**
 * Map an RMS on Int16 samples (0…32768) to the 0…1 level the skin paints:
 * -55 dB → 0, -10 dB → 1. The Mac app's microphone meter uses the SAME scale
 * (float RMS ÷ 32768, the same dB window), so the two sources look alike.
 */
export function levelFromRms(rmsInt16: number): number {
  const db = 20 * Math.log10(Math.max(rmsInt16 / 32768, 1e-7));
  return Math.max(0, Math.min(1, (db + 55) / 45));
}

export interface LiveLevelOptions {
  /** the audio dir (`audioDirectory(config)` or `config.directories.data + /audio`) */
  dir: string;
  /** the clock, injected (default: real time) */
  clock?: () => Date;
  /** at most one write per this many ms (default 50 = 20 Hz) */
  minWriteMs?: number;
}

export class LiveLevel {
  readonly dir: string;
  private readonly clock: () => Date;
  private readonly minWriteMs: number;
  private lastWriteMs = Number.NEGATIVE_INFINITY;

  constructor(options: LiveLevelOptions) {
    this.dir = options.dir;
    this.clock = options.clock ?? (() => new Date());
    this.minWriteMs = Math.max(0, options.minWriteMs ?? 50);
  }

  get path(): string {
    return liveLevelPath(this.dir);
  }

  /**
   * Publish a level (clamped to 0…1). Throttled: returns true when it wrote,
   * false when a write happened inside `minWriteMs`.
   */
  push(level: number, sourceId?: string): boolean {
    const at = this.clock();
    const ms = at.getTime();
    if (ms - this.lastWriteMs < this.minWriteMs) return false;
    this.lastWriteMs = ms;
    this.write(Math.max(0, Math.min(1, level)), at, sourceId);
    return true;
  }

  /** The feed as it stands on disk, or null when nothing was written yet. */
  read(): AudioLevelFeed | null {
    try {
      return JSON.parse(readFileSync(this.path, "utf8")) as AudioLevelFeed;
    } catch {
      return null;
    }
  }

  private write(level: number, at: Date, sourceId?: string): void {
    mkdirSync(this.dir, { recursive: true });
    const feed: AudioLevelFeed = { at: at.toISOString(), level, ...(sourceId ? { sourceId } : {}) };
    const tmp = `${this.path}.tmp-${process.pid}`;
    writeFileSync(tmp, `${JSON.stringify(feed, null, 2)}\n`);
    renameSync(tmp, this.path);
  }
}
