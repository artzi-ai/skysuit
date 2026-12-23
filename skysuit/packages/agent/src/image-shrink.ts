import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

/**
 * THE SCREENSHOT DOWNSCALE (one definition for the loop and the MCP bridge —
 * `model.screenshotMaxWidth`): a 2240×1260 screenshot is a large vision bill
 * on every round trip, so both paths shrink the png to a max width and tell
 * the model how to map image pixels back to screen coordinates
 * (`MULTIPLY image pixel coordinates by <scale>`; the loop's own note, H083 L2).
 */

/** A shrunken screenshot image: the png bytes plus the size the PNG decoder will see. */
export interface ShrunkImage {
  png: Buffer;
  width: number;
  height: number;
}

/** The shrinker seam: a function that downscales a png; tests pass a fake. */
export type ScreenshotShrinker = (png: Buffer, maxWidth: number) => ShrunkImage | null;

/** Shrink a png to maxWidth via macOS `sips`; returns null when it cannot (falls back to the original). */
export function shrinkPng(png: Buffer, maxWidth: number): ShrunkImage | null {
  if (process.platform !== "darwin") return null;
  const dir = mkdtempSync(join(tmpdir(), "skysuit-shot-"));
  try {
    const inp = join(dir, "in.png");
    const outp = join(dir, "out.png");
    writeFileSync(inp, png);
    const r = spawnSync("sips", ["-Z", String(maxWidth), inp, "--out", outp], { encoding: "utf8" });
    if (r.status !== 0) return null;
    const out = readFileSync(outp);
    const get = spawnSync("sips", ["-g", "pixelWidth", "-g", "pixelHeight", outp], { encoding: "utf8" });
    const mw = /pixelWidth:\s*(\d+)/.exec(get.stdout ?? "");
    const mh = /pixelHeight:\s*(\d+)/.exec(get.stdout ?? "");
    return { png: out, width: Number(mw?.[1] ?? 0), height: Number(mh?.[1] ?? 0) };
  } catch {
    return null;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/** A screenshot that was actually downscaled, with its image→screen scale factor. */
export interface ScaledScreenshot extends ShrunkImage {
  /** screenWidth / image width: the model multiplies image pixel coordinates by it. */
  scale: number;
}

/**
 * Downscale a screenshot png when the screen is wider than `maxWidth`; null
 * when no scaling applies (no max, image already small enough, or the shrinker
 * refused) — the caller keeps the original png and emits no scale note.
 */
export function scaleScreenshot(
  png: Buffer,
  screenWidth: number,
  maxWidth?: number,
  shrink: ScreenshotShrinker = shrinkPng
): ScaledScreenshot | null {
  const max = maxWidth ?? 0;
  if (!(max > 0) || !(screenWidth > max)) return null;
  const s = shrink(png, max);
  if (!s || !(s.width > 0)) return null;
  const scale = screenWidth / s.width;
  return { png: s.png, width: s.width, height: s.height, scale: Number.isInteger(scale) ? scale : Number(scale.toFixed(3)) };
}

/** The note a model needs beside a downscaled screenshot (the loop's own wording). */
export function screenshotScaleNote(
  toolName: string,
  sized: { width: number; height: number; imageWidth: number; imageHeight: number; scale: number }
): string {
  return `[${toolName} image — scaled to ${String(sized.imageWidth)}×${String(sized.imageHeight)}; the screen is ${String(sized.width)}×${String(sized.height)}: MULTIPLY image pixel coordinates by ${sized.scale} for screen coordinates]`;
}
