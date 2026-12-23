import test from "node:test";
import assert from "node:assert/strict";
import type { Annotation, AxNode } from "@skysuit/contracts";
import {
  MOMENTARY_TTL_MS,
  expiresAt,
  findAnchorRect,
  followAnchor,
  isExpired,
  lifetimeOf,
  pruneExpired,
  resolveAnnotations,
} from "./index.js";

const at = "2026-12-15T11:55:00Z";
const atMs = Date.parse(at);

const rect = (extra: Partial<Annotation> = {}): Annotation =>
  ({ id: "r", kind: "rect", rect: { x: 0, y: 0, width: 20, height: 20 }, interaction: "pass-through", createdAt: at, ...extra }) as Annotation;

test("lifetime defaults to persistent; momentary expires after ttlMs (default 4000)", () => {
  const persistent = rect();
  assert.equal(lifetimeOf(persistent), "persistent");
  assert.equal(expiresAt(persistent), null);
  assert.equal(isExpired(persistent, atMs + 10_000_000), false);

  const momentary = rect({ lifetime: "momentary" });
  assert.equal(expiresAt(momentary), atMs + MOMENTARY_TTL_MS);
  assert.equal(isExpired(momentary, atMs + MOMENTARY_TTL_MS - 1), false);
  assert.equal(isExpired(momentary, atMs + MOMENTARY_TTL_MS), true);

  const short = rect({ lifetime: "momentary", ttlMs: 250 });
  assert.equal(isExpired(short, atMs + 249), false);
  assert.equal(isExpired(short, atMs + 250), true);
  assert.equal(isExpired(short, new Date(atMs + 250).toISOString()), true);
});

test("pruneExpired keeps persistent and tracking annotations, drops faded momentary ones", () => {
  const kept = [rect({ id: "p" }), rect({ id: "t", lifetime: "tracking", anchor: { kind: "rect", rect: { x: 0, y: 0, width: 5, height: 5 } } })];
  const gone = rect({ id: "m", lifetime: "momentary" });
  const now = atMs + MOMENTARY_TTL_MS + 1;
  assert.deepEqual(pruneExpired([...kept, gone], now).map((a) => a.id), ["p", "t"]);
  assert.equal(pruneExpired([...kept, gone], atMs).length, 3);
});

test("followAnchor moves a tracking annotation onto the anchor's new rect", () => {
  const anchor = { kind: "rect" as const, rect: { x: 100, y: 100, width: 40, height: 20 } };
  const moved = { x: 200, y: 300, width: 40, height: 20 };
  const r = followAnchor(rect({ lifetime: "tracking", anchor, rect: { x: 100, y: 100, width: 40, height: 20 } }), moved);
  assert.deepEqual((r as Extract<Annotation, { kind: "rect" }>).rect, moved);

  const circle: Annotation = { id: "c", kind: "circle", centre: { x: 120, y: 110 }, radius: 8, interaction: "callback", createdAt: at, lifetime: "tracking", anchor };
  const c2 = followAnchor(circle, moved);
  assert.deepEqual((c2 as Extract<Annotation, { kind: "circle" }>).centre, { x: 220, y: 310 });

  const path: Annotation = { id: "p", kind: "path", points: [{ x: 100, y: 100 }, { x: 140, y: 120 }], interaction: "pass-through", createdAt: at, lifetime: "tracking", anchor };
  const p2 = followAnchor(path, moved);
  assert.deepEqual((p2 as Extract<Annotation, { kind: "path" }>).points, [{ x: 200, y: 300 }, { x: 240, y: 320 }]);

  const arrow: Annotation = { id: "a", kind: "arrow", from: { x: 100, y: 100 }, to: { x: 140, y: 120 }, interaction: "ui", createdAt: at, lifetime: "tracking", anchor };
  const a2 = followAnchor(arrow, moved);
  assert.deepEqual((a2 as Extract<Annotation, { kind: "arrow" }>).from, { x: 200, y: 300 });
  assert.deepEqual((a2 as Extract<Annotation, { kind: "arrow" }>).to, { x: 240, y: 320 });

  // a non-tracking annotation is never moved; a tracking one with no recorded anchor stays put
  assert.deepEqual(followAnchor(rect({ id: "x", anchor }), moved), rect({ id: "x", anchor }));
  assert.deepEqual(followAnchor(rect({ id: "y", lifetime: "tracking" }), moved), rect({ id: "y", lifetime: "tracking" }));
});

test("findAnchorRect walks the accessibility tree for role + title", () => {
  const tree: AxNode = {
    role: "AXApplication",
    title: "Skysuit",
    frame: { x: 0, y: 0, width: 1440, height: 900 },
    children: [
      { role: "AXWindow", title: "Main", frame: { x: 10, y: 10, width: 800, height: 600 } },
      {
        role: "AXGroup",
        title: "Toolbar",
        frame: { x: 20, y: 20, width: 400, height: 60 },
        children: [{ role: "AXButton", title: "Send", frame: { x: 300, y: 30, width: 80, height: 30 } }],
      },
    ],
  };
  assert.deepEqual(findAnchorRect(tree, { kind: "ax", role: "AXButton", title: "Send" }), { x: 300, y: 30, width: 80, height: 30 });
  assert.deepEqual(findAnchorRect(tree, { kind: "ax", title: "Toolbar" }), { x: 20, y: 20, width: 400, height: 60 });
  assert.equal(findAnchorRect(tree, { kind: "ax", role: "AXSlider", title: "nope" }), null);
  assert.deepEqual(findAnchorRect(tree, { kind: "rect", rect: { x: 1, y: 2, width: 3, height: 4 } }), { x: 1, y: 2, width: 3, height: 4 });
  assert.deepEqual(findAnchorRect(tree, { kind: "point", point: { x: 7, y: 9 } }), { x: 7, y: 9, width: 0, height: 0 });
});

test("resolveAnnotations drops faded momentary annotations and follows tracking anchors", () => {
  const anchor = { kind: "rect" as const, rect: { x: 0, y: 0, width: 10, height: 10 } };
  const list: Annotation[] = [
    rect({ id: "p" }),
    rect({ id: "m", lifetime: "momentary", ttlMs: 100 }),
    rect({ id: "t", lifetime: "tracking", anchor, rect: { x: 0, y: 0, width: 10, height: 10 } }),
  ];
  const resolved = resolveAnnotations(list, {
    now: atMs + 500,
    anchors: { t: { x: 50, y: 60, width: 10, height: 10 } },
  });
  assert.deepEqual(resolved.map((a) => a.id), ["p", "t"]);
  assert.deepEqual((resolved[1] as Extract<Annotation, { kind: "rect" }>).rect, { x: 50, y: 60, width: 10, height: 10 });

  const viaFn = resolveAnnotations(list, { now: atMs, anchors: (a) => (a.id === "t" ? { x: 5, y: 5, width: 10, height: 10 } : undefined) });
  assert.equal(viaFn.length, 3);
  assert.deepEqual((viaFn[2] as Extract<Annotation, { kind: "rect" }>).rect, { x: 5, y: 5, width: 10, height: 10 });
});
