import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { DriverRegistry } from "./index.js";

const REPO = resolve(dirname(fileURLToPath(import.meta.url)), "../../../..");

/** A fake Swift helper: the same JSON contract, no ScreenCaptureKit / AX needed. */
const FAKE_HELPER = `#!/usr/bin/env node
import { writeFileSync } from "node:fs";
const args = process.argv.slice(2);
const cmd = args[0];
const out = args[args.indexOf("--out") + 1];
const deny = (process.env.FAKE_SCREEN_DENY || "").split(",").filter(Boolean);
if (deny.includes(cmd)) {
  console.log(JSON.stringify({ error: "permission", message: cmd + " denied", remedy: "grant " + cmd + " permission" }));
  process.exit(2);
}
if (cmd === "displays") {
  console.log(JSON.stringify([{ id: "7", frame: { x: 0, y: 0, width: 1440, height: 900 }, scale: 2, primary: true }]));
} else if (cmd === "permissions") {
  console.log(JSON.stringify({ screenRecording: true, accessibility: true }));
} else if (cmd === "screenshot") {
  writeFileSync(out, Buffer.from("PNGDATA"));
  console.log(JSON.stringify({ displayId: args[1] ?? "7", width: 2880, height: 1800, scale: 2, takenAt: "2026-12-15T12:00:00.000Z", out }));
} else if (cmd === "ax-tree") {
  console.log(JSON.stringify({
    app: { name: "Finder", pid: 42 },
    tree: { role: "AXApplication", title: args.slice(1).join(" "), children: [{ role: "AXButton", title: "Send", frame: { x: 1, y: 2, width: 3, height: 4 } }] },
    count: 2,
    truncated: false,
  }));
} else if (cmd === "windows") {
  console.log(JSON.stringify({
    visible: { x: 0, y: 25, width: 1440, height: 875 },
    frontmost: "Safari",
    windows: [{ id: "7", app: "Safari", title: "Story", frame: { x: 0, y: 25, width: 700, height: 875 }, front: true }],
  }));
} else if (cmd === "place") {
  const flag = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  const nums = ["--x", "--y", "--w", "--h"].map(flag).map((v) => (v === undefined || v === "" ? NaN : Number(v)));
  if (!flag("--id") || nums.some((n) => !Number.isFinite(n))) {
    console.log(JSON.stringify({ error: "usage", message: "place needs --id <window id> --x <n> --y <n> --w <n> --h <n>" }));
    process.exit(2);
  }
  const rect = { x: nums[0], y: nums[1], width: nums[2], height: nums[3] };
  console.log(JSON.stringify({ id: flag("--id"), app: "Safari", title: "Story", requested: rect, actual: rect, matched: true }));
} else if (cmd === "click" || cmd === "move") {
  console.log(JSON.stringify({ [cmd]: true, args }));
} else if (cmd === "drag") {
  const flag = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
  const nums = ["--x1", "--y1", "--x2", "--y2"].map(flag).map((v) => (v === undefined || v === "" ? NaN : Number(v)));
  const optNums = [flag("--steps"), flag("--duration")].filter((v) => v !== undefined).map(Number);
  if (nums.some((n) => !Number.isFinite(n)) || optNums.some((n) => !Number.isFinite(n))) {
    console.log(JSON.stringify({ error: "usage", message: "drag needs --x1 <n> --y1 <n> --x2 <n> --y2 <n>" }));
    process.exit(2);
  }
  console.log(JSON.stringify({ dragged: true, args }));
} else if (cmd === "key") {
  console.log(JSON.stringify({ pressed: args[1] }));
} else if (cmd === "type") {
  console.log(JSON.stringify({ typed: true }));
} else {
  console.log(JSON.stringify({ error: "usage", message: "unknown " + cmd }));
  process.exit(2);
}
`;

function fakeHelper(): string {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-fake-screen-"));
  const file = join(dir, "fake-helper.mjs");
  writeFileSync(file, FAKE_HELPER);
  chmodSync(file, 0o755);
  return file;
}

test("screen-mac driver plugin: loads, displays, screenshot, ax tree and named permission errors", async () => {
  const helper = fakeHelper();
  process.env.SKYSUIT_SCREEN_HELPER = helper;
  try {
    const reg = new DriverRegistry();
    const loaded = await reg.loadDir(join(REPO, "plugins"));
    assert.ok(loaded.includes("screen-mac"), `plugins/ loads screen-mac as a driver (got ${loaded.join(", ")})`);
    const d = reg.require("screen-mac");
    assert.equal(d.capabilities.screenshot, true);
    assert.equal(d.capabilities.accessibilityTree, true);
    assert.equal(d.capabilities.windows, true);

    assert.deepEqual(await d.displays(), [{ id: "7", frame: { x: 0, y: 0, width: 1440, height: 900 }, scale: 2, primary: true }]);

    const shot = await d.screenshot("7");
    assert.equal(shot.width, 2880);
    assert.equal(shot.height, 1800);
    assert.equal(shot.scale, 2);
    assert.equal(shot.displayId, "7");
    assert.equal(shot.takenAt, "2026-12-15T12:00:00.000Z");
    assert.equal(new TextDecoder().decode(shot.png), "PNGDATA");

    const tree = (await d.accessibilityTree!({ limit: 25, depth: 3 })) as unknown as {
      role: string;
      title: string;
      app: { name: string };
      children: unknown[];
    };
    assert.equal(tree.role, "AXApplication");
    assert.equal(tree.title, "--limit 25 --depth 3");
    assert.equal(tree.app.name, "Finder");
    assert.equal(tree.children.length, 1);

    const listing = await d.windows!();
    assert.deepEqual(listing.visible, { x: 0, y: 25, width: 1440, height: 875 });
    assert.equal(listing.frontmost, "Safari");
    assert.equal(listing.windows.length, 1);
    assert.equal(listing.windows[0]!.id, "7");
    assert.equal(listing.windows[0]!.front, true);
    const placement = await d.placeWindow!("7", { x: 0, y: 25, width: 720, height: 875 });
    assert.equal(placement.id, "7");
    assert.equal(placement.matched, true);
    assert.deepEqual(placement.actual, { x: 0, y: 25, width: 720, height: 875 });

    process.env.FAKE_SCREEN_DENY = "ax-tree,click,drag,windows,place";
    await assert.rejects(() => d.accessibilityTree!(), /driver screen-mac: accessibilityTree is not available — grant ax-tree permission/);
    await assert.rejects(() => d.click!({ x: 1, y: 2 }), /driver screen-mac: pointer is not available — grant click permission/);
    await assert.rejects(() => d.drag!({ x: 1, y: 2 }, { x: 3, y: 4 }), /driver screen-mac: pointer is not available — grant drag permission/);
    await assert.rejects(() => d.windows!(), /driver screen-mac: windows is not available — grant windows permission/);
    await assert.rejects(
      () => d.placeWindow!("7", { x: 0, y: 0, width: 10, height: 10 }),
      /driver screen-mac: windows is not available — grant place permission/,
    );
    delete process.env.FAKE_SCREEN_DENY;

    // drag hands the helper the exact argv the Swift parser reads (--x1 --y1 --x2 --y2 + optional steps/duration/button):
    // the fake helper exits 2 when any of the four coordinates is absent or non-numeric, so a resolved call is the proof.
    assert.equal(typeof d.drag, "function", "screen-mac implements drag");
    await d.drag!({ x: 10, y: 20 }, { x: 40, y: 60 }, { steps: 5, durationMs: 120, button: "left" });
    await d.drag!({ x: 10, y: 20 }, { x: 40, y: 60 });
  } finally {
    delete process.env.SKYSUIT_SCREEN_HELPER;
    delete process.env.FAKE_SCREEN_DENY;
  }
});

test("screen-mac: the workbar computer-use gate — mouse off refuses the pointer, keyboard off refuses the keys ", async () => {
  const helper = fakeHelper();
  const dataDir = mkdtempSync(join(tmpdir(), "skysuit-cu-"));
  const plugin = await import(join(REPO, "plugins/screen-mac/index.mjs"));
  const d = plugin.create({ helper, dataDir });

  // no file ⇒ computer use is ON (fail open)
  await d.click({ x: 1, y: 2 });
  await d.typeText("hi");

  writeFileSync(join(dataDir, "computer-use.json"), JSON.stringify({ mouse: false, keyboard: true }));
  await assert.rejects(() => d.click({ x: 1, y: 2 }), /computer use is off — the mouse is disabled/);
  await assert.rejects(() => d.drag({ x: 1, y: 2 }, { x: 3, y: 4 }), /computer use is off — the mouse is disabled/);
  await assert.rejects(() => d.movePointer({ x: 1, y: 2 }), /computer use is off — the mouse is disabled/);
  await d.typeText("still allowed");
  assert.equal(plugin.computerUseRefusal("mouse", { dataDir })?.includes("Mouse"), true);

  writeFileSync(join(dataDir, "computer-use.json"), JSON.stringify({ mouse: true, keyboard: false }));
  await d.click({ x: 1, y: 2 });
  await assert.rejects(() => d.key("cmd+tab"), /computer use is off — the keyboard is disabled/);
  await assert.rejects(() => d.typeText("no"), /computer use is off — the keyboard is disabled/);
});
