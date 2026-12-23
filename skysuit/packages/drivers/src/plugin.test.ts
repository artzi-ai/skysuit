import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DriverRegistry } from "./index.js";

function makePlugin(root: string, name: string, kind: string, id: string): void {
  const dir = join(root, name);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "plugin.json"), JSON.stringify({ id, kind, entry: "./index.mjs" }));
  writeFileSync(
    join(dir, "index.mjs"),
    `export const id = ${JSON.stringify(id)};
export function create() {
  return {
    id: ${JSON.stringify(id)},
    capabilities: { screenshot: true, pointer: false, keyboard: false, accessibilityTree: false, windows: false },
    async displays() { return []; },
    async screenshot() { throw new Error("not in this arm"); },
  };
}
`,
  );
}

test("NullDriver refuses every capability with a named remedy", async () => {
  const reg = new DriverRegistry();
  const d = reg.require("null");
  assert.equal(d.capabilities.screenshot, false);
  await assert.rejects(() => d.screenshot(), /driver null: screenshot is not available — .*plugins/);
  assert.ok(d.click);
  await assert.rejects(() => d.click!({ x: 0, y: 0 }), /driver null: pointer is not available/);
  assert.deepEqual(await d.displays(), []);
});

test("DriverRegistry loads a driver plugin from plugins/<name>/plugin.json", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-"));
  makePlugin(root, "my-driver", "driver", "my-driver");
  makePlugin(root, "other", "tool", "not-a-driver");
  const reg = new DriverRegistry();
  const loaded = await reg.loadDir(root);
  assert.deepEqual(loaded, ["my-driver"]);
  assert.equal(reg.require("my-driver").capabilities.screenshot, true);
  assert.throws(() => reg.require("nope"), /driver adapter 'nope' is not installed — available: null, my-driver/);
});

test("DriverRegistry.loadDir imports only ids in options.enabled (manifest-only discovery otherwise)", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-enabled-"));
  makePlugin(root, "my-driver", "driver", "my-driver");
  const none = new DriverRegistry();
  assert.deepEqual(await none.loadDir(root, { enabled: [] }), []);
  assert.deepEqual(none.list(), ["null"], "a plugin not enabled is discovered but never imported/registered");
  const one = new DriverRegistry();
  assert.deepEqual(await one.loadDir(root, { enabled: ["my-driver"] }), ["my-driver"]);
  assert.equal(one.require("my-driver").capabilities.screenshot, true);
});
