import test from "node:test";
import assert from "node:assert/strict";
import type { Annotation } from "@skysuit/contracts";
import { dragRect, hitTest, rectContains, topmostAt } from "./index.js";

const at = "2026-12-15T11:55:00Z";

test("dragRect normalises a backwards drag", () => {
  assert.deepEqual(dragRect({ x: 100, y: 80 }, { x: 40, y: 20 }), { x: 40, y: 20, width: 60, height: 60 });
  assert.equal(rectContains({ x: 0, y: 0, width: 10, height: 10 }, { x: 10, y: 5 }), true);
});

test("each annotation kind is hit in its own shape", () => {
  const rect: Annotation = { id: "r", kind: "rect", rect: { x: 0, y: 0, width: 20, height: 20 }, interaction: "pass-through", createdAt: at };
  const circle: Annotation = { id: "c", kind: "circle", centre: { x: 50, y: 50 }, radius: 10, interaction: "callback", createdAt: at };
  const arrow: Annotation = { id: "a", kind: "arrow", from: { x: 0, y: 100 }, to: { x: 50, y: 100 }, interaction: "ui", createdAt: at };
  const path: Annotation = { id: "p", kind: "path", points: [{ x: 0, y: 0 }, { x: 10, y: 10 }, { x: 20, y: 0 }], interaction: "pass-through", createdAt: at };
  const image: Annotation = { id: "i", kind: "image", src: "/tmp/draft.png", rect: { x: 200, y: 200, width: 40, height: 20 }, interaction: "pass-through", createdAt: at };
  assert.equal(hitTest(rect, { x: 10, y: 10 }), true);
  assert.equal(hitTest(rect, { x: 40, y: 40 }), false);
  assert.equal(hitTest(image, { x: 220, y: 210 }), true);
  assert.equal(hitTest(image, { x: 260, y: 210 }), false);
  assert.equal(hitTest(circle, { x: 59, y: 50 }), true);
  assert.equal(hitTest(circle, { x: 70, y: 50 }), false);
  assert.equal(hitTest(arrow, { x: 25, y: 105 }), true);
  assert.equal(hitTest(arrow, { x: 25, y: 130 }), false);
  assert.equal(hitTest(path, { x: 5, y: 5 }), true);
  assert.equal(hitTest(path, { x: 10, y: 40 }), false);
});

test("topmostAt returns the last-drawn annotation that hits (interaction travels with it)", () => {
  const lower: Annotation = { id: "lo", kind: "rect", rect: { x: 0, y: 0, width: 100, height: 100 }, interaction: "pass-through", createdAt: at };
  const upper: Annotation = { id: "hi", kind: "rect", rect: { x: 20, y: 20, width: 30, height: 30 }, interaction: "callback", createdAt: at };
  assert.equal(topmostAt([lower, upper], { x: 30, y: 30 })?.id, "hi");
  assert.equal(topmostAt([lower, upper], { x: 90, y: 90 })?.id, "lo");
  assert.equal(topmostAt([lower, upper], { x: 200, y: 200 }), null);
});
