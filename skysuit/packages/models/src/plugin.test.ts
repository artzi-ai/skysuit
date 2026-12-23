import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { assertModelProvider, createProvider, loadModelPlugin, ModelRegistry } from "./index.js";

function makeModelPlugin(
  root: string,
  name: string,
  id: string,
  options: { kind?: string; body?: string } = {},
): string {
  const dir = join(root, name);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "plugin.json"), JSON.stringify({ id, kind: options.kind ?? "model", entry: "./index.mjs" }));
  writeFileSync(
    join(dir, "index.mjs"),
    options.body ??
      `export const id = ${JSON.stringify(id)};
export function create(options = {}) {
  return {
    id: ${JSON.stringify(id)},
    label: "Echo (" + (options.model ?? "default") + ")",
    isConfigured: () => true,
    async complete(request) {
      const last = request.messages[request.messages.length - 1];
      return { text: (options.model ?? "echo") + ": " + (last ? last.content : "") };
    },
  };
}
`,
  );
  return dir;
}

test("loadModelPlugin refuses a non-model plugin by name", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-models-"));
  const dir = makeModelPlugin(root, "wrong-kind", "wrong-kind", { kind: "tool" });
  await assert.rejects(() => loadModelPlugin(dir), /plugin kind is 'tool', not 'model'/);
});

test("loadModelPlugin refuses a module with no create export", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-models-"));
  const dir = makeModelPlugin(root, "no-create", "no-create", { body: "export const id = 'no-create';\n" });
  await assert.rejects(() => loadModelPlugin(dir), /must export id and create/);
});

test("ModelRegistry.loadDir registers model plugins only and create() builds a working provider", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-models-"));
  makeModelPlugin(root, "echo-a", "echo-a");
  makeModelPlugin(root, "echo-z", "echo-z");
  const other = join(root, "not-a-model");
  mkdirSync(other, { recursive: true });
  writeFileSync(join(other, "plugin.json"), JSON.stringify({ id: "drv", kind: "driver", entry: "./index.mjs" }));
  writeFileSync(join(other, "index.mjs"), "export const id = 'drv';\nexport function create() { return {}; }\n");

  const reg = new ModelRegistry();
  assert.deepEqual(await reg.loadDir(root), ["echo-a", "echo-z"]);
  assert.deepEqual(reg.list(), ["echo-a", "echo-z"]);
  assert.equal(reg.has("echo-a"), true);
  assert.equal(reg.has("drv"), false);

  const provider = reg.create("echo-a", { model: "m-test" });
  assert.equal(provider.id, "echo-a");
  assert.equal(provider.label, "Echo (m-test)");
  assert.equal(provider.isConfigured(), true);
  const res = await provider.complete({ messages: [{ role: "user", content: "hello" }] });
  assert.equal(res.text, "m-test: hello");

  assert.throws(() => reg.create("nope"), /model provider 'nope' is not installed — loaded model plugins: echo-a, echo-z; .*plugins\//);
});

test("createProvider falls through to a loaded model plugin when the id is not built in", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-models-"));
  makeModelPlugin(root, "my-model", "my-model");
  const reg = new ModelRegistry();
  return reg.loadDir(root).then(async () => {
    const provider = createProvider({ provider: "my-model", model: "m2", baseUrl: "http://127.0.0.1:1" }, {}, undefined, reg);
    assert.equal(provider.id, "my-model");
    assert.equal(provider.label, "Echo (m2)");
    assert.equal((await provider.complete({ messages: [{ role: "user", content: "hi" }] })).text, "m2: hi");

    assert.throws(
      () => createProvider({ provider: "nope", model: "m2" }, {}, undefined, reg),
      /unknown model provider 'nope' — built-in providers: local, openrouter, gemini, openai, anthropic, pi-openrouter, pi-google, pi-openai, pi-anthropic; loaded model plugins: my-model; .*plugins\//,
    );
    assert.throws(
      () => createProvider({ provider: "nope", model: "m2" }),
      /unknown model provider 'nope' — built-in providers: local, openrouter, gemini, openai, anthropic, pi-openrouter, pi-google, pi-openai, pi-anthropic; loaded model plugins: \(none\);/,
    );
  });
});

test("assertModelProvider names the missing shape", () => {
  assert.throws(() => assertModelProvider({ id: "x" }, "x"), /model plugin 'x': create\(\) must return a ModelProvider/);
  assert.equal(
    assertModelProvider(
      { id: "x", label: "X", isConfigured: () => true, complete: async () => ({ text: "" }) },
      "x",
    ).id,
    "x",
  );
});
