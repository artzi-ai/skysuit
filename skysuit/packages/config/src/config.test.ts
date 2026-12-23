import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { defaultConfig, isBundledSkysuitRoot, loadConfig, mergeConfig, PRESETS } from "./index.js";

test("zero-config first run: local preset, all defaults, no key needed", () => {
  const c = defaultConfig();
  assert.equal(c.preset, "local");
  assert.equal(c.model.provider, "local");
  assert.equal(c.audio.diarization, true);
  assert.deepEqual(c.audio.inputs, ["microphone", "system", "media"]);
  assert.equal(c.driver.adapter, "null");
});

test("the five presets exist and only the model differs", () => {
  assert.deepEqual(Object.keys(PRESETS).sort(), ["anthropic", "gemini", "local", "openai", "openrouter"]);
  assert.equal(PRESETS.openrouter.model.provider, "openrouter");
  assert.equal(PRESETS.gemini.model.provider, "gemini");
  assert.equal(PRESETS.openai.model.provider, "openai");
  assert.equal(PRESETS.anthropic.model.provider, "anthropic");
  assert.equal(PRESETS.local.model.baseUrl, "http://127.0.0.1:11434/v1");
});

test("zero-config first run carries the example config's persona (the built-in agent is told to speak)", () => {
  // The shipped config/skysuit.config.example.json sets this persona. A fresh install writes a
  // user config with no `identity` section (the app's Activate/Settings write only `model`), so
  // the preset base is what the host merges onto — and without a persona the model answered
  // text-only and never called voice.speak.
  for (const name of ["local", "openrouter", "gemini", "openai", "anthropic"] as const) {
    assert.equal(PRESETS[name].identity.persona, "You see the screen, draw on it, and speak briefly.");
  }
  assert.equal(defaultConfig().identity.persona, "You see the screen, draw on it, and speak briefly.");
});

test("mergeConfig keeps untouched nested defaults", () => {
  const c = mergeConfig(defaultConfig("gemini"), { model: { model: "gemini-2.5-pro" } });
  assert.equal(c.model.model, "gemini-2.5-pro");
  assert.equal(c.model.provider, "gemini");
  assert.equal(c.limits.maxTurnsPerWake, 6);
});

test("loadConfig reads a file and merges onto its preset; missing file falls back to the preset", () => {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-cfg-"));
  const file = join(dir, "skysuit.config.json");
  writeFileSync(file, JSON.stringify({ preset: "openrouter", model: { model: "space/example" }, identity: { skin: "skysuit-demo" } }));
  const loaded = loadConfig(file);
  assert.equal(loaded.source, "file");
  assert.equal(loaded.config.model.provider, "openrouter");
  assert.equal(loaded.config.model.model, "space/example");
  assert.equal(loaded.config.identity.skin, "skysuit-demo");
  assert.equal(loaded.config.identity.name, "Skysuit");

  const none = loadConfig(join(dir, "nope.json"));
  assert.equal(none.source, "preset");
  assert.equal(none.path, null);
});

test("isBundledSkysuitRoot: a bundle carries skysuit/packages and no package.json; a checkout has both", () => {
  const bundle = mkdtempSync(join(tmpdir(), "skysuit-bundle-"));
  mkdirSync(join(bundle, "skysuit", "packages"), { recursive: true });
  assert.equal(isBundledSkysuitRoot(bundle), true);
  writeFileSync(join(bundle, "package.json"), "{}");
  assert.equal(isBundledSkysuitRoot(bundle), false);
  assert.equal(isBundledSkysuitRoot(join(bundle, "nope")), false);
});
