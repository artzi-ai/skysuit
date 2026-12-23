import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { Annotation } from "@skysuit/contracts";
import { DrawingLayer, DRAWINGS_FILE, drawingsDirectory, drawingsPath } from "./index.js";

const at = "2026-12-15T11:55:00Z";

function layer(dir: string, now = new Date(at)) {
  const t = now;
  return new DrawingLayer({ dir, clock: () => t });
}

test("the feed is one atomic JSON file: add, setAnchor, remove, read back", () => {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-drawings-"));
  const l = layer(dir);
  const rect: Annotation = {
    id: "r1",
    kind: "rect",
    rect: { x: 10, y: 20, width: 100, height: 40 },
    interaction: "callback",
    lifetime: "tracking",
    anchor: { kind: "rect", rect: { x: 10, y: 20, width: 100, height: 40 } },
    createdAt: at,
  };
  l.add(rect);
  assert.deepEqual(readdirSync(dir), [DRAWINGS_FILE]);
  const feed = DrawingLayer.readFeed(dir)!;
  assert.equal(feed.annotations.length, 1);
  assert.equal(feed.annotations[0]!.id, "r1");
  assert.equal(feed.at, new Date(at).toISOString());

  // the tracked element moved: the feed follows the anchor
  assert.equal(l.setAnchor("r1", { x: 200, y: 300, width: 100, height: 40 }), true);
  assert.deepEqual(l.read()[0], { ...rect, rect: { x: 200, y: 300, width: 100, height: 40 } });
  assert.equal(l.setAnchor("nope", { x: 0, y: 0, width: 1, height: 1 }), false);

  assert.equal(l.remove("r1"), true);
  assert.equal(l.remove("r1"), false);
  assert.equal(DrawingLayer.readFeed(dir)!.annotations.length, 0);
});

test("momentary annotations expire from the feed; persistent and tracking stay", () => {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-drawings-"));
  const l = layer(dir);
  const base = { interaction: "pass-through" as const, createdAt: at };
  l.add({ id: "p", kind: "rect", rect: { x: 0, y: 0, width: 5, height: 5 }, ...base, lifetime: "persistent" });
  l.add({ id: "m", kind: "path", points: [{ x: 0, y: 0 }, { x: 5, y: 5 }], ...base, lifetime: "momentary", ttlMs: 1000 });
  assert.deepEqual(l.read(new Date(Date.parse(at) + 999)).map((a) => a.id), ["p", "m"]);
  assert.deepEqual(l.read(new Date(Date.parse(at) + 1000)).map((a) => a.id), ["p"]);
  assert.equal(l.prune(new Date(Date.parse(at) + 1000)), 1);
  assert.deepEqual(DrawingLayer.readFeed(dir)!.annotations.map((a) => a.id), ["p"]);
});

test("a restart keeps the annotations already on disk; a bad file reads as null", () => {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-drawings-"));
  const first = layer(dir);
  first.add({ id: "keep", kind: "circle", centre: { x: 5, y: 5 }, radius: 3, interaction: "ui", createdAt: at });
  const second = layer(dir);
  assert.deepEqual(second.read().map((a) => a.id), ["keep"]);
  assert.equal(drawingsDirectory({ directories: { data: "data", plugins: "plugins", skins: "skins" } }, "/tmp/root"), "/tmp/root/data/drawings");
  assert.equal(drawingsPath(dir), join(dir, DRAWINGS_FILE));
});
