import { readFileSync } from "node:fs";
import { WireClient } from "@skysuit/wire";
import { wireToolImpls, type WireCaller } from "./drivers/mcp.js";
import { scaleScreenshot, type ScreenshotShrinker } from "./image-shrink.js";
import type { AgentState } from "./state.js";
import type { ToolImpls } from "./tools.js";

/**
 * THE LOOP OVER A WIRE (local agent): the built-in `loop`
 * driver's see/act tools normally go through the ScreenDriver plugin
 * (`screen-mac` = this host's ScreenCaptureKit). With a wire socket they go to
 * a Skysuit.app's wire instead — the same observe/act/draw/say calls the
 * claude/codex MCP bridge rides — so a loop turn can drive a guest VM over its
 * tunnel (e.g. `/tmp/guest-wire.sock`) with guest-only vision.
 */
export interface LoopWireImplOptions {
  /** the wire socket path (host Skysuit.app, or an SSH tunnel to a guest) */
  socketPath: string;
  /** the local state for remember/handoff (absent → those tools refuse) */
  state?: AgentState;
  /** the model sees images: a screenshot reading also carries the png as `image` (base64) */
  image?: boolean;
  /** read a screenshot path that lives on ANOTHER machine's disk (e.g. `guest-ssh.sh cat <path>`) */
  readFile?: (path: string) => Buffer;
  /** shrink the screenshot image to this max width (px) before base64 — vision tokens fall with pixels (`sips`, macOS) */
  imageMaxWidth?: number;
  /** the shrinker seam (tests) — defaults to the macOS `sips` shrink */
  shrink?: ScreenshotShrinker;
  /** a wire caller override (tests) */
  wire?: WireCaller;
}

export interface LoopWireImpls extends ToolImpls {
  /** close the wire connection — an open WireClient socket keeps the Node process alive */
  close(): void;
}

export function loopWireImpls(options: LoopWireImplOptions): LoopWireImpls {
  const call = options.wire ?? new WireClient({ socketPath: options.socketPath });
  const impls = wireToolImpls(call, options.state);
  const close = () => call.close?.();
  const screenshot = impls.screenshot;
  if (!options.image || !screenshot) return { ...impls, close };
  const read = options.readFile ?? ((path: string) => readFileSync(path));
  return {
    ...impls,
    close,
    screenshot: async (displayId) => {
      const reading = await screenshot(displayId);
      const out = (reading as { out?: unknown } | null)?.out;
      if (typeof out !== "string" || !out) return reading;
      try {
        const png = read(out);
        const base = reading as Record<string, unknown>;
        const w = typeof base.width === "number" ? base.width : 0;
        const scaled = scaleScreenshot(png, w, options.imageMaxWidth, options.shrink);
        if (scaled) {
          // the screen is still the full size: the model multiplies image pixels by scale
          return {
            ...base,
            image: scaled.png.toString("base64"),
            imageWidth: scaled.width,
            imageHeight: scaled.height,
            imageScale: scaled.scale,
          };
        }
        return { ...base, image: png.toString("base64") };
      } catch {
        // an unreadable png leaves the reading as-is — the loop still reports it
        return reading;
      }
    },
  };
}
