import type { DisplayInfo, Point, Rect, WindowListing, WindowPlacement } from "./geometry.js";

/**
 * The screen driver — the ONE seam between Skysuit and whatever actually reads
 * the screen and injects input: a thin interface over a replaceable driver.
 *
 * A driver is a plugin. The app never reaches past this interface; a custom
 * driver can replace the open one without touching the agent, the overlay or
 * the app.
 */
export interface DriverCapabilities {
  screenshot: boolean;
  pointer: boolean;
  keyboard: boolean;
  accessibilityTree: boolean;
  /** list on-screen windows and place a window's frame directly (AX position/size) */
  windows: boolean;
}

export interface Screenshot {
  /** PNG bytes of the captured display */
  png: Uint8Array;
  width: number;
  height: number;
  scale: number;
  /** ISO instant the frame was taken — every reading is dated */
  takenAt: string;
  displayId: string;
}

export interface AxNode {
  role: string;
  title?: string;
  value?: string;
  frame?: { x: number; y: number; width: number; height: number };
  children?: AxNode[];
}

export type PointerButton = "left" | "right";

/** A press → interpolated drag → release between two screen points (a slider, a resize grip, a window edge). */
export interface PointerDragOptions {
  /** intermediate dragged events (default: the driver's own, e.g. 12) */
  steps?: number;
  /** total time the drag is spread over, ms (default: the driver's own, e.g. 300) */
  durationMs?: number;
  button?: PointerButton;
}

/** How much of an accessibility tree to walk (a bounded read, never the whole app tree). */
export interface AxTreeOptions {
  /** max nodes to visit (default: the driver's own, e.g. 400) */
  limit?: number;
  /** max depth from the application root */
  depth?: number;
}

export interface ScreenDriver {
  readonly id: string;
  readonly capabilities: DriverCapabilities;
  displays(): Promise<DisplayInfo[]>;
  screenshot(displayId?: string): Promise<Screenshot>;
  movePointer?(point: Point): Promise<void>;
  click?(point: Point, button?: PointerButton): Promise<void>;
  /** press at `from`, drag through interpolated points, release at `to` */
  drag?(from: Point, to: Point, options?: PointerDragOptions): Promise<void>;
  typeText?(text: string): Promise<void>;
  /** e.g. "cmd+shift+4" */
  key?(combo: string): Promise<void>;
  accessibilityTree?(options?: AxTreeOptions): Promise<AxNode>;
  /** the on-screen normal windows + the usable screen area (`window.list`) */
  windows?(): Promise<WindowListing>;
  /** place one window's frame directly through the accessibility API — no pointer drag (`window.place`) */
  placeWindow?(id: string, rect: Rect): Promise<WindowPlacement>;
}

/** What a driver plugin module exports (entry file named by plugin.json). */
export interface DriverPluginModule {
  id: string;
  create(options?: Record<string, unknown>): ScreenDriver | Promise<ScreenDriver>;
}

export class DriverUnavailableError extends Error {
  readonly driverId: string;
  constructor(driverId: string, capability: string, hint: string) {
    super(`driver ${driverId}: ${capability} is not available — ${hint}`);
    this.name = "DriverUnavailableError";
    this.driverId = driverId;
  }
}
