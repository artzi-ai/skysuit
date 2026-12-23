import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DeviceRegistry } from "./devices.js";
import { createLinkServer } from "./server.js";
import { listSkins, readActiveSkinId, setActiveSkin } from "./skins.js";

const TOKEN = "test-link-token";
const AUTH = { authorization: `Bearer ${TOKEN}` };
function lfetch(input: string | URL, init: RequestInit = {}): Promise<Response> {
  const headers = { ...AUTH, ...((init.headers as Record<string, string> | undefined) ?? {}) };
  return fetch(input, { ...init, headers });
}

function rootWithSkins() {
  const root = mkdtempSync(join(tmpdir(), "link-skins-"));
  const dataDir = join(root, "data");
  mkdirSync(join(root, "skins", "alpha"), { recursive: true });
  mkdirSync(join(root, "skins", "beta"), { recursive: true });
  mkdirSync(dataDir, { recursive: true });
  writeFileSync(
    join(root, "skins", "alpha", "skin.json"),
    JSON.stringify({ id: "alpha", name: "Alpha", version: "0.0.1", palette: { ink: "#eee", "ink-dim": "#999", accent: "#f00" } })
  );
  writeFileSync(
    join(root, "skins", "beta", "skin.json"),
    JSON.stringify({ id: "beta", name: "Beta", version: "0.0.1", description: "the second one", palette: { accent: "#00f" } })
  );
  return { root, dataDir };
}

test("the skin deck lists the installed skins and names the active one", () => {
  const { root, dataDir } = rootWithSkins();
  // no pick file, no config -> the config default (not installed here)
  const deck = listSkins(root, dataDir);
  assert.deepEqual(deck.skins.map((s) => s.id), ["alpha", "beta"]);
  assert.equal(deck.skins[0]!.name, "Alpha");
  assert.equal(deck.skins[1]!.description, "the second one");

  // a pick file names the active skin
  writeFileSync(join(dataDir, "skin-pick.json"), JSON.stringify({ skin: "beta" }));
  assert.equal(readActiveSkinId(root, dataDir), "beta");
  assert.equal(listSkins(root, dataDir).active, "beta");
});

test("setActiveSkin writes the Mac's skin-pick.json and refuses an unknown skin", () => {
  const { root, dataDir } = rootWithSkins();
  const deck = setActiveSkin(root, dataDir, "beta", new Date("2026-12-18T08:40:00.000Z"));
  assert.equal(deck.active, "beta");
  assert.equal(deck.at, "2026-12-18T08:40:00.000Z");
  const pick = JSON.parse(readFileSync(join(dataDir, "skin-pick.json"), "utf8")) as { skin: string; at: string };
  assert.equal(pick.skin, "beta");
  assert.equal(pick.at, "2026-12-18T08:40:00.000Z");

  // a mix is written as-is when every layer exists
  assert.equal(setActiveSkin(root, dataDir, "alpha+beta").active, "alpha+beta");

  // an unknown skin throws and leaves the pick untouched
  assert.throws(() => setActiveSkin(root, dataDir, "nope"), /unknown skin nope/);
  assert.throws(() => setActiveSkin(root, dataDir, "  "), /needs an id/);
  assert.equal(readActiveSkinId(root, dataDir), "alpha+beta");
});

test("the link door serves GET /skins and sets a skin through POST /skin", async () => {
  const { root, dataDir } = rootWithSkins();
  const host = {
    id: "mac",
    role: "host" as const,
    platform: "macOS",
    name: "mac",
    model: "Mac",
    os: "macOS",
    online: true,
    lastSeen: "2026-12-18T08:40:00.000Z",
  };
  const link = await createLinkServer({
    token: TOKEN,
    dataDir,
    root,
    socketPath: join(dataDir, "nope.sock"),
    port: 0,
    bind: "127.0.0.1",
    registry: new DeviceRegistry({ host, ttlMs: 30_000 }),
    readWire: async () => null,
  });
  try {
    const base = `http://127.0.0.1:${link.port}`;
    const deck = (await (await lfetch(`${base}/skins`)).json()) as { active: string; skins: Array<{ id: string }> };
    assert.deepEqual(deck.skins.map((s) => s.id), ["alpha", "beta"]);

    const set = await lfetch(`${base}/skin`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ skin: "beta" }),
    });
    assert.equal(set.status, 200);
    const answer = (await set.json()) as { ok: boolean; active: string };
    assert.equal(answer.ok, true);
    assert.equal(answer.active, "beta");
    assert.equal(JSON.parse(readFileSync(join(dataDir, "skin-pick.json"), "utf8")).skin, "beta");

    // the phone's next /state poll sees the new skin
    const state = (await (await lfetch(`${base}/state`)).json()) as { skin?: { id?: string; accent?: string } };
    assert.equal(state.skin?.id, "beta");
    assert.equal(state.skin?.accent, "#00f");

    // validation: an unknown skin → 404, a missing skin → 400
    const unknown = await lfetch(`${base}/skin`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ skin: "nope" }),
    });
    assert.equal(unknown.status, 404);
    assert.match(((await unknown.json()) as { error: string }).error, /unknown skin nope/);
    const missing = await lfetch(`${base}/skin`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({}),
    });
    assert.equal(missing.status, 400);
  } finally {
    await link.close();
  }
});
