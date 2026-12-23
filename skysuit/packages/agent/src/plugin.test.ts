import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AgentToolContext } from "@skysuit/contracts";
import { assertAgentTool, createBuiltinTools, loadToolPlugin, ToolRegistry } from "./index.js";

function toolBody(id: string, name: string, family: string): string {
  return `export const id = ${JSON.stringify(id)};
export function create() {
  return {
    name: ${JSON.stringify(name)},
    family: ${JSON.stringify(family)},
    description: "a test tool",
    parameters: { type: "object", properties: {} },
    async run(args) { return { echoed: args }; },
  };
}
`;
}

function makeToolPlugin(root: string, name: string, id: string, body?: string): string {
  const dir = join(root, name);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "plugin.json"), JSON.stringify({ id, kind: "tool", entry: "./index.mjs" }));
  writeFileSync(join(dir, "index.mjs"), body ?? toolBody(id, `${id}.tool`, "remember"));
  return dir;
}

const CTX = { now: "2026-12-15T12:00:00Z", record: () => {} } as unknown as AgentToolContext;

test("ToolRegistry.loadDir loads every tool plugin (one tool or an array) and ignores other kinds", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-"));
  makeToolPlugin(root, "one", "one");
  const multi = join(root, "multi");
  mkdirSync(multi, { recursive: true });
  writeFileSync(join(multi, "plugin.json"), JSON.stringify({ id: "multi", kind: "tool", entry: "./index.mjs" }));
  writeFileSync(
    join(multi, "index.mjs"),
    `export const id = "multi";
export function create() {
  const mk = (n) => ({ name: n, family: "see", description: "x", parameters: { type: "object", properties: {} }, async run() { return n; } });
  return [mk("multi.a"), mk("multi.b")];
}
`,
  );
  const model = join(root, "a-model");
  mkdirSync(model, { recursive: true });
  writeFileSync(join(model, "plugin.json"), JSON.stringify({ id: "a-model", kind: "model", entry: "./index.mjs" }));
  writeFileSync(join(model, "index.mjs"), "export const id = 'a-model';\nexport function create() { return {}; }\n");

  const reg = new ToolRegistry();
  assert.deepEqual(await reg.loadDir(root), ["multi", "one"]);
  assert.deepEqual(reg.list(), ["multi.a", "multi.b", "one.tool"]);
  assert.equal(reg.get("one.tool")?.family, "remember");
  assert.deepEqual(await reg.get("multi.a")!.run({ x: 1 }, CTX), "multi.a");
  assert.deepEqual(reg.select(["remember"]).map((t) => t.name), ["one.tool"]);
  assert.deepEqual(reg.select(["see"]).map((t) => t.name), ["multi.a", "multi.b"]);
});

test("ToolRegistry.loadDir hands its options to every tool plugin's create()", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-opts-"));
  makeToolPlugin(
    root,
    "opts",
    "opts",
    `export const id = "opts";
export function create(options) {
  return {
    name: "opts.tool",
    family: "see",
    description: "saw the options",
    parameters: { type: "object", properties: {} },
    async run() { return { vision: options && options.vision }; },
  };
}
`,
  );
  const reg = new ToolRegistry();
  await reg.loadDir(root, { vision: true });
  assert.deepEqual(await reg.get("opts.tool")!.run({}, CTX), { vision: true });
});

test("ToolRegistry refuses a duplicate tool name and names the clash", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-"));
  makeToolPlugin(root, "a", "a", toolBody("a", "shared.tool", "remember"));
  makeToolPlugin(root, "b", "b", toolBody("b", "shared.tool", "remember"));
  const reg = new ToolRegistry();
  await assert.rejects(() => reg.loadDir(root), /tool 'shared\.tool' is already registered/);
});

test("ToolRegistry.loadDir replaces an earlier copy of the SAME plugin id (the user's copy of a bundled plugin wins)", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-"));
  const bundled = join(root, "bundle");
  const user = join(root, "user");
  makeToolPlugin(bundled, "notion", "notion", toolBody("notion", "notion.query", "remember"));
  makeToolPlugin(
    user,
    "notion",
    "notion",
    toolBody("notion", "notion.query", "remember").replace("return { echoed: args };", 'return { from: "user", echoed: args };'),
  );
  const reg = new ToolRegistry();
  await reg.loadDir(bundled);
  await reg.loadDir(user);
  assert.deepEqual(reg.list(), ["notion.query"]);
  assert.deepEqual(await reg.get("notion.query")!.run({ x: 1 }, CTX), { from: "user", echoed: { x: 1 } });
});

test("a tool plugin naming an unknown family is refused with the family list", () => {
  assert.throws(
    () => assertAgentTool({ name: "x", family: "nope", description: "d", parameters: {}, run: async () => 1 }, "p"),
    /tool plugin 'p': tool 'x' family must be see \| act \| draw \| speak \| remember \| handoff/,
  );
  assert.throws(
    () => assertAgentTool({ name: "x", family: "see", description: "d", parameters: [], run: async () => 1 }, "p"),
    /parameters must be a JSON-schema object/,
  );
  assert.throws(
    () => assertAgentTool({ name: "x", family: "see", description: "d", parameters: {} }, "p"),
    /needs a run\(args, ctx\) function/,
  );
});

test("loadToolPlugin refuses a non-tool plugin by name", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-"));
  const dir = join(root, "wrong");
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "plugin.json"), JSON.stringify({ id: "wrong", kind: "driver", entry: "./index.mjs" }));
  writeFileSync(join(dir, "index.mjs"), "export const id = 'wrong';\nexport function create() { return {}; }\n");
  await assert.rejects(() => loadToolPlugin(dir), /plugin kind is 'driver', not 'tool'/);
});

test("a ToolRegistry composes with the built-in tools and selectTools' family gate", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-"));
  const dir = makeToolPlugin(root, "remember-plugin", "remember-plugin", toolBody("remember-plugin", "plugin.note", "remember"));
  const reg = new ToolRegistry();
  return reg.loadDir(root).then(() => {
    assert.ok(dir);
    reg.register(...createBuiltinTools({}));
    assert.ok(reg.list().includes("memory.note"));
    assert.ok(reg.list().includes("plugin.note"));
    assert.deepEqual(reg.select(["remember"]).map((t) => t.name).sort(), ["memory.note", "plugin.note"]);
    assert.deepEqual(reg.select([]), []);
  });
});

test("ToolRegistry.loadDir imports only the plugin ids in options.enabled — others are skipped un-imported", async () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-tools-enabled-"));
  const marker = join(root, "unlisted.marker");
  makeToolPlugin(root, "listed", "listed");
  makeToolPlugin(
    root,
    "unlisted",
    "unlisted",
    `import { writeFileSync } from "node:fs";
writeFileSync(${JSON.stringify(marker)}, "ran");
export const id = "unlisted";
export function create() {
  return { name: "unlisted.tool", family: "see", description: "x", parameters: { type: "object", properties: {} }, async run() { return 1; } };
}
`,
  );
  const reg = new ToolRegistry();
  assert.deepEqual(await reg.loadDir(root, { enabled: ["listed"] }), ["listed"]);
  assert.deepEqual(reg.list(), ["listed.tool"]);
  assert.equal(existsSync(marker), false, "an unlisted plugin's module is never imported (no top-level code runs)");
  // an explicitly empty list loads nothing
  const none = new ToolRegistry();
  assert.deepEqual(await none.loadDir(root, { enabled: [] }), []);
  assert.deepEqual(none.list(), []);
});
