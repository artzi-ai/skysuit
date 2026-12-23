import type { Rect, WindowInfo } from "@skysuit/contracts";

/**
 * WINDOW PLACEMENT: the geometry behind `window.list` /
 * `window.place` / `window.tile` — a window is placed directly through the
 * accessibility API (position + size), never dragged by the pointer.
 *
 * One definition for the slots, the tile layouts and the overlap check, so the
 * tool, the MCP bridge and the tests read the same arithmetic.
 */

export type WindowSlot =
  | "left-half"
  | "right-half"
  | "top-half"
  | "bottom-half"
  | "top-left"
  | "top-right"
  | "bottom-left"
  | "bottom-right"
  | "fill";

export const WINDOW_SLOTS: WindowSlot[] = [
  "left-half",
  "right-half",
  "top-half",
  "bottom-half",
  "top-left",
  "top-right",
  "bottom-left",
  "bottom-right",
  "fill",
];

export type TileLayout = "columns" | "rows" | "grid" | "main-left" | "main-right";

export const TILE_LAYOUTS: TileLayout[] = ["columns", "rows", "grid", "main-left", "main-right"];

export interface TileOptions {
  /** grid columns (default ceil(sqrt(n))) */
  columns?: number;
  /** pixels between neighbouring tiles (default 0) */
  gap?: number;
}

/** Divide one axis span into n parts (rounded boundaries, sum = span) with inner gaps. */
function splitSpan(
  start: number,
  span: number,
  n: number,
  gap = 0,
): Array<{ start: number; size: number }> {
  const parts: Array<{ start: number; size: number }> = [];
  const usable = span - gap * (n - 1);
  for (let i = 0; i < n; i += 1) {
    const a = Math.round(start + (usable * i) / n) + gap * i;
    const b = Math.round(start + (usable * (i + 1)) / n) + gap * i;
    parts.push({ start: a, size: Math.max(0, b - a) });
  }
  return parts;
}

/** The rect of a named slot inside the usable screen area. */
export function slotRect(slot: WindowSlot, visible: Rect): Rect {
  if (slot === "fill") return { x: visible.x, y: visible.y, width: visible.width, height: visible.height };
  const ws = splitSpan(visible.x, visible.width, 2);
  const hs = splitSpan(visible.y, visible.height, 2);
  const left = { x: ws[0]!.start, width: ws[0]!.size };
  const right = { x: ws[1]!.start, width: ws[1]!.size };
  const top = { y: hs[0]!.start, height: hs[0]!.size };
  const bottom = { y: hs[1]!.start, height: hs[1]!.size };
  switch (slot) {
    case "left-half":
      return { x: left.x, y: visible.y, width: left.width, height: visible.height };
    case "right-half":
      return { x: right.x, y: visible.y, width: right.width, height: visible.height };
    case "top-half":
      return { x: visible.x, y: top.y, width: visible.width, height: top.height };
    case "bottom-half":
      return { x: visible.x, y: bottom.y, width: visible.width, height: bottom.height };
    case "top-left":
      return { x: left.x, y: top.y, width: left.width, height: top.height };
    case "top-right":
      return { x: right.x, y: top.y, width: right.width, height: top.height };
    case "bottom-left":
      return { x: left.x, y: bottom.y, width: left.width, height: bottom.height };
    case "bottom-right":
      return { x: right.x, y: bottom.y, width: right.width, height: bottom.height };
  }
}

/** The cell rects for `count` windows in a tile layout across the usable screen area. */
export function tileRects(layout: TileLayout, count: number, visible: Rect, options: TileOptions = {}): Rect[] {
  const n = Math.max(1, Math.floor(count));
  const gap = Math.max(0, options.gap ?? 0);
  if (layout === "columns") {
    return splitSpan(visible.x, visible.width, n, gap).map((c) => ({
      x: c.start,
      y: visible.y,
      width: c.size,
      height: visible.height,
    }));
  }
  if (layout === "rows") {
    return splitSpan(visible.y, visible.height, n, gap).map((r) => ({
      x: visible.x,
      y: r.start,
      width: visible.width,
      height: r.size,
    }));
  }
  if (layout === "main-left" || layout === "main-right") {
    const halves = splitSpan(visible.x, visible.width, 2, gap);
    const main = layout === "main-left" ? halves[0]! : halves[1]!;
    const rest = layout === "main-left" ? halves[1]! : halves[0]!;
    const out: Rect[] = [{ x: main.start, y: visible.y, width: main.size, height: visible.height }];
    if (n > 1) {
      for (const r of splitSpan(visible.y, visible.height, n - 1, gap)) {
        out.push({ x: rest.start, y: r.start, width: rest.size, height: r.size });
      }
    }
    return out.slice(0, n);
  }
  const cols = Math.min(n, Math.max(1, Math.floor(options.columns ?? Math.ceil(Math.sqrt(n)))));
  const rowCount = Math.ceil(n / cols);
  const xs = splitSpan(visible.x, visible.width, cols, gap);
  const ys = splitSpan(visible.y, visible.height, rowCount, gap);
  const out: Rect[] = [];
  for (let i = 0; i < n; i += 1) {
    const cx = xs[i % cols]!;
    const cy = ys[Math.floor(i / cols)]!;
    out.push({ x: cx.start, y: cy.start, width: cx.size, height: cy.size });
  }
  return out;
}

export interface WindowOverlap {
  a: string;
  b: string;
  /** overlapping area in square points */
  area: number;
}

/** Every pair of windows whose frames overlap (positive-area intersection). */
export function windowOverlaps(windows: Array<{ id: string; frame: Rect }>): WindowOverlap[] {
  const out: WindowOverlap[] = [];
  for (let i = 0; i < windows.length; i += 1) {
    for (let j = i + 1; j < windows.length; j += 1) {
      const A = windows[i]!.frame;
      const B = windows[j]!.frame;
      const w = Math.min(A.x + A.width, B.x + B.width) - Math.max(A.x, B.x);
      const h = Math.min(A.y + A.height, B.y + B.height) - Math.max(A.y, B.y);
      if (w > 0 && h > 0) out.push({ a: windows[i]!.id, b: windows[j]!.id, area: Math.round(w * h) });
    }
  }
  return out;
}

export interface WindowSelector {
  id?: string;
  app?: string;
  title?: string;
}

/** The first window matching a selector: `id` exact, else `app` (+ optional `title`) substring, frontmost first. */
export function selectWindow(windows: WindowInfo[], selector: WindowSelector): WindowInfo | undefined {
  if (selector.id !== undefined && selector.id !== "") {
    return windows.find((w) => w.id === String(selector.id));
  }
  const app = selector.app?.trim().toLowerCase();
  const title = selector.title?.trim().toLowerCase();
  if (!app && !title) return undefined;
  const byApp = app
    ? (() => {
        const exact = windows.filter((w) => w.app.toLowerCase() === app);
        return exact.length > 0 ? exact : windows.filter((w) => w.app.toLowerCase().includes(app));
      })()
    : windows;
  return byApp.find((w) => !title || w.title.toLowerCase().includes(title));
}

/** Windows of one app, ordered top-to-bottom then left-to-right by their current frames. */
export function appWindows(windows: WindowInfo[], app: string): WindowInfo[] {
  const want = app.trim().toLowerCase();
  const exact = windows.filter((w) => w.app.toLowerCase() === want);
  const pool = exact.length > 0 ? exact : windows.filter((w) => w.app.toLowerCase().includes(want));
  return [...pool].sort((a, b) => a.frame.y - b.frame.y || a.frame.x - b.frame.x);
}
