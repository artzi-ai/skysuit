/** Points and rectangles in the overlay's coordinate space: points of the main display. */
export interface Point {
  x: number;
  y: number;
}

export interface Rect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface DisplayInfo {
  id: string;
  /** origin and size in points, as macOS reports them */
  frame: Rect;
  scale: number;
  primary: boolean;
}

/** One on-screen application window (`window.list`): owner, title, frame and the id `window.place` targets. */
export interface WindowInfo {
  id: string;
  app: string;
  title: string;
  frame: Rect;
  /** true for the frontmost window of the frontmost application */
  front?: boolean;
}

/** The window reading: every normal on-screen window (front to back) plus the usable screen area. */
export interface WindowListing {
  /** the visible frame (menu bar + Dock excluded) in screen points — the area slots and tiles divide */
  visible: Rect;
  frontmost?: string;
  windows: WindowInfo[];
}

/** The result of placing one window directly (AX position/size — never a pointer drag). */
export interface WindowPlacement {
  id: string;
  app: string;
  title: string;
  requested: Rect;
  /** the frame the window actually holds after the set (an app may clamp to its minimum size) */
  actual: Rect;
  /** true when `actual` equals `requested` within 2 px */
  matched: boolean;
}
