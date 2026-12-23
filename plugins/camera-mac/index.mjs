// camera-mac — the suit SEES THE ROOM: the webcam, as a see-tool + a distance feed
// for the lens focus.
//
// The agent sees a visual picture from the webcam, and the avatar's lens
// shifts based on the distance of the object in front of the camera.
//
// A `kind: "tool"` plugin (skysuit/packages/agent plugin spot, family `see`) producing:
//   camera.look      one webcam frame → <data>/camera/latest.png + its reading
//   camera.presence  one frame read for the object in front of it + the lens
//                    FOCUS its apparent size implies (0 far … 1 near)
//   camera.devices   the cameras this Mac can see (built-in · iPhone Continuity · USB)
//
// A RELAY CAMERA SOURCE: when `<data>/camera/relay.json`
// names a URL ({ url, intervalMs }), every capture comes over HTTP from the
// host relay instead of the local helper — the Workshop Buddy VM has no camera
// device, the host's Skysuit.app does. A background pump refreshes
// `<data>/camera/latest.png` + `presence.json` at ~2 fps so the HUD draws the
// host camera; camera.look / camera.presence fetch the same URL; camera.devices
// lists
// the host's cameras and can select one live (POST /select ⇒ the host helper
// restarts with --camera).
//
// The macOS work is done by the small Swift CLI beside this file
// (skysuit-camera.swift), compiled once into bin/ and cached — the same shape
// as plugins/screen-mac. `watch` (the continuous lens-focus binder) is run by
// a separate local script.
//
// Self-contained: no workspace imports (node: builtins only). A missing Camera
// permission is a NAMED DriverUnavailableError-style refusal with the remedy.
//
// Test override: SKYSUIT_CAMERA_HELPER=<path> points the plugin at another
// helper executable.

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, renameSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

export const id = "camera-mac";

const HERE = dirname(fileURLToPath(import.meta.url));
const SOURCE = join(HERE, "skysuit-camera.swift");
const BIN_DIR = join(HERE, "bin");
const BIN = join(BIN_DIR, "skysuit-camera");
const DEFAULT_ROOT = resolve(HERE, "..", "..");

function unavailable(capability, hint) {
  const err = new Error(`camera-mac: ${capability} is not available — ${hint}`);
  err.name = "DriverUnavailableError";
  err.driverId = id;
  return err;
}

/** Compile the Swift helper on first use; a missing + stale binary is rebuilt. */
export function ensureHelper(options = {}) {
  if (options.helper) return options.helper;
  if (process.env.SKYSUIT_CAMERA_HELPER) return process.env.SKYSUIT_CAMERA_HELPER;
  if (existsSync(BIN) && existsSync(SOURCE) && statSync(BIN).mtimeMs >= statSync(SOURCE).mtimeMs) return BIN;
  if (!existsSync(SOURCE)) throw new Error(`camera-mac: helper source missing at ${SOURCE}`);
  try {
    mkdirSync(BIN_DIR, { recursive: true });
    const tmp = `${BIN}.tmp-${process.pid}`;
    const r = spawnSync("swiftc", ["-O", "-parse-as-library", SOURCE, "-o", tmp], { encoding: "utf8", timeout: 180_000 });
    if (r.error) throw r.error;
    if (r.status !== 0) {
      throw new Error(`camera-mac: swiftc failed (exit ${String(r.status)}): ${(r.stderr || "").trim().split("\n").slice(-4).join(" | ")}`);
    }
    renameSync(tmp, BIN);
    return BIN;
  } catch (err) {
    throw new Error(`camera-mac: cannot build the Swift helper — ${err instanceof Error ? err.message : String(err)} (needs the Xcode command line tools: xcode-select --install)`);
  }
}

/** Run one helper subcommand and parse its JSON stdout (bounded). */
export function runCamera(args, options = {}) {
  const bin = ensureHelper(options);
  const timeoutMs = options.timeoutMs ?? 20_000;
  const r = spawnSync(bin, args, { encoding: "utf8", timeout: timeoutMs });
  if (r.error) throw new Error(`camera-mac: helper ${args[0]} failed to start — ${r.error.message}`);
  const line = String(r.stdout ?? "").trim().split("\n").filter(Boolean).pop() ?? "";
  let json;
  try {
    json = line ? JSON.parse(line) : undefined;
  } catch {
    json = undefined;
  }
  if (json && typeof json.error === "string") {
    const hint = json.remedy ? String(json.remedy) : String(json.message ?? "helper failed");
    if (json.error === "permission") throw unavailable(args[0], hint);
    throw new Error(`camera-mac: ${json.message ?? "helper error"}`);
  }
  if (r.status !== 0 || !json) {
    throw new Error(`camera-mac: helper ${args[0]} exited ${String(r.status)}${r.stderr ? ` — ${String(r.stderr).trim().split("\n").slice(-2).join(" | ")}` : ""}`);
  }
  return json;
}

/** Where the suit's data dir is: options.dataDir, else <root>/<directories.data|data>. */
export function dataDir(options = {}) {
  if (options.dataDir) return options.dataDir;
  const root = options.root ?? process.env.SKYSUIT_ROOT ?? DEFAULT_ROOT;
  const directories = options.directories ?? { data: "data" };
  return join(root, directories.data ?? "data");
}

/**
 * THE CAMERA CONSENT GATE — the ONE consent check every camera capture path
 * uses (the app's wire `observe camera` reads the same file). The webcam is
 * ITS OWN STREAM:
 *
 *   camera/enabled.json    `{ enabled }` — the webcam's own switch (the workbar /
 *                                        PiP "webcam on" switch). It is the WHOLE
 *                                        gate for the camera.
 *   mute.json              `{ muted }`   — the ACTIVE LISTENING master: it stops the
 *                                        MIC, not the webcam. So the agent can look
 *                                        at the room while the suit is muted — in a
 *                                        turn, when it is addressed.
 *   camera/visible.json    `{ visible }` — the webcam PiP shown/hidden: the HUD is
 *                                        VIEW ONLY, it never stops capture.
 *
 * FAIL CLOSED: a missing or unreadable enabled.json is an UNKNOWN state, so the
 * camera is refused (never treated as "enabled"). Every refusal names what is off.
 */
export function cameraConsent(options = {}) {
  const data = dataDir(options);
  const read = (file) => {
    try {
      const state = JSON.parse(readFileSync(file, "utf8"));
      return state && typeof state === "object" ? state : null;
    } catch {
      return null;
    }
  };
  const enabled = read(join(data, "camera", "enabled.json"));
  if (!enabled || typeof enabled.enabled !== "boolean") {
    return { ok: false, code: "unavailable", reason: "the camera consent state is unavailable (camera/enabled.json missing or unreadable) — camera refused" };
  }
  if (!enabled.enabled) {
    return { ok: false, code: "disabled", reason: "the camera is off — turn the webcam on (menu bar → Webcam on)" };
  }
  return { ok: true };
}

function assertCameraConsent(options) {
  const gate = cameraConsent(options);
  if (gate.ok) return;
  const err = new Error(`camera-mac: ${gate.reason}`);
  err.name = "CameraConsentError";
  err.driverId = id;
  err.reason = gate.code;
  throw err;
}

/** One webcam frame → PNG. Default path: <data>/camera/latest.png. */
export function captureFrame(options = {}) {
  assertCameraConsent(options);
  const out = options.out ?? join(dataDir(options), "camera", "latest.png");
  mkdirSync(dirname(out), { recursive: true });
  const args = ["frame", "--out", out];
  if (options.camera) args.push("--camera", String(options.camera));
  if (options.maxWidth) args.push("--max-width", String(options.maxWidth));
  return runCamera(args, options);
}

/** One frame read for the object in front of it (size + implied lens focus). */
export function presence(options = {}) {
  if (relayUrl(options)) return relayPresence(options);
  assertCameraConsent(options);
  const args = ["presence"];
  if (options.camera) args.push("--camera", String(options.camera));
  // the face gallery, when there is one: the reading then carries `people` with names
  const faces = join(dataDir(options), "camera", "faces.json");
  if (existsSync(faces)) args.push("--faces", faces);
  return runCamera(args, options);
}

// ---------------------------------------------------------------------------
// RELAY CAMERA SOURCE — the host's Skysuit camera over HTTP
// ---------------------------------------------------------------------------

function cameraDirOf(options = {}) {
  return join(dataDir(options), "camera");
}

/** The relay URL: options.relayUrl, env SKYSUIT_CAMERA_RELAY, else <data>/camera/relay.json */
export function relayUrl(options = {}) {
  if (typeof options.relayUrl === "string" && options.relayUrl) return options.relayUrl.replace(/\/+$/, "");
  if (process.env.SKYSUIT_CAMERA_RELAY) return process.env.SKYSUIT_CAMERA_RELAY.replace(/\/+$/, "");
  try {
    const cfg = JSON.parse(readFileSync(join(cameraDirOf(options), "relay.json"), "utf8"));
    if (cfg && typeof cfg.url === "string" && cfg.url) return cfg.url.replace(/\/+$/, "");
  } catch {
    // no relay configured — the local helper is the source
  }
  return null;
}

function writeAtomic(file, bytes) {
  mkdirSync(dirname(file), { recursive: true });
  const tmp = `${file}.tmp-${process.pid}-${Date.now()}`;
  writeFileSync(tmp, bytes);
  renameSync(tmp, file);
}

function relayStatus(options, status) {
  try {
    writeAtomic(join(cameraDirOf(options), "relay-status.json"), JSON.stringify(status));
  } catch {
    // status is a convenience, never a failure
  }
}

/**
 * Pull the newest host frame + presence over the relay into <data>/camera/.
 * Returns { ok, frame, presence, error }. A stale/absent host frame (HTTP 503)
 * removes the guest's own latest.png so the HUD stops drawing an old picture.
 */
export async function relayPull(options = {}) {
  const url = relayUrl(options);
  if (!url) return { ok: false, error: "no relay configured" };
  const dir = cameraDirOf(options);
  const now = new Date().toISOString();
  try {
    const res = await fetch(`${url}/latest.png`, { signal: AbortSignal.timeout(8000) });
    if (!res.ok) {
      const body = await res.json().catch(() => ({}));
      try {
        if (res.status === 503) rmIfExists(join(dir, "latest.png"));
      } catch {
        // ignore
      }
      const status = { at: now, url, ok: false, code: res.status, reason: body.reason ?? body.error ?? `HTTP ${res.status}` };
      relayStatus(options, status);
      return { ok: false, error: status.reason };
    }
    const frame = Buffer.from(await res.arrayBuffer());
    const frameAt = res.headers.get("x-frame-at") ?? undefined;
    writeAtomic(join(dir, "latest.png"), frame);
    let presence = null;
    try {
      const pr = await fetch(`${url}/presence.json`, { signal: AbortSignal.timeout(8000) });
      if (pr.ok) {
        const text = await pr.text();
        writeAtomic(join(dir, "presence.json"), text);
        try {
          presence = JSON.parse(text);
        } catch {
          presence = null;
        }
      }
    } catch {
      // presence is optional — the frame is the sight
    }
    const status = { at: now, url, ok: true, frameAt, bytes: frame.length };
    relayStatus(options, status);
    return { ok: true, frame, frameAt, bytes: frame.length, presence };
  } catch (err) {
    const reason = err instanceof Error ? err.message : String(err);
    relayStatus(options, { at: now, url, ok: false, reason });
    return { ok: false, error: reason };
  }
}

function rmIfExists(file) {
  try {
    unlinkSync(file);
  } catch {
    // already gone
  }
}

// ---------------------------------------------------------------------------
// MULTI-CAM — the host app watches EVERY connected camera at once
// (the primary keeps camera/latest.png; each other camera writes
// camera/cams/<slug>/latest.png) and its relay serves the per-camera frames +
// an index in /cameras.json (`cameras: [{slug, name, uniqueId, primary, frame}]`).
// A named camera with a LIVE frame is read straight from its own frame (the
// primary is NOT switched); `camera: "all"` reads every live camera at once
// and hands ONE image per camera in the tool result (`images` — loop.ts
// toolResultPayload takes the array). Only a camera with no live frame is
// switched to (the picker path, unchanged).
// ---------------------------------------------------------------------------

function relayCameras(body) {
  return Array.isArray(body?.cameras) ? body.cameras.filter((c) => c && typeof c.slug === "string") : [];
}

function matchRelayCamera(cameras, hint) {
  const h = String(hint ?? "").trim().toLowerCase();
  if (!h) return null;
  return (
    cameras.find((c) => c.slug.toLowerCase() === h) ??
    cameras.find((c) => String(c.uniqueId ?? "").toLowerCase() === h) ??
    cameras.find((c) => String(c.name ?? "").toLowerCase().includes(h)) ??
    null
  );
}

async function fetchRelayCameras(url) {
  const res = await fetch(`${url}/cameras.json`, { signal: AbortSignal.timeout(15000) });
  if (!res.ok) throw new Error(`camera-mac: relay /cameras.json — HTTP ${res.status}`);
  const body = await res.json();
  return { ...body, cameras: relayCameras(body) };
}

/** One camera's frame + presence from the relay's per-camera path → the guest's own copy
 *  under <data>/camera/cams/<slug>/ (so a later read sees what Skysuit saw). */
async function relayPullCamera(options, url, cam) {
  const dir = join(cameraDirOf(options), "cams", cam.slug);
  const fr = await fetch(`${url}/cameras/${encodeURIComponent(cam.slug)}/latest.png`, { signal: AbortSignal.timeout(8000) });
  if (!fr.ok) {
    const body = await fr.json().catch(() => ({}));
    throw new Error(`camera-mac: relay camera ${cam.name ?? cam.slug} — ${body.reason ?? body.error ?? `HTTP ${fr.status}`}`);
  }
  const frame = Buffer.from(await fr.arrayBuffer());
  const frameAt = fr.headers.get("x-frame-at") ?? cam.frame?.at ?? undefined;
  const file = join(dir, "latest.png");
  writeAtomic(file, frame);
  let presence = null;
  try {
    const pr = await fetch(`${url}/cameras/${encodeURIComponent(cam.slug)}/presence.json`, { signal: AbortSignal.timeout(8000) });
    if (pr.ok) {
      const text = await pr.text();
      writeAtomic(join(dir, "presence.json"), text);
      try {
        presence = JSON.parse(text);
      } catch {
        presence = null;
      }
    }
  } catch {
    // presence is optional — the frame is the sight
  }
  return {
    shot: { path: file, at: frameAt ?? new Date().toISOString(), bytes: frame.length, via: "relay", url, camera: cam.name ?? cam.slug },
    presence,
  };
}

/** The relay camera a hint names, when its frame is LIVE; null when the hint must be selected. */
async function liveRelayCamera(options, url, hint) {
  try {
    const list = await fetchRelayCameras(url);
    const cam = matchRelayCamera(list.cameras, hint);
    return cam && cam.frame?.live ? cam : null;
  } catch {
    return null; // an older relay (no cameras index) ⇒ the select path
  }
}

async function relayPresence(options = {}, args = {}) {
  const hint = typeof args.camera === "string" && args.camera.trim() ? args.camera.trim() : undefined;
  if (hint) {
    const url = relayUrl(options);
    const cam = await liveRelayCamera(options, url, hint);
    if (cam) {
      const pulled = await relayPullCamera(options, url, cam);
      if (pulled.presence) return pulled.presence;
      throw new Error("camera-mac: the relay returned a frame but no presence reading");
    }
    await relaySelect(options, hint);
  }
  const pulled = await relayPull(options);
  if (!pulled.ok) throw new Error(`camera-mac: relay ${relayUrl(options)} — ${pulled.error}`);
  if (!pulled.presence) throw new Error("camera-mac: the relay returned a frame but no presence reading");
  return pulled.presence;
}

async function relayLook(options = {}, args = {}) {
  const url = relayUrl(options);
  assertCameraConsent(options);
  const hint = typeof args.camera === "string" && args.camera.trim() ? args.camera.trim() : undefined;
  // camera: "all" — every LIVE camera at once, one image each (`images`), primary untouched
  if (hint && hint.toLowerCase() === "all") {
    const list = await fetchRelayCameras(url);
    const live = list.cameras.filter((c) => c.frame?.live);
    if (!live.length) throw new Error("camera-mac: no live camera frame — the relay's cameras are all off or stale");
    const cameras = [];
    const images = [];
    for (const cam of live) {
      const pulled = await relayPullCamera(options, url, cam);
      cameras.push({ ...pulled.shot, presence: pulled.presence ?? null });
      if (options.vision === true) {
        try {
          images.push(readFileSync(pulled.shot.path).toString("base64"));
        } catch {
          // a frame that could not be re-read is skipped, never fatal
        }
      }
    }
    return { via: "relay", url, cameras, ...(images.length ? { images } : {}) };
  }
  if (hint) {
    const cam = await liveRelayCamera(options, url, hint);
    if (cam) {
      const pulled = await relayPullCamera(options, url, cam);
      let image;
      if (options.vision === true) {
        try {
          image = readFileSync(pulled.shot.path).toString("base64");
        } catch {
          image = undefined;
        }
      }
      return { ...pulled.shot, presence: pulled.presence ?? null, ...(image ? { image } : {}) };
    }
    await relaySelect(options, hint);
  }
  const pulled = await relayPull(options);
  if (!pulled.ok) throw new Error(`camera-mac: relay ${url} — ${pulled.error}`);
  const at = pulled.frameAt ?? new Date().toISOString();
  const shot = { path: join(cameraDirOf(options), "latest.png"), at, bytes: pulled.bytes, via: "relay", url };
  let image;
  if (options.vision === true) {
    try {
      image = readFileSync(shot.path).toString("base64");
    } catch {
      image = undefined;
    }
  }
  return { ...shot, presence: pulled.presence ?? null, ...(image ? { image } : {}) };
}

/** List the host's cameras; a `select` hint writes the host's device pref. */
export async function relayDevices(options = {}, select) {
  const url = relayUrl(options);
  if (!url) throw new Error("camera-mac: no relay configured — camera.devices needs <data>/camera/relay.json");
  const base = await (await fetch(`${url}/cameras.json`, { signal: AbortSignal.timeout(15000) })).json();
  if (!select) return base;
  const res = await fetch(`${url}/select`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ camera: String(select) }),
    signal: AbortSignal.timeout(15000),
  });
  const out = await res.json();
  if (!res.ok) throw new Error(`camera-mac: relay select failed — ${out.error ?? res.status}`);
  return { ...base, selected: out.camera, devices: out.devices ?? base.devices };
}

async function relaySelect(options, name) {
  const url = relayUrl(options);
  await fetch(`${url}/select`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ camera: String(name) }),
    signal: AbortSignal.timeout(15000),
  }).catch(() => undefined);
  // give the host helper a beat to restart on the new device
  await new Promise((r) => setTimeout(r, 1200));
}

/** The HUD pump: refresh <data>/camera/latest.png + presence.json from the relay. */
const pumpState = { started: false, timer: null };
export function startRelayPump(options = {}) {
  const url = relayUrl(options);
  if (!url) return false;
  if (pumpState.started) return true;
  pumpState.started = true;
  let intervalMs = 500;
  try {
    const cfg = JSON.parse(readFileSync(join(cameraDirOf(options), "relay.json"), "utf8"));
    if (typeof cfg.intervalMs === "number" && cfg.intervalMs >= 200) intervalMs = cfg.intervalMs;
  } catch {
    // default cadence
  }
  let busy = false;
  pumpState.timer = setInterval(async () => {
    if (busy) return;
    busy = true;
    try {
      await relayPull(options);
    } finally {
      busy = false;
    }
  }, intervalMs);
  if (typeof pumpState.timer.unref === "function") pumpState.timer.unref();
  return true;
}

export function create(options = {}) {
  const opts = { ...options };
  const look = {
    name: "camera.look",
    family: "see",
    description:
      "Capture one webcam frame (what the room looks like right now) and return the frame's reading — path, size, the object in front of the camera and the lens focus its apparent size implies. Pass camera 'all' to see every live camera at once (one image per camera).",
    parameters: {
      type: "object",
      properties: {
        camera: {
          type: "string",
          description: "camera name substring (default: the built-in camera), or 'all' for every live camera at once",
        },
      },
    },
    async run(args, ctx) {
      ctx.record({ kind: "tool", name: "camera.look" });
      if (relayUrl(opts)) return relayLook(opts, args ?? {});
      const shot = captureFrame({ ...opts, camera: typeof args.camera === "string" ? args.camera : undefined });
      const p = presence({ ...opts, camera: typeof args.camera === "string" ? args.camera : undefined });
      // The model sees images (create({ vision: true }) — the host's model.vision
      // switch, same gate as screen.screenshot): the frame rides as base64 png on
      // the same `image` key the loop splits off a tool result (loop.ts
      // toolResultPayload) so a vision model reads the room, not a path.
      let image;
      if (opts.vision === true) {
        try {
          image = readFileSync(shot.path).toString("base64");
        } catch {
          image = undefined;
        }
      }
      return { ...shot, presence: p, ...(image ? { image } : {}) };
    },
  };
  const read = {
    name: "camera.presence",
    family: "see",
    description:
      "Read the webcam for the object in front of the camera (face → human → attention saliency) and the lens focus its apparent size implies (0 far … 1 near).",
    parameters: {
      type: "object",
      properties: {
        camera: {
          type: "string",
          description: "camera name substring to read from (default: the camera in use; a hint switches the camera first, like camera.look)",
        },
      },
    },
    async run(args, ctx) {
      ctx.record({ kind: "tool", name: "camera.presence" });
      const cam = typeof args?.camera === "string" && args.camera ? args.camera : undefined;
      if (relayUrl(opts)) return relayPresence(opts, { camera: cam });
      return presence({ ...opts, camera: cam });
    },
  };
  const devices = {
    name: "camera.devices",
    family: "see",
    description:
      "List the cameras the Mac can see (built-in, iPhone Continuity, USB). Pass `select` with a name substring (or uniqueId) to switch the camera live — the next camera.look comes from that camera.",
    parameters: {
      type: "object",
      properties: {
        select: { type: "string", description: "camera name substring (or uniqueId, or 'auto') to switch to" },
      },
    },
    async run(args, ctx) {
      ctx.record({ kind: "tool", name: "camera.devices" });
      const sel = typeof args?.select === "string" && args.select ? args.select : undefined;
      return relayDevices(opts, sel);
    },
  };
  // the HUD pump: refresh the guest's camera/latest.png from the relay while
  // this host process lives (a relay camera source is configured)
  startRelayPump(opts);
  return [look, read, devices];
}

export default { id, create };
