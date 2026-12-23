import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import type { Annotation, Rect, SkysuitConfig } from "@skysuit/contracts";
import { MOMENTARY_TTL_MS, pruneExpired, resolveAnnotations } from "./lifetime.js";

/**
 * THE DRAWING LAYER'S FEED:
 *
 *   a transparent click-through NSPanel above the menu bar; annotation kinds +
 *   freehand, lifetimes momentary/persistent/tracking, interactions
 *   pass-through/callback/ui.
 *
 * Whoever draws (the agent's `overlay.draw` host impl, a script, the app's own
 * freehand) keeps the live annotations in ONE small JSON file, rewritten
 * atomically (`<dir>/annotations.json.tmp-<pid>` → rename) on every change:
 *
 *   <data>/drawings/annotations.json = { at, annotations: [...], anchors: { <id>: rect } }
 *
 * The Mac app watches that directory (FSEvents) and paints the annotations on
 * the drawing-layer panel. `anchors` carries the CURRENT rectangle of each
 * tracking annotation's anchor, so a tracked element moves by updating one
 * entry — the annotation itself keeps the anchor it was drawn around.
 */

export const DRAWINGS_FILE = "annotations.json";

/** The drawings feed path inside a drawings dir. */
export function drawingsPath(dir: string): string {
  return join(dir, DRAWINGS_FILE);
}

/** The drawings dir for a config (`<root>/<directories.data>/drawings`) — the same one the app reads. */
export function drawingsDirectory(
  config: Pick<SkysuitConfig, "directories">,
  root: string = process.cwd(),
): string {
  return resolve(root, config.directories.data, "drawings");
}

export interface DrawingFeed {
  at: string;
  annotations: Annotation[];
  /** current anchor rects for tracking annotations, keyed by annotation id */
  anchors: Record<string, Rect>;
}

export interface DrawingLayerOptions {
  /** the drawings dir (drawingsDirectory(config) or config.directories.data + /drawings) */
  dir: string;
  /** default momentary lifetime in ms (default MOMENTARY_TTL_MS = 4000) */
  defaultTtlMs?: number;
  clock?: () => Date;
}

export class DrawingLayer {
  readonly dir: string;
  private readonly defaultTtlMs: number;
  private readonly clock: () => Date;
  private annotations: Annotation[];
  private anchors: Record<string, Rect>;

  constructor(options: DrawingLayerOptions) {
    this.dir = options.dir;
    this.defaultTtlMs = options.defaultTtlMs ?? MOMENTARY_TTL_MS;
    this.clock = options.clock ?? (() => new Date());
    mkdirSync(this.dir, { recursive: true });
    // A restart keeps what is already on disk (the layer is not a draft).
    const feed = DrawingLayer.readFeed(this.dir);
    this.annotations = feed?.annotations ?? [];
    this.anchors = feed?.anchors ?? {};
  }

  get path(): string {
    return drawingsPath(this.dir);
  }

  /** Draw one annotation (appended on top) and write the feed. */
  add(annotation: Annotation): Annotation {
    const copy: Annotation = { ...annotation };
    this.annotations.push(copy);
    this.write();
    return copy;
  }

  /** Remove one annotation by id; false when it was not there. */
  remove(id: string): boolean {
    const before = this.annotations.length;
    this.annotations = this.annotations.filter((a) => a.id !== id);
    if (this.annotations.length === before) return false;
    delete this.anchors[id];
    this.write();
    return true;
  }

  /** The anchor moved (the tracked element's current rectangle): a tracking annotation follows it. */
  setAnchor(id: string, rect: Rect): boolean {
    if (!this.annotations.some((a) => a.id === id)) return false;
    this.anchors[id] = { ...rect };
    this.write();
    return true;
  }

  /** Drop expired momentary annotations; returns how many were removed. */
  prune(now: Date = this.clock()): number {
    const kept = pruneExpired(this.annotations, now, this.defaultTtlMs);
    const removed = this.annotations.length - kept.length;
    if (removed > 0) {
      this.annotations = kept;
      this.write();
    }
    return removed;
  }

  /** What the layer draws at `now`: faded momentary gone, tracking annotations on their anchors. */
  snapshot(now: Date = this.clock()): DrawingFeed {
    return {
      at: now.toISOString(),
      annotations: resolveAnnotations(this.annotations, {
        now,
        defaultTtlMs: this.defaultTtlMs,
        anchors: this.anchors,
      }),
      anchors: { ...this.anchors },
    };
  }

  read(now: Date = this.clock()): Annotation[] {
    return this.snapshot(now).annotations;
  }

  clear(): void {
    this.annotations = [];
    this.anchors = {};
    this.write();
  }

  private write(): void {
    mkdirSync(this.dir, { recursive: true });
    const tmp = `${this.path}.tmp-${process.pid}`;
    writeFileSync(tmp, `${JSON.stringify(this.snapshot(), null, 2)}\n`);
    renameSync(tmp, this.path);
  }

  /** The feed on disk (missing or unreadable = null). */
  static readFeed(dir: string): DrawingFeed | null {
    const file = drawingsPath(dir);
    if (!existsSync(file)) return null;
    try {
      const parsed = JSON.parse(readFileSync(file, "utf8")) as Partial<DrawingFeed>;
      if (!parsed || !Array.isArray(parsed.annotations)) return null;
      return {
        at: typeof parsed.at === "string" ? parsed.at : "",
        annotations: parsed.annotations as Annotation[],
        anchors: (parsed.anchors && typeof parsed.anchors === "object" ? parsed.anchors : {}) as Record<string, Rect>,
      };
    } catch {
      return null;
    }
  }
}
