import type { Annotation, Point, Rect } from "@skysuit/contracts";

export * from "./lifetime.js";
export * from "./feed.js";

/** True when a point lies inside a rectangle (edges inclusive). */
export function rectContains(rect: Rect, point: Point): boolean {
  return (
    point.x >= rect.x &&
    point.x <= rect.x + rect.width &&
    point.y >= rect.y &&
    point.y <= rect.y + rect.height
  );
}

/** The rectangle swept by a drag from a to b, normalised to positive width/height. */
export function dragRect(a: Point, b: Point): Rect {
  return {
    x: Math.min(a.x, b.x),
    y: Math.min(a.y, b.y),
    width: Math.abs(b.x - a.x),
    height: Math.abs(b.y - a.y),
  };
}

function distanceToSegment(p: Point, a: Point, b: Point): number {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const lenSq = dx * dx + dy * dy;
  if (lenSq === 0) return Math.hypot(p.x - a.x, p.y - a.y);
  const t = Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq));
  return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

/** Hit-test one annotation against a point, with a tolerance for strokes (default 8 pt). */
export function hitTest(annotation: Annotation, point: Point, tolerance = 8): boolean {
  switch (annotation.kind) {
    case "rect":
    case "component":
    case "image":
      return rectContains(annotation.rect, point);
    case "circle":
      return Math.hypot(point.x - annotation.centre.x, point.y - annotation.centre.y) <= annotation.radius + tolerance;
    case "arrow":
      return distanceToSegment(point, annotation.from, annotation.to) <= tolerance;
    case "path": {
      const pts = annotation.points;
      if (pts.length === 1) return Math.hypot(point.x - pts[0]!.x, point.y - pts[0]!.y) <= tolerance;
      for (let i = 0; i < pts.length - 1; i++) {
        if (distanceToSegment(point, pts[i]!, pts[i + 1]!) <= tolerance) return true;
      }
      if (annotation.closed && pts.length > 2 && distanceToSegment(point, pts.at(-1)!, pts[0]!) <= tolerance) return true;
      return false;
    }
  }
}

/** The topmost annotation under a point (the last drawn wins), or null. */
export function topmostAt(annotations: Annotation[], point: Point, tolerance = 8): Annotation | null {
  for (let i = annotations.length - 1; i >= 0; i--) {
    if (hitTest(annotations[i]!, point, tolerance)) return annotations[i]!;
  }
  return null;
}
