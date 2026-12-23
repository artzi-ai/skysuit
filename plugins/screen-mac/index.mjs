// screen-mac — the first real ScreenDriver plugin.
//
// A `kind: "driver"` plugin for the ScreenDriver seam (@skysuit/contracts
// driver.ts): displays + ScreenCaptureKit screenshots + the frontmost app's
// accessibility tree (AXUIElement), plus CGEvent pointer/keyboard input. The
// macOS work is done by the small Swift CLI beside this file
// (skysuit-screen.swift), compiled once into bin/ and cached.
//
// Self-contained: no workspace imports (the plugin only needs `node:` builtins
// and the Swift helper). Every refusal is a NAMED error with a remedy — the
// two TCC permissions (Screen Recording for a frame, Accessibility for the AX
// tree and for input) are reported before the call.
//
// Test override: SKYSUIT_SCREEN_HELPER=<path> points the plugin at another
// helper executable (the plugin tests use a fake helper; nothing else does).

import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const id = "screen-mac";

const HERE = dirname(fileURLToPath(import.meta.url));
const SOURCE = join(HERE, "skysuit-screen.swift");
const BIN_DIR = join(HERE, "bin");
const BIN = join(BIN_DIR, "skysuit-screen");
const DEFAULT_ROOT = resolve(HERE, "..", "..");

/** Where the suit's data dir is: options.dataDir, else <root>/data (options.root, SKYSUIT_ROOT). */
export function dataDir(options = {}) {
  if (options.dataDir) return options.dataDir;
  const root = options.root ?? process.env.SKYSUIT_ROOT ?? DEFAULT_ROOT;
  return join(root, "data");
}

/**
 * THE COMPUTER-USE GATE: the app's `<data>/computer-use.json`
 * `{ mouse, keyboard }` — the workbar's computer-use toggle and its Mouse / Keyboard rows.
 * The two halves gate the driver's own inputs: `mouse` = move/click/drag, `keyboard` = key/type.
 * FAIL OPEN on a missing/unreadable file: computer use is on by default and the app writes
 * the file at launch — a fresh setup must not lose the pointer because the file is absent.
 */
export function computerUseRefusal(part, options = {}) {
  let state = null;
  try {
    state = JSON.parse(readFileSync(join(dataDir(options), "computer-use.json"), "utf8"));
  } catch {
    return null;
  }
  if (!state || typeof state !== "object" || state[part] !== false) return null;
  const name = part === "mouse" ? "Mouse" : "Keyboard";
  return `computer use is off — the ${part} is disabled (workbar → computer use → ${name})`;
}

function assertComputerUse(part, options) {
  const refusal = computerUseRefusal(part, options);
  if (!refusal) return;
  const err = new Error(`screen-mac: ${refusal}`);
  err.name = "ComputerUseOffError";
  err.driverId = id;
  err.reason = "computer-use";
  throw err;
}

function unavailable(capability, hint) {
  const err = new Error(`driver ${id}: ${capability} is not available — ${hint}`);
  err.name = "DriverUnavailableError";
  err.driverId = id;
  return err;
}

/** Compile the Swift helper on first use; a missing + stale binary is rebuilt. */
export function ensureHelper(options = {}) {
  if (options.helper) return options.helper;
  if (process.env.SKYSUIT_SCREEN_HELPER) return process.env.SKYSUIT_SCREEN_HELPER;
  if (existsSync(BIN) && existsSync(SOURCE) && statSync(BIN).mtimeMs >= statSync(SOURCE).mtimeMs) return BIN;
  if (!existsSync(SOURCE)) {
    throw new Error(`screen-mac: helper source missing at ${SOURCE}`);
  }
  try {
    mkdirSync(BIN_DIR, { recursive: true });
    const tmp = `${BIN}.tmp-${process.pid}`;
    const r = spawnSync("swiftc", ["-O", "-parse-as-library", SOURCE, "-o", tmp], {
      encoding: "utf8",
      timeout: 180_000,
    });
    if (r.error) throw r.error;
    if (r.status !== 0) {
      throw new Error(`screen-mac: swiftc failed (exit ${String(r.status)}): ${(r.stderr || "").trim().split("\n").slice(-4).join(" | ")}`);
    }
    renameSync(tmp, BIN);
    return BIN;
  } catch (err) {
    throw new Error(`screen-mac: cannot build the Swift helper — ${err instanceof Error ? err.message : String(err)} (needs the Xcode command line tools: xcode-select --install)`);
  }
}

/** Run one helper subcommand and parse its JSON stdout (bounded — never hangs the turn). */
function runHelper(args, options = {}) {
  const bin = ensureHelper(options);
  const timeoutMs = options.timeoutMs ?? 30_000;
  return new Promise((resolve, reject) => {
    const child = spawn(bin, args, { stdio: ["ignore", "pipe", "pipe"] });
    let stdout = "";
    let stderr = "";
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error(`screen-mac: helper ${args[0]} timed out after ${timeoutMs} ms`));
    }, timeoutMs);
    child.stdout.on("data", (d) => (stdout += String(d)));
    child.stderr.on("data", (d) => (stderr += String(d)));
    child.on("error", (err) => {
      clearTimeout(timer);
      reject(new Error(`screen-mac: helper ${args[0]} failed to start — ${err.message}`));
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      const line = stdout.trim().split("\n").filter(Boolean).pop() ?? "";
      let json;
      try {
        json = line ? JSON.parse(line) : undefined;
      } catch {
        json = undefined;
      }
      if (json && typeof json.error === "string") {
        const hint = json.remedy ? String(json.remedy) : String(json.message ?? "helper failed");
        reject(json.error === "permission" ? unavailable(options.capability ?? args[0], hint) : new Error(`screen-mac: ${json.message ?? "helper error"}`));
        return;
      }
      if (code !== 0 || !json) {
        reject(new Error(`screen-mac: helper ${args[0]} exited ${String(code)}${stderr.trim() ? ` — ${stderr.trim().split("\n").slice(-2).join(" | ")}` : ""}`));
        return;
      }
      resolve(json);
    });
  });
}

export function create(options = {}) {
  const opts = { ...options };
  return {
    id,
    capabilities: { screenshot: true, pointer: true, keyboard: true, accessibilityTree: true, windows: true },

    async displays() {
      const rows = await runHelper(["displays"], opts);
      return (Array.isArray(rows) ? rows : []).map((d) => ({
        id: String(d.id),
        frame: d.frame,
        scale: Number(d.scale) || 1,
        primary: Boolean(d.primary),
      }));
    },

    async screenshot(displayId) {
      const dir = mkdtempSync(join(tmpdir(), "skysuit-screen-"));
      const out = join(dir, "frame.png");
      try {
        const args = ["screenshot", ...(displayId !== undefined ? [String(displayId)] : []), "--out", out];
        const shot = await runHelper(args, { ...opts, capability: "screenshot", timeoutMs: opts.screenshotTimeoutMs ?? 30_000 });
        const buf = readFileSync(out);
        return {
          png: new Uint8Array(buf),
          width: Number(shot.width),
          height: Number(shot.height),
          scale: Number(shot.scale) || 1,
          takenAt: String(shot.takenAt),
          displayId: String(shot.displayId),
        };
      } finally {
        rmSync(dir, { recursive: true, force: true });
      }
    },

    async accessibilityTree(treeOptions = {}) {
      const args = ["ax-tree"];
      if (treeOptions.limit !== undefined) args.push("--limit", String(treeOptions.limit));
      if (treeOptions.depth !== undefined) args.push("--depth", String(treeOptions.depth));
      const res = await runHelper(args, { ...opts, capability: "accessibilityTree", timeoutMs: opts.axTimeoutMs ?? 30_000 });
      return {
        ...(res.tree ?? { role: "?" }),
        app: res.app,
        count: res.count,
        truncated: Boolean(res.truncated),
      };
    },

    async windows() {
      const res = await runHelper(["windows"], { ...opts, capability: "windows", timeoutMs: opts.windowsTimeoutMs ?? 30_000 });
      return {
        visible: res.visible ?? { x: 0, y: 0, width: 0, height: 0 },
        ...(res.frontmost !== undefined ? { frontmost: res.frontmost } : {}),
        windows: Array.isArray(res.windows) ? res.windows : [],
      };
    },

    async placeWindow(id, rect) {
      const args = [
        "place", "--id", String(id),
        "--x", String(rect.x), "--y", String(rect.y),
        "--w", String(rect.width), "--h", String(rect.height),
      ];
      return runHelper(args, { ...opts, capability: "windows", timeoutMs: opts.placeTimeoutMs ?? 30_000 });
    },

    async movePointer(point) {
      assertComputerUse("mouse", opts);
      await runHelper(["move", "--x", String(point.x), "--y", String(point.y)], { ...opts, capability: "pointer" });
    },

    async click(point, button = "left") {
      assertComputerUse("mouse", opts);
      await runHelper(["click", "--x", String(point.x), "--y", String(point.y), "--button", button], { ...opts, capability: "pointer" });
    },

    async drag(from, to, options = {}) {
      assertComputerUse("mouse", opts);
      const args = ["drag", "--x1", String(from.x), "--y1", String(from.y), "--x2", String(to.x), "--y2", String(to.y)];
      if (options.steps !== undefined) args.push("--steps", String(options.steps));
      if (options.durationMs !== undefined) args.push("--duration", String(options.durationMs));
      if (options.button !== undefined) args.push("--button", String(options.button));
      await runHelper(args, { ...opts, capability: "pointer" });
    },

    async key(combo) {
      assertComputerUse("keyboard", opts);
      await runHelper(["key", String(combo)], { ...opts, capability: "keyboard" });
    },

    async typeText(text) {
      assertComputerUse("keyboard", opts);
      await runHelper(["type", String(text)], { ...opts, capability: "keyboard" });
    },

    /** The two TCC permission states (a reading, never a prompt). */
    async permissions() {
      return runHelper(["permissions"], opts);
    },
  };
}

export default { id, create };
