import test from "node:test";
import assert from "node:assert/strict";
import type { AgentToolContext, Rect, WindowListing, WindowPlacement } from "@skysuit/contracts";
import { createBuiltinTools } from "./tools.js";
import { slotRect, tileRects, windowOverlaps, selectWindow, appWindows, WINDOW_SLOTS } from "./windows.js";

const VISIBLE: Rect = { x: 0, y: 25, width: 2000, height: 1000 };

const LISTING: WindowListing = {
  visible: VISIBLE,
  frontmost: "Safari",
  windows: [
    { id: "1", app: "Safari", title: "Story B", frame: { x: 1100, y: 40, width: 800, height: 800 } },
    { id: "2", app: "Safari", title: "Story A", frame: { x: 100, y: 40, width: 800, height: 800 }, front: true },
    { id: "3", app: "Safari", title: "OSINT A", frame: { x: 100, y: 860, width: 600, height: 120 } },
    { id: "4", app: "Notes", title: "Notes — One", frame: { x: 600, y: 300, width: 500, height: 400 } },
  ],
};

function makeCtx() {
  const lines: Array<Record<string, unknown>> = [];
  const ctx = { record: (entry: Record<string, unknown>) => lines.push(entry) } as unknown as AgentToolContext;
  return { ctx, lines };
}

function fakeImpls(options: { clampTo?: (rect: Rect) => Rect } = {}) {
  const placed: Array<{ id: string; rect: Rect }> = [];
  const impls = {
    windows: async () => LISTING,
    placeWindow: async (id: string, rect: Rect): Promise<WindowPlacement> => {
      placed.push({ id, rect });
      const w = LISTING.windows.find((x) => x.id === id);
      const actual = options.clampTo ? options.clampTo(rect) : rect;
      const matched =
        Math.abs(actual.x - rect.x) <= 2 &&
        Math.abs(actual.y - rect.y) <= 2 &&
        Math.abs(actual.width - rect.width) <= 2 &&
        Math.abs(actual.height - rect.height) <= 2;
      return { id, app: w?.app ?? "?", title: w?.title ?? "", requested: rect, actual, matched };
    },
  };
  return { impls, placed };
}

test("window slots divide the visible frame exactly: halves, quadrants and fill", () => {
  const left = slotRect("left-half", VISIBLE);
  const right = slotRect("right-half", VISIBLE);
  assert.deepEqual(left, { x: 0, y: 25, width: 1000, height: 1000 });
  assert.deepEqual(right, { x: 1000, y: 25, width: 1000, height: 1000 });
  assert.equal(left.width + right.width, VISIBLE.width);

  const top = slotRect("top-half", VISIBLE);
  const bottom = slotRect("bottom-half", VISIBLE);
  assert.deepEqual(top, { x: 0, y: 25, width: 2000, height: 500 });
  assert.deepEqual(bottom, { x: 0, y: 525, width: 2000, height: 500 });

  assert.deepEqual(slotRect("top-left", VISIBLE), { x: 0, y: 25, width: 1000, height: 500 });
  assert.deepEqual(slotRect("bottom-right", VISIBLE), { x: 1000, y: 525, width: 1000, height: 500 });
  assert.deepEqual(slotRect("fill", VISIBLE), VISIBLE);

  // every slot stays inside the visible frame (an odd width still sums to the whole)
  const odd: Rect = { x: 5, y: 7, width: 1001, height: 777 };
  for (const slot of WINDOW_SLOTS) {
    const r = slotRect(slot, odd);
    assert.ok(r.x >= odd.x && r.y >= odd.y, `${slot} starts inside`);
    assert.ok(r.x + r.width <= odd.x + odd.width && r.y + r.height <= odd.y + odd.height, `${slot} ends inside`);
  }
  assert.equal(slotRect("left-half", odd).width + slotRect("right-half", odd).width, 1001);
});

test("tileRects: columns, rows, grid and main-left/main-right cover the visible frame without overlap", () => {
  const cols = tileRects("columns", 4, VISIBLE);
  assert.equal(cols.length, 4);
  assert.deepEqual(cols.map((c) => c.width), [500, 500, 500, 500]);
  assert.deepEqual(cols.map((c) => c.x), [0, 500, 1000, 1500]);

  const rows = tileRects("rows", 2, VISIBLE);
  assert.deepEqual(rows.map((r) => r.y), [25, 525]);
  assert.deepEqual(rows.map((r) => r.height), [500, 500]);

  const grid = tileRects("grid", 8, VISIBLE, { columns: 4 });
  assert.equal(grid.length, 8);
  assert.deepEqual(grid[0], { x: 0, y: 25, width: 500, height: 500 });
  assert.deepEqual(grid[3], { x: 1500, y: 25, width: 500, height: 500 });
  assert.deepEqual(grid[4], { x: 0, y: 525, width: 500, height: 500 });
  assert.deepEqual(grid[7], { x: 1500, y: 525, width: 500, height: 500 });
  // the default columns = ceil(sqrt(n)) → 3×3 for 5 windows (last row 2 cells, not stretched)
  const auto = tileRects("grid", 5, VISIBLE);
  assert.equal(auto.length, 5);
  assert.deepEqual(new Set(auto.map((r) => r.x)), new Set([0, 667, 1333]));
  assert.equal(auto[3]!.width, 667);
  assert.equal(auto[4]!.width, 666);

  const main = tileRects("main-left", 3, VISIBLE);
  assert.deepEqual(main[0], { x: 0, y: 25, width: 1000, height: 1000 });
  assert.deepEqual(main[1], { x: 1000, y: 25, width: 1000, height: 500 });
  assert.deepEqual(main[2], { x: 1000, y: 525, width: 1000, height: 500 });
  const mainRight = tileRects("main-right", 2, VISIBLE);
  assert.deepEqual(mainRight[0], { x: 1000, y: 25, width: 1000, height: 1000 });
  assert.deepEqual(mainRight[1], { x: 0, y: 25, width: 1000, height: 1000 });

  // a gap leaves room between tiles and keeps every tile inside the visible frame
  const gapped = tileRects("columns", 4, VISIBLE, { gap: 10 });
  assert.deepEqual(gapped.map((c) => c.width), [493, 492, 493, 492]);
  assert.equal(gapped[1]!.x, 503);
  for (let i = 1; i < gapped.length; i += 1) {
    assert.ok(gapped[i]!.x >= gapped[i - 1]!.x + gapped[i - 1]!.width + 10 - 1, "gap honoured");
  }
});

test("windowOverlaps reports only positive-area intersections; selectWindow / appWindows pick the right targets", () => {
  const overlap = windowOverlaps([
    { id: "a", frame: { x: 0, y: 0, width: 100, height: 100 } },
    { id: "b", frame: { x: 90, y: 50, width: 100, height: 100 } },
    { id: "c", frame: { x: 200, y: 0, width: 100, height: 100 } },
  ]);
  assert.deepEqual(overlap, [{ a: "a", b: "b", area: 500 }]);

  assert.equal(selectWindow(LISTING.windows, { id: "3" })?.title, "OSINT A");
  assert.equal(selectWindow(LISTING.windows, { app: "safari" })?.id, "1"); // frontmost first in the list
  assert.equal(selectWindow(LISTING.windows, { app: "Safari", title: "osint" })?.id, "3");
  assert.equal(selectWindow(LISTING.windows, { app: "notes" })?.id, "4");
  assert.equal(selectWindow(LISTING.windows, { app: "Finder" }), undefined);
  assert.equal(selectWindow(LISTING.windows, {}), undefined);

  // appWindows sorts by current position: top-to-bottom, then left-to-right
  assert.deepEqual(appWindows(LISTING.windows, "Safari").map((w) => w.id), ["2", "1", "3"]);
});

test("window.list filters by app and window.place places one window by slot or rect (no drag)", async () => {
  const { impls } = fakeImpls();
  const tools = createBuiltinTools(impls);
  const list = tools.find((t) => t.name === "window.list")!;
  assert.equal(list.family, "see");
  const { ctx } = makeCtx();
  const all = (await list.run({}, ctx)) as { count: number; visible: Rect; windows: unknown[] };
  assert.equal(all.count, 4);
  assert.deepEqual(all.visible, VISIBLE);
  const safari = (await list.run({ app: "saf" }, ctx)) as { count: number };
  assert.equal(safari.count, 3);

  const place = tools.find((t) => t.name === "window.place")!;
  assert.equal(place.family, "act");
  assert.equal(place.risky, true);

  const { impls: impls2, placed } = fakeImpls();
  const place2 = createBuiltinTools(impls2).find((t) => t.name === "window.place")!;
  const out = (await place2.run({ app: "Safari", title: "OSINT", slot: "bottom-right" }, makeCtx().ctx)) as WindowPlacement & {
    overlaps: Array<{ a: string; b: string }>;
  };
  assert.deepEqual(placed, [{ id: "3", rect: { x: 1000, y: 525, width: 1000, height: 500 } }]);
  assert.equal(out.matched, true);
  assert.equal(out.id, "3");
  assert.ok(out.overlaps.length >= 1, "the placed window is checked against the other windows' frames");

  const byId = fakeImpls();
  const place3 = createBuiltinTools(byId.impls).find((t) => t.name === "window.place")!;
  await place3.run({ id: "4", rect: { x: 10, y: 30, width: 400, height: 300 } }, makeCtx().ctx);
  assert.deepEqual(byId.placed, [{ id: "4", rect: { x: 10, y: 30, width: 400, height: 300 } }]);

  await assert.rejects(() => place3.run({ app: "Finder", slot: "left-half" }, makeCtx().ctx), /no on-screen window matches/);
  await assert.rejects(() => place3.run({ id: "4" }, makeCtx().ctx), /needs a slot .* or a rect/);
  await assert.rejects(
    () => place3.run({ id: "4", slot: "middle" }, makeCtx().ctx),
    /unknown slot 'middle'/,
  );
});

test("window.place reports a clamped frame (matched:false + note)", async () => {
  // an app with a 574-px minimum width: requesting a 560 px cell yields 574 px
  const { impls } = fakeImpls({
    clampTo: (rect) => ({ ...rect, width: Math.max(574, rect.width) }),
  });
  const place = createBuiltinTools(impls).find((t) => t.name === "window.place")!;
  const out = (await place.run({ id: "1", rect: { x: 0, y: 25, width: 560, height: 1000 } }, makeCtx().ctx)) as WindowPlacement & {
    note?: string;
  };
  assert.equal(out.matched, false);
  assert.equal(out.actual.width, 574);
  assert.match(String(out.note), /clamped/);
});

test("window.tile places every window of an app in a layout, in reading order, and reports overlaps", async () => {
  const { impls, placed } = fakeImpls();
  const tile = createBuiltinTools(impls).find((t) => t.name === "window.tile")!;
  assert.equal(tile.family, "act");
  assert.equal(tile.risky, true);

  const out = (await tile.run({ layout: "grid", app: "Safari", columns: 2 }, makeCtx().ctx)) as {
    count: number;
    placements: WindowPlacement[];
    overlaps: unknown[];
  };
  // Safari windows sorted by current frame: id 2 (100,40), id 1 (1100,40), id 3 (100,860)
  assert.deepEqual(placed.map((p) => p.id), ["2", "1", "3"]);
  assert.equal(out.count, 3);
  assert.deepEqual(placed[0]!.rect, { x: 0, y: 25, width: 1000, height: 500 });
  assert.deepEqual(placed[1]!.rect, { x: 1000, y: 25, width: 1000, height: 500 });
  assert.deepEqual(placed[2]!.rect, { x: 0, y: 525, width: 1000, height: 500 });
  assert.deepEqual(out.overlaps, []);

  // explicit target list in a columns layout
  const explicit = fakeImpls();
  const tile2 = createBuiltinTools(explicit.impls).find((t) => t.name === "window.tile")!;
  await tile2.run({ layout: "columns", windows: [{ id: "4" }, { app: "Safari", title: "OSINT" }] }, makeCtx().ctx);
  assert.deepEqual(explicit.placed.map((p) => p.id), ["4", "3"]);
  assert.deepEqual(explicit.placed[0]!.rect, { x: 0, y: 25, width: 1000, height: 1000 });
  assert.deepEqual(explicit.placed[1]!.rect, { x: 1000, y: 25, width: 1000, height: 1000 });

  // a clamping app leaves an overlap the answer names
  const clamped = fakeImpls({ clampTo: (rect) => ({ ...rect, width: rect.width + 100 }) });
  const tile3 = createBuiltinTools(clamped.impls).find((t) => t.name === "window.tile")!;
  const out3 = (await tile3.run({ layout: "columns", app: "Safari" }, makeCtx().ctx)) as { overlaps: Array<{ area: number }> };
  assert.equal(out3.overlaps.length, 2, "a window wider than its column overlaps its neighbour");

  await assert.rejects(() => tile2.run({ layout: "diagonal", app: "Safari" }, makeCtx().ctx), /layout must be one of/);
  await assert.rejects(() => tile2.run({ layout: "columns" }, makeCtx().ctx), /needs `app` or a `windows` target list/);
  await assert.rejects(() => tile2.run({ layout: "columns", app: "Finder" }, makeCtx().ctx), /no on-screen windows of app/);
  await assert.rejects(() => tile2.run({ layout: "columns", windows: [{ id: "999" }] }, makeCtx().ctx), /no on-screen window matches/);
});

test("the window tools refuse with a named error when the host has no window implementation", async () => {
  const tools = createBuiltinTools({});
  for (const name of ["window.list", "window.place", "window.tile"]) {
    const tool = tools.find((t) => t.name === name)!;
    await assert.rejects(() => tool.run({}, makeCtx().ctx), new RegExp(`${name.replace(".", "\\.")} is not wired in this host`));
  }
});
