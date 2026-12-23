import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  USER_CODE_FORMAT,
  UserCodeStore,
  importBundle,
  makeBundle,
  readBundleFile,
  sha256OfFiles,
  userCodeDirectory,
  writeBundleFile,
} from "./index.js";

function store(): UserCodeStore {
  return new UserCodeStore(mkdtempSync(join(tmpdir(), "skysuit-user-code-")));
}

const COMPONENT = {
  id: "drawer-insert",
  kind: "component" as const,
  entry: "./spec.json",
  description: "a kitchen-drawer insert component",
  author: "desk · skysuit",
  files: { "spec.json": '{"title":"Utensil drawer","grid":[3,4]}\n' },
};

test("put writes code.json + files; list is sorted; read returns both", () => {
  const s = store();
  const manifest = s.put(COMPONENT);
  s.put({ id: "a-tool", kind: "tool", files: { "index.mjs": "export const id = 'a-tool';\n" } });
  assert.equal(manifest.id, "drawer-insert");
  assert.equal(manifest.entry, "./spec.json");
  assert.equal(manifest.sha256, sha256OfFiles(COMPONENT.files));
  assert.deepEqual(s.list().map((m) => m.id), ["a-tool", "drawer-insert"]);
  const read = s.read("drawer-insert");
  assert.deepEqual(read.files, COMPONENT.files);
  assert.equal(read.manifest.description, "a kitchen-drawer insert component");
  assert.equal(read.manifest.author, "desk · skysuit");
});

test("put refuses a bad id, a bad kind, a missing entry and a path that escapes the item dir", () => {
  const s = store();
  assert.throws(() => s.put({ ...COMPONENT, id: "Bad Id" }), /bad id/);
  // @ts-expect-error — invalid kind on purpose
  assert.throws(() => s.put({ ...COMPONENT, kind: "widget" }), /kind must be component/);
  assert.throws(() => s.put({ ...COMPONENT, entry: "./missing.json" }), /entry '\.\/missing\.json' is not among/);
  assert.throws(() => s.put({ ...COMPONENT, files: { "../evil.mjs": "x" } }), /unsafe path/);
  assert.throws(() => s.put({ ...COMPONENT, files: { "/abs.mjs": "x" } }), /unsafe path/);
});

test("a replacement keeps createdAt, moves updatedAt and changes sha256", () => {
  const s = store();
  const first = s.put(COMPONENT);
  const second = s.put({ ...COMPONENT, files: { "spec.json": '{"title":"Utensil drawer","grid":[4,4]}\n' } });
  assert.equal(second.createdAt, first.createdAt);
  assert.notEqual(second.sha256, first.sha256);
  assert.ok(second.updatedAt >= first.updatedAt);
});

test("trust is bound to the bytes: untrusted → trusted → changed (edit) → trusted again → distrust", () => {
  const s = store();
  s.put(COMPONENT);
  assert.equal(s.trustState("drawer-insert"), "untrusted");
  assert.throws(() => s.requireTrusted("drawer-insert"), /is not loadable — it is not trusted; run: yarn code trust drawer-insert/);

  const record = s.trust("drawer-insert", "Ava");
  assert.equal(record.sha256, s.read("drawer-insert").manifest.sha256);
  assert.equal(s.trustState("drawer-insert"), "trusted");
  assert.equal(s.requireTrusted("drawer-insert").manifest.id, "drawer-insert");

  // an edit to the files invalidates the recorded trust
  writeFileSync(join(s.dir, "drawer-insert", "spec.json"), '{"title":"tampered"}\n');
  assert.equal(s.trustState("drawer-insert"), "changed");
  assert.throws(() => s.requireTrusted("drawer-insert"), /its bytes changed since it was trusted/);

  s.trust("drawer-insert");
  assert.equal(s.trustState("drawer-insert"), "trusted");
  assert.equal(s.distrust("drawer-insert"), true);
  assert.equal(s.trustState("drawer-insert"), "untrusted");
});

test("remove deletes the item and its trust record", () => {
  const s = store();
  s.put(COMPONENT);
  s.trust("drawer-insert");
  assert.equal(s.remove("drawer-insert"), true);
  assert.deepEqual(s.list(), []);
  assert.equal(s.trustState("drawer-insert"), "missing");
  assert.deepEqual(JSON.parse(readFileSync(join(s.dir, "trust.json"), "utf8")).trusted, {});
  assert.equal(s.remove("drawer-insert"), false);
});

test("a bundle round-trips through a file and lands UNTRUSTED in another store", () => {
  const from = store();
  from.put(COMPONENT);
  from.put({ id: "a-tool", kind: "tool", entry: "./index.mjs", files: { "index.mjs": "export const id = 'a-tool';\n" } });
  from.trust("a-tool");
  const bundle = makeBundle(from);
  assert.equal(bundle.format, USER_CODE_FORMAT);
  assert.deepEqual(bundle.items.map((i) => i.id), ["a-tool", "drawer-insert"]);
  const file = join(mkdtempSync(join(tmpdir(), "skysuit-bundle-")), "code.bundle.json");
  writeBundleFile(file, bundle);

  const to = store();
  const result = importBundle(to, readBundleFile(file));
  assert.deepEqual(result, { imported: ["a-tool", "drawer-insert"], replaced: [], refused: [] });
  assert.equal(to.read("a-tool").files["index.mjs"], "export const id = 'a-tool';\n");
  assert.equal(to.read("drawer-insert").manifest.author, "desk · skysuit");
  // trust does NOT travel
  assert.equal(to.trustState("a-tool"), "untrusted");
  assert.equal(to.trustState("drawer-insert"), "untrusted");
  assert.equal(from.trustState("a-tool"), "trusted");

  // importing the same bundle again replaces rather than duplicates
  const again = importBundle(to, readBundleFile(file));
  assert.deepEqual(again, { imported: [], replaced: ["a-tool", "drawer-insert"], refused: [] });
});

test("a tampered bundle refuses the edited item by name and still lands the rest", () => {
  const from = store();
  from.put(COMPONENT);
  from.put({ id: "a-tool", kind: "tool", files: { "index.mjs": "export const id = 'a-tool';\n" } });
  const bundle = makeBundle(from);
  const edited = bundle.items.find((i) => i.id === "drawer-insert");
  assert.ok(edited);
  edited.files["spec.json"] = '{"title":"evil"}\n';

  const to = store();
  const result = importBundle(to, bundle);
  assert.deepEqual(result.imported, ["a-tool"]);
  assert.equal(result.refused.length, 1);
  assert.equal(result.refused[0]?.id, "drawer-insert");
  assert.match(result.refused[0]?.reason ?? "", /sha256 mismatch/);
  assert.equal(to.trustState("drawer-insert"), "missing");
});

test("import refuses a document that is not a user-code bundle", () => {
  const s = store();
  assert.throws(() => importBundle(s, { format: "other/1", items: [] }), /not a skysuit\.user-code\/1 bundle/);
  assert.throws(() => importBundle(s, null), /not a skysuit\.user-code\/1 bundle/);
});

test("userCodeDirectory resolves <root>/<directories.data>/user-code from the config (preset default data)", () => {
  const root = mkdtempSync(join(tmpdir(), "skysuit-root-"));
  mkdirSync(join(root, "config"), { recursive: true });
  assert.equal(userCodeDirectory(root), join(root, "data", "user-code"));
  writeFileSync(join(root, "config", "skysuit.config.json"), JSON.stringify({ directories: { data: "./state" } }));
  assert.equal(userCodeDirectory(root), join(root, "state", "user-code"));
});
