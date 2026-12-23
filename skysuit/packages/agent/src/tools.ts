import type {
  AgentTool,
  AxTreeOptions,
  AgentToolContext,
  Annotation,
  AnnotationAnchor,
  AnnotationInteraction,
  AnnotationLifetime,
  AnnotationStyle,
  Point,
  PointerButton,
  PointerDragOptions,
  Rect,
  WindowListing,
  WindowPlacement,
} from "@skysuit/contracts";
import {
  appWindows,
  selectWindow,
  slotRect,
  tileRects,
  TILE_LAYOUTS,
  WINDOW_SLOTS,
  windowOverlaps,
  type TileLayout,
  type WindowSlot,
} from "./windows.js";

/** The host-supplied capabilities the built-in tools wrap (the Mac app provides these). */
export interface ToolImpls {
  screenshot?(displayId?: string): Promise<unknown>;
  accessibilityTree?(options?: AxTreeOptions): Promise<unknown>;
  /** the on-screen normal windows + the usable screen area (`window.list`) */
  windows?(): Promise<WindowListing>;
  /** place one window's frame directly (accessibility position/size — no pointer drag) */
  placeWindow?(id: string, rect: Rect): Promise<WindowPlacement>;
  click?(point: Point, button?: PointerButton): Promise<void>;
  drag?(from: Point, to: Point, options?: PointerDragOptions): Promise<void>;
  key?(combo: string): Promise<void>;
  typeText?(text: string): Promise<void>;
  draw?(spec: DrawInput): Promise<Annotation>;
  speak?(text: string): Promise<void>;
  remember?(note: string): { chars: number; trimmed: boolean };
  handoff?(to: string, message: string): Promise<void>;
  /** send feedback / a bug report — or open a prefilled form for the user to confirm */
  feedback?(input: FeedbackInput): Promise<FeedbackResult>;
  /** list / export / submit .skysuit skin packages */
  skins?(input: SkinsInput): Promise<SkinsResult>;
  /** the app's over-the-air update door (status · check · install) */
  update?(input: UpdateInput): Promise<UpdateResult>;
}

/** What the `app.update` tool asks the host (the Skysuit app) to do. */
export interface UpdateInput {
  action: "status" | "check" | "install";
}

export interface UpdateResult {
  ok?: boolean;
  state?: string;
  current?: { version?: string; build?: string };
  available?: {
    version?: string;
    build?: number;
    dmg?: string;
    sha256?: string;
    size?: number;
    notes?: string;
  };
  progress?: number;
  started?: boolean;
  error?: string;
}

/** What the `feedback.send` tool asks the host to do. */
export interface FeedbackInput {
  kind: "feedback" | "bug";
  mode: "form" | "send" | "send-open";
  email?: string;
  message?: string;
}

export interface FeedbackResult {
  ok?: boolean;
  /** mode form: the prefilled form is on screen (nothing sent yet) */
  opened?: boolean;
  /** mode send / send-open: the report went to the server */
  sent?: boolean;
  id?: string;
  mode?: string;
  kind?: string;
  error?: string;
}

/** What the `skins.*` tools ask the host (the Skysuit app) to do. */
export interface SkinsInput {
  action: "list" | "export" | "submit";
  /** export: the skin folder (has skin.json); default: the app's own pick */
  dir?: string;
  /** export: 8-10 char skin id to publish under (default: the folder's skin.json id) */
  id?: string;
  /** export: X.Y.Z version (default: the next patch of the folder's version) */
  version?: string;
  /** export: author name for the package manifest */
  author?: string;
  /** export: bump the patch version first (default true) */
  bump?: boolean;
  /** export: where to write the .skysuit (default: inside the skin folder) */
  out?: string;
  /** submit: the .skysuit file skins.export wrote */
  path?: string;
}

export interface SkinsResult {
  ok: boolean;
  items?: Array<{ id: string; name: string; version: string; dir: string }>;
  path?: string;
  id?: string;
  version?: string;
  engineVersion?: string;
  bytes?: number;
  unreviewed?: boolean;
  url?: string;
  error?: string;
}

export interface DrawInput {
  kind: "rect" | "circle" | "path" | "arrow" | "component" | "image";
  interaction?: AnnotationInteraction;
  /** how long it stays: momentary (ttlMs, default 4 s) · persistent (default) · tracking (follows anchor) */
  lifetime?: AnnotationLifetime;
  ttlMs?: number;
  anchor?: AnnotationAnchor;
  style?: AnnotationStyle;
  rect?: Rect;
  centre?: Point;
  radius?: number;
  points?: Point[];
  closed?: boolean;
  from?: Point;
  to?: Point;
  component?: string;
  props?: Record<string, unknown>;
  /** image: path to an image on disk drawn into rect */
  src?: string;
}

function notWired(tool: string): Error {
  return new Error(`${tool} is not wired in this host — the Mac app supplies the implementation`);
}

function stringArg(value: unknown): string | undefined {
  return typeof value === "string" && value.trim() !== "" ? value : undefined;
}

function numberArg(value: unknown): number | undefined {
  return typeof value === "number" && Number.isFinite(value) ? value : undefined;
}

function selectorOf(args: Record<string, unknown>): { id?: string; app?: string; title?: string } {
  const selector: { id?: string; app?: string; title?: string } = {};
  const id = stringArg(args.id);
  const app = stringArg(args.app);
  const title = stringArg(args.title);
  if (id !== undefined) selector.id = id;
  if (app !== undefined) selector.app = app;
  if (title !== undefined) selector.title = title;
  return selector;
}

function describeSelector(selector: { id?: string; app?: string; title?: string }): string {
  return Object.entries(selector)
    .filter(([, v]) => v !== undefined)
    .map(([k, v]) => `${k}=${JSON.stringify(v)}`)
    .join(" ");
}

/** The target rect a `window.place` call asks for: a named slot of the usable area, or an explicit rect. */
function placeRect(args: Record<string, unknown>, visible: Rect): Rect {
  const slot = stringArg(args.slot);
  if (slot !== undefined) {
    if (!(WINDOW_SLOTS as string[]).includes(slot)) {
      throw new Error(`window.place: unknown slot '${slot}' — slots: ${WINDOW_SLOTS.join(", ")}`);
    }
    return slotRect(slot as WindowSlot, visible);
  }
  const raw = args.rect as { x?: unknown; y?: unknown; width?: unknown; height?: unknown } | undefined;
  if (raw && typeof raw === "object") {
    const x = numberArg(raw.x);
    const y = numberArg(raw.y);
    const width = numberArg(raw.width);
    const height = numberArg(raw.height);
    if (x === undefined || y === undefined || width === undefined || height === undefined || width <= 0 || height <= 0) {
      throw new Error("window.place: rect needs numeric x, y and positive width, height");
    }
    return { x, y, width, height };
  }
  throw new Error(`window.place: needs a slot (${WINDOW_SLOTS.join(", ")}) or a rect { x, y, width, height }`);
}

/**
 * The built-in tool families (floor 3): see · act · draw · speak · remember · hand off.
 * Each tool refuses with a named error when its host implementation is absent.
 */
export function createBuiltinTools(impls: ToolImpls): AgentTool[] {
  return [
    {
      name: "screen.screenshot",
      family: "see",
      description: "Capture the screen (or one display) and return a screenshot reading.",
      parameters: { type: "object", properties: { displayId: { type: "string" } } },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.screenshot) throw notWired("screen.screenshot");
        ctx.record({ kind: "tool", name: "screen.screenshot" });
        return impls.screenshot(typeof args.displayId === "string" ? args.displayId : undefined);
      },
    },
    {
      name: "screen.ax",
      family: "see",
      description:
        "Read the frontmost app's accessibility tree (roles, titles, values, frames) as a bounded outline — the structured view of the UI on screen.",
      parameters: {
        type: "object",
        properties: {
          limit: { type: "number", description: "max nodes to walk (default 120)" },
          depth: { type: "number", description: "max depth from the application root (default 8)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.accessibilityTree) throw notWired("screen.ax");
        ctx.record({ kind: "tool", name: "screen.ax" });
        const options: AxTreeOptions = {};
        if (typeof args.limit === "number") options.limit = args.limit;
        if (typeof args.depth === "number") options.depth = args.depth;
        return impls.accessibilityTree(options);
      },
    },
    {
      name: "window.list",
      family: "see",
      description:
        "List the on-screen application windows (id, app, title, frame) and the usable screen area (visible: x, y, width, height, menu bar and Dock excluded) — the reading that window.place and window.tile act on.",
      parameters: {
        type: "object",
        properties: {
          app: { type: "string", description: "only windows whose app name contains this text (case-insensitive)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.windows) throw notWired("window.list");
        ctx.record({ kind: "tool", name: "window.list" });
        const listing = await impls.windows();
        const app = stringArg(args.app)?.trim().toLowerCase();
        const windows = listing.windows.filter((w) => !app || w.app.toLowerCase().includes(app));
        return {
          visible: listing.visible,
          ...(listing.frontmost !== undefined ? { frontmost: listing.frontmost } : {}),
          count: windows.length,
          windows,
        };
      },
    },
    {
      name: "pointer.click",
      family: "act",
      risky: true,
      description: "Click the screen at a point in screen coordinates.",
      parameters: {
        type: "object",
        required: ["x", "y"],
        properties: { x: { type: "number" }, y: { type: "number" }, button: { enum: ["left", "right"] } },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.click) throw notWired("pointer.click");
        const point: Point = { x: Number(args.x), y: Number(args.y) };
        ctx.record({ kind: "tool", name: "pointer.click", point });
        await impls.click(point, args.button === "right" ? "right" : "left");
        return { clicked: point };
      },
    },
    {
      name: "pointer.drag",
      family: "act",
      risky: true,
      description:
        "Press at `from`, drag along interpolated points, and release at `to` in screen coordinates — holds a slider, a resize grip or a window edge.",
      parameters: {
        type: "object",
        required: ["from", "to"],
        properties: {
          from: { type: "object", description: "{ x, y } where the press starts" },
          to: { type: "object", description: "{ x, y } where the drag ends" },
          steps: { type: "number", description: "intermediate dragged events (default: the driver's own, 12)" },
          durationMs: { type: "number", description: "drag duration in ms (default: the driver's own, 300)" },
          button: { enum: ["left", "right"] },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.drag) throw notWired("pointer.drag");
        const f = (args.from ?? {}) as { x?: unknown; y?: unknown };
        const t = (args.to ?? {}) as { x?: unknown; y?: unknown };
        const from: Point = { x: Number(f.x), y: Number(f.y) };
        const to: Point = { x: Number(t.x), y: Number(t.y) };
        if (![from.x, from.y, to.x, to.y].every(Number.isFinite)) {
          throw new Error("pointer.drag needs numeric from.x, from.y, to.x and to.y");
        }
        const options: PointerDragOptions = {};
        if (typeof args.steps === "number") options.steps = args.steps;
        if (typeof args.durationMs === "number") options.durationMs = args.durationMs;
        if (args.button === "right" || args.button === "left") options.button = args.button;
        ctx.record({ kind: "tool", name: "pointer.drag", from, to });
        await impls.drag(from, to, options);
        return { dragged: { from, to } };
      },
    },
    {
      name: "window.place",
      family: "act",
      risky: true,
      description:
        "Move and resize ONE window directly through the accessibility API — no pointer drag: place it in a screen slot (left-half, right-half, top-half, bottom-half, top-left, top-right, bottom-left, bottom-right, fill) of the usable area, or at an explicit rect { x, y, width, height } in screen points. Target the window by `id` (from window.list), or by `app` plus an optional `title` substring — the frontmost match is placed. The answer carries the frame the window actually holds after the set (an app may clamp to its minimum size) and any overlaps it still has.",
      parameters: {
        type: "object",
        properties: {
          id: { type: "string", description: "the window id from window.list" },
          app: { type: "string", description: "owner app name (case-insensitive substring) — used when no id is given" },
          title: { type: "string", description: "window title substring, to pick one window of the app" },
          slot: { enum: WINDOW_SLOTS, description: "a named region of the usable screen area" },
          rect: { type: "object", description: "explicit { x, y, width, height } in screen points (top-left origin)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.windows || !impls.placeWindow) throw notWired("window.place");
        const listing = await impls.windows();
        const selector = selectorOf(args);
        const target = selectWindow(listing.windows, selector);
        if (!target) {
          throw new Error(`window.place: no on-screen window matches ${describeSelector(selector) || "(no selector given)"} — call window.list to see the windows`);
        }
        const rect = placeRect(args, listing.visible);
        ctx.record({ kind: "tool", name: "window.place", id: target.id, rect });
        const placement = await impls.placeWindow(target.id, rect);
        const frames = listing.windows.map((w) => (w.id === target.id ? { id: w.id, frame: placement.actual } : { id: w.id, frame: w.frame }));
        const overlaps = windowOverlaps(frames).filter((o) => o.a === target.id || o.b === target.id);
        return {
          ...placement,
          ...(placement.matched ? {} : { note: "the app clamped or moved the window — actual is its real frame" }),
          overlaps,
        };
      },
    },
    {
      name: "window.tile",
      family: "act",
      risky: true,
      description:
        "Tile several windows directly (accessibility frames, no pointer drag) across the usable screen area. Layouts: columns (side by side), rows (stacked), grid (columns x rows), main-left / main-right (the first window takes that half, the rest stack in the other half). Choose the windows with `app` (every on-screen window of the app, ordered top-to-bottom then left-to-right by where they are now) or an explicit `windows` list of { id?, app?, title? } targets. Each window is placed in turn; the answer lists each actual frame and any overlaps left when an app's minimum size makes a tile bigger than its cell.",
      parameters: {
        type: "object",
        required: ["layout"],
        properties: {
          layout: { enum: TILE_LAYOUTS, description: "columns | rows | grid | main-left | main-right" },
          windows: {
            type: "array",
            description: "targets in placement order: [{ id?, app?, title? }]",
            items: {
              type: "object",
              properties: { id: { type: "string" }, app: { type: "string" }, title: { type: "string" } },
            },
          },
          app: { type: "string", description: "tile every on-screen window of this app (case-insensitive)" },
          columns: { type: "number", description: "grid columns (default ceil(sqrt(n)))" },
          gap: { type: "number", description: "pixels between tiles (default 0)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.windows || !impls.placeWindow) throw notWired("window.tile");
        const layout = stringArg(args.layout);
        if (layout === undefined || !(TILE_LAYOUTS as string[]).includes(layout)) {
          throw new Error(`window.tile: layout must be one of ${TILE_LAYOUTS.join(", ")}`);
        }
        const listing = await impls.windows();
        let targets: WindowListing["windows"];
        if (Array.isArray(args.windows)) {
          targets = (args.windows as Array<Record<string, unknown>>).map((item) => {
            const itemSelector = selectorOf(item && typeof item === "object" ? item : {});
            const found = selectWindow(listing.windows, itemSelector);
            if (!found) {
              throw new Error(`window.tile: no on-screen window matches ${describeSelector(itemSelector)} — call window.list to see the windows`);
            }
            return found;
          });
        } else if (stringArg(args.app) !== undefined) {
          targets = appWindows(listing.windows, stringArg(args.app) as string);
          if (targets.length === 0) {
            throw new Error(`window.tile: no on-screen windows of app ${JSON.stringify(stringArg(args.app))} — call window.list to see the windows`);
          }
        } else {
          throw new Error("window.tile: needs `app` or a `windows` target list");
        }
        const seen = new Set<string>();
        targets = targets.filter((w) => (seen.has(w.id) ? false : (seen.add(w.id), true)));
        const rects = tileRects(layout as TileLayout, targets.length, listing.visible, {
          ...(numberArg(args.columns) !== undefined ? { columns: numberArg(args.columns) as number } : {}),
          ...(numberArg(args.gap) !== undefined ? { gap: numberArg(args.gap) as number } : {}),
        });
        ctx.record({ kind: "tool", name: "window.tile", layout, count: targets.length });
        const placements: WindowPlacement[] = [];
        for (let i = 0; i < targets.length; i += 1) {
          placements.push(await impls.placeWindow(targets[i]!.id, rects[i]!));
        }
        const overlaps = windowOverlaps(placements.map((p) => ({ id: p.id, frame: p.actual })));
        return { layout, count: placements.length, placements, overlaps };
      },
    },
    {
      name: "keyboard.key",
      family: "act",
      risky: true,
      description: "Press a key combination, e.g. cmd+shift+4.",
      parameters: { type: "object", required: ["combo"], properties: { combo: { type: "string" } } },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.key) throw notWired("keyboard.key");
        const combo = String(args.combo ?? "");
        ctx.record({ kind: "tool", name: "keyboard.key", combo });
        await impls.key(combo);
        return { pressed: combo };
      },
    },
    {
      name: "keyboard.typeText",
      family: "act",
      risky: true,
      description: "Type text into the focused field.",
      parameters: { type: "object", required: ["text"], properties: { text: { type: "string" } } },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.typeText) throw notWired("keyboard.typeText");
        ctx.record({ kind: "tool", name: "keyboard.typeText" });
        await impls.typeText(String(args.text ?? ""));
        return { typed: true };
      },
    },
    {
      name: "overlay.draw",
      family: "draw",
      description:
        "Draw an annotation on the screen overlay: rect, circle, path (freehand), arrow, image (a picture from disk drawn into rect), or an on-the-fly component. Every annotation carries its interaction mode (pass-through | callback | ui) and its lifetime (momentary | persistent | tracking).",
      parameters: {
        type: "object",
        required: ["kind"],
        properties: {
          kind: { enum: ["rect", "circle", "path", "arrow", "component", "image"] },
          interaction: { enum: ["pass-through", "callback", "ui"] },
          lifetime: { enum: ["momentary", "persistent", "tracking"] },
          ttlMs: { type: "number" },
          anchor: { type: "object" },
          rect: { type: "object", description: "rect / component: { x, y, width, height } in screen points" },
          centre: { type: "object", description: "circle: { x, y }" },
          radius: { type: "number", description: "circle: radius in screen points" },
          points: { type: "array", description: "path: the freehand points [{ x, y }, …]" },
          closed: { type: "boolean", description: "path: close the shape back to its first point" },
          from: { type: "object", description: "arrow: { x, y }" },
          to: { type: "object", description: "arrow: { x, y }" },
          component: { type: "string", description: "component: a name from the component registry" },
          props: { type: "object", description: "component: free-form props for the component" },
          src: { type: "string", description: "image: path to an image on disk (absolute, or file:// URL)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.draw) throw notWired("overlay.draw");
        const spec = args as unknown as DrawInput;
        const annotation = await impls.draw(spec);
        ctx.record({ kind: "draw", annotationId: annotation.id, shape: annotation.kind });
        return annotation;
      },
    },
    {
      name: "voice.speak",
      family: "speak",
      description: "Say a short line aloud.",
      parameters: { type: "object", required: ["text"], properties: { text: { type: "string" } } },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.speak) throw notWired("voice.speak");
        const text = String(args.text ?? "");
        ctx.record({ kind: "tool", name: "voice.speak", chars: text.length });
        await impls.speak(text);
        return { spoken: true };
      },
    },
    {
      name: "memory.note",
      family: "remember",
      description: "Append one dated line to capped memory.",
      parameters: { type: "object", required: ["note"], properties: { note: { type: "string" } } },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.remember) throw notWired("memory.note");
        const out = impls.remember(String(args.note ?? ""));
        ctx.record({ kind: "tool", name: "memory.note", chars: out.chars, trimmed: out.trimmed });
        return out;
      },
    },
    {
      name: "feedback.send",
      family: "feedback",
      description:
        'Send feedback (kind "feedback") or a bug report (kind "bug") to the people who make Skysuit. ' +
        'mode "form" (default) opens the feedback form on screen, prefilled with the message and email you pass, ' +
        'for the user to review or change — nothing is sent until they press Send, or you call again with mode ' +
        '"send-open" once they confirm (they may confirm by voice). mode "send" sends the report immediately with ' +
        'no form shown (needs a valid email and a non-empty message). mode "send-open" sends the form that is ' +
        'open, exactly as the user left it.',
      parameters: {
        type: "object",
        required: ["kind"],
        properties: {
          kind: { enum: ["feedback", "bug"], description: "feedback, or a bug report" },
          mode: {
            enum: ["form", "send", "send-open"],
            description: "form = show a prefilled form · send = send now without a form · send-open = send the open form",
          },
          message: { type: "string", description: "the report text (prefilled into the form, or sent in mode send)" },
          email: { type: "string", description: "the user's email address (the server requires one; mode send needs it)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.feedback) throw notWired("feedback.send");
        const kind = stringArg(args.kind);
        if (kind !== "feedback" && kind !== "bug") {
          throw new Error('feedback.send: kind must be "feedback" or "bug"');
        }
        const mode = stringArg(args.mode) ?? "form";
        if (mode !== "form" && mode !== "send" && mode !== "send-open") {
          throw new Error("feedback.send: mode must be form, send or send-open");
        }
        const message = stringArg(args.message);
        const email = stringArg(args.email);
        if (mode === "send" && !message) throw new Error("feedback.send: mode send needs a message");
        if (mode === "send" && !email) throw new Error("feedback.send: mode send needs the user's email");
        const input: FeedbackInput = {
          kind,
          mode,
          ...(message !== undefined ? { message } : {}),
          ...(email !== undefined ? { email } : {}),
        };
        ctx.record({ kind: "tool", name: "feedback.send", mode, feedbackKind: kind });
        return impls.feedback(input);
      },
    },
    {
      name: "app.update",
      family: "update",
      description:
        "Skysuit's over-the-air update: \"status\" shows the version and any update; \"check\" asks the update " +
        "server; \"install\" downloads, verifies, swaps and relaunches — only after the user says yes.",
      parameters: {
        type: "object",
        properties: {
          action: {
            enum: ["status", "check", "install"],
            description: "status · check · install",
          },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.update) throw notWired("app.update");
        const action = stringArg(args.action) ?? "status";
        if (action !== "status" && action !== "check" && action !== "install") {
          throw new Error('app.update: action must be "status", "check" or "install"');
        }
        ctx.record({ kind: "tool", name: "app.update", action });
        return impls.update({ action });
      },
    },
    {
      name: "skins.list",
      family: "skins",
      description: "List the Skysuit skins installed on this Mac.",
      parameters: { type: "object", properties: {} },
      run: async (_args, ctx: AgentToolContext) => {
        if (!impls.skins) throw notWired("skins.list");
        ctx.record({ kind: "tool", name: "skins.list" });
        return impls.skins({ action: "list" });
      },
    },
    {
      name: "skins.export",
      family: "skins",
      description: "Export a skin folder as a .skysuit package (bumps the patch version) — returns its path, id and version.",
      parameters: {
        type: "object",
        properties: {
          dir: { type: "string", description: "the skin folder (has skin.json); default: the app's active skin" },
          id: { type: "string", description: "8-10 char skin id to publish under (default: the folder's own id)" },
          version: { type: "string", description: "X.Y.Z version (default: the next patch of the folder's version)" },
          author: { type: "string", description: "author name for the package manifest" },
          bump: { type: "boolean", description: "bump the patch version first (default true)" },
          out: { type: "string", description: "where to write the .skysuit (default: inside the skin folder)" },
        },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.skins) throw notWired("skins.export");
        const dir = stringArg(args.dir);
        const id = stringArg(args.id);
        const version = stringArg(args.version);
        const author = stringArg(args.author);
        const out = stringArg(args.out);
        const bump = typeof args.bump === "boolean" ? args.bump : undefined;
        const input: SkinsInput = {
          action: "export",
          ...(dir !== undefined ? { dir } : {}),
          ...(id !== undefined ? { id } : {}),
          ...(version !== undefined ? { version } : {}),
          ...(author !== undefined ? { author } : {}),
          ...(out !== undefined ? { out } : {}),
          ...(bump !== undefined ? { bump } : {}),
        };
        ctx.record({ kind: "tool", name: "skins.export", ...(id !== undefined ? { id } : {}) });
        return impls.skins(input);
      },
    },
    {
      name: "skins.submit",
      family: "skins",
      description: "Upload an exported .skysuit package to the Skysuit skins registry (listed Unreviewed until reviewed).",
      parameters: {
        type: "object",
        required: ["path"],
        properties: { path: { type: "string", description: "the .skysuit file skins.export wrote" } },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.skins) throw notWired("skins.submit");
        const path = stringArg(args.path);
        if (!path) throw new Error("skins.submit: needs the path of an exported .skysuit package");
        ctx.record({ kind: "tool", name: "skins.submit", path });
        return impls.skins({ action: "submit", path });
      },
    },
    {
      name: "agent.handoff",
      family: "handoff",
      description: "Hand the turn to another agent or the user.",
      parameters: {
        type: "object",
        required: ["to", "message"],
        properties: { to: { type: "string" }, message: { type: "string" } },
      },
      run: async (args, ctx: AgentToolContext) => {
        if (!impls.handoff) throw notWired("agent.handoff");
        ctx.record({ kind: "tool", name: "agent.handoff", to: args.to });
        await impls.handoff(String(args.to ?? ""), String(args.message ?? ""));
        return { handedOff: true };
      },
    },
  ];
}

/** The tools this config enables (config.tools.enabled names FAMILIES). */
export function selectTools(tools: AgentTool[], enabledFamilies: string[]): AgentTool[] {
  const set = new Set(enabledFamilies);
  return tools.filter((t) => set.has(t.family));
}
