import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, copyFileSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import {
  PACKAGE_EXT,
  SKIN_ID_RE,
  nextPatchVersion,
  packSkinDir,
  readSkysuitPackage,
  suggestSkinId,
  validatePackageManifest,
  zipRead,
} from "./index.js";

const REPO_SKINS = resolve(import.meta.dirname, "../../../../skins");
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]);

function makeSkinDir(id = "demo-skin", version = "1.0.0"): string {
  const dir = mkdtempSync(join(tmpdir(), "skysuit-pack-"));
  writeFileSync(join(dir, "face.png"), PNG);
  writeFileSync(join(dir, "idle.png"), PNG);
  writeFileSync(
    join(dir, "skin.json"),
    JSON.stringify({
      id,
      name: "Demo Skin",
      version,
      palette: { ink: "#fff", accent: "#63ffaa" },
      states: { idle: { look: { bar: "dot" } } },
      face: { image: "face.png", idle: "idle.png" },
    }),
  );
  return dir;
}

/** a zip writer the test controls — for the malicious archives the packer would never make */
function handZip(entries: { name: string; data: Buffer }[]): Buffer {
  // stored-only writer so the fixture is obvious
  const parts: Buffer[] = [];
  const cd: Buffer[] = [];
  let off = 0;
  const crc32 = (b: Buffer): number => {
    let c = 0xffffffff;
    for (let i = 0; i < b.length; i++) {
      c ^= b[i] ?? 0;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    }
    return (c ^ 0xffffffff) >>> 0;
  };
  for (const e of entries) {
    const name = Buffer.from(e.name, "utf8");
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6);
    local.writeUInt16LE(0, 8);
    local.writeUInt32LE(crc32(e.data), 14);
    local.writeUInt32LE(e.data.length, 18);
    local.writeUInt32LE(e.data.length, 22);
    local.writeUInt16LE(name.length, 26);
    parts.push(local, name, e.data);
    const c = Buffer.alloc(46);
    c.writeUInt32LE(0x02014b50, 0);
    c.writeUInt16LE(20, 4);
    c.writeUInt16LE(20, 6);
    c.writeUInt16LE(0x0800, 8);
    c.writeUInt16LE(0, 10);
    c.writeUInt32LE(crc32(e.data), 16);
    c.writeUInt32LE(e.data.length, 20);
    c.writeUInt32LE(e.data.length, 24);
    c.writeUInt16LE(name.length, 28);
    c.writeUInt32LE(off, 42);
    cd.push(c, name);
    off += 30 + name.length + e.data.length;
  }
  const cbuf = Buffer.concat(cd);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(cbuf.length, 12);
  eocd.writeUInt32LE(off, 16);
  return Buffer.concat([...parts, cbuf, eocd]);
}

const manifest = (over: Record<string, unknown> = {}) => ({
  kind: "skin",
  formatVersion: 1,
  id: "demo-skin",
  name: "Demo Skin",
  version: "1.0.0",
  engineVersion: "0.2.2",
  contents: ["skin.json", "face.png"],
  ...over,
});

test("nextPatchVersion bumps the patch and refuses a non-semver", () => {
  assert.equal(nextPatchVersion("1.0.0"), "1.0.1");
  assert.equal(nextPatchVersion("2.3.9"), "2.3.10");
  assert.throws(() => nextPatchVersion("v1.0.0"), /version must be X\.Y\.Z/);
});

test("packSkinDir → readSkysuitPackage round-trips a skin with its face assets", () => {
  const dir = makeSkinDir();
  const buf = packSkinDir(dir, { engineVersion: "0.2.2", author: "Skysuit" });
  const pkg = readSkysuitPackage(buf);
  assert.equal(pkg.manifest.kind, "skin");
  assert.equal(pkg.manifest.id, "demo-skin");
  assert.equal(pkg.manifest.version, "1.0.0");
  assert.equal(pkg.manifest.engineVersion, "0.2.2");
  assert.equal(pkg.manifest.author, "Skysuit");
  assert.deepEqual(pkg.manifest.contents, ["face.png", "idle.png", "skin.json"]);
  assert.equal(pkg.skin.face!.image, "face.png");
  assert.deepEqual([...pkg.files.keys()].sort(), ["face.png", "idle.png", "manifest.json", "skin.json"]);
});

test("a shipped repo skin packs under a package id when its own id is too short", () => {
  const repoB13 = join(REPO_SKINS, "b13");
  assert.equal(readFileSync(join(repoB13, "skin.json"), "utf8").includes('"b13"'), true);
  assert.throws(() => packSkinDir(repoB13, { engineVersion: "0.2.2" }), /id must be 8-10/);
  const buf = packSkinDir(repoB13, { engineVersion: "0.2.2", id: "b13-crt-01", version: "1.0.0" });
  const pkg = readSkysuitPackage(buf);
  assert.equal(pkg.manifest.id, "b13-crt-01");
  assert.equal(pkg.skin.id, "b13-crt-01");
});

test("the manifest refuses wrong kind, id, version and engineVersion by name", () => {
  assert.throws(() => validatePackageManifest(manifest({ kind: "theme" })), /kind must be "skin"/);
  assert.throws(() => validatePackageManifest(manifest({ formatVersion: 2 })), /formatVersion must be 1/);
  assert.throws(() => validatePackageManifest(manifest({ id: "short" })), /id must be 8-10/);
  assert.throws(() => validatePackageManifest(manifest({ version: "1.0" })), /version must be X\.Y\.Z/);
  assert.throws(() => validatePackageManifest(manifest({ engineVersion: "v1" })), /engineVersion must be X\.Y\.Z/);
});

test("undeclared files, non-image assets, missing assets and id mismatch are refused", () => {
  const skin = Buffer.from(JSON.stringify({ id: "demo-skin", name: "D", version: "1.0.0", palette: {}, face: { image: "face.png" } }));
  const good = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest())) },
    { name: "skin.json", data: skin },
    { name: "face.png", data: PNG },
  ]);
  assert.equal(readSkysuitPackage(good).manifest.id, "demo-skin");

  const undeclared = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest())) },
    { name: "skin.json", data: skin },
    { name: "face.png", data: PNG },
    { name: "run.sh", data: Buffer.from("echo hi") },
  ]);
  assert.throws(() => readSkysuitPackage(undeclared), /undeclared file in archive: run\.sh/);

  const scriptDeclared = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest({ contents: ["skin.json", "face.png", "run.sh"] }))) },
    { name: "skin.json", data: skin },
    { name: "face.png", data: PNG },
    { name: "run.sh", data: Buffer.from("echo hi") },
  ]);
  assert.throws(() => readSkysuitPackage(scriptDeclared), /only image assets are allowed/);

  const missing = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest())) },
    { name: "skin.json", data: skin },
  ]);
  assert.throws(() => readSkysuitPackage(missing), /declared file missing from archive: face\.png/);

  const mismatch = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest({ id: "other-skin" }))) },
    { name: "skin.json", data: skin },
    { name: "face.png", data: PNG },
  ]);
  assert.throws(() => readSkysuitPackage(mismatch), /does not match manifest id/);

  const fakePng = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest())) },
    { name: "skin.json", data: skin },
    { name: "face.png", data: Buffer.from("<html>not a png</html>") },
  ]);
  assert.throws(() => readSkysuitPackage(fakePng), /not a valid png/);
});

test("zip-slip entry names and a non-zip buffer are refused", () => {
  const slip = handZip([
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest())) },
    { name: "skin.json", data: Buffer.from("{}") },
    { name: "../evil.png", data: PNG },
  ]);
  assert.throws(() => readSkysuitPackage(slip), /unsafe entry name refused|forbidden character/);
  assert.throws(() => zipRead(Buffer.from("not a zip")), /not a zip archive/);

  const absolute = handZip([{ name: "/etc/passwd", data: Buffer.from("x") }]);
  assert.throws(() => zipRead(absolute), /absolute entry name refused/);
});

test("suggestSkinId always lands 8-10 chars and matches the id rule", () => {
  for (const name of ["B13", "Hal 9000 Reborn", "A", "The Terminal Beauty Queen", "crt"]) {
    const id = suggestSkinId(name);
    assert.match(id, SKIN_ID_RE, `${name} → ${id}`);
    assert.ok(id.length >= 8 && id.length <= 10, `${name} → ${id} (${id.length})`);
  }
  assert.equal(suggestSkinId("B13"), suggestSkinId("B13"));
});

test("PACKAGE_EXT is .skysuit and a real repo skin with face artwork packs with every state image", () => {
  assert.equal(PACKAGE_EXT, ".skysuit");
  const dir = mkdtempSync(join(tmpdir(), "skysuit-copy-"));
  const src = join(REPO_SKINS, "te-lcd");
  for (const f of ["skin.json", "face-idle.png", "face-listening.png", "face-thinking.png", "face-acting.png"]) {
    copyFileSync(join(src, f), join(dir, f));
  }
  const pkg = readSkysuitPackage(packSkinDir(dir, { engineVersion: "0.2.2", id: "te-lcd-001", version: "1.0.0" }));
  assert.equal(pkg.manifest.id, "te-lcd-001");
  for (const f of ["face-idle.png", "face-listening.png", "face-thinking.png", "face-acting.png"]) {
    assert.ok(pkg.manifest.contents.includes(f), `${f} in contents`);
    assert.ok(pkg.files.has(f), `${f} in files`);
  }
});
