import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { loadSkins } from "@skysuit/skins";
import { DeviceRegistry } from "./devices.js";
import { createLinkServer } from "./server.js";
import { DEFAULT_LENS_FOCUS, LEVEL_STALE_MS, composeLinkState, readActiveSkin, readAgentVoice, resolveLinkSkin, type LinkDevice, type SuitFiles } from "./state.js";
import { alignBody, sayArguments, spokenForm } from "./speak.js";
import { checkLinkToken, ensureLinkToken, linkTokenPath, readLinkToken, rotateLinkToken, tokenFromHeaders } from "./token.js";

// THE DOOR'S PASSWORD: every route needs the token; the shared
// helpers make every test request carry it, with the auth tests proving 401.
const TOKEN = "test-link-token";
const AUTH = { authorization: `Bearer ${TOKEN}` };
function lfetch(input: string | URL, init: RequestInit = {}): Promise<Response> {
  const headers = { ...AUTH, ...((init.headers as Record<string, string> | undefined) ?? {}) };
  return fetch(input, { ...init, headers });
}

const HOST: LinkDevice = {
  id: "mac-demo",
  role: "host",
  platform: "macOS",
  name: "demo",
  model: "MacBookPro18,3",
  os: "macOS 27.2",
  online: true,
  lastSeen: "2026-12-17T10:00:00.000Z",
  addresses: ["192.168.50.211"],
};

const NOW = new Date("2026-12-17T10:00:00.000Z");

function files(over: Partial<SuitFiles> = {}): SuitFiles {
  return {
    live: {
      at: "2026-12-17T09:59:00.000Z",
      entries: [{ at: "2026-12-17T09:59:00.000Z", sourceId: "mic", sourceKind: "microphone", startedAt: "2026-12-17T09:58:50.000Z", endedAt: "2026-12-17T09:58:58.000Z", speaker: "Ava", text: "hello there" }],
    },
    agent: { at: "2026-12-17T09:59:30.000Z", entries: [{ at: "2026-12-17T09:59:30.000Z", speaker: "Skysuit", text: "on it" }] },
    timings: { working: { count: 0, items: [] }, queue: { waiting: 2, running: 0, utterances: 3 } },
    mute: { muted: false },
    level: null,
    focus: null,
    wire: { seat: "desk · skysuit", version: "0.0.1 (build 143)", dataDir: "/tmp/data", socket: "/tmp/wire.sock", at: "2026-12-17T09:59:59.000Z" },
    ...over,
  };
}

test("the suit state is speaking > working > muted > listening", () => {
  const base = files();
  assert.equal(composeLinkState({ at: NOW, files: base, host: HOST, devices: [HOST] }).suit.state, "listening");

  const working = files({ timings: { working: { count: 1, items: [{ code: "SGJM", text: "do a thing", detail: "checking it", priority: "P2" }] } } });
  const ws = composeLinkState({ at: NOW, files: working, host: HOST, devices: [HOST] });
  assert.equal(ws.suit.state, "working");
  assert.deepEqual(ws.working.items, [{ code: "SGJM", text: "do a thing", detail: "checking it", priority: "P2" }]);

  const muted = files({ mute: { muted: true } });
  assert.equal(composeLinkState({ at: NOW, files: muted, host: HOST, devices: [HOST] }).suit.state, "muted");

  const speaking = files({
    wire: { seat: null, version: "v", dataDir: "/d", socket: "/s", at: "x", agent: { name: "Skysuit", speaking: true } } as SuitFiles["wire"],
  });
  const ss = composeLinkState({ at: NOW, files: speaking, host: HOST, devices: [HOST] });
  assert.equal(ss.suit.state, "speaking");
  assert.equal(ss.suit.agentName, "Skysuit");
  assert.equal(ss.suit.lastLine?.text, "on it");
  assert.equal(ss.suit.liveLine?.speaker, "Ava");
});

test("the device registry: a phone heartbeat is online for the ttl, then offline, then dropped", () => {
  const dir = mkdtempSync(join(tmpdir(), "link-test-"));
  const path = join(dir, "devices.json");
  const registry = new DeviceRegistry({ host: HOST, ttlMs: 30_000, writePath: path });
  const t0 = new Date("2026-12-17T10:00:00.000Z");
  registry.register({ id: "ios-AAA", name: "elismini", model: "iPhone 13 mini", systemVersion: "27.2.1", battery: 0.72 }, t0);

  const online = registry.devices(new Date("2026-12-17T10:00:10.000Z"));
  assert.equal(online.length, 2);
  assert.equal(online[0]!.role, "host");
  assert.equal(online[1]!.name, "elismini");
  assert.equal(online[1]!.online, true);
  assert.equal(online[1]!.os, "iOS 27.2.1");
  assert.equal(online[1]!.battery, 0.72);

  const saved = JSON.parse(readFileSync(path, "utf8")) as { devices: LinkDevice[] };
  assert.equal(saved.devices.length, 2);

  const offline = registry.devices(new Date("2026-12-17T10:00:45.000Z"));
  assert.equal(offline[1]!.online, false);

  const gone = registry.devices(new Date("2026-12-17T10:10:00.000Z"));
  assert.equal(gone.length, 1);

  registry.register({ id: "ios-BBB", name: "second" }, t0);
  assert.equal(registry.remove("ios-BBB"), true);
  assert.equal(registry.devices(t0).length, 1);
});

test("the HTTP door: /state, /devices and the phone heartbeat", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-http-"));
  writeFileSync(join(dir, "mute.json"), JSON.stringify({ muted: true, at: "2026-12-17T09:59:00.000Z" }));
  const registry = new DeviceRegistry({ host: HOST, ttlMs: 30_000 });
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry,
    readWire: async () => ({ seat: null, version: "0.0.1 (build 9)", dataDir: dir, socket: join(dir, "nope.sock"), at: "" }),
  });
  const base = `http://127.0.0.1:${link.port}`;
  try {
    const before = (await (await lfetch(`${base}/state`)).json()) as { suit: { state: string }; version: string };
    assert.equal(before.suit.state, "muted");
    assert.equal(before.version, "0.0.1 (build 9)");

    const reg = (await (
      await lfetch(`${base}/device`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ id: "ios-TEST", name: "TestPhone", model: "iPhone 13 mini", systemVersion: "27.2.1", battery: 0.5 }),
      })
    ).json()) as { ok: boolean; device: LinkDevice };
    assert.equal(reg.ok, true);
    assert.equal(reg.device.role, "companion");

    const state = (await (await lfetch(`${base}/state`)).json()) as { devices: LinkDevice[] };
    assert.equal(state.devices.length, 2);
    assert.equal(state.devices[1]!.id, "ios-TEST");

    const gone = (await (
      await lfetch(`${base}/gone`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ id: "ios-TEST" }) })
    ).json()) as { ok: boolean; removed: boolean };
    assert.equal(gone.removed, true);
    assert.equal(((await (await lfetch(`${base}/devices`)).json()) as { devices: LinkDevice[] }).devices.length, 1);
  } finally {
    await link.close();
  }
});


test("the link carries the Mac's active skin — pick, mix, and per-state ink", async () => {
  const root = mkdtempSync(join(tmpdir(), "link-skin-"));
  const dataDir = join(root, "data");
  mkdirSync(join(root, "skins", "alpha"), { recursive: true });
  mkdirSync(join(root, "skins", "beta"), { recursive: true });
  mkdirSync(dataDir, { recursive: true });
  writeFileSync(
    join(root, "skins", "alpha", "skin.json"),
    JSON.stringify({
      id: "alpha",
      name: "Alpha",
      version: "0.0.1",
      palette: {
        ink: "#eeeeee",
        "ink-dim": "#999999",
        accent: "#ff0000",
        surface: "#101010e6",
        "muted-ring": "#777777",
        screen: "#001100",
        casing: "#aa9988",
        led: "#ff00ff",
      },
      states: {
        listening: { look: { ink: "var:ink-dim" } },
        thinking: { look: { ink: "var:accent" } },
        acting: { look: { ink: "#00ff00" } },
      },
      behaviours: [{ id: "crt-face", description: "a CRT screen" }],
    })
  );
  writeFileSync(
    join(root, "skins", "beta", "skin.json"),
    JSON.stringify({
      id: "beta",
      name: "Beta",
      version: "0.0.1",
      palette: { accent: "#0000ff" },
      states: { thinking: { look: { ink: "#abcdef" } } },
    })
  );

  // no pick, no config file -> the default skin is not installed here -> null (the phone keeps its own palette)
  assert.equal(readActiveSkin(root, dataDir), null);

  // the pick wins over the config identity; "+layers" mix exactly as the Mac's SkinController resolves it
  writeFileSync(join(dataDir, "skin-pick.json"), JSON.stringify({ skin: "alpha+beta" }));
  const skin = readActiveSkin(root, dataDir);
  assert.ok(skin);
  const state = composeLinkState({ at: NOW, files: files(), host: HOST, devices: [HOST], skin });
  assert.equal(state.skin?.id, "alpha+beta");
  assert.equal(state.skin?.name, "Alpha (mixed)");
  assert.equal(state.skin?.accent, "#0000ff"); // beta's layer overrides alpha
  assert.equal(state.skin?.inkDim, "#999999"); // kept from the base
  assert.equal(state.skin?.background, "#101010e6");
  assert.equal(state.skin?.face, "crt"); // base's behaviour survives the mix (the Mac's family order)
  assert.equal(state.skin?.wave, "bars"); // no `wave` token → the crt family's default element
  assert.equal(state.skin?.screen, "#001100");
  assert.equal(state.skin?.casing, "#aa9988"); // the CRT's casing / LED when the skin names them
  assert.equal(state.skin?.casingLight, "#eee7d5"); // defaults when it does not
  assert.equal(state.skin?.led, "#ff00ff");
  assert.deepEqual(state.skin?.inkByState, {
    listening: "#999999", // var:ink-dim
    working: "#abcdef", // beta's thinking override
    speaking: "#00ff00", // literal hex
    muted: "#777777", // muted-ring
  });

  // the HTTP door composes it when given the root
  const secret = await createLinkServer({
    token: TOKEN,
    dataDir,
    root,
    socketPath: join(dataDir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const served = (await (await lfetch(`http://127.0.0.1:${secret.port}/state`)).json()) as { skin: { id: string; face: string; inkByState: { working: string } } | null };
    assert.equal(served.skin?.id, "alpha+beta");
    assert.equal(served.skin?.face, "crt");
    assert.equal(served.skin?.inkByState.working, "#abcdef");
  } finally {
    await secret.close();
  }
});

test("the skin's face family rides the link state (crt · cylon · spark · lens · ring-dot · generic)", () => {
  const byId = loadSkins(resolve(import.meta.dirname, "../../../../skins"));
  const faceOf = (id: string): string => {
    const s = byId.get(id);
    assert.ok(s, `skin ${id} missing from the repo skins/`);
    return resolveLinkSkin(s).face;
  };
  assert.equal(faceOf("b13"), "crt");
  assert.equal(faceOf("cylon"), "cylon");
  assert.equal(faceOf("hal-9000"), "lens");
  // a spark skin (behaviour spark-face) names the spark family
  assert.equal(
    resolveLinkSkin({ id: "s", name: "S", version: "0.0.1", palette: {}, behaviours: [{ id: "spark-face", description: "spark" }] }).face,
    "spark"
  );
  // a bare skin with no behaviour (a user skin) keeps the generic ring
  const bare = resolveLinkSkin({ id: "u", name: "U", version: "0.0.1", palette: {} });
  assert.equal(bare.face, "generic");
  assert.equal(bare.casing, "#c8c0ae");
  assert.equal(bare.led, "#4da3ff"); // falls back to the accent
  // a state's `bar: lens` names the lens family without the behaviour (the Mac's fallback)
  assert.equal(
    resolveLinkSkin({ id: "v", name: "V", version: "0.0.1", palette: {}, states: { idle: { look: { bar: "lens" } } } }).face,
    "lens"
  );
});

test("the skin's waveform element is skinnable: states.listening.look.wave, else the face family's default", () => {
  const byId = loadSkins(resolve(import.meta.dirname, "../../../../skins"));
  const waveOf = (id: string): string => {
    const s = byId.get(id);
    assert.ok(s, `skin ${id} missing from the repo skins/`);
    return resolveLinkSkin(s).wave;
  };
  // each repo skin names its own element
  assert.equal(waveOf("b13"), "bars");
  assert.equal(waveOf("cylon"), "line");
  assert.equal(waveOf("hal-9000"), "dots");
  // a skin with no token gets its face family's default; an unknown token falls back too
  assert.equal(resolveLinkSkin({ id: "c", name: "C", version: "0.0.1", palette: {}, behaviours: [{ id: "cylon-eye", description: "eye" }] }).wave, "line");
  assert.equal(resolveLinkSkin({ id: "l", name: "L", version: "0.0.1", palette: {}, behaviours: [{ id: "lens-glow", description: "lens" }] }).wave, "dots");
  assert.equal(resolveLinkSkin({ id: "u", name: "U", version: "0.0.1", palette: {}, states: { listening: { look: { wave: "sine" } } } }).wave, "bars");
  // an explicit token wins over the family default
  assert.equal(resolveLinkSkin({ id: "x", name: "X", version: "0.0.1", palette: {}, states: { listening: { look: { wave: "line" } } } }).wave, "line");
});

test("the link carries the live audio level — fresh feed, stale reads 0, absent reads 0", async () => {
  const fresh = files({ level: { at: new Date(NOW.getTime() - 500).toISOString(), level: 0.72, sourceId: "mic" } });
  assert.equal(composeLinkState({ at: NOW, files: fresh, host: HOST, devices: [HOST] }).level, 0.72);
  // at the edge of the staleness window the feed still counts; past it the face reads silence
  const edge = files({ level: { at: new Date(NOW.getTime() - LEVEL_STALE_MS).toISOString(), level: 0.5 } });
  assert.equal(composeLinkState({ at: NOW, files: edge, host: HOST, devices: [HOST] }).level, 0.5);
  const stale = files({ level: { at: new Date(NOW.getTime() - LEVEL_STALE_MS - 1).toISOString(), level: 0.9 } });
  assert.equal(composeLinkState({ at: NOW, files: stale, host: HOST, devices: [HOST] }).level, 0);
  // no file, missing `at`, out-of-range numbers
  assert.equal(composeLinkState({ at: NOW, files: files(), host: HOST, devices: [HOST] }).level, 0);
  const noAt = files({ level: { level: 0.6 } });
  assert.equal(composeLinkState({ at: NOW, files: noAt, host: HOST, devices: [HOST] }).level, 0);
  const loud = files({ level: { at: NOW.toISOString(), level: 4 } });
  assert.equal(composeLinkState({ at: NOW, files: loud, host: HOST, devices: [HOST] }).level, 1);

  // the HTTP door reads <data>/audio/level.json and serves it
  const dir = mkdtempSync(join(tmpdir(), "link-level-"));
  mkdirSync(join(dir, "audio"), { recursive: true });
  writeFileSync(join(dir, "audio", "level.json"), JSON.stringify({ at: new Date().toISOString(), level: 0.42 }));
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const served = (await (await lfetch(`http://127.0.0.1:${link.port}/state`)).json()) as { level: number };
    assert.equal(served.level, 0.42);
  } finally {
    await link.close();
  }
});

test("the link carries the lens focus — lens.json, clamped, absent reads the neutral default", async () => {
  // the camera's proximity feed: 0 far … 1 near
  const near = files({ focus: { at: "2026-12-17T09:59:00.000Z", focus: 0.8 } });
  assert.equal(composeLinkState({ at: NOW, files: near, host: HOST, devices: [HOST] }).focus, 0.8);
  // absent, missing focus, malformed → the Mac app's neutral focus (0.5)
  assert.equal(composeLinkState({ at: NOW, files: files(), host: HOST, devices: [HOST] }).focus, DEFAULT_LENS_FOCUS);
  assert.equal(composeLinkState({ at: NOW, files: files({ focus: {} }), host: HOST, devices: [HOST] }).focus, DEFAULT_LENS_FOCUS);
  // out-of-range numbers clamp; no stale window (the Mac keeps the last value the camera wrote)
  assert.equal(composeLinkState({ at: NOW, files: files({ focus: { focus: 4 } }), host: HOST, devices: [HOST] }).focus, 1);
  assert.equal(composeLinkState({ at: NOW, files: files({ focus: { focus: -2 } }), host: HOST, devices: [HOST] }).focus, 0);
  const old = files({ focus: { at: "2026-12-16T00:00:00.000Z", focus: 0.9 } });
  assert.equal(composeLinkState({ at: NOW, files: old, host: HOST, devices: [HOST] }).focus, 0.9);

  // the HTTP door reads <data>/lens.json and serves it
  const dir = mkdtempSync(join(tmpdir(), "link-focus-"));
  writeFileSync(join(dir, "lens.json"), JSON.stringify({ at: new Date().toISOString(), focus: 0.77 }));
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const served = (await (await lfetch(`http://127.0.0.1:${link.port}/state`)).json()) as { focus: number };
    assert.equal(served.focus, 0.77);
  } finally {
    await link.close();
  }
});

test("the link serves the agent-written widget: /widget carries <data>/widget.js + the same state", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-widget-"));
  const script = "function render(input) { return { line: input.state.suit.agentName }; }\n";
  writeFileSync(join(dir, "widget.js"), script);
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const served = (await (await lfetch(`http://127.0.0.1:${link.port}/widget`)).json()) as {
      at: string;
      source: string | null;
      state: { suit: { state: string }; host: LinkDevice };
    };
    assert.equal(served.source, script);
    assert.equal(served.state.host.id, HOST.id);
    assert.equal(typeof served.state.suit.state, "string");
  } finally {
    await link.close();
  }

  // no widget.js -> source is null (the phone falls back to its own default view)
  const empty = mkdtempSync(join(tmpdir(), "link-widget-empty-"));
  const bare = await createLinkServer({
    token: TOKEN,
    dataDir: empty,
    socketPath: join(empty, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const served = (await (await lfetch(`http://127.0.0.1:${bare.port}/widget`)).json()) as { source: string | null };
    assert.equal(served.source, null);
  } finally {
    await bare.close();
  }
});

test("duplex: POST /say stamps the phone's utterance with its device; POST /reply answers that device", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-duplex-"));
  const registry = new DeviceRegistry({ host: HOST, ttlMs: 30_000 });
  registry.register({ id: "ios-AAA", name: "iPhone 18 Pro", model: "iPhone19,2", systemVersion: "27.2", battery: 0.8 });
  registry.register({ id: "ios-BBB", name: "the other phone", model: "iPhone14,4", systemVersion: "27.2" });
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry,
    readWire: async () => null,
  });
  const base = `http://127.0.0.1:${link.port}`;
  const post = (path: string, body: unknown) =>
    lfetch(`${base}${path}`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  try {
    // UPLINK: the phone speaks — the entry lands with its device on it
    const said = await post("/say", { id: "ios-AAA", text: "hey Skysuit, from the phone" });
    assert.equal(said.status, 200);
    const body = (await said.json()) as {
      ok: boolean;
      entry: { sourceKind: string; sourceId: string; device?: { id: string; name?: string; role?: string }; text: string };
    };
    assert.equal(body.ok, true);
    assert.equal(body.entry.sourceKind, "device");
    assert.equal(body.entry.sourceId, "ios-AAA");
    assert.equal(body.entry.device?.id, "ios-AAA");
    assert.equal(body.entry.device?.name, "iPhone 18 Pro");
    assert.equal(body.entry.device?.role, "companion");
    assert.equal(body.entry.text, "hey Skysuit, from the phone");

    // it is in the live ring (the Mac app + agents read it) AND the dated ledger
    const live = JSON.parse(readFileSync(join(dir, "transcript", "live.json"), "utf8")) as { entries: Array<{ text: string; device?: { id: string } }> };
    assert.equal(live.entries.at(-1)?.text, "hey Skysuit, from the phone");
    assert.equal(live.entries.at(-1)?.device?.id, "ios-AAA");
    const { readdirSync } = await import("node:fs");
    const day = readdirSync(join(dir, "transcript")).find((f) => /^\d{4}-\d{2}-\d{2}\.jsonl$/.test(f))!;
    const ledger = readFileSync(join(dir, "transcript", day), "utf8").trim().split("\n").map((l) => JSON.parse(l) as { device?: { id: string } });
    assert.equal(ledger.at(-1)?.device?.id, "ios-AAA");

    // validation: unknown device, empty text
    assert.equal((await post("/say", { id: "ios-NOPE", text: "hi" })).status, 404);
    assert.equal((await post("/say", { id: "ios-AAA", text: "  " })).status, 400);

    // DOWNLINK: the agent's reply is addressed to that device
    const replied = await post("/reply", { device: "ios-AAA", text: "on it", askAt: "2026-12-17T10:00:00.000Z", speaker: "Skysuit" });
    assert.equal(replied.status, 200);
    assert.equal((await post("/reply", { device: "", text: "x" })).status, 400);

    const mine = (await (await lfetch(`${base}/state?id=ios-AAA`)).json()) as {
      suit: {
        reply: { text: string; device: string; askAt?: string; speaker?: string } | null;
        replies: Array<{ text: string; device: string }>;
      };
    };
    assert.equal(mine.suit.reply?.text, "on it");
    assert.equal(mine.suit.reply?.device, "ios-AAA");
    assert.equal(mine.suit.reply?.askAt, "2026-12-17T10:00:00.000Z");
    assert.equal(mine.suit.reply?.speaker, "Skysuit");
    assert.deepEqual(mine.suit.replies.map((r) => r.text), ["on it"]);

    // A SECOND REPLY BEHIND THE FIRST RIDES THE SAME STATE (oldest first) so
    // the phone can finish the line it is speaking and play the next after.
    const again = await post("/reply", { device: "ios-AAA", text: "second line" });
    assert.equal(again.status, 200);
    const queued = (await (await lfetch(`${base}/state?id=ios-AAA`)).json()) as {
      suit: { reply: { text: string } | null; replies: Array<{ text: string }> };
    };
    assert.equal(queued.suit.reply?.text, "second line");
    assert.deepEqual(queued.suit.replies.map((r) => r.text), ["on it", "second line"]);

    // a different device does not get a reply addressed to ios-AAA
    const other = (await (await lfetch(`${base}/state?id=ios-BBB`)).json()) as {
      suit: { reply: unknown; replies: unknown[] };
    };
    assert.equal(other.suit.reply, null);
    assert.deepEqual(other.suit.replies, []);

    // the live line carries its device for the phone to show where it came from
    const stateWithDevice = (await (await lfetch(`${base}/state?id=ios-AAA`)).json()) as {
      suit: { liveLine: { text: string; device?: { id: string; name?: string } } | null };
    };
    assert.equal(stateWithDevice.suit.liveLine?.device?.id, "ios-AAA");
    assert.equal(stateWithDevice.suit.liveLine?.device?.name, "iPhone 18 Pro");
  } finally {
    await link.close();
  }
});

test("live speech: POST /live carries the phone's in-flight recognized text to the computer; the final /say clears it", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-live-"));
  const registry = new DeviceRegistry({ host: HOST, ttlMs: 30_000 });
  registry.register({ id: "ios-AAA", name: "iPhone 18 Pro", model: "iPhone19,2", systemVersion: "27.2", battery: 0.8 });
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry,
    readWire: async () => null,
  });
  const base = `http://127.0.0.1:${link.port}`;
  const post = (path: string, body: unknown) =>
    lfetch(`${base}${path}`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  const phoneLive = () => {
    const p = join(dir, "transcript", "phone-live.json");
    if (!existsSync(p)) return [] as Array<{ sourceId: string; sourceKind: string; interim?: boolean; text: string; at: string; startedAt: string; endedAt: string; device?: { id: string; name?: string } }>;
    return (JSON.parse(readFileSync(p, "utf8")) as { entries: Array<{ sourceId: string; sourceKind: string; interim?: boolean; text: string; at: string; startedAt: string; endedAt: string; device?: { id: string; name?: string } }> }).entries;
  };
  try {
    // the phone's partial transcript lands in phone-live.json as ONE open interim row stamped with its device
    const first = await post("/live", { id: "ios-AAA", text: "what I am  say" });
    assert.equal(first.status, 200);
    const firstBody = (await first.json()) as { ok: boolean; live: { sourceKind: string; sourceId: string; interim?: boolean; text: string; at: string; startedAt: string; device?: { id: string; name?: string } } };
    assert.equal(firstBody.ok, true);
    assert.equal(firstBody.live.sourceKind, "device");
    assert.equal(firstBody.live.sourceId, "ios-AAA");
    assert.equal(firstBody.live.interim, true);
    assert.equal(firstBody.live.text, "what I am say");
    assert.equal(firstBody.live.device?.name, "iPhone 18 Pro");
    let rows = phoneLive();
    assert.equal(rows.length, 1);
    assert.equal(rows[0]!.startedAt, rows[0]!.at);

    // the next partial REWRITES that one row in place (same at + startedAt — one live row whose text grows)
    const grown = await post("/live", { id: "ios-AAA", text: "what I am saying now" });
    assert.equal(grown.status, 200);
    rows = phoneLive();
    assert.equal(rows.length, 1);
    assert.equal(rows[0]!.text, "what I am saying now");
    assert.equal(rows[0]!.startedAt, firstBody.live.at);
    assert.equal(rows[0]!.at, firstBody.live.at);

    // an empty text clears the phone's live row (mic off · phrase held for review · cancelled)
    const cleared = await post("/live", { id: "ios-AAA", text: "" });
    assert.equal(cleared.status, 200);
    assert.equal(((await cleared.json()) as { cleared: boolean }).cleared, true);
    assert.equal(phoneLive().length, 0);

    // the FINAL (POST /say) lands in the live ring AND clears the open interim
    await post("/live", { id: "ios-AAA", text: "what I am saying now" });
    assert.equal(phoneLive().length, 1);
    const said = await post("/say", { id: "ios-AAA", text: "what I am saying now" });
    assert.equal(said.status, 200);
    assert.equal(phoneLive().length, 0);

    // validation: unknown device, missing id
    assert.equal((await post("/live", { id: "ios-NOPE", text: "hi" })).status, 404);
    assert.equal((await post("/live", { text: "hi" })).status, 400);
  } finally {
    await link.close();
  }
});

test("the link carries the modifiable screen spec: default avatar screen, <data>/screen.json overrides, malformed → default", async () => {
  // the default: avatar first, one toggle per camera, panels collapsed
  const dir = mkdtempSync(join(tmpdir(), "link-screen-"));
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  const base = `http://127.0.0.1:${link.port}`;
  type Served = { screen: { id: string; nodes: Array<{ id: string; kind: string; action?: string; camera?: string; mic?: string; target?: string }> } };
  try {
    const first = (await (await lfetch(`${base}/state`)).json()) as Served;
    assert.equal(first.screen.id, "main-avatar");
    assert.equal(first.screen.nodes[0]?.kind, "avatar");
    // TAP THE AVATAR = toggle the iPhone's own mic
    assert.equal(first.screen.nodes[0]?.action, "mic");
    assert.equal(first.screen.nodes[0]?.mic, "phone");
    // the skinnable waveform element sits right under the avatar
    assert.equal(first.screen.nodes[1]?.kind, "waveform");
    assert.equal(first.screen.nodes.filter((n) => n.kind === "waveform").length, 1);
    const cameras = first.screen.nodes.filter((n) => n.action === "camera").map((n) => n.camera);
    assert.deepEqual(cameras, ["front", "back", "mac"]);
    // the TWO MICROPHONES ARE SEPARATE: the suit's mic (mac) from this iPhone's own mic (phone)
    const mics = first.screen.nodes.filter((n) => n.kind === "toggle" && n.action === "mic").map((n) => n.mic);
    assert.deepEqual(mics, ["mac", "phone"]);
    assert.equal(first.screen.nodes.filter((n) => n.kind === "toggle").length, 8);

    // POST /mic flips the SUIT's mute gate (`<data>/mute.json`) — what GET /state reads as suit.muted
    const postMic = (body: unknown) =>
      lfetch(`${base}/mic`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
    assert.equal((await postMic({ mic: "mac", on: false })).status, 200);
    assert.equal(JSON.parse(readFileSync(join(dir, "mute.json"), "utf8")).muted, true);
    assert.equal(((await (await lfetch(`${base}/state`)).json()) as { suit: { muted: boolean } }).suit.muted, true);
    assert.equal((await postMic({ mic: "mac", on: true })).status, 200);
    assert.equal(JSON.parse(readFileSync(join(dir, "mute.json"), "utf8")).muted, false);
    assert.equal(((await (await lfetch(`${base}/state`)).json()) as { suit: { muted: boolean } }).suit.muted, false);
    // the phone's own mic is local to the phone; an unknown mic or a missing `on` is refused
    assert.equal((await postMic({ mic: "phone", on: true })).status, 400);
    assert.equal((await postMic({ mic: "mac" })).status, 400);

    // an agent-written screen.json replaces the screen on the next poll — no rebuild
    writeFileSync(
      join(dir, "screen.json"),
      JSON.stringify({
        id: "mute-button",
        nodes: [
          { id: "avatar", kind: "avatar" },
          { id: "mute-only", kind: "toggle", label: "Mute only mic", action: "mic" },
          { id: "garbage", kind: "nonsense" },
        ],
      }),
    );
    const custom = (await (await lfetch(`${base}/state`)).json()) as Served;
    assert.equal(custom.screen.id, "mute-button");
    assert.deepEqual(custom.screen.nodes.map((n) => n.id), ["avatar", "mute-only"]);

    // malformed / no valid node -> the default screen, never an empty screen
    writeFileSync(join(dir, "screen.json"), "{not json");
    assert.equal(((await (await lfetch(`${base}/state`)).json()) as Served).screen.id, "main-avatar");
    writeFileSync(join(dir, "screen.json"), JSON.stringify({ nodes: [{ id: "x", kind: "nope" }] }));
    assert.equal(((await (await lfetch(`${base}/state`)).json()) as Served).screen.id, "main-avatar");
  } finally {
    await link.close();
  }
});

test("the wearer edits a chat bubble: POST /edit corrects the row on both ends and records the STT original", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-edit-"));
  // a mic row (what STT caught) in the live ring AND the dated ledger
  const at = "2026-12-18T08:00:00.000Z";
  const row = {
    at,
    sourceId: "mic",
    sourceKind: "microphone",
    startedAt: "2026-12-18T07:59:55.000Z",
    endedAt: "2026-12-18T07:59:59.000Z",
    speaker: "Ava",
    text: "the sill came in",
  };
  mkdirSync(join(dir, "transcript"), { recursive: true });
  writeFileSync(join(dir, "transcript", "live.json"), JSON.stringify({ at, entries: [row] }));
  const d = new Date(at);
  const day = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}.jsonl`;
  writeFileSync(join(dir, "transcript", day), `${JSON.stringify(row)}\n`);

  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  const base = `http://127.0.0.1:${link.port}`;
  const post = (path: string, body: unknown) =>
    lfetch(`${base}${path}`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  try {
    const edited = await post("/edit", { at, sourceId: "mic", text: "  the SILL came in?  ", by: "ios-AAA" });
    assert.equal(edited.status, 200);
    const body = (await edited.json()) as {
      ok: boolean;
      entry: { text: string; edited?: { original: string; at: string; by?: string } };
      correction: { original: string; corrected: string; by?: string };
    };
    assert.equal(body.ok, true);
    assert.equal(body.entry.text, "the SILL came in?");
    assert.equal(body.entry.edited?.original, "the sill came in");
    assert.equal(body.entry.edited?.by, "ios-AAA");
    assert.equal(body.correction.original, "the sill came in");
    assert.equal(body.correction.corrected, "the SILL came in?");

    // the live feed AND the dated ledger carry the corrected words + the original
    const live = JSON.parse(readFileSync(join(dir, "transcript", "live.json"), "utf8")) as {
      entries: Array<{ text: string; edited?: { original: string } }>;
    };
    assert.equal(live.entries[0]?.text, "the SILL came in?");
    assert.equal(live.entries[0]?.edited?.original, "the sill came in");
    const ledger = readFileSync(join(dir, "transcript", day), "utf8")
      .trim()
      .split("\n")
      .map((l) => JSON.parse(l) as { text: string; edited?: { original: string } });
    assert.equal(ledger[0]?.text, "the SILL came in?");
    assert.equal(ledger[0]?.edited?.original, "the sill came in");

    // the phone's chat list (messages) and the live line both show the correction
    const state = (await (await lfetch(`${base}/state`)).json()) as {
      suit: { liveLine: { text: string; edited?: { original: string } } | null };
      messages: Array<{ key: string; at: string; text: string; edited?: { at: string; original: string } | null }>;
    };
    assert.equal(state.messages.length, 1);
    assert.equal(state.messages[0]?.key, `${at}|mic`);
    assert.equal(state.messages[0]?.text, "the SILL came in?");
    assert.equal(state.messages[0]?.edited?.original, "the sill came in");
    assert.equal(state.suit.liveLine?.text, "the SILL came in?");
    assert.equal(state.suit.liveLine?.edited?.original, "the sill came in");

    // a second edit keeps the FIRST STT original in both the row and the corpus
    assert.equal((await post("/edit", { at, text: "the SILL came in" })).status, 200);
    const corrections = readFileSync(join(dir, "transcript", "corrections.jsonl"), "utf8")
      .trim()
      .split("\n")
      .map((l) => JSON.parse(l) as { original: string; corrected: string });
    assert.equal(corrections.length, 2);
    assert.equal(corrections[1]?.original, "the sill came in");
    assert.equal(corrections[1]?.corrected, "the SILL came in");
    const after = JSON.parse(readFileSync(join(dir, "transcript", "live.json"), "utf8")) as {
      entries: Array<{ text: string; edited?: { original: string } }>;
    };
    assert.equal(after.entries[0]?.edited?.original, "the sill came in");

    // the agent's own row (agent.json, the suit's spoken reply) is editable the same way
    const agentAt = "2026-12-18T08:00:05.000Z";
    writeFileSync(
      join(dir, "transcript", "agent.json"),
      JSON.stringify({
        at: agentAt,
        entries: [
          {
            at: agentAt,
            sourceId: "skysuit",
            sourceKind: "agent",
            startedAt: agentAt,
            endedAt: agentAt,
            speaker: "Skysuit",
            text: "on it",
            // the ask this reply answers (wire `say {askAt}` / `{askAts}`): the
            // mic row's endedAt — the phone quotes that row above the reply
            askAt: row.endedAt,
            askAts: [row.endedAt],
          },
        ],
      }),
    );
    const agentEdit = await post("/edit", { at: agentAt, sourceId: "skysuit", text: "on it now" });
    assert.equal(agentEdit.status, 200);
    const agentBody = (await agentEdit.json()) as { entry: { text: string; edited?: { original: string } } };
    assert.equal(agentBody.entry.text, "on it now");
    assert.equal(agentBody.entry.edited?.original, "on it");
    const agentOnDisk = JSON.parse(readFileSync(join(dir, "transcript", "agent.json"), "utf8")) as {
      entries: Array<{ text: string; edited?: { original: string } }>;
    };
    assert.equal(agentOnDisk.entries[0]?.text, "on it now");
    // the phone's chat list carries both bubbles, oldest first
    const listed = (await (await lfetch(`${base}/state`)).json()) as {
      messages: Array<{
        key: string;
        sourceKind?: string;
        text: string;
        endedAt?: string | null;
        askAt?: string | null;
        askAts?: string[] | null;
      }>;
    };
    assert.deepEqual(
      listed.messages.map((m) => m.text),
      ["the SILL came in", "on it now"]
    );
    // the reply link rides the phone's chat bubbles: the wearer row's endedAt
    // and the agent row's askAt/askAts
    assert.equal(listed.messages[0]?.endedAt, row.endedAt);
    assert.equal(listed.messages[0]?.askAt, null);
    assert.equal(listed.messages[1]?.askAt, row.endedAt);
    assert.deepEqual(listed.messages[1]?.askAts, [row.endedAt]);

    // validation: unknown row 404, missing at / empty text 400
    assert.equal((await post("/edit", { at: "2026-12-18T09:00:00.000Z", text: "x" })).status, 404);
    assert.equal((await post("/edit", { at, text: "   " })).status, 400);
    assert.equal((await post("/edit", { text: "x" })).status, 400);
  } finally {
    await link.close();
  }
});

test("the phone speaks in the Mac's voice: /speak renders the agent skin's voice (configured pronunciation aliases)", async () => {
  const root = mkdtempSync(join(tmpdir(), "link-speak-"));
  const dir = join(root, "data");
  const ALIASES = [{ written: "Ava", spoken: "Ava" }];
  mkdirSync(join(root, "config"), { recursive: true });
  mkdirSync(join(root, "skins", "skysuit"), { recursive: true });
  mkdirSync(dir, { recursive: true });
  writeFileSync(
    join(root, "config", "skysuit.config.json"),
    JSON.stringify({ identity: { agentSkin: "skysuit", pronunciations: ALIASES } })
  );
  writeFileSync(
    join(root, "skins", "skysuit", "skin.json"),
    JSON.stringify({
      id: "skysuit",
      name: "Skysuit",
      version: "0.0.1",
      palette: {},
      voice: { say: "Samantha", rate: 205, pitch: 50 },
    }),
  );

  // the spoken form + say argv mirror the Mac app (SuitVoice.spokenForm / sayArguments)
  assert.equal(spokenForm("Done, Ava."), "Done, Ava.", "no aliases by default");
  assert.equal(spokenForm("Done, Ava.", ALIASES), "Done, Ava.");
  assert.equal(spokenForm("Ava's webcam is on", ALIASES), "Ava's webcam is on");
  assert.equal(spokenForm("Avax and Avara believe", ALIASES), "Avax and Avara believe");
  assert.deepEqual(sayArguments("hi", { say: "Samantha", rate: 205.4, pitch: 50 }), [
    "-v",
    "Samantha",
    "-r",
    "205",
    "[[pbas 50]] hi",
  ]);
  assert.deepEqual(sayArguments("hi"), ["hi"]);

  const calls: Array<{ text: string; voice: unknown }> = [];
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    root,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
    speak: async (text, voice) => {
      calls.push({ text, voice });
      return Buffer.from("RIFF-wav-bytes");
    },
  });
  try {
    const voice = { say: "Samantha", rate: 205, pitch: 50 };
    assert.deepEqual(readAgentVoice(root, dir), voice);

    const base = `http://127.0.0.1:${link.port}`;
    // the state carries the voice record (the phone's AVSpeech fallback)
    const st = (await (await lfetch(`${base}/state`)).json()) as { voice: unknown };
    assert.deepEqual(st.voice, voice);

    // the Mac renders the line in that voice, with the spoken form
    const res = await lfetch(`${base}/speak?text=${encodeURIComponent("Done, Ava.")}`);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "audio/wav");
    assert.equal(await res.text(), "RIFF-wav-bytes");
    assert.deepEqual(calls, [{ text: "Done, Ava.", voice }]);

    // THE PHONE-SPOKEN LINE LANDS IN THE SUIT'S SPOKEN LOG (the Mac's
    // SpokenLog format: {at, text}) — the reply the phone just played is the
    // suit's voice in the room, so the echo matchers can tell it heard back
    // through the phone mic from the wearer's words.
    const spokenLog = readFileSync(join(dir, "transcript", "spoken.jsonl"), "utf8")
      .trim()
      .split("\n")
      .map((l) => JSON.parse(l) as { at: string; text: string });
    assert.equal(spokenLog.length, 1);
    assert.equal(spokenLog[0]!.text, "Done, Ava.");
    assert.ok(spokenLog[0]!.at);
    // a refused render (no text) writes no spoken line
    assert.equal(
      readFileSync(join(dir, "transcript", "spoken.jsonl"), "utf8").trim().split("\n").length,
      1,
    );

    // validation: no text → 400; over the cap → 413
    assert.equal((await lfetch(`${base}/speak?text=%20`)).status, 400);
    assert.equal((await lfetch(`${base}/speak?text=${"x".repeat(2001)}`)).status, 413);

    // the agent off (<data>/agent-pick.json enabled false) → the active skin's voice
    writeFileSync(join(dir, "agent-pick.json"), JSON.stringify({ enabled: false }));
    assert.equal(readAgentVoice(root, dir), null); // no pick/config here → no active skin
  } finally {
    await link.close();
  }
});

test("the phone's KARAOKE: /align serves the Mac voice's WAV with its per-word offsets (configured pronunciation aliases)", async () => {
  const root = mkdtempSync(join(tmpdir(), "link-align-"));
  const dir = join(root, "data");
  mkdirSync(join(root, "config"), { recursive: true });
  mkdirSync(join(root, "skins", "skysuit"), { recursive: true });
  mkdirSync(dir, { recursive: true });
  writeFileSync(
    join(root, "config", "skysuit.config.json"),
    JSON.stringify({ identity: { agentSkin: "skysuit", pronunciations: [{ written: "Ava", spoken: "Ava" }] } })
  );
  writeFileSync(
    join(root, "skins", "skysuit", "skin.json"),
    JSON.stringify({
      id: "skysuit",
      name: "Skysuit",
      version: "0.0.1",
      palette: {},
      voice: { say: "Samantha", rate: 205, pitch: 50 },
    })
  );

  // the /align body mirrors the Mac app's AlignedSpeech.alignBody: the say
  // engine with the skin's say/rate/pitch; the bridge engine with its voice id;
  // chatterbox has no aligned render (the phone falls back to /speak, no karaoke)
  assert.deepEqual(alignBody("Done, Ava.", { engine: "say", say: "Samantha", rate: 205, pitch: 50 }), {
    text: "Done, Ava.",
    engine: "say",
    audio: "base64",
    asr: "off",
    say: "Samantha",
    rate: 205,
    pitch: 50,
  });
  assert.deepEqual(alignBody("hi", { engine: "say" }), {
    text: "hi",
    engine: "say",
    audio: "base64",
    asr: "off",
  });
  assert.deepEqual(alignBody("hi", { engine: "bridge", voice: "en_US-amy-medium" }), {
    text: "hi",
    voice: "en_US-amy-medium",
    audio: "base64",
    asr: "off",
  });
  assert.equal(alignBody("hi", { engine: "chatterbox" }), null);

  // the measured bridge shape: words are the SPOKEN tokens' offsets (ms)
  const words = [
    { startMs: 70, endMs: 301 },
    { startMs: 361, endMs: 501 },
    { startMs: 611, endMs: 972 },
    { startMs: 1102, endMs: 1423 },
    { startMs: 1423, endMs: 1744 },
    { startMs: 1784, endMs: 2125 },
    { startMs: 2125, endMs: 2466 },
  ];
  const calls: Array<{ text: string; voice: unknown }> = [];
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    root,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
    align: async (text, voice) => {
      calls.push({ text, voice });
      return { wav: Buffer.from("RIFF-karaoke-wav"), words, durationMs: 2523 };
    },
  });
  try {
    const base = `http://127.0.0.1:${link.port}`;
    const res = await lfetch(`${base}/align?text=${encodeURIComponent("Done, Ava — the phone lights each word.")}`);
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "application/json; charset=utf-8");
    const body = (await res.json()) as {
      audioB64: string;
      durationMs: number;
      words: Array<{ startMs: number; endMs: number }>;
    };
    assert.equal(Buffer.from(body.audioB64, "base64").toString(), "RIFF-karaoke-wav");
    assert.equal(body.durationMs, 2523);
    assert.deepEqual(body.words, words);
    // the Mac renders the SPOKEN form (Ava → Ava) in the agent skin's voice
    assert.deepEqual(calls, [
      { text: "Done, Ava — the phone lights each word.", voice: { say: "Samantha", rate: 205, pitch: 50 } },
    ]);

    // validation: no text → 400; over the cap → 413
    assert.equal((await lfetch(`${base}/align?text=%20`)).status, 400);
    assert.equal((await lfetch(`${base}/align?text=${"x".repeat(2001)}`)).status, 413);
  } finally {
    await link.close();
  }

  // a bridge that cannot render → 503 (the phone falls back to /speak)
  const broken = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    root,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
    align: async () => {
      throw new Error("voice bridge refused 503");
    },
  });
  try {
    const res = await lfetch(`http://127.0.0.1:${broken.port}/align?text=hi`);
    assert.equal(res.status, 503);
  } finally {
    await broken.close();
  }
});

// ── THE DOOR'S PASSWORD ─────────────────────────────────────────────────────
// every route answers 401 without the token; the token lives in
// <data>/link-token (0600).

test("the link token: minted once 0600, stable, rotatable; header parsing is strict", async () => {
  const { statSync } = await import("node:fs");
  const dir = mkdtempSync(join(tmpdir(), "link-token-"));
  assert.equal(readLinkToken(dir), null);
  const first = ensureLinkToken(dir);
  assert.match(first, /^[A-Za-z0-9_-]{32}$/); // 24 random bytes, base64url
  assert.equal(readLinkToken(dir), first);
  assert.equal(readFileSync(linkTokenPath(dir), "utf8").trim(), first);
  assert.equal(statSync(linkTokenPath(dir)).mode & 0o777, 0o600);
  assert.equal(ensureLinkToken(dir), first); // the stored one wins — no re-mint

  const rotated = rotateLinkToken(dir);
  assert.notEqual(rotated, first);
  assert.equal(readLinkToken(dir), rotated);

  assert.equal(tokenFromHeaders({ authorization: `Bearer ${first}` }), first);
  assert.equal(tokenFromHeaders({ authorization: `bearer ${first}` }), first);
  assert.equal(tokenFromHeaders({ "x-skysuit-token": first }), first);
  assert.equal(tokenFromHeaders({ authorization: "Basic abc" }), null);
  assert.equal(tokenFromHeaders({}), null);
  assert.equal(checkLinkToken(first, first), true);
  assert.equal(checkLinkToken(first + "x", first), false);
  assert.equal(checkLinkToken("", first), false);
  assert.equal(checkLinkToken(null, first), false);
});

test("every link route answers 401 without the token — Bearer or X-Skysuit-Token passes", async () => {
  const dir = mkdtempSync(join(tmpdir(), "link-auth-"));
  const link = await createLinkServer({
    token: TOKEN,
    dataDir: dir,
    socketPath: join(dir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host: HOST, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const base = `http://127.0.0.1:${link.port}`;
    // no token → 401 + WWW-Authenticate, on a read and on a control POST alike
    for (const [method, path] of [
      ["GET", "/state"],
      ["GET", "/devices"],
      ["GET", "/skin"],
      ["GET", "/speak?text=hi"],
      ["GET", "/widget"],
      ["POST", "/say"],
      ["POST", "/mic"],
      ["POST", "/skin"],
      ["POST", "/edit"],
      ["GET", "/"],
    ] as const) {
      const res = await fetch(`${base}${path}`, { method });
      assert.equal(res.status, 401, `${method} ${path} without a token`);
      assert.match(res.headers.get("www-authenticate") ?? "", /^Bearer /);
      const body = (await res.json()) as { ok: boolean; error: string };
      assert.equal(body.ok, false);
      assert.match(body.error, /password-protected/);
    }
    // a wrong token is refused too (and never reaches the control routes)
    const wrong = await fetch(`${base}/mic`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer not-the-token" },
      body: JSON.stringify({ mic: "mac", on: false }),
    });
    assert.equal(wrong.status, 401);
    assert.equal(existsSync(join(dir, "mute.json")), false);

    // the right token: Authorization: Bearer …
    const bearer = await fetch(`${base}/state`, { headers: { authorization: `Bearer ${TOKEN}` } });
    assert.equal(bearer.status, 200);
    assert.equal(typeof ((await bearer.json()) as { suit: { state: string } }).suit.state, "string");

    // …and X-Skysuit-Token
    const header = await fetch(`${base}/state`, { headers: { "x-skysuit-token": TOKEN } });
    assert.equal(header.status, 200);

    // the POST routes work with the token (the mic gate writes mute.json)
    const mic = await fetch(`${base}/mic`, {
      method: "POST",
      headers: { "content-type": "application/json", ...AUTH },
      body: JSON.stringify({ mic: "mac", on: false }),
    });
    assert.equal(mic.status, 200);
    assert.equal(existsSync(join(dir, "mute.json")), true);
  } finally {
    await link.close();
  }

  // a door with no token refuses to be created — an open link is the bug
  await assert.rejects(
    () => createLinkServer({ token: "", dataDir: dir, socketPath: join(dir, "nope.sock"), port: 0, bind: "127.0.0.1" }),
    /password-protected/
  );
});

test("the link refuses a plain-HTTP LAN bind unless asked (default loopback; --bind tailscale is the encrypted path)", () => {
  const cli = fileURLToPath(new URL("./cli.ts", import.meta.url));
  const root = mkdtempSync(join(tmpdir(), "skysuit-link-bind-"));
  const run = (args: string[]) =>
    spawnSync(process.execPath, ["--import", "tsx", cli, "serve", "--root", root, "--data", root, ...args], {
      encoding: "utf8",
      timeout: 20_000,
      cwd: resolve(fileURLToPath(new URL("../../../..", import.meta.url))),
    });
  // an open bind over plain HTTP is refused before the server starts (rc 2)
  const publicBind = run(["--bind", "0.0.0.0"]);
  assert.equal(publicBind.status, 2, publicBind.stderr);
  assert.match(publicBind.stderr, /refusing to listen on 0\.0\.0\.0 over plain HTTP/);
  assert.match(publicBind.stderr, /--bind tailscale/);
  // the source's default is loopback, never 0.0.0.0 (read the CLI's own default)
  const cliText = readFileSync(cli, "utf8");
  assert.match(cliText, /flags\.bind === "string" \? flags\.bind : "127\.0\.0\.1"/);
});
