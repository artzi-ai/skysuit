import type { Point, Rect } from "./geometry.js";

/**
 * An annotation is what the agent DRAWS on the screen (freehand + on-the-fly
 * components; clicks may pass through or be handled, depending on the use
 * case — so every annotation carries its interaction mode).
 */
export type AnnotationInteraction = "pass-through" | "callback" | "ui";

/**
 * How long an annotation stays on screen (the drawing layer):
 * - `momentary` — fades after `ttlMs` (default 4 s in @skysuit/overlay);
 * - `persistent` — stays until removed (the default when `lifetime` is absent);
 * - `tracking` — follows its `anchor` (an accessibility node or a fixed rect).
 */
export type AnnotationLifetime = "momentary" | "persistent" | "tracking";

/** What a tracking annotation follows (an AX frame or a vision tracker). */
export interface AnnotationAnchor {
  kind: "ax" | "rect" | "point";
  /** the accessibility node's role + title (kind "ax") */
  role?: string;
  title?: string;
  /** where the anchor was when the annotation was drawn (screen coordinates) */
  rect?: Rect;
  point?: Point;
}

export interface AnnotationStyle {
  stroke?: string;
  fill?: string;
  strokeWidth?: number;
  opacity?: number;
  label?: string;
}

interface AnnotationBase {
  id: string;
  interaction: AnnotationInteraction;
  style?: AnnotationStyle;
  /** ISO instant the annotation was drawn — every reading is dated */
  createdAt: string;
  /** how long it stays (default: persistent) */
  lifetime?: AnnotationLifetime;
  /** momentary lifetime in milliseconds (default MOMENTARY_TTL_MS = 4000) */
  ttlMs?: number;
  /** what a tracking annotation follows */
  anchor?: AnnotationAnchor;
}

export interface RectAnnotation extends AnnotationBase {
  kind: "rect";
  rect: Rect;
  cornerRadius?: number;
}

export interface CircleAnnotation extends AnnotationBase {
  kind: "circle";
  centre: Point;
  radius: number;
}

export interface PathAnnotation extends AnnotationBase {
  kind: "path";
  points: Point[];
  closed?: boolean;
}

export interface ArrowAnnotation extends AnnotationBase {
  kind: "arrow";
  from: Point;
  to: Point;
}

export interface ComponentAnnotation extends AnnotationBase {
  kind: "component";
  /** a name from the skin/plugin component registry, created on the fly */
  component: string;
  rect: Rect;
  props?: Record<string, unknown>;
}

export interface ImageAnnotation extends AnnotationBase {
  kind: "image";
  /** path to an image on disk (absolute, or a file:// URL) drawn into `rect` */
  src: string;
  rect: Rect;
}

export type Annotation =
  | RectAnnotation
  | CircleAnnotation
  | PathAnnotation
  | ArrowAnnotation
  | ComponentAnnotation
  | ImageAnnotation;
