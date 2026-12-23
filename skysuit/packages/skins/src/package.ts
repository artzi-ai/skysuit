/**
 * The `.skysuit` package — one zip that carries skinned assets (today: a skin) and DECLARES
 * what it contains in a root `manifest.json`.
 *
 * Layout:
 *   manifest.json   { kind: "skin", formatVersion: 1, id, name, version, engineVersion,
 *                     contents: ["skin.json", "face.png", ...], author?, description? }
 *   skin.json       the existing SkinManifest (validated by validateSkin)
 *   <assets>        face artwork referenced by skin.face (image / idle / states.*)
 *
 * The same reader is the server's dry-data gate: nothing in the package is executed, JSON is
 * parsed as data, only images are allowed beside the two JSON files, zip-slip names are
 * refused, and every decompression is bounded.
 */
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { basename, isAbsolute, join, normalize, posix, sep } from "node:path";
import { deflateRawSync, inflateRawSync } from "node:zlib";
import type { SkinManifest } from "@skysuit/contracts";
import { validateSkin } from "./loader.js";

export const PACKAGE_EXT = ".skysuit";
export const PACKAGE_FORMAT_VERSION = 1 as const;

/** a published skin id is 8–10 lowercase chars/digits/hyphens */
export const SKIN_ID_RE = /^[a-z0-9][a-z0-9-]{7,9}$/;
/** a skin version is a 3-part semver (v1.0.0 written "1.0.0") */
export const SKIN_VERSION_RE = /^\d+\.\d+\.\d+$/;

export const PACKAGE_LIMITS = {
  maxEntries: 32,
  maxFileBytes: 4 * 1024 * 1024,
  maxTotalBytes: 8 * 1024 * 1024,
} as const;

export interface SkysuitPackageManifest {
  kind: "skin";
  formatVersion: typeof PACKAGE_FORMAT_VERSION;
  id: string;
  name: string;
  version: string;
  engineVersion: string;
  contents: string[];
  author?: string;
  description?: string;
}

export interface SkysuitPackage {
  manifest: SkysuitPackageManifest;
  skin: SkinManifest;
  /** every entry in the archive, by its normalised posix name */
  files: Map<string, Uint8Array>;
}

/** The next patch version of a 3-part semver ("1.0.0" → "1.0.1"). */
export function nextPatchVersion(version: string): string {
  if (!SKIN_VERSION_RE.test(version)) throw new Error(`version must be X.Y.Z, got ${JSON.stringify(version)}`);
  const parts = version.split(".").map(Number);
  return `${parts[0]}.${parts[1]}.${(parts[2] ?? 0) + 1}`;
}

/** Does an entry name look like an image we accept? (extension + magic bytes below) */
function imageKind(name: string): "png" | "jpg" | "webp" | undefined {
  const lower = name.toLowerCase();
  if (lower.endsWith(".png")) return "png";
  if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) return "jpg";
  if (lower.endsWith(".webp")) return "webp";
  return undefined;
}

function checkImageMagic(name: string, bytes: Uint8Array): void {
  const kind = imageKind(name);
  const at = (i: number): number => bytes[i] ?? -1;
  const png = bytes.length >= 8 && at(0) === 0x89 && at(1) === 0x50 && at(2) === 0x4e && at(3) === 0x47;
  const jpg = bytes.length >= 3 && at(0) === 0xff && at(1) === 0xd8 && at(2) === 0xff;
  const webp = bytes.length >= 12 && at(0) === 0x52 && at(1) === 0x49 && at(2) === 0x46 && at(3) === 0x46 && at(8) === 0x57 && at(9) === 0x45 && at(10) === 0x42 && at(11) === 0x50;
  const ok = kind === "png" ? png : kind === "jpg" ? jpg : kind === "webp" ? webp : false;
  if (!ok) throw new Error(`package: ${name} is not a valid ${kind ?? "image"} file`);
}

/** Validate a package entry name: no absolute path, no `..`, no backslash, plain posix. */
export function validateEntryName(name: string): string {
  if (typeof name !== "string" || !name) throw new Error("package: empty entry name");
  if (name.includes("\\") || name.includes("\0")) throw new Error(`package: entry name contains a forbidden character: ${JSON.stringify(name)}`);
  if (isAbsolute(name) || name.startsWith("/")) throw new Error(`package: absolute entry name refused: ${name}`);
  if (name !== posix.normalize(name) || name.startsWith("../") || name === ".." || name.includes("/../")) {
    throw new Error(`package: unsafe entry name refused: ${name}`);
  }
  if (!/^[A-Za-z0-9_][A-Za-z0-9._/-]*$/.test(name)) throw new Error(`package: entry name has forbidden characters: ${JSON.stringify(name)}`);
  return name;
}

/** The asset files a SkinManifest references (face artwork only). */
export function skinAssets(skin: SkinManifest): string[] {
  const files = new Set<string>();
  const face = skin.face;
  if (!face) return [];
  files.add(validateEntryName(face.image));
  if (face.idle) files.add(validateEntryName(face.idle));
  for (const f of Object.values(face.states ?? {})) files.add(validateEntryName(f));
  return [...files].sort();
}

/** Validate the package manifest (parsed JSON data, never code). */
export function validatePackageManifest(raw: unknown, source = "manifest.json"): SkysuitPackageManifest {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) throw new Error(`${source}: manifest must be a JSON object`);
  const m = raw as Record<string, unknown>;
  if (m.kind !== "skin") {
    // the format carries any skysuit asset and DECLARES what it holds; unknown kinds are refused
    throw new Error(`${source}: kind must be "skin" (got ${JSON.stringify(m.kind)})`);
  }
  if (m.formatVersion !== PACKAGE_FORMAT_VERSION) {
    throw new Error(`${source}: formatVersion must be ${PACKAGE_FORMAT_VERSION} (got ${JSON.stringify(m.formatVersion)})`);
  }
  if (typeof m.id !== "string" || !SKIN_ID_RE.test(m.id)) {
    throw new Error(`${source}: id must be 8-10 lowercase chars/digits/hyphens (got ${JSON.stringify(m.id)})`);
  }
  if (typeof m.name !== "string" || !m.name.trim()) throw new Error(`${source}: missing name`);
  if (typeof m.version !== "string" || !SKIN_VERSION_RE.test(m.version)) {
    throw new Error(`${source}: version must be X.Y.Z (got ${JSON.stringify(m.version)})`);
  }
  if (typeof m.engineVersion !== "string" || !SKIN_VERSION_RE.test(m.engineVersion)) {
    throw new Error(`${source}: engineVersion must be X.Y.Z (got ${JSON.stringify(m.engineVersion)})`);
  }
  if (!Array.isArray(m.contents) || m.contents.some((c) => typeof c !== "string")) {
    throw new Error(`${source}: contents must be a list of file names`);
  }
  const contents = [...new Set(m.contents as string[])].sort();
  for (const c of contents) validateEntryName(c);
  return {
    kind: "skin",
    formatVersion: PACKAGE_FORMAT_VERSION,
    id: m.id,
    name: m.name.trim(),
    version: m.version,
    engineVersion: m.engineVersion,
    contents,
    ...(typeof m.author === "string" && m.author.trim() ? { author: m.author.trim() } : {}),
    ...(typeof m.description === "string" && m.description.trim() ? { description: m.description.trim() } : {}),
  };
}

// ---------- minimal zip (stored / deflate), bounded ----------

const CRC_TABLE = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

export function crc32(bytes: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) c = (CRC_TABLE[(c ^ (bytes[i] ?? 0)) & 0xff] ?? 0) ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

interface ZipEntryIn { name: string; data: Uint8Array; }

function zipWrite(entries: ZipEntryIn[]): Buffer {
  const chunks: Buffer[] = [];
  const central: Buffer[] = [];
  let offset = 0;
  const now = new Date();
  const dosTime = ((now.getHours() & 0x1f) << 11) | ((now.getMinutes() & 0x3f) << 5) | ((now.getSeconds() >> 1) & 0x1f);
  const dosDate = (((now.getFullYear() - 1980) & 0x7f) << 9) | (((now.getMonth() + 1) & 0x0f) << 5) | (now.getDate() & 0x1f);
  for (const e of entries) {
    const name = Buffer.from(e.name, "utf8");
    const data = Buffer.from(e.data);
    const crc = crc32(data);
    const deflated = deflateRawSync(data, { level: 9 });
    const useDeflate = deflated.length < data.length;
    const payload = useDeflate ? deflated : data;
    const method = useDeflate ? 8 : 0;
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6); // UTF-8 names
    local.writeUInt16LE(method, 8);
    local.writeUInt16LE(dosTime, 10);
    local.writeUInt16LE(dosDate, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(payload.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(name.length, 26);
    local.writeUInt16LE(0, 28);
    chunks.push(local, name, payload);
    const cd = Buffer.alloc(46);
    cd.writeUInt32LE(0x02014b50, 0);
    cd.writeUInt16LE(20, 4);
    cd.writeUInt16LE(20, 6);
    cd.writeUInt16LE(0x0800, 8);
    cd.writeUInt16LE(method, 10);
    cd.writeUInt16LE(dosTime, 12);
    cd.writeUInt16LE(dosDate, 14);
    cd.writeUInt32LE(crc, 16);
    cd.writeUInt32LE(payload.length, 20);
    cd.writeUInt32LE(data.length, 24);
    cd.writeUInt16LE(name.length, 28);
    cd.writeUInt16LE(0, 30); // extra
    cd.writeUInt16LE(0, 32); // comment
    cd.writeUInt16LE(0, 34); // disk
    cd.writeUInt16LE(0, 36); // int attrs
    cd.writeUInt32LE(0, 38); // ext attrs
    cd.writeUInt32LE(offset, 42);
    central.push(cd, name);
    offset += local.length + name.length + payload.length;
  }
  const centralBuf = Buffer.concat(central);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...chunks, centralBuf, eocd]);
}

/** Read a zip archive into name → bytes. Bounded: entry count, per-file and total size; no zip64. */
export function zipRead(buf: Uint8Array): Map<string, Uint8Array> {
  const b = Buffer.from(buf.buffer, buf.byteOffset, buf.byteLength);
  // find EOCD (scan back at most 64 KiB + 22)
  let eocd = -1;
  const min = Math.max(0, b.length - 65557);
  for (let i = b.length - 22; i >= min; i--) {
    if (b.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw new Error("package: not a zip archive (no end-of-central-directory)");
  const count = b.readUInt16LE(eocd + 10);
  const cdOffset = b.readUInt32LE(eocd + 16);
  if (count > PACKAGE_LIMITS.maxEntries) throw new Error(`package: too many entries (${count} > ${PACKAGE_LIMITS.maxEntries})`);
  const out = new Map<string, Uint8Array>();
  let total = 0;
  let p = cdOffset;
  for (let i = 0; i < count; i++) {
    if (p + 46 > b.length || b.readUInt32LE(p) !== 0x02014b50) throw new Error("package: corrupt central directory");
    const flags = b.readUInt16LE(p + 8);
    const method = b.readUInt16LE(p + 10);
    const crc = b.readUInt32LE(p + 16);
    const compSize = b.readUInt32LE(p + 20);
    const uncompSize = b.readUInt32LE(p + 24);
    const nameLen = b.readUInt16LE(p + 28);
    const extraLen = b.readUInt16LE(p + 30);
    const commentLen = b.readUInt16LE(p + 32);
    const localOffset = b.readUInt32LE(p + 42);
    if (compSize === 0xffffffff || uncompSize === 0xffffffff || localOffset === 0xffffffff) throw new Error("package: zip64 is not supported");
    if (flags & 0x0001) throw new Error("package: encrypted entries are refused");
    const rawName = b.subarray(p + 46, p + 46 + nameLen).toString("utf8");
    const name = validateEntryName(rawName);
    if (out.has(name)) throw new Error(`package: duplicate entry ${name}`);
    if (uncompSize > PACKAGE_LIMITS.maxFileBytes) throw new Error(`package: ${name} exceeds ${PACKAGE_LIMITS.maxFileBytes} bytes`);
    total += uncompSize;
    if (total > PACKAGE_LIMITS.maxTotalBytes) throw new Error(`package: archive exceeds ${PACKAGE_LIMITS.maxTotalBytes} bytes uncompressed`);
    if (localOffset + 30 > b.length || b.readUInt32LE(localOffset) !== 0x04034b50) throw new Error(`package: corrupt local header for ${name}`);
    const lNameLen = b.readUInt16LE(localOffset + 26);
    const lExtraLen = b.readUInt16LE(localOffset + 28);
    const dataStart = localOffset + 30 + lNameLen + lExtraLen;
    if (dataStart + compSize > b.length) throw new Error(`package: truncated entry ${name}`);
    const payload = b.subarray(dataStart, dataStart + compSize);
    let data: Uint8Array;
    if (method === 0) {
      data = new Uint8Array(payload);
    } else if (method === 8) {
      data = new Uint8Array(inflateRawSync(payload, { maxOutputLength: PACKAGE_LIMITS.maxFileBytes }));
    } else {
      throw new Error(`package: unsupported compression method ${method} on ${name}`);
    }
    if (data.length !== uncompSize) throw new Error(`package: size mismatch on ${name}`);
    if (crc32(data) !== crc) throw new Error(`package: checksum mismatch on ${name}`);
    out.set(name, data);
    p += 46 + nameLen + extraLen + commentLen;
  }
  return out;
}

// ---------- pack / read the .skysuit package ----------

export interface PackSkinOptions {
  /** the skysuit engine version the package was built for (X.Y.Z) */
  engineVersion: string;
  /** override the manifest id (8–10 chars); default = skin.id */
  id?: string;
  /** override the manifest version (X.Y.Z); default = skin.version */
  version?: string;
  author?: string;
  description?: string;
}

/**
 * Pack a skin directory into a `.skysuit` zip: manifest.json + skin.json + the face assets the
 * skin references. A skin whose id/version do not pass the package rules is refused by name.
 */
export function packSkinDir(dir: string, opts: PackSkinOptions): Buffer {
  const skinFile = join(dir, "skin.json");
  if (!existsSync(skinFile)) throw new Error(`${dir}: no skin.json`);
  const dirSkin = validateSkin(JSON.parse(readFileSync(skinFile, "utf8")), skinFile);
  // the package's id and version ARE the skin's id and version — the shell the app loads by id
  const skin = validateSkin(
    {
      ...dirSkin,
      ...(opts.id !== undefined ? { id: opts.id } : {}),
      ...(opts.version !== undefined ? { version: opts.version } : {}),
    },
    skinFile,
  );
  const manifest = validatePackageManifest({
    kind: "skin",
    formatVersion: PACKAGE_FORMAT_VERSION,
    id: opts.id ?? skin.id,
    name: skin.name,
    version: opts.version ?? skin.version,
    engineVersion: opts.engineVersion,
    contents: ["skin.json", ...skinAssets(skin)],
    ...(opts.author !== undefined ? { author: opts.author } : {}),
    ...(opts.description !== undefined ? { description: opts.description } : skin.description !== undefined ? { description: skin.description } : {}),
  });
  const entries: ZipEntryIn[] = [
    { name: "manifest.json", data: Buffer.from(JSON.stringify(manifest, null, 2) + "\n", "utf8") },
    { name: "skin.json", data: Buffer.from(JSON.stringify(skin, null, 2) + "\n", "utf8") },
  ];
  for (const asset of skinAssets(skin)) {
    const file = join(dir, ...asset.split("/"));
    if (!existsSync(file)) throw new Error(`${dir}: face asset missing: ${asset}`);
    const data = readFileSync(file);
    if (data.length > PACKAGE_LIMITS.maxFileBytes) throw new Error(`${asset}: exceeds ${PACKAGE_LIMITS.maxFileBytes} bytes`);
    checkImageMagic(asset, data);
    entries.push({ name: asset, data });
  }
  return zipWrite(entries);
}

/**
 * Read and validate a `.skysuit` package. Returns the manifest, the validated SkinManifest and
 * the files — refuses anything that is not declared, not an image, or not the declared kind.
 */
export function readSkysuitPackage(buf: Uint8Array): SkysuitPackage {
  const files = zipRead(buf);
  const mRaw = files.get("manifest.json");
  if (!mRaw) throw new Error("package: manifest.json missing at the root");
  let mJson: unknown;
  try { mJson = JSON.parse(Buffer.from(mRaw).toString("utf8")); } catch { throw new Error("package: manifest.json is not valid JSON"); }
  const manifest = validatePackageManifest(mJson);
  const sRaw = files.get("skin.json");
  if (!sRaw) throw new Error("package: skin.json missing");
  let sJson: unknown;
  try { sJson = JSON.parse(Buffer.from(sRaw).toString("utf8")); } catch { throw new Error("package: skin.json is not valid JSON"); }
  const skin = validateSkin(sJson, "package skin.json");
  if (skin.id !== manifest.id) throw new Error(`package: skin.json id ${JSON.stringify(skin.id)} does not match manifest id ${JSON.stringify(manifest.id)}`);
  const declared = new Set(manifest.contents);
  // every file in the archive must be declared, and every declared file must be present
  for (const name of files.keys()) {
    if (name === "manifest.json") continue;
    if (!declared.has(name)) throw new Error(`package: undeclared file in archive: ${name}`);
  }
  for (const name of declared) {
    if (name === "skin.json") continue;
    if (!files.has(name)) throw new Error(`package: declared file missing from archive: ${name}`);
    if (!imageKind(name)) throw new Error(`package: only image assets are allowed beside skin.json (got ${name})`);
    checkImageMagic(name, files.get(name)!);
  }
  // the skin must only reference assets the package carries
  for (const asset of skinAssets(skin)) {
    if (!declared.has(asset)) throw new Error(`package: skin.face references ${asset}, which is not in contents`);
  }
  return { manifest, skin, files };
}

/** List a skin directory's files (relative posix names) — for the studio's "what will be packed". */
export function listSkinDirFiles(dir: string): string[] {
  const out: string[] = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.isFile()) out.push(entry.name);
  }
  return out.sort();
}

/** A suggested 8-10 char skin id for a name (e.g. "Hal 9000 Reborn" → "hal-9000-r"), deterministic. */
export function suggestSkinId(name: string): string {
  const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
  if (slug.length >= 8) return slug.slice(0, 10).replace(/-+$/g, "");
  if (slug.length >= 4) return `${slug}-${stableSuffix(name, 4)}`.slice(0, 10).replace(/-+$/g, "");
  // a short name: keep the name's own slug + "-skin" so the id always lands in 8-10 chars
  const base = `${slug || "s"}-skin`.replace(/-+$/g, "").slice(0, 5).replace(/-+$/g, "");
  return `${base}-${stableSuffix(name, 4)}`.slice(0, 10).replace(/-+$/g, "");
}

function stableSuffix(name: string, len: number): string {
  let h = 0;
  for (const ch of name) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  return h.toString(36).padStart(len, "0").slice(0, len);
}

/** Normalise a Windows path to a posix relative name (used only in error messages / sorting). */
export function toPosix(p: string): string {
  return p.split(sep).join("/");
}

/** A display name for a package file on disk (basename only). */
export function packageFileName(id: string, version: string): string {
  return `${basename(id)}-${version}${PACKAGE_EXT}`;
}

/** Resolve an asset path inside a skin dir, refusing escapes. */
export function resolveInside(dir: string, rel: string): string {
  const n = validateEntryName(rel);
  const full = normalize(join(dir, ...n.split("/")));
  if (!full.startsWith(normalize(dir))) throw new Error(`package: ${rel} escapes the skin directory`);
  return full;
}
