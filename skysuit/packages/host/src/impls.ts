import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import type { SkinVoice } from "@skysuit/contracts";
import type { Annotation, AnnotationInteraction, AxNode, Rect, ScreenDriver, WindowListing, WindowPlacement } from "@skysuit/contracts";
import { DriverUnavailableError } from "@skysuit/contracts";
import { axOutline, axReading } from "@skysuit/agent";
import type { AgentState, DrawInput, ToolImpls } from "@skysuit/agent";

export { axOutline, axReading };

/**
 * THE HOST IMPLS: the built-in tool families need an
 * implementation from the host. The Mac app's in-process host supplies its own;
 * this module is the default one a first turn gets.
 *
 *   see  · act    → the ScreenDriver seam (`NullDriver` refuses by name until a
 *                   driver plugin lands; a real driver answers from its caps)
 *   draw          → an Annotation built here and returned to the loop, which
 *                   journals it, puts it in the settle record and calls the
 *                   host's `onAnnotation` (the harness owns that callback)
 *   speak         → the injected `speak`, else macOS `say` (bounded), else absent
 *                   so the tool refuses by name
 *   remember      → the dated, capped memory file in AgentState
 *   hand off      → journaled (the first turn has no second agent yet)
 *
 * Every impl refuses by NAME when its capability is missing — never a silent no-op.
 */

export interface HostImplOptions {
  driver: ScreenDriver;
  state: AgentState;
  /** the instant a drawn annotation is dated with (default: system clock) */
  now?: () => Date;
  /** an id for a drawn annotation (default: random) */
  newId?: () => string;
  /** speak override (tests inject one; default: macOS `say` when on darwin) */
  speak?: (text: string) => Promise<void>;
  /** how long `say` may run before it is killed (ms, default 15 s) */
  sayTimeoutMs?: number;
  /** the active skin's voice (its `voice` block) — `say -v/-r` + a `[[pbas]]` prefix */
  voice?: SkinVoice;
  /** the model sees images: the screenshot reading also carries the png base64 (`image`) */
  screenshotImage?: boolean;
}

const SCREENSHOT_REMEDY = "install a driver plugin under plugins/<name>/plugin.json and set driver.adapter to its id";

function rectOf(value: Rect | undefined, what: string, kind: string): Rect {
  if (!value) throw new Error(`overlay.draw: a ${kind} needs ${what} { x, y, width, height }`);
  const num = (v: unknown, field: string): number => {
    if (typeof v !== "number" || !Number.isFinite(v)) throw new Error(`overlay.draw: ${what}.${field} must be a number`);
    return v;
  };
  return { x: num(value.x, "x"), y: num(value.y, "y"), width: num(value.width, "width"), height: num(value.height, "height") };
}

function pointOf(value: unknown, what: string): { x: number; y: number } {
  const p = value as { x?: unknown; y?: unknown } | undefined;
  if (!p || typeof p.x !== "number" || typeof p.y !== "number" || !Number.isFinite(p.x) || !Number.isFinite(p.y)) {
    throw new Error(`overlay.draw: ${what} must be a point { x, y }`);
  }
  return { x: p.x, y: p.y };
}

/**
 * Build the annotation a `overlay.draw` call describes. Missing geometry is an
 * ERROR naming the field (the loop hands it back to the model, which can retry),
 * never an empty shape that draws nothing.
 */
export function annotationFromDraw(spec: DrawInput, at: string, id: string): Annotation {
  const interaction: AnnotationInteraction = spec.interaction ?? "pass-through";
  const base = {
    id,
    interaction,
    createdAt: at,
    ...(spec.style !== undefined ? { style: spec.style } : {}),
  };
  switch (spec.kind) {
    case "rect":
      return { ...base, kind: "rect", rect: rectOf(spec.rect, "rect", "rect") };
    case "circle": {
      const centre = pointOf(spec.centre, "centre");
      if (typeof spec.radius !== "number" || !Number.isFinite(spec.radius) || spec.radius <= 0) {
        throw new Error("overlay.draw: a circle needs a positive radius");
      }
      return { ...base, kind: "circle", centre, radius: spec.radius };
    }
    case "path": {
      if (!Array.isArray(spec.points) || spec.points.length === 0) {
        throw new Error("overlay.draw: a path needs points [{ x, y }, …]");
      }
      const points = spec.points.map((p, i) => pointOf(p, `points[${i}]`));
      return { ...base, kind: "path", points, ...(spec.closed ? { closed: true } : {}) };
    }
    case "arrow": {
      if (!spec.from || !spec.to) throw new Error("overlay.draw: an arrow needs from and to points { x, y }");
      const from = pointOf(spec.from, "from");
      const to = pointOf(spec.to, "to");
      return { ...base, kind: "arrow", from, to };
    }
    case "component": {
      if (typeof spec.component !== "string" || !spec.component) {
        throw new Error("overlay.draw: a component needs its component name");
      }
      return {
        ...base,
        kind: "component",
        component: spec.component,
        rect: rectOf(spec.rect, "rect", "component"),
        ...(spec.props !== undefined ? { props: spec.props } : {}),
      };
    }
    case "image": {
      if (typeof spec.src !== "string" || !spec.src) {
        throw new Error("overlay.draw: an image needs src (a path to an image on disk)");
      }
      return { ...base, kind: "image", src: spec.src, rect: rectOf(spec.rect, "rect", "image") };
    }
    default:
      throw new Error(`overlay.draw: unknown kind '${String((spec as { kind?: unknown }).kind)}'`);
  }
}

/**
 * The argv for macOS `say` given a skin's voice: `-v <voice>`, `-r <rate>` and
 * a `[[pbas N]]` pitch-base prefix on the text (the Speech Synthesis embedded
 * command — a higher pitch base reads girlish). Empty voice = plain `say text`.
 */
export function sayArguments(text: string, voice?: SkinVoice): string[] {
  const args: string[] = [];
  if (voice?.say) args.push("-v", voice.say);
  if (typeof voice?.rate === "number" && Number.isFinite(voice.rate) && voice.rate > 0) {
    args.push("-r", String(Math.round(voice.rate)));
  }
  const pitch = voice?.pitch;
  args.push(typeof pitch === "number" && Number.isFinite(pitch) ? `[[pbas ${Math.round(pitch)}]] ${text}` : text);
  return args;
}

/** macOS `say`, bounded: a hung voice process never holds the turn. */
export function sayWithTimeout(text: string, timeoutMs = 15_000, voice?: SkinVoice): Promise<void> {
  return new Promise((resolve, reject) => {
    const child = spawn("say", sayArguments(text, voice), { stdio: "ignore" });
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error(`voice.speak: say timed out after ${timeoutMs} ms`));
    }, timeoutMs);
    child.on("error", (err) => {
      clearTimeout(timer);
      reject(err);
    });
    child.on("exit", (code) => {
      clearTimeout(timer);
      if (code === 0) resolve();
      else reject(new Error(`voice.speak: say exited ${String(code)}`));
    });
  });
}

export function hostImpls(options: HostImplOptions): ToolImpls {
  const { driver, state } = options;
  const now = options.now ?? (() => new Date());
  const newId = options.newId ?? (() => `a-${randomUUID()}`);
  const say = options.speak ?? (process.platform === "darwin" ? (text: string) => sayWithTimeout(text, options.sayTimeoutMs, options.voice) : undefined);

  const impls: ToolImpls = {
    screenshot: async (displayId) => {
      if (!driver.capabilities.screenshot) {
        throw new DriverUnavailableError(driver.id, "screenshot", SCREENSHOT_REMEDY);
      }
      const shot = await driver.screenshot(displayId);
      // The loop's context is text unless the model can see images: the png rides
      // as base64 (`image`) only when `screenshotImage` is on — the loop moves it
      // onto the message as an image part (never JSON-stringified into the text).
      return {
        displayId: shot.displayId,
        width: shot.width,
        height: shot.height,
        scale: shot.scale,
        takenAt: shot.takenAt,
        bytes: shot.png.byteLength,
        ...(options.screenshotImage ? { image: Buffer.from(shot.png).toString("base64") } : {}),
      };
    },
    accessibilityTree: async (options) => {
      if (!driver.capabilities.accessibilityTree || !driver.accessibilityTree) {
        throw new DriverUnavailableError(driver.id, "accessibilityTree", SCREENSHOT_REMEDY);
      }
      const tree = await driver.accessibilityTree({
        limit: options?.limit ?? 120,
        depth: options?.depth ?? 8,
      });
      const extra = tree as AxNode & { app?: { name?: string; pid?: number }; count?: number; truncated?: boolean };
      return axReading(tree, extra, 6000);
    },
    windows: async (): Promise<WindowListing> => {
      if (!driver.capabilities.windows || !driver.windows) {
        throw new DriverUnavailableError(driver.id, "windows", SCREENSHOT_REMEDY);
      }
      return driver.windows();
    },
    placeWindow: async (id: string, rect: Rect): Promise<WindowPlacement> => {
      if (!driver.capabilities.windows || !driver.placeWindow) {
        throw new DriverUnavailableError(driver.id, "windows", SCREENSHOT_REMEDY);
      }
      return driver.placeWindow(id, rect);
    },
    click: async (point, button) => {
      if (!driver.capabilities.pointer || !driver.click) {
        throw new DriverUnavailableError(driver.id, "pointer", SCREENSHOT_REMEDY);
      }
      await driver.click(point, button ?? "left");
    },
    drag: async (from, to, options) => {
      if (!driver.capabilities.pointer || !driver.drag) {
        throw new DriverUnavailableError(driver.id, "pointer", SCREENSHOT_REMEDY);
      }
      await driver.drag(from, to, options);
    },
    key: async (combo) => {
      if (!driver.capabilities.keyboard || !driver.key) {
        throw new DriverUnavailableError(driver.id, "keyboard", SCREENSHOT_REMEDY);
      }
      await driver.key(combo);
    },
    typeText: async (text) => {
      if (!driver.capabilities.keyboard || !driver.typeText) {
        throw new DriverUnavailableError(driver.id, "keyboard", SCREENSHOT_REMEDY);
      }
      await driver.typeText(text);
    },
    draw: async (spec) => annotationFromDraw(spec, now().toISOString(), newId()),
    remember: (note) => state.appendMemory(note),
    handoff: async (to, message) => {
      state.append({ kind: "handoff", to, message });
    },
  };
  if (say) impls.speak = say;
  return impls;
}
