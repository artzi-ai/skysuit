import type {
  Annotation,
  AnnotationAnchor,
  AnnotationLifetime,
  AxNode,
  Point,
  Rect,
} from "@skysuit/contracts";

/**
 * THE DRAWING LAYER'S LIFETIMES.
 *
 * Every annotation carries a lifetime:
 * - `momentary` — fades after `ttlMs` (default 4000 ms);
 * - `persistent` — stays until removed (the default when `lifetime` is absent);
 * - `tracking` — follows its `anchor` (an AX node or a fixed rect/point).
 *
 * Pure geometry + time: the Mac app mirrors the same rules in `DrawingLayer.swift`.
 */
export const MOMENTARY_TTL_MS = 4000;

/** The lifetime an annotation carries (absent = persistent). */
export function lifetimeOf(annotation: Annotation): AnnotationLifetime {
  return annotation.lifetime ?? "persistent";
}

/** The instant a momentary annotation fades (ms since epoch), or null when it never fades. */
export function expiresAt(annotation: Annotation, defaultTtlMs = MOMENTARY_TTL_MS): number | null {
  if (lifetimeOf(annotation) !== "momentary") return null;
  const created = Date.parse(annotation.createdAt);
  if (Number.isNaN(created)) return null;
  return created + (annotation.ttlMs ?? defaultTtlMs);
}

/** True when a momentary annotation's lifetime is over at `now` (default: now). */
function toMs(now: number | string | Date): number {
  if (now instanceof Date) return now.getTime();
  return typeof now === "number" ? now : Date.parse(now);
}

export function isExpired(
  annotation: Annotation,
  now: number | string | Date = Date.now(),
  defaultTtlMs = MOMENTARY_TTL_MS,
): boolean {
  const at = expiresAt(annotation, defaultTtlMs);
  if (at === null) return false;
  const nowMs = toMs(now);
  if (Number.isNaN(nowMs)) return false;
  return nowMs >= at;
}

/** The annotations still live at `now` — momentary ones past their ttl are dropped. */
export function pruneExpired(
  annotations: Annotation[],
  now: number | string | Date = Date.now(),
  defaultTtlMs = MOMENTARY_TTL_MS,
): Annotation[] {
  return annotations.filter((annotation) => !isExpired(annotation, now, defaultTtlMs));
}

/** The centre of an anchor (its rect's centre, or its point), or null when it has neither. */
export function anchorCentre(anchor: AnnotationAnchor | undefined): Point | null {
  if (!anchor) return null;
  if (anchor.rect) return rectCentre(anchor.rect);
  if (anchor.point) return { ...anchor.point };
  return null;
}

export function rectCentre(rect: Rect): Point {
  return { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 };
}

/**
 * Move a tracking annotation so its shape follows the anchor's current rectangle.
 * rect/component fit the anchor; circle/path/arrow translate by the anchor centre's delta.
 * A non-tracking annotation, or one with no recorded anchor, is returned unchanged.
 */
export function followAnchor(annotation: Annotation, anchorRect: Rect): Annotation {
  if (lifetimeOf(annotation) !== "tracking") return annotation;
  const before = anchorCentre(annotation.anchor);
  if (!before) return annotation;
  const after = rectCentre(anchorRect);
  const dx = after.x - before.x;
  const dy = after.y - before.y;
  switch (annotation.kind) {
    case "rect":
    case "component":
    case "image":
      return { ...annotation, rect: { ...anchorRect } };
    case "circle":
      return { ...annotation, centre: { x: annotation.centre.x + dx, y: annotation.centre.y + dy } };
    case "path":
      return { ...annotation, points: annotation.points.map((p) => ({ x: p.x + dx, y: p.y + dy })) };
    case "arrow":
      return {
        ...annotation,
        from: { x: annotation.from.x + dx, y: annotation.from.y + dy },
        to: { x: annotation.to.x + dx, y: annotation.to.y + dy },
      };
  }
}

/** Depth-first search of an accessibility tree for the node an anchor names (role + title). */
export function findAnchorRect(tree: AxNode, anchor: AnnotationAnchor): Rect | null {
  if (anchor.kind === "point" && anchor.point) return { x: anchor.point.x, y: anchor.point.y, width: 0, height: 0 };
  if (anchor.kind === "rect" && anchor.rect) return { ...anchor.rect };
  const stack: AxNode[] = [tree];
  while (stack.length > 0) {
    const node = stack.pop()!;
    const roleOk = !anchor.role || node.role === anchor.role;
    const titleOk = !anchor.title || node.title === anchor.title;
    if (roleOk && titleOk && node.frame) return { ...node.frame };
    if (node.children) {
      for (let i = node.children.length - 1; i >= 0; i--) stack.push(node.children[i]!);
    }
  }
  return null;
}

export interface ResolveOptions {
  now?: number | string | Date;
  defaultTtlMs?: number;
  /** the current anchor rectangles, keyed by annotation id, or a resolver per annotation */
  anchors?: Record<string, Rect> | ((annotation: Annotation) => Rect | undefined);
}

/**
 * What the layer draws at `now`: expired momentary annotations are gone and every
 * tracking annotation has moved onto its anchor's current rectangle.
 */
export function resolveAnnotations(annotations: Annotation[], options: ResolveOptions = {}): Annotation[] {
  const { now = Date.now(), defaultTtlMs = MOMENTARY_TTL_MS, anchors } = options;
  const out: Annotation[] = [];
  for (const annotation of pruneExpired(annotations, now, defaultTtlMs)) {
    if (lifetimeOf(annotation) !== "tracking") {
      out.push(annotation);
      continue;
    }
    const rect = typeof anchors === "function" ? anchors(annotation) : anchors?.[annotation.id];
    out.push(rect ? followAnchor(annotation, rect) : annotation);
  }
  return out;
}
