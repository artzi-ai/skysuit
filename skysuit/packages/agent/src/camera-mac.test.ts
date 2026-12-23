import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type { AgentToolContext } from "@skysuit/contracts";
import { ToolRegistry } from "./index.js";

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), "../../../..");
const PLUGIN = join(REPO, "plugins/camera-mac/index.mjs");

/** A fake Swift helper: the same JSON contract, no camera / Vision needed. */
const FAKE_HELPER = `#!/usr/bin/env node
import { writeFileSync } from "node:fs";
const args = process.argv.slice(2);
const cmd = args[0];
const deny = (process.env.FAKE_CAM_DENY || "").split(",").filter(Boolean);
if (deny.includes(cmd)) {
  console.log(JSON.stringify({ error: "permission", message: cmd + " needs the Camera", remedy: "grant Camera permission" }));
  process.exit(2);
}
if (cmd === "presence") {
  console.log(JSON.stringify({ at: "2026-12-15T22:00:00.000Z", object: "face", size: 0.29, focus: 0.63, faces: 1 }));
} else if (cmd === "frame") {
  const out = args[args.indexOf("--out") + 1];
  writeFileSync(out, Buffer.from("PNGDATA"));
  console.log(JSON.stringify({ at: "2026-12-15T22:00:00.000Z", path: out, width: 1280, height: 720, camera: "Fake Camera", bytes: 7 }));
} else {
  console.log(JSON.stringify({ error: "usage", message: "unknown " + cmd }));
  process.exit(2);
}
`;

function fakeHelper(): string {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-fake-camera-"));
  const file = join(dir, "fake-helper.mjs");
  writeFileSync(file, FAKE_HELPER);
  chmodSync(file, 0o755);
  return file;
}

const CTX = { now: "2026-12-15T22:00:00.000Z", record: () => {} } as unknown as AgentToolContext;

/**
 * Write the app's three consent files into <root>/data: mute.json,
 * camera/enabled.json and camera/visible.json (the camera gate FAILS CLOSED
 * when any is missing).
 */
function writeConsent(
  root: string,
  state: { muted?: boolean; enabled?: boolean; visible?: boolean } = {},
) {
  const data = join(root, "data");
  mkdirSync(join(data, "camera"), { recursive: true });
  writeFileSync(
    join(data, "mute.json"),
    JSON.stringify({ muted: state.muted ?? false, at: "2026-12-15T23:02:00.000Z" }),
  );
  writeFileSync(
    join(data, "camera", "enabled.json"),
    JSON.stringify({ enabled: state.enabled ?? true, at: "2026-12-15T23:02:00.000Z" }),
  );
  writeFileSync(
    join(data, "camera", "visible.json"),
    JSON.stringify({ visible: state.visible ?? true, at: "2026-12-15T23:02:00.000Z" }),
  );
}

test("camera-mac plugin: loads as a tool plugin giving camera.look + camera.presence (family see)", async () => {
  const reg = new ToolRegistry();
  const loaded = await reg.loadDir(join(REPO, "plugins"));
  assert.ok(loaded.includes("camera-mac"), `loaded: ${loaded.join(", ")}`);
  const names = reg.all().map((t) => `${t.name}:${t.family}`);
  assert.ok(names.includes("camera.look:see"), `tools: ${names.join(", ")}`);
  assert.ok(names.includes("camera.presence:see"), `tools: ${names.join(", ")}`);
  // camera.presence takes the same `camera` hint as camera.look
  const pres = reg.all().find((t) => t.name === "camera.presence") as { parameters?: { properties?: Record<string, unknown> } };
  assert.ok(pres?.parameters?.properties?.camera, "camera.presence schema carries a camera param");
});

test("camera-mac: camera.look writes the frame to <data>/camera/latest.png and returns the reading + presence", async () => {
  const helper = fakeHelper();
  const root = mkdtempSync(join(tmpdir(), "skysuit-camera-root-"));
  writeConsent(root);
  const prev = process.env.SKYSUIT_CAMERA_HELPER;
  process.env.SKYSUIT_CAMERA_HELPER = helper;
  try {
    const mod = (await import(PLUGIN)) as { create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }> };
    const tools = mod.create({ root });
    const look = tools.find((t) => t.name === "camera.look");
    assert.ok(look);
    const res = (await look.run({}, CTX)) as { path: string; width: number; presence: { object: string; focus: number } };
    assert.equal(res.path, join(root, "data", "camera", "latest.png"));
    assert.equal(res.width, 1280);
    assert.equal(res.presence.object, "face");
    assert.equal(res.presence.focus, 0.63);
  } finally {
    if (prev === undefined) delete process.env.SKYSUIT_CAMERA_HELPER;
    else process.env.SKYSUIT_CAMERA_HELPER = prev;
  }
});

test("camera-mac: camera.look hands the frame to a vision model as base64 (`image`) only when vision is on", async () => {
  const helper = fakeHelper();
  const root = mkdtempSync(join(tmpdir(), "skysuit-camera-vision-"));
  writeConsent(root);
  const prev = process.env.SKYSUIT_CAMERA_HELPER;
  process.env.SKYSUIT_CAMERA_HELPER = helper;
  try {
    const mod = (await import(PLUGIN)) as { create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }> };
    const plain = mod.create({ root }).find((t) => t.name === "camera.look");
    assert.ok(plain);
    const textOnly = (await plain.run({}, CTX)) as { image?: string };
    assert.equal(textOnly.image, undefined);
    const seeing = mod.create({ root, vision: true }).find((t) => t.name === "camera.look");
    assert.ok(seeing);
    const res = (await seeing.run({}, CTX)) as { image?: string };
    assert.equal(res.image, Buffer.from("PNGDATA").toString("base64"));
  } finally {
    if (prev === undefined) delete process.env.SKYSUIT_CAMERA_HELPER;
    else process.env.SKYSUIT_CAMERA_HELPER = prev;
  }
});

test("camera-mac: a MUTED suit still opens the webcam when the webcam preference is on ", async () => {
  const helper = fakeHelper();
  const root = mkdtempSync(join(tmpdir(), "skysuit-camera-muted-"));
  const prev = process.env.SKYSUIT_CAMERA_HELPER;
  process.env.SKYSUIT_CAMERA_HELPER = helper;
  try {
    const mod = (await import(PLUGIN)) as { create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }> };
    writeConsent(root, { muted: true });
    const tools = mod.create({ root });
    const look = tools.find((t) => t.name === "camera.look");
    const present = tools.find((t) => t.name === "camera.presence");
    assert.ok(look && present);
    // active listening off (muted) does not stop the webcam: the agent can look in a turn
    for (const t of [look, present]) {
      const res = (await t.run({}, CTX)) as { presence?: { object: string }; object?: string } | undefined;
      assert.ok(res, `${t.name} resolves while muted with the webcam on`);
    }
    // and when the webcam preference is off, even unmuted, the camera is refused
    writeConsent(root, { muted: false, enabled: false });
    await assert.rejects(
      () => look.run({}, CTX),
      (err: Error) => err.name === "CameraConsentError" && /camera is off/.test(err.message),
    );
  } finally {
    if (prev === undefined) delete process.env.SKYSUIT_CAMERA_HELPER;
    else process.env.SKYSUIT_CAMERA_HELPER = prev;
  }
});

test("camera-mac: a denied Camera permission is a NAMED refusal carrying the remedy", async () => {
  const helper = fakeHelper();
  const root = mkdtempSync(join(tmpdir(), "skysuit-camera-root-"));
  writeConsent(root);
  const prev = process.env.SKYSUIT_CAMERA_HELPER;
  const prevDeny = process.env.FAKE_CAM_DENY;
  process.env.SKYSUIT_CAMERA_HELPER = helper;
  process.env.FAKE_CAM_DENY = "presence";
  try {
    const mod = (await import(PLUGIN)) as { create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }> };
    const present = mod.create({ root }).find((t) => t.name === "camera.presence");
    assert.ok(present);
    await assert.rejects(
      () => present.run({}, CTX),
      (err: Error) => err.name === "DriverUnavailableError" && /Camera permission/.test(err.message),
    );
  } finally {
    if (prev === undefined) delete process.env.SKYSUIT_CAMERA_HELPER;
    else process.env.SKYSUIT_CAMERA_HELPER = prev;
    if (prevDeny === undefined) delete process.env.FAKE_CAM_DENY;
    else process.env.FAKE_CAM_DENY = prevDeny;
  }
});

test("camera-mac: the consent gate FAILS CLOSED — a missing or unreadable enabled.json refuses every capture", async () => {
  const helper = fakeHelper();
  const prev = process.env.SKYSUIT_CAMERA_HELPER;
  process.env.SKYSUIT_CAMERA_HELPER = helper;
  try {
    const mod = (await import(PLUGIN)) as { create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }> };
    const root = mkdtempSync(join(tmpdir(), "skysuit-camera-noconsent-"));
    const tools = mod.create({ root });
    for (const name of ["camera.look", "camera.presence"]) {
      const tool = tools.find((t) => t.name === name)!;
      await assert.rejects(
        () => tool.run({}, CTX),
        (err: Error) => err.name === "CameraConsentError" && /consent state is unavailable/.test(err.message),
        `${name} refuses when camera/enabled.json is missing`,
      );
    }
    // enabled.json alone is enough — mute.json / visible.json are not capture gates
    mkdirSync(join(root, "data", "camera"), { recursive: true });
    writeFileSync(join(root, "data", "camera", "enabled.json"), JSON.stringify({ enabled: true }));
    const res = (await tools.find((t) => t.name === "camera.look")!.run({}, CTX)) as { presence: { object: string } };
    assert.equal(res.presence.object, "face");
    // garbage in the state file is unknown state too — never "enabled"
    writeFileSync(join(root, "data", "camera", "enabled.json"), "{not json");
    await assert.rejects(
      () => tools.find((t) => t.name === "camera.look")!.run({}, CTX),
      (err: Error) => err.name === "CameraConsentError" && /camera\/enabled\.json/.test(err.message),
    );
  } finally {
    if (prev === undefined) delete process.env.SKYSUIT_CAMERA_HELPER;
    else process.env.SKYSUIT_CAMERA_HELPER = prev;
  }
});

test("camera-mac: the webcam preference OFF refuses the camera; a HIDDEN HUD no longer does (view only)", async () => {
  const helper = fakeHelper();
  const prev = process.env.SKYSUIT_CAMERA_HELPER;
  process.env.SKYSUIT_CAMERA_HELPER = helper;
  try {
    const mod = (await import(PLUGIN)) as { create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }> };
    const root = mkdtempSync(join(tmpdir(), "skysuit-camera-off-"));
    writeConsent(root, { enabled: false });
    const look = mod.create({ root }).find((t) => t.name === "camera.look")!;
    await assert.rejects(
      () => look.run({}, CTX),
      (err: Error) => err.name === "CameraConsentError" && /camera is off/.test(err.message),
    );
    // visible.json is the HUD (view only) — hiding it does not stop the camera
    writeConsent(root, { visible: false });
    const res = (await look.run({}, CTX)) as { presence: { object: string } };
    assert.equal(res.presence.object, "face");
    // all three clear ⇒ the camera opens
    writeConsent(root);
    const res2 = (await look.run({}, CTX)) as { presence: { object: string } };
    assert.equal(res2.presence.object, "face");
  } finally {
    if (prev === undefined) delete process.env.SKYSUIT_CAMERA_HELPER;
    else process.env.SKYSUIT_CAMERA_HELPER = prev;
  }
});

test("camera-mac RELAY source: <data>/camera/relay.json routes look/presence/devices over HTTP and the pump fills latest.png", async () => {
  const { createServer } = await import("node:http");
  const { readFileSync, existsSync } = await import("node:fs");
  const root = mkdtempSync(join(tmpdir(), "skysuit-camera-relay-"));
  writeConsent(root);
  mkdirSync(join(root, "data", "camera"), { recursive: true });
  let selected: string | null = null;
  const server = createServer((req, res) => {
    const path = new URL(req.url ?? "/", "http://x").pathname;
    if (path === "/latest.png") {
      res.writeHead(200, { "content-type": "image/png", "x-frame-at": "2026-12-26T15:30:00.000Z" });
      res.end(Buffer.from("HOSTFRAME"));
    } else if (path === "/presence.json") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ at: "2026-12-26T15:30:00.000Z", object: "face", focus: 0.42 }));
    } else if (path === "/cameras.json") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify({ devices: [{ name: "MacBook Pro Camera" }, { name: "elismini Camera" }], selected }));
    } else if (path === "/select" && req.method === "POST") {
      let raw = "";
      req.on("data", (c) => (raw += c));
      req.on("end", () => {
        selected = JSON.parse(raw).camera;
        res.writeHead(200, { "content-type": "application/json" });
        res.end(JSON.stringify({ ok: true, camera: selected, devices: [{ name: "MacBook Pro Camera" }, { name: "elismini Camera" }] }));
      });
    } else {
      res.writeHead(404).end();
    }
  });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const port = (server.address() as { port: number }).port;
  writeFileSync(join(root, "data", "camera", "relay.json"), JSON.stringify({ url: `http://127.0.0.1:${port}`, intervalMs: 200 }));
  try {
    const mod = (await import(PLUGIN)) as {
      create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }>;
    };
    const tools = mod.create({ root });
    const look = tools.find((t) => t.name === "camera.look")!;
    const res = (await look.run({}, CTX)) as { path: string; via: string; bytes: number; presence: { object: string; focus: number } };
    assert.equal(res.via, "relay");
    assert.equal(res.path, join(root, "data", "camera", "latest.png"));
    assert.equal(readFileSync(res.path, "utf8"), "HOSTFRAME");
    assert.equal(res.presence.object, "face");
    assert.equal(res.presence.focus, 0.42);
    const pres = (await tools.find((t) => t.name === "camera.presence")!.run({}, CTX)) as { focus: number };
    assert.equal(pres.focus, 0.42);
    // camera.presence {camera} selects that camera first (the same hint camera.look takes)
    const presPicked = (await tools.find((t) => t.name === "camera.presence")!.run({ camera: "MacBook" }, CTX)) as { focus: number };
    assert.equal(presPicked.focus, 0.42);
    assert.equal(selected, "MacBook");
    // camera.devices lists the host cameras and selects one live
    const dev = tools.find((t) => t.name === "camera.devices")!;
    const listed = (await dev.run({}, CTX)) as { devices: Array<{ name: string }>; selected: string | null };
    assert.equal(listed.devices.length, 2);
    const picked = (await dev.run({ select: "elismini" }, CTX)) as { selected: string };
    assert.equal(picked.selected, "elismini");
    assert.equal(selected, "elismini");
    // the pump refreshes <data>/camera/latest.png on its own (HUD path)
    await new Promise((r) => setTimeout(r, 400));
    assert.ok(existsSync(join(root, "data", "camera", "latest.png")));
    assert.equal(JSON.parse(readFileSync(join(root, "data", "camera", "relay-status.json"), "utf8")).ok, true);
  } finally {
    server.close();
  }
});

test("camera-mac RELAY multi-cam: camera.look {camera:'all'} sees every live camera; a named camera reads its own frame without switching the primary", async () => {
  const { createServer } = await import("node:http");
  const { readFileSync } = await import("node:fs");
  const root = mkdtempSync(join(tmpdir(), "skysuit-camera-multicam-"));
  writeConsent(root);
  mkdirSync(join(root, "data", "camera"), { recursive: true });
  const selectCalls: string[] = [];
  let selected: string | null = null;
  const cameras = [
    { slug: "macbook-pro-camera", name: "MacBook Pro Camera", uniqueId: "AAA-1", primary: true, frame: { live: true, at: "2026-12-26T16:30:00.000Z", ageMs: 120, bytes: 12 } },
    { slug: "elismini-camera", name: "elismini Camera", uniqueId: "BBB-2", primary: false, frame: { live: true, at: "2026-12-26T16:30:00.000Z", ageMs: 120, bytes: 9 } },
    { slug: "usb-cam", name: "USB Cam", uniqueId: "CCC-3", primary: false, frame: { live: false, ageMs: 9000, at: "2026-12-26T16:29:50.000Z" } },
  ];
  const server = createServer((req, res) => {
    const u = new URL(req.url ?? "/", "http://x");
    const path = u.pathname;
    const png = (body: string, at: string) => {
      res.writeHead(200, { "content-type": "image/png", "x-frame-at": at });
      res.end(Buffer.from(body));
    };
    const js = (body: unknown) => {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(JSON.stringify(body));
    };
    if (path === "/latest.png") return png("PRIMARYFRAME", "2026-12-26T16:30:00.000Z");
    if (path === "/presence.json") return js({ at: "2026-12-26T16:30:00.000Z", object: "face", focus: 0.5 });
    if (path === "/cameras.json") return js({ at: "2026-12-26T16:30:00.000Z", selected, devices: cameras.map((c) => ({ name: c.name, uniqueId: c.uniqueId })), cameras });
    if (path === "/cameras/elismini-camera/latest.png") return png("PHONEFRAME", "2026-12-26T16:30:00.000Z");
    if (path === "/cameras/elismini-camera/presence.json") return js({ at: "2026-12-26T16:30:00.000Z", object: "face", focus: 0.2, camera: "elismini Camera" });
    if (path === "/cameras/macbook-pro-camera/latest.png") return png("PRIMARYFRAME", "2026-12-26T16:30:00.000Z");
    if (path === "/cameras/macbook-pro-camera/presence.json") return js({ at: "2026-12-26T16:30:00.000Z", object: "face", focus: 0.5, camera: "MacBook Pro Camera" });
    if (path === "/select" && req.method === "POST") {
      let raw = "";
      req.on("data", (c) => (raw += c));
      req.on("end", () => {
        selected = JSON.parse(raw).camera;
        selectCalls.push(String(selected));
        js({ ok: true, camera: selected, devices: cameras.map((c) => ({ name: c.name })) });
      });
      return;
    }
    res.writeHead(404).end();
  });
  await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
  const port = (server.address() as { port: number }).port;
  writeFileSync(join(root, "data", "camera", "relay.json"), JSON.stringify({ url: `http://127.0.0.1:${port}`, intervalMs: 3600000 }));
  try {
    const mod = (await import(PLUGIN)) as {
      create: (o: Record<string, unknown>) => Array<{ name: string; run: (a: Record<string, unknown>, c: AgentToolContext) => Promise<unknown> }>;
    };
    const tools = mod.create({ root, vision: true });
    const look = tools.find((t) => t.name === "camera.look")!;
    // all: one frame per LIVE camera, as images (the phone's stale-free sibling USB is skipped)
    const all = (await look.run({ camera: "all" }, CTX)) as {
      cameras: Array<{ camera: string; path: string; presence?: { focus?: number } | null }>;
      images?: string[];
    };
    assert.deepEqual(all.cameras.map((c) => c.camera), ["MacBook Pro Camera", "elismini Camera"]);
    assert.deepEqual(all.images, [Buffer.from("PRIMARYFRAME").toString("base64"), Buffer.from("PHONEFRAME").toString("base64")]);
    assert.equal(readFileSync(all.cameras[1]!.path, "utf8"), "PHONEFRAME", "the guest keeps a per-camera copy under camera/cams/<slug>/");
    assert.equal(all.cameras[1]!.presence?.focus, 0.2);
    // a named camera with a live frame is read from ITS frame — the primary is not switched
    const phone = (await look.run({ camera: "elismini" }, CTX)) as { camera?: string; path: string; image?: string };
    assert.equal(phone.camera, "elismini Camera");
    assert.equal(readFileSync(phone.path, "utf8"), "PHONEFRAME");
    assert.equal(phone.image, Buffer.from("PHONEFRAME").toString("base64"));
    assert.equal(selectCalls.length, 0, "no /select when the camera already has a live frame");
    // camera.presence with that hint reads the same camera's presence
    const pres = (await tools.find((t) => t.name === "camera.presence")!.run({ camera: "elismini" }, CTX)) as { focus: number };
    assert.equal(pres.focus, 0.2);
    assert.equal(selectCalls.length, 0);
    // a named camera whose frame is NOT live falls back to switching the primary to it
    await look.run({ camera: "USB Cam" }, CTX);
    assert.deepEqual(selectCalls, ["USB Cam"]);
    // camera.devices passes the relay's per-camera index through
    const dev = (await tools.find((t) => t.name === "camera.devices")!.run({}, CTX)) as { cameras: Array<{ slug: string; frame?: { live?: boolean } }> };
    assert.equal(dev.cameras.length, 3);
    assert.equal(dev.cameras[2]!.frame?.live, false);
  } finally {
    server.close();
  }
});
