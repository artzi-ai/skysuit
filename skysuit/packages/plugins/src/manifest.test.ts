import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { importPluginEntry, pluginImpl, readPluginManifest, scanPlugins } from "./index.js";

function makePlugin(root: string, name: string, manifest: Record<string, unknown>, body = "export const id = 'x';\n"): string {
  const dir = join(root, name);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "plugin.json"), JSON.stringify(manifest));
  const entryName = typeof manifest.entry === "string" ? manifest.entry.replace(/^\.\//, "") : "index.mjs";
  writeFileSync(join(dir, entryName), body);
  return dir;
}

test("readPluginManifest reads id, kind, entry and description", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-"));
  const dir = makePlugin(root, "a", { id: "a-tool", kind: "tool", entry: "./main.mjs", description: "example" });
  assert.deepEqual(readPluginManifest(dir), { id: "a-tool", kind: "tool", entry: "./main.mjs", description: "example" });
});

test("readPluginManifest refuses a missing manifest, missing id and unknown kind by name", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-"));
  const empty = join(root, "empty");
  mkdirSync(empty, { recursive: true });
  assert.throws(() => readPluginManifest(empty), /no plugin\.json/);

  const noId = makePlugin(root, "no-id", { kind: "tool" });
  assert.throws(() => readPluginManifest(noId), /missing id/);

  const badKind = makePlugin(root, "bad-kind", { id: "b", kind: "widget" });
  assert.throws(() => readPluginManifest(badKind), /kind must be driver \| model \| skin \| tool/);
});

test("scanPlugins returns only the asked kind, sorted by id, and tolerates a missing directory", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-"));
  makePlugin(root, "z-dir", { id: "z-tool", kind: "tool" });
  makePlugin(root, "a-dir", { id: "a-tool", kind: "tool" });
  makePlugin(root, "m-dir", { id: "m-model", kind: "model" });
  mkdirSync(join(root, "not-a-plugin"), { recursive: true });

  assert.deepEqual(scanPlugins(root, "tool").map((p) => p.manifest.id), ["a-tool", "z-tool"]);
  assert.deepEqual(scanPlugins(root).map((p) => p.manifest.id), ["a-tool", "m-model", "z-tool"]);
  assert.deepEqual(scanPlugins(join(root, "nope"), "tool"), []);
});

test("importPluginEntry imports the manifest's entry and pluginImpl finds named or default create", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-"));
  const named = makePlugin(root, "named", { id: "named", kind: "model", entry: "./entry.mjs" }, "export const id = 'named';\nexport function create() { return { made: 'named' }; }\n");
  const man = readPluginManifest(named);
  const mod = await importPluginEntry(named, man);
  const impl = pluginImpl<{ create: () => unknown }>(mod);
  assert.equal(impl?.create() && (impl.create() as { made: string }).made, "named");

  const byDefault = makePlugin(root, "default", { id: "by-default", kind: "tool" }, "export default { id: 'by-default', create() { return { made: 'default' }; } };\n");
  const modDefault = await importPluginEntry(byDefault, readPluginManifest(byDefault));
  const implDefault = pluginImpl<{ create: () => unknown }>(modDefault);
  assert.equal((implDefault?.create() as { made: string }).made, "default");

  const bad = makePlugin(root, "bad", { id: "bad", kind: "tool" }, "export const id = 'bad';\n");
  assert.equal(pluginImpl(await importPluginEntry(bad, readPluginManifest(bad))), undefined);
});

test("importPluginEntry refuses an entry that resolves outside the plugin directory (.. or a symlink)", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-plugins-"));
  // a manifest whose entry climbs out with ../
  const escape = makePlugin(root, "escape", { id: "escape", kind: "tool", entry: "../outside.mjs" });
  writeFileSync(join(root, "outside.mjs"), "export const id = 'outside';\n");
  await assert.rejects(
    () => importPluginEntry(escape, readPluginManifest(escape)),
    /resolves outside the plugin directory/,
  );

  // a symlink inside the plugin dir pointing at a file outside it
  const linked = join(root, "linked");
  mkdirSync(linked, { recursive: true });
  writeFileSync(join(linked, "plugin.json"), JSON.stringify({ id: "linked", kind: "tool", entry: "./link.mjs" }));
  const outside = join(root, "real-outside.mjs");
  writeFileSync(outside, "export const id = 'outside';\n");
  symlinkSync(outside, join(linked, "link.mjs"));
  await assert.rejects(
    () => importPluginEntry(linked, readPluginManifest(linked)),
    /resolves outside the plugin directory/,
  );

  // an entry inside the dir (even through a symlink that stays inside) still imports
  const ok = join(root, "inside");
  mkdirSync(ok, { recursive: true });
  writeFileSync(join(ok, "plugin.json"), JSON.stringify({ id: "inside", kind: "tool", entry: "./entry.mjs" }));
  writeFileSync(join(ok, "real.mjs"), "export const id = 'inside';\n");
  symlinkSync(join(ok, "real.mjs"), join(ok, "entry.mjs"));
  const mod = (await importPluginEntry(ok, readPluginManifest(ok))) as { id?: string };
  assert.equal(mod.id, "inside");
});
