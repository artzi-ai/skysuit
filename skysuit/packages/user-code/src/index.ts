import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { CONFIG_FILENAME, loadConfig } from "@skysuit/config";

/**
 * USER-CREATED CODE — the store, the transport and the trust gate: a user or
 * the agent can define components and tools on the fly.
 *
 * The shipped plugin spot is `plugins/` (the repo's static half). The user's or
 * the agent's own code is the RUNTIME half: a store under
 * `<root>/<directories.data>/user-code/`, one directory per item:
 *
 *   <data>/user-code/<id>/code.json     the manifest (id · kind · entry · author · sha256 …)
 *   <data>/user-code/<id>/index.mjs     the entry (plain JS/TS, or any text file)
 *   <data>/user-code/trust.json         the trust table — one record per trusted id
 *
 * **Trust is bound to the BYTES, not the name.** Every item is untrusted when it
 * arrives (a store that came from a bundle, a file an agent wrote). `trust(id)`
 * records the sha256 of the item's files; editing any file changes that hash, so
 * the item reads `changed` and is no longer loadable until it is trusted again.
 * `requireTrusted()` is the one gate a loader calls before importing an entry.
 *
 * **Transport is ONE portable bundle** — `skysuit.user-code/1`, a single JSON
 * document holding items (manifest + files). `makeBundle` writes it, `importBundle`
 * verifies every item's sha256 and puts it into a store UNTRUSTED (trust never
 * travels: it is the receiving user's act). The bundle is a file: it can ride a
 * chat, git, AirDrop, a device sync — or a wire message later.
 */

export const USER_CODE_FORMAT = "skysuit.user-code/1";
export const USER_CODE_MANIFEST = "code.json";
export const USER_CODE_TRUST_FILE = "trust.json";
export const USER_CODE_DEFAULT_ENTRY = "./index.mjs";

/** Kinds a user-created item may carry: the four plugin spots + a component. */
export const USER_CODE_KINDS = ["component", "tool", "model", "driver", "skin"] as const;
export type UserCodeKind = (typeof USER_CODE_KINDS)[number];

export interface UserCodeManifest {
  id: string;
  kind: UserCodeKind;
  /** entry module path relative to the item dir (default ./index.mjs); a data-only component may name a file of its own */
  entry?: string;
  description?: string;
  /** who created it — a user name or an agent name */
  author?: string;
  createdAt: string;
  updatedAt: string;
  /** sha256 over the item's files (path + bytes, sorted) — the content identity */
  sha256: string;
}

export interface UserCodeInput {
  id: string;
  kind: UserCodeKind;
  entry?: string;
  description?: string;
  author?: string;
  createdAt?: string;
  /** relative path → text content (never code.json itself) */
  files: Record<string, string>;
}

export interface UserCodeItem {
  manifest: UserCodeManifest;
  files: Record<string, string>;
}

export type TrustState = "trusted" | "untrusted" | "changed" | "missing";

export interface TrustRecord {
  sha256: string;
  by: string;
  at: string;
}

export interface UserCodeBundleItem extends UserCodeManifest {
  files: Record<string, string>;
}

export interface UserCodeBundle {
  format: typeof USER_CODE_FORMAT;
  exportedAt: string;
  items: UserCodeBundleItem[];
}

export interface ImportResult {
  imported: string[];
  replaced: string[];
  refused: Array<{ id: string; reason: string }>;
}

const ID_RE = /^[a-z0-9][a-z0-9-]{0,63}$/;

export function validUserCodeId(id: unknown): id is string {
  return typeof id === "string" && ID_RE.test(id);
}

export function isUserCodeKind(kind: unknown): kind is UserCodeKind {
  return typeof kind === "string" && (USER_CODE_KINDS as readonly string[]).includes(kind);
}

/** The relative path an `entry` names (`./index.mjs` → `index.mjs`). */
export function entryPath(entry: string | undefined): string {
  const value = entry ?? USER_CODE_DEFAULT_ENTRY;
  return value.startsWith("./") ? value.slice(2) : value;
}

/** A relative POSIX path inside an item dir, with no escape (`..`, absolute, backslash). */
export function safeRelativePath(rel: string): string {
  if (!rel || rel.startsWith("/") || rel.includes("\\")) {
    throw new Error(`unsafe path '${rel}' — a relative POSIX path is required`);
  }
  const parts = rel.split("/");
  if (parts.some((p) => p === "" || p === "." || p === "..")) {
    throw new Error(`unsafe path '${rel}' — no empty, '.' or '..' segments`);
  }
  return rel;
}

/** sha256 over the item's files: sorted paths, length-prefixed so a rename changes it. */
export function sha256OfFiles(files: Record<string, string>): string {
  const hash = createHash("sha256");
  for (const path of Object.keys(files).sort()) {
    const text = files[path] ?? "";
    hash.update(`${path}\0${Buffer.byteLength(text, "utf8")}\0`);
    hash.update(text, "utf8");
    hash.update("\0");
  }
  return hash.digest("hex");
}

function cleanFiles(files: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [path, text] of Object.entries(files)) {
    const rel = safeRelativePath(path);
    if (rel === USER_CODE_MANIFEST) throw new Error(`files may not include ${USER_CODE_MANIFEST} — it is the manifest`);
    if (typeof text !== "string") throw new Error(`file '${rel}' must be text`);
    out[rel] = text;
  }
  if (!Object.keys(out).length) throw new Error("an item needs at least one file");
  return out;
}

function buildManifest(input: UserCodeInput, prev: UserCodeManifest | null, now: string): UserCodeManifest {
  if (!validUserCodeId(input.id)) throw new Error(`bad id '${String(input.id)}' — lowercase letters, digits and dashes (max 64)`);
  if (!isUserCodeKind(input.kind)) throw new Error(`kind must be ${USER_CODE_KINDS.join(" | ")}`);
  const files = cleanFiles(input.files);
  const entry = input.entry ?? prev?.entry ?? USER_CODE_DEFAULT_ENTRY;
  const entryRel = entryPath(entry);
  if (!(entryRel in files)) throw new Error(`entry '${entry}' is not among the item's files (${Object.keys(files).join(", ")})`);
  const manifest: UserCodeManifest = {
    id: input.id,
    kind: input.kind,
    entry,
    createdAt: input.createdAt ?? prev?.createdAt ?? now,
    updatedAt: now,
    sha256: sha256OfFiles(files),
  };
  if (input.description !== undefined) manifest.description = input.description;
  else if (prev?.description !== undefined) manifest.description = prev.description;
  if (input.author !== undefined) manifest.author = input.author;
  else if (prev?.author !== undefined) manifest.author = prev.author;
  return manifest;
}

/**
 * Read and validate `code.json` at the root of an item directory. The returned
 * `sha256` is the digest of the files PRESENT in the directory (recomputed, not
 * the stored field) — so an edit made outside `put()` reads as a new digest and
 * falls out of any trust record that was bound to the old bytes.
 */
export function readUserCodeManifest(dir: string): UserCodeManifest {
  const file = join(dir, USER_CODE_MANIFEST);
  if (!existsSync(file)) throw new Error(`${dir}: no ${USER_CODE_MANIFEST}`);
  const raw = JSON.parse(readFileSync(file, "utf8")) as Partial<UserCodeManifest>;
  if (!validUserCodeId(raw.id)) throw new Error(`${file}: bad id`);
  if (!isUserCodeKind(raw.kind)) throw new Error(`${file}: kind must be ${USER_CODE_KINDS.join(" | ")}`);
  if (typeof raw.createdAt !== "string" || typeof raw.updatedAt !== "string") throw new Error(`${file}: missing createdAt/updatedAt`);
  const manifest: UserCodeManifest = {
    id: raw.id,
    kind: raw.kind,
    createdAt: raw.createdAt,
    updatedAt: raw.updatedAt,
    sha256: sha256OfFiles(readItemFiles(dir)),
  };
  if (typeof raw.entry === "string") manifest.entry = raw.entry;
  if (typeof raw.description === "string") manifest.description = raw.description;
  if (typeof raw.author === "string") manifest.author = raw.author;
  return manifest;
}

function readItemFiles(dir: string): Record<string, string> {
  const files: Record<string, string> = {};
  const walk = (rel: string): void => {
    for (const entry of readdirSync(rel ? join(dir, rel) : dir, { withFileTypes: true })) {
      const path = rel ? `${rel}/${entry.name}` : entry.name;
      if (entry.isDirectory()) walk(path);
      else if (entry.isFile() && path !== USER_CODE_MANIFEST) files[path] = readFileSync(join(dir, path), "utf8");
    }
  };
  walk("");
  return files;
}

/** Resolve the store directory for a repo root: `<root>/<directories.data>/user-code`. */
export function userCodeDirectory(root: string = process.cwd()): string {
  const loaded = loadConfig(resolve(root, "config", CONFIG_FILENAME));
  const data = loaded.config.directories.data;
  const dir = data.startsWith("/") ? data : resolve(root, data);
  return join(dir, "user-code");
}

export class UserCodeStore {
  readonly dir: string;

  constructor(dir: string) {
    this.dir = dir;
  }

  private itemDir(id: string): string {
    if (!validUserCodeId(id)) throw new Error(`bad id '${id}'`);
    return join(this.dir, id);
  }

  private trustPath(): string {
    return join(this.dir, USER_CODE_TRUST_FILE);
  }

  private readTrustTable(): Record<string, TrustRecord> {
    const file = this.trustPath();
    if (!existsSync(file)) return {};
    const raw = JSON.parse(readFileSync(file, "utf8")) as { trusted?: Record<string, TrustRecord> };
    return raw.trusted ?? {};
  }

  private writeTrustTable(table: Record<string, TrustRecord>): void {
    mkdirSync(this.dir, { recursive: true });
    writeFileSync(this.trustPath(), `${JSON.stringify({ trusted: table }, null, 2)}\n`);
  }

  /** Every item in the store, sorted by id. A missing store is an empty list. */
  list(): UserCodeManifest[] {
    if (!existsSync(this.dir)) return [];
    const out: UserCodeManifest[] = [];
    for (const entry of readdirSync(this.dir, { withFileTypes: true })) {
      if (!entry.isDirectory()) continue;
      const dir = join(this.dir, entry.name);
      if (!existsSync(join(dir, USER_CODE_MANIFEST))) continue;
      out.push(readUserCodeManifest(dir));
    }
    return out.sort((a, b) => a.id.localeCompare(b.id));
  }

  /** Read one item's manifest + every file (never the manifest itself). */
  read(id: string): UserCodeItem {
    const dir = this.itemDir(id);
    if (!existsSync(join(dir, USER_CODE_MANIFEST))) throw new Error(`user-code '${id}' not found in ${this.dir}`);
    return { manifest: readUserCodeManifest(dir), files: readItemFiles(dir) };
  }

  /** Add or replace an item. A replacement keeps createdAt; the trust binding is NOT carried over. */
  put(input: UserCodeInput): UserCodeManifest {
    const dir = this.itemDir(input.id);
    const prev = existsSync(join(dir, USER_CODE_MANIFEST)) ? readUserCodeManifest(dir) : null;
    const manifest = buildManifest(input, prev, new Date().toISOString());
    const files = cleanFiles(input.files);
    rmSync(dir, { recursive: true, force: true });
    mkdirSync(dir, { recursive: true });
    for (const [rel, text] of Object.entries(files)) {
      const target = join(dir, rel);
      mkdirSync(dirname(target), { recursive: true });
      writeFileSync(target, text);
    }
    writeFileSync(join(dir, USER_CODE_MANIFEST), `${JSON.stringify(manifest, null, 2)}\n`);
    return manifest;
  }

  /** Remove an item and any trust record it held. */
  remove(id: string): boolean {
    const dir = this.itemDir(id);
    const existed = existsSync(join(dir, USER_CODE_MANIFEST));
    rmSync(dir, { recursive: true, force: true });
    const table = this.readTrustTable();
    if (id in table) {
      delete table[id];
      this.writeTrustTable(table);
    }
    return existed;
  }

  /** The item's trust state against its CURRENT bytes. */
  trustState(id: string): TrustState {
    const dir = this.itemDir(id);
    if (!existsSync(join(dir, USER_CODE_MANIFEST))) return "missing";
    const record = this.readTrustTable()[id];
    if (!record) return "untrusted";
    const current = sha256OfFiles(readItemFiles(dir));
    return record.sha256 === current ? "trusted" : "changed";
  }

  /** Trust the item's CURRENT bytes (records their sha256). */
  trust(id: string, by: string = "user"): TrustRecord {
    const item = this.read(id);
    const record: TrustRecord = { sha256: sha256OfFiles(item.files), by, at: new Date().toISOString() };
    const table = this.readTrustTable();
    table[id] = record;
    this.writeTrustTable(table);
    return record;
  }

  /** Withdraw trust from an id (returns whether a record was there). */
  distrust(id: string): boolean {
    const table = this.readTrustTable();
    const had = id in table;
    if (had) {
      delete table[id];
      this.writeTrustTable(table);
    }
    return had;
  }

  /**
   * THE GATE — the one call a loader makes before importing an entry. Refuses
   * an item that is untrusted, missing, or whose bytes changed since it was
   * trusted, naming the verb that fixes it.
   */
  requireTrusted(id: string): UserCodeItem {
    const state = this.trustState(id);
    if (state !== "trusted") {
      if (state === "missing") throw new Error(`user-code '${id}' not found in ${this.dir}`);
      const why = state === "changed" ? "its bytes changed since it was trusted" : "it is not trusted";
      throw new Error(`user-code '${id}' is not loadable — ${why}; run: yarn code trust ${id}`);
    }
    return this.read(id);
  }
}

// — TRANSPORT: the portable bundle —

/** Pack the store (or the named ids) into one portable `skysuit.user-code/1` bundle. */
export function makeBundle(store: UserCodeStore, ids?: string[]): UserCodeBundle {
  const manifests = ids && ids.length ? ids.map((id) => store.read(id).manifest) : store.list();
  const items: UserCodeBundleItem[] = manifests.map((manifest) => ({
    ...manifest,
    files: store.read(manifest.id).files,
  }));
  return { format: USER_CODE_FORMAT, exportedAt: new Date().toISOString(), items };
}

/**
 * Land a bundle into a store. Every item's sha256 is recomputed from its files
 * and must equal the manifest's — a bundle that was edited in transit refuses
 * that item by name and the rest still land. Items land UNTRUSTED: trust is
 * never transported, it is the receiving user's act.
 */
export function importBundle(store: UserCodeStore, bundle: unknown): ImportResult {
  const b = bundle as Partial<UserCodeBundle> | null;
  if (!b || typeof b !== "object" || b.format !== USER_CODE_FORMAT) {
    throw new Error(`not a ${USER_CODE_FORMAT} bundle (format: ${String(b?.format ?? "missing")})`);
  }
  if (!Array.isArray(b.items)) throw new Error("bundle has no items array");
  const result: ImportResult = { imported: [], replaced: [], refused: [] };
  for (const raw of b.items) {
    const item = raw as Partial<UserCodeBundleItem>;
    const id = typeof item.id === "string" ? item.id : "(no id)";
    try {
      if (!validUserCodeId(item.id)) throw new Error(`bad id '${String(item.id)}'`);
      if (!isUserCodeKind(item.kind)) throw new Error(`kind must be ${USER_CODE_KINDS.join(" | ")}`);
      if (!item.files || typeof item.files !== "object") throw new Error("no files");
      const computed = sha256OfFiles(item.files);
      if (item.sha256 !== computed) {
        throw new Error(`sha256 mismatch — the code changed after export (bundle ${String(item.sha256 ?? "none")}, files ${computed})`);
      }
      const existed = existsSync(join(store.dir, item.id, USER_CODE_MANIFEST));
      const input: UserCodeInput = {
        id: item.id,
        kind: item.kind,
        files: item.files,
        ...(item.entry !== undefined ? { entry: item.entry } : {}),
        ...(item.description !== undefined ? { description: item.description } : {}),
        ...(item.author !== undefined ? { author: item.author } : {}),
        ...(item.createdAt !== undefined ? { createdAt: item.createdAt } : {}),
      };
      store.put(input);
      (existed ? result.replaced : result.imported).push(item.id);
    } catch (error) {
      result.refused.push({ id, reason: error instanceof Error ? error.message : String(error) });
    }
  }
  return result;
}

export function writeBundleFile(path: string, bundle: UserCodeBundle): void {
  writeFileSync(path, `${JSON.stringify(bundle, null, 2)}\n`);
}

export function readBundleFile(path: string): unknown {
  return JSON.parse(readFileSync(path, "utf8")) as unknown;
}
