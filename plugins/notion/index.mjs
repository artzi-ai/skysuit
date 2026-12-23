// notion — the workshop's record book: a THIN Notion client whose shape, store
// and logic belong to the agent.
//
// A `kind: "tool"` plugin (family `remember`) producing SEVEN tools:
//   notion.schema   the database's LIVE shape (fields, types, select options) + the spec
//   notion.query    read rows (text fragment + equality filters on any field)
//   notion.create   add ONE row from any fields the schema has (a local image → files field)
//   notion.update   change fields of ONE row (page id · id-like text field · exact title)
//   notion.spec     read / amend the store spec (database · aliases · defaults · conventions)
//   notion.request  the escape hatch — any Notion API method/path/body, token attached
//   notion.logic    read / rewrite this plugin's own code (import-checked, previous kept)
//
// THE THREE:
//   SHAPE  comes from Notion: every call reads the database's own schema, so a
//          field or a select option added there is usable on the next call with
//          no code change. Nothing about the field list is hard-coded here.
//   STORE  is the spec file (<data>/notion.json): { token, database, spec }.
//          `spec` holds the agent's own vocabulary — aliases ({"where": "Location"}),
//          defaults ({"Status": "unsorted"}), conventions (free text) — and the
//          `notion.spec` tool reads and amends it in conversation.
//   LOGIC  is THIS FILE (plain JS, node builtins only) in the agent's own plugin
//          dir (~/.skysuit/plugins/notion/index.mjs). `notion.logic` reads it and
//          replaces it (the new source is import-checked in a copy; the previous
//          file is kept as index.bak-<ms>.mjs). The host imports plugin code at
//          start, so an amended tool is live after the next app/host restart.
//
// Settings file (first that exists): options.configPath · $SKYSUIT_NOTION_CONFIG ·
// <data>/notion.json · ~/.skysuit/data/notion.json · ~/.skysuit/config/notion.json;
// then $NOTION_TOKEN / $NOTION_DATABASE for the values alone.
// Self-contained: node: builtins only (global fetch / FormData / Blob).

import { copyFileSync, existsSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, extname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

export const id = "notion";

const HERE = dirname(fileURLToPath(import.meta.url));
const SELF = fileURLToPath(import.meta.url);
const API = "https://api.notion.com";
const VERSION = "2022-06-28";
const UPLOAD_VERSION = "2025-09-03"; // the File Upload API's version
const DEFAULT_DATABASE = ""; // set the database id in <data>/notion.json or $NOTION_DATABASE
const WRITABLE = new Set([
  "title",
  "rich_text",
  "number",
  "select",
  "multi_select",
  "status",
  "date",
  "checkbox",
  "url",
  "email",
  "phone_number",
  "files",
  "relation",
]);
const MIME = {
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".gif": "image/gif",
  ".heic": "image/heic",
};

/** Lowercase alphanumerics only — "Item id" · "item_id" · "ItemID" all match. */
function norm(s) {
  return String(s ?? "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "");
}

function str(v) {
  if (typeof v === "string") return v.trim();
  if (typeof v === "number" && Number.isFinite(v)) return String(v);
  return "";
}

function candidateConfigPaths(options = {}) {
  const root = options.root ?? process.env.SKYSUIT_ROOT ?? resolve(HERE, "..", "..");
  const data = options.dataDir ? String(options.dataDir) : join(root, "data");
  const home = process.env.SKYSUIT_HOME && process.env.SKYSUIT_HOME.trim() ? resolve(process.env.SKYSUIT_HOME) : join(homedir(), ".skysuit");
  return [
    options.configPath,
    process.env.SKYSUIT_NOTION_CONFIG,
    join(data, "notion.json"),
    join(home, "data", "notion.json"),
    join(home, "config", "notion.json"),
  ].filter((p) => typeof p === "string" && p);
}

function readJsonFile(p) {
  try {
    return JSON.parse(readFileSync(p, "utf8")) ?? {};
  } catch {
    return {};
  }
}

/** Read the settings file: { token, database, spec, file }. Never throws on a missing file. */
export function loadSettings(options = {}) {
  let file;
  let raw = {};
  for (const p of candidateConfigPaths(options)) {
    if (existsSync(p)) {
      file = p;
      raw = readJsonFile(p);
      break;
    }
  }
  const token = (typeof raw.token === "string" && raw.token.trim()) || (process.env.NOTION_TOKEN ?? "").trim();
  const database = (typeof raw.database === "string" && raw.database.trim()) || (process.env.NOTION_DATABASE ?? "").trim() || DEFAULT_DATABASE;
  const spec = raw.spec && typeof raw.spec === "object" && !Array.isArray(raw.spec) ? raw.spec : {};
  return {
    token,
    database,
    file,
    spec: {
      aliases: spec.aliases && typeof spec.aliases === "object" && !Array.isArray(spec.aliases) ? spec.aliases : {},
      defaults: spec.defaults && typeof spec.defaults === "object" && !Array.isArray(spec.defaults) ? spec.defaults : {},
      conventions: typeof spec.conventions === "string" ? spec.conventions : "",
    },
  };
}

function requireToken(settings) {
  if (settings.token) return settings.token;
  throw new Error(
    'notion: no Notion access configured — put {"token":"ntn_…","database":"<id>"} in ~/.skysuit/data/notion.json (the database must be shared with the integration)',
  );
}

async function call(settings, method, path, body, version = VERSION) {
  const isForm = typeof FormData !== "undefined" && body instanceof FormData;
  const headers = { Authorization: `Bearer ${requireToken(settings)}`, "Notion-Version": version };
  if (body !== undefined && !isForm) headers["Content-Type"] = "application/json";
  let res;
  try {
    res = await fetch(API + path, {
      method,
      headers,
      body: body === undefined ? undefined : isForm ? body : JSON.stringify(body),
      signal: AbortSignal.timeout(30_000),
    });
  } catch (err) {
    throw new Error(`notion: ${method} ${path} failed — ${err instanceof Error ? err.message : String(err)}`);
  }
  const text = await res.text();
  let json;
  try {
    json = text ? JSON.parse(text) : {};
  } catch {
    json = { message: text.slice(0, 300) };
  }
  if (!res.ok) {
    const msg = json && typeof json.message === "string" ? json.message : `http ${res.status}`;
    throw new Error(`notion: ${method} ${path} → ${res.status} ${msg}`);
  }
  return json;
}

const rich = (v) => {
  const s = String(v ?? "");
  const parts = [];
  for (let i = 0; i < s.length && i < 6000; i += 1800) parts.push({ type: "text", text: { content: s.slice(i, i + 1800) } });
  return parts.length ? parts : [{ type: "text", text: { content: "" } }];
};

function plainRich(list) {
  return (Array.isArray(list) ? list : []).map((x) => x.plain_text ?? x.text?.content ?? "").join("");
}

function toList(v) {
  if (Array.isArray(v)) return v;
  if (typeof v === "string") return v.split(",").map((s) => s.trim()).filter(Boolean);
  return v === null || v === undefined || v === "" ? [] : [v];
}

/* ── SHAPE: the database's live schema ─────────────────────────────────── */

/** GET the database and return its properties as a flat list (name · key · type · options). */
export async function fetchSchema(settings) {
  const db = await call(settings, "GET", `/v1/databases/${encodeURIComponent(settings.database)}`);
  const properties = [];
  for (const [name, p] of Object.entries(db.properties ?? {})) {
    const type = p?.type ?? "unknown";
    const entry = { name, key: norm(name), type, writable: WRITABLE.has(type) };
    if (type === "select" || type === "multi_select" || type === "status") {
      entry.options = (p[type]?.options ?? []).map((o) => o.name);
    }
    properties.push(entry);
  }
  return { id: db.id ?? settings.database, title: plainRich(db.title), url: db.url ?? null, properties };
}

/** key → property, plus the title as `name`, plus the agent's spec.aliases. */
function buildLookup(schema, spec) {
  const by = new Map();
  for (const p of schema.properties) by.set(p.key, p);
  const title = schema.properties.find((p) => p.type === "title");
  if (title && !by.has("name")) by.set("name", title);
  for (const [alias, target] of Object.entries(spec.aliases ?? {})) {
    const prop = by.get(norm(target)) ?? schema.properties.find((p) => norm(p.name) === norm(target));
    if (prop) by.set(norm(alias), prop);
  }
  return by;
}

function unknownFields(unknown, schema, spec) {
  const aliases = Object.keys(spec.aliases ?? {});
  return (
    `notion: '${unknown.join("' · '")}' — no such field in this database. ` +
    `fields: ${schema.properties.map((p) => p.key).join(" · ")}` +
    (aliases.length ? ` · aliases: ${aliases.join(" · ")}` : "") +
    ` (notion.schema lists types and options; notion.spec adds aliases)`
  );
}

/* ── value encoding / decoding, driven by the property TYPE ─────────────── */

function encodeProp(prop, value) {
  const t = prop.type;
  if (t === "title") return { title: rich(value ?? "") };
  if (t === "rich_text") return { rich_text: rich(value ?? "") };
  if (t === "number") {
    if (value === null || value === "") return { number: null };
    const n = Number(value);
    if (!Number.isFinite(n)) throw new Error(`notion: '${prop.name}' is a number — got ${JSON.stringify(value)}`);
    return { number: n };
  }
  if (t === "checkbox") return { checkbox: Boolean(value) };
  if (t === "select") return { select: value === null || value === "" ? null : { name: String(value) } };
  if (t === "status") return { status: value === null || value === "" ? null : { name: String(value) } };
  if (t === "multi_select") return { multi_select: toList(value).map((v) => ({ name: String(v) })) };
  if (t === "date") return { date: value === null || value === "" ? null : { start: String(value) } };
  if (t === "url") return { url: value === null || value === "" ? null : String(value) };
  if (t === "email") return { email: value === null || value === "" ? null : String(value) };
  if (t === "phone_number") return { phone_number: value === null || value === "" ? null : String(value) };
  if (t === "relation") return { relation: toList(value).map((v) => ({ id: String(v) })) };
  throw new Error(`notion: '${prop.name}' is a ${t} property — not writable here (notion.request reaches the raw API)`);
}

function decodeProp(p) {
  if (!p || typeof p !== "object") return null;
  switch (p.type) {
    case "title":
      return plainRich(p.title);
    case "rich_text":
      return plainRich(p.rich_text);
    case "number":
      return typeof p.number === "number" ? p.number : null;
    case "select":
      return p.select?.name ?? null;
    case "status":
      return p.status?.name ?? null;
    case "multi_select":
      return (p.multi_select ?? []).map((o) => o.name);
    case "date":
      return p.date?.start ?? null;
    case "checkbox":
      return Boolean(p.checkbox);
    case "url":
      return p.url ?? null;
    case "email":
      return p.email ?? null;
    case "phone_number":
      return p.phone_number ?? null;
    case "files":
      return (p.files ?? []).map((f) => ({
        name: f.name ?? null,
        url: f.type === "file" ? (f.file?.url ?? null) : (f.external?.url ?? null),
      }));
    case "relation":
      return (p.relation ?? []).map((r) => r.id);
    case "formula":
      return p.formula ? (p.formula[p.formula.type] ?? null) : null;
    case "rollup":
      return p.rollup ? (p.rollup[p.rollup.type] ?? null) : null;
    case "created_time":
      return p.created_time ?? null;
    case "last_edited_time":
      return p.last_edited_time ?? null;
    case "created_by":
      return p.created_by?.name ?? p.created_by?.id ?? null;
    case "last_edited_by":
      return p.last_edited_by?.name ?? p.last_edited_by?.id ?? null;
    case "unique_id":
      return p.unique_id ? `${p.unique_id.prefix ?? ""}${p.unique_id.number ?? ""}` : null;
    default:
      return null;
  }
}

function decodeRow(page, schema) {
  const row = {
    id: page.id,
    url: page.url ?? null,
    created: page.created_time ?? null,
    edited: page.last_edited_time ?? null,
  };
  for (const p of schema.properties) row[p.key] = decodeProp(page.properties?.[p.name]);
  return row;
}

/** Upload one local image file into Notion; returns the file_upload id to attach. */
export async function uploadPhoto(settings, filePath) {
  const abs = resolve(String(filePath));
  if (!existsSync(abs) || !statSync(abs).isFile()) throw new Error(`notion: photo file not found at ${abs}`);
  const created = await call(settings, "POST", "/v1/file_uploads", {}, UPLOAD_VERSION);
  const uploadId = created.id;
  if (!uploadId) throw new Error("notion: file upload creation returned no id");
  const bytes = readFileSync(abs);
  const form = new FormData();
  form.append("file", new Blob([bytes], { type: MIME[extname(abs).toLowerCase()] ?? "application/octet-stream" }), basename(abs));
  const sent = await call(settings, "POST", `/v1/file_uploads/${encodeURIComponent(uploadId)}/send`, form, UPLOAD_VERSION);
  if (sent.status && sent.status !== "uploaded") throw new Error(`notion: photo upload state is '${sent.status}' (expected 'uploaded')`);
  return uploadId;
}

/** A files property: an http(s) URL becomes an external file; a local path is uploaded. */
async function encodeFiles(settings, prop, value) {
  if (value === null || value === undefined || value === "") return { files: [] };
  const files = [];
  for (const item of toList(value)) {
    if (typeof item !== "string" || !item.trim()) continue;
    if (/^https?:\/\//i.test(item)) {
      let name = "file";
      try {
        name = decodeURIComponent(basename(new URL(item).pathname)) || name;
      } catch {
        /* keep the default name */
      }
      files.push({ type: "external", name, external: { url: item } });
    } else if (existsSync(resolve(item))) {
      const uploadId = await uploadPhoto(settings, item);
      files.push({ type: "file_upload", file_upload: { id: uploadId } });
    } else {
      throw new Error(`notion: '${prop.name}' needs a local file path or an http(s) URL — ${JSON.stringify(item).slice(0, 80)}`);
    }
  }
  return { files };
}

/** Turn tool args into Notion `properties` for the live schema. */
async function propertiesFromArgs(settings, schema, spec, args, { skip = [], applyDefaults = false, generateItemId = false } = {}) {
  const lookup = buildLookup(schema, spec);
  const chosen = new Map(); // property name → value
  const unknown = [];
  for (const [k, v] of Object.entries(args ?? {})) {
    if (skip.includes(k) || v === undefined) continue;
    const prop = lookup.get(norm(k));
    if (!prop) {
      unknown.push(k);
      continue;
    }
    chosen.set(prop.name, v);
  }
  if (unknown.length) throw new Error(unknownFields(unknown, schema, spec));
  if (applyDefaults) {
    for (const [k, v] of Object.entries(spec.defaults ?? {})) {
      const prop = lookup.get(norm(k)) ?? schema.properties.find((p) => norm(p.name) === norm(k));
      if (prop && !chosen.has(prop.name)) chosen.set(prop.name, v);
    }
  }
  if (generateItemId) {
    const itemId = schema.properties.find((p) => p.key === "itemid");
    if (itemId && itemId.type === "rich_text" && !chosen.has(itemId.name)) {
      chosen.set(itemId.name, `wb-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`);
    }
  }
  const properties = {};
  for (const [name, v] of chosen) {
    const prop = schema.properties.find((p) => p.name === name);
    if (prop.type === "files") properties[name] = await encodeFiles(settings, prop, v);
    else properties[name] = encodeProp(prop, v);
  }
  return properties;
}

/* ── rows ──────────────────────────────────────────────────────────────── */

async function queryAllPages(settings) {
  const out = [];
  let cursor;
  for (let guard = 0; guard < 40; guard += 1) {
    const body = { page_size: 100, ...(cursor ? { start_cursor: cursor } : {}) };
    const page = await call(settings, "POST", `/v1/databases/${encodeURIComponent(settings.database)}/query`, body);
    for (const p of page.results ?? []) out.push(p);
    if (!page.has_more || !page.next_cursor) break;
    cursor = page.next_cursor;
  }
  return out;
}

async function queryAllRows(settings, schema) {
  return (await queryAllPages(settings)).map((p) => decodeRow(p, schema));
}

async function findRow(settings, schema, spec, ref) {
  const key = str(ref);
  if (!key) throw new Error("notion: which row? give id — a page id, the item id, or the exact title");
  if (/^[0-9a-f]{8}-?[0-9a-f]{4}-?[0-9a-f]{4}-?[0-9a-f]{4}-?[0-9a-f]{12}$/i.test(key)) return { pageId: key };
  const rows = await queryAllRows(settings, schema);
  const lower = key.toLowerCase();
  const idProp = schema.properties.find((p) => p.key === "itemid");
  if (idProp) {
    const hit = rows.find((r) => String(r[idProp.key] ?? "").toLowerCase() === lower);
    if (hit) return { pageId: hit.id, row: hit };
  }
  const title = schema.properties.find((p) => p.type === "title");
  const tk = title?.key ?? "name";
  const exact = rows.find((r) => String(r[tk] ?? "").toLowerCase() === lower);
  if (exact) return { pageId: exact.id, row: exact };
  const near = rows.filter((r) => String(r[tk] ?? "").toLowerCase().includes(lower));
  if (near.length === 1) return { pageId: near[0].id, row: near[0] };
  if (near.length > 1) {
    throw new Error(`notion: '${key}' matches ${near.length} rows — say which: ${near.slice(0, 6).map((r) => r[tk]).join(" · ")}`);
  }
  throw new Error(`notion: no row matches '${key}'`);
}

function equalsValue(rowValue, want) {
  if (rowValue === null || rowValue === undefined) return false;
  const w = String(want).toLowerCase();
  if (Array.isArray(rowValue)) return rowValue.some((v) => String(typeof v === "object" ? JSON.stringify(v) : v).toLowerCase() === w);
  if (typeof rowValue === "object") return JSON.stringify(rowValue).toLowerCase().includes(w);
  return String(rowValue).toLowerCase() === w;
}

/* ── the agent's spec (STORE) ───────────────────────────────────────────── */

function specView(settings) {
  return {
    file: settings.file ?? null,
    database: settings.database,
    aliases: settings.spec.aliases,
    defaults: settings.spec.defaults,
    conventions: settings.spec.conventions,
  };
}

/** A Notion database id, dashed or bare, or a Notion URL ending in one. */
export function parseDatabaseId(input) {
  const s = str(input);
  const bare = s.replace(/-/g, "");
  const m = bare.match(/([0-9a-f]{32})$/i);
  if (!m) throw new Error(`notion: '${s}' is not a database id (32 hex chars, dashed or bare, or a Notion URL ending in one)`);
  const h = m[1].toLowerCase();
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

function writeSettingsFile(file, raw) {
  writeFileSync(file, `${JSON.stringify(raw, null, 2)}\n`, { mode: 0o600 });
}

/* ── LOGIC: import-checked replace of this module ───────────────────────── */

async function importCheck(file) {
  const url = `${pathToFileURL(file).href}?t=${Date.now()}`;
  const mod = await import(url);
  const impl = mod && typeof mod.create === "function" ? mod : mod?.default;
  if (!impl || typeof impl.create !== "function") throw new Error("the module exports no create()");
  const made = impl.create({});
  const list = Array.isArray(made) ? made : [made];
  for (const t of list) {
    if (!t || typeof t.name !== "string" || typeof t.run !== "function") throw new Error("create() returned something that is not a tool");
  }
  return list.map((t) => t.name);
}

/* ── the tools ─────────────────────────────────────────────────────────── */

export function create(options = {}) {
  const opts = { ...options };
  const settings = () => loadSettings(opts);
  const liveSchema = async () => {
    const s = settings();
    return { s, schema: await fetchSchema(s) };
  };

  const schemaTool = {
    name: "notion.schema",
    family: "remember",
    description:
      "The live shape of the Notion database the tool is pointed at: every field (key · name · type · select options · writable), plus the current spec (database · aliases · defaults · conventions). Read this before writing when you don't know the fields — the schema is read from Notion on every call, so a field added in Notion appears here with no code change.",
    parameters: { type: "object", properties: {} },
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.schema" });
      const { s, schema } = await liveSchema();
      return {
        ok: true,
        database: { id: schema.id, title: schema.title, url: schema.url },
        fields: schema.properties,
        spec: specView(s),
        amend: "notion.spec changes the database / aliases / defaults / conventions; notion.request reaches the whole Notion API; notion.logic reads and rewrites this tool's own code",
      };
    },
  };

  const query = {
    name: "notion.query",
    family: "remember",
    description:
      "Read rows from the Notion database (fields per notion.schema). `query` = a text fragment matched across every text field; any other field key (or a `filter` object) is an equality filter, e.g. {status:'lent out'} or {category:'tools'}. `limit` caps the rows returned (default 20, max 100).",
    parameters: {
      type: "object",
      properties: {
        query: { type: "string", description: "text fragment matched across the row's text fields" },
        filter: { type: "object", description: "equality filters: { fieldKey: value, … }" },
        limit: { type: "number", description: "how many rows to return (default 20, max 100)" },
      },
    },
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.query" });
      const { s, schema } = await liveSchema();
      const lookup = buildLookup(schema, s.spec);
      const rows = await queryAllRows(s, schema);
      const filters = [];
      if (args.filter && typeof args.filter === "object" && !Array.isArray(args.filter)) filters.push(...Object.entries(args.filter));
      for (const [k, v] of Object.entries(args)) {
        if (["query", "limit", "filter"].includes(k) || v === undefined || v === null || v === "") continue;
        filters.push([k, v]);
      }
      const resolved = filters.map(([k, v]) => {
        const prop = lookup.get(norm(k));
        if (!prop) throw new Error(unknownFields([k], schema, s.spec));
        return [prop.key, v];
      });
      let out = rows;
      for (const [key, want] of resolved) out = out.filter((r) => equalsValue(r[key], want));
      const q = str(args.query).toLowerCase();
      if (q) {
        out = out.filter((r) =>
          Object.entries(r).some(([k, v]) => {
            if (k === "id" || k === "url" || k === "created" || k === "edited") return false;
            const text = Array.isArray(v) ? v.map((x) => (typeof x === "object" ? JSON.stringify(x) : String(x))).join(" ") : String(v ?? "");
            return text.toLowerCase().includes(q);
          }),
        );
      }
      const asked = Number(args.limit);
      const limit = Number.isFinite(asked) && asked > 0 ? Math.min(Math.floor(asked), 100) : 20;
      return { database: s.database, total: out.length, count: Math.min(out.length, limit), items: out.slice(0, limit) };
    },
  };

  const add = {
    name: "notion.create",
    family: "remember",
    description:
      "Add ONE row to the Notion database. Give any fields the schema has (notion.schema lists them), e.g. {name:'…', category:'…', container:'…', location:'…', qty:2, status:'unsorted', notes:'…', photo:'/path/img.png'}. A files field takes a local image path (uploaded) or an http(s) URL. spec.defaults fill fields you leave out; a select option that does not exist yet is created in Notion.",
    parameters: {
      type: "object",
      properties: {
        name: { type: "string", description: "the title (any fields the schema has may be passed by key)" },
        photo: { type: "string", description: "a local image path or an http(s) URL for a files field" },
      },
      additionalProperties: true,
    },
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.create" });
      const { s, schema } = await liveSchema();
      const properties = await propertiesFromArgs(s, schema, s.spec, args, { applyDefaults: true, generateItemId: true });
      const title = schema.properties.find((p) => p.type === "title");
      if (!title) throw new Error("notion: the database has no title property to name the row");
      const titleValues = Object.keys(properties);
      if (titleValues.length === 0) throw new Error(`notion: create needs at least ${title.key} (the title)`);
      const page = await call(s, "POST", "/v1/pages", { parent: { database_id: s.database }, properties });
      return { ok: true, saved: true, ...decodeRow(page, schema) };
    },
  };

  const update = {
    name: "notion.update",
    family: "remember",
    description:
      "Change fields of ONE existing row — found by page id, the item id, or the exact title (or a unique part of it) — and return the updated row. Give only the fields to change (any field the schema has; a files field takes a local image path or URL).",
    parameters: {
      type: "object",
      properties: {
        id: { type: "string", description: "the row to change: page id, item id, or exact title" },
      },
      additionalProperties: true,
    },
    required: ["id"],
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.update" });
      const { s, schema } = await liveSchema();
      const { id: ref, ...changes } = args;
      const properties = await propertiesFromArgs(s, schema, s.spec, changes, {});
      if (Object.keys(properties).length === 0) throw new Error("notion: update gave no field to change");
      const target = await findRow(s, schema, s.spec, ref);
      const page = await call(s, "PATCH", `/v1/pages/${encodeURIComponent(target.pageId)}`, { properties });
      return { ok: true, saved: true, ...decodeRow(page, schema) };
    },
  };

  const specTool = {
    name: "notion.spec",
    family: "remember",
    description:
      "Read or amend the tool's own STORE spec: which database it writes to, your vocabulary for the fields (aliases like {'where':'Location'}), defaults applied on create ({'Status':'unsorted'}), and free-text conventions. action 'get' (default) reads it; 'patch' merges the keys you give; 'set' replaces the spec; 'reset' clears it. A database id is validated against Notion before it is saved.",
    parameters: {
      type: "object",
      properties: {
        action: { type: "string", description: "get · patch · set · reset (default get)" },
        database: { type: "string", description: "a database id (32 hex, dashed or bare) or a Notion URL ending in one" },
        aliases: { type: "object", description: "alias → field name or key, e.g. {'where':'Location','what kind':'Category'}" },
        defaults: { type: "object", description: "field → value applied on create when absent, e.g. {'Status':'unsorted'}" },
        conventions: { type: "string", description: "free text: how you name, categorize and place things" },
      },
    },
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.spec" });
      const action = (str(args.action) || "get").toLowerCase();
      const s = settings();
      if (action === "get") return { ok: true, ...specView(s) };
      if (!["patch", "set", "reset"].includes(action)) {
        throw new Error(`notion: unknown notion.spec action '${action}' — get · patch · set · reset`);
      }
      if (!s.file) {
        throw new Error(
          "notion: no spec file to write — put the settings file at ~/.skysuit/data/notion.json first ({\"token\":\"ntn_…\",\"database\":\"<id>\"})",
        );
      }
      const raw = readJsonFile(s.file);
      let database = s.database;
      if (action === "reset") {
        raw.spec = {};
        writeSettingsFile(s.file, raw);
        const after = settings();
        return { ok: true, saved: true, reset: true, ...specView(after) };
      }
      const nextSpec =
        action === "patch"
          ? {
              aliases: { ...s.spec.aliases, ...(args.aliases && typeof args.aliases === "object" ? args.aliases : {}) },
              defaults: { ...s.spec.defaults, ...(args.defaults && typeof args.defaults === "object" ? args.defaults : {}) },
              conventions: typeof args.conventions === "string" ? args.conventions : s.spec.conventions,
            }
          : {
              aliases: args.aliases && typeof args.aliases === "object" ? args.aliases : {},
              defaults: args.defaults && typeof args.defaults === "object" ? args.defaults : {},
              conventions: typeof args.conventions === "string" ? args.conventions : "",
            };
      if (args.database !== undefined) database = parseDatabaseId(args.database);
      const schema = await fetchSchema({ ...s, database });
      // resolve aliases + defaults to real fields so the spec can't silently drift
      const resolvedAliases = {};
      const unresolvedAliases = [];
      for (const [alias, target] of Object.entries(nextSpec.aliases)) {
        const prop = schema.properties.find((p) => norm(p.name) === norm(target) || p.key === norm(target));
        if (prop) resolvedAliases[alias] = prop.name;
        else unresolvedAliases.push(alias);
      }
      if (unresolvedAliases.length) {
        throw new Error(
          `notion: alias(es) ${unresolvedAliases.join(", ")} point at no field — fields: ${schema.properties.map((p) => p.name).join(" · ")}`,
        );
      }
      const resolvedDefaults = {};
      const unresolvedDefaults = [];
      for (const [k, v] of Object.entries(nextSpec.defaults)) {
        const prop = schema.properties.find((p) => norm(p.name) === norm(k) || p.key === norm(k));
        if (prop) resolvedDefaults[prop.name] = v;
        else unresolvedDefaults.push(k);
      }
      if (unresolvedDefaults.length) {
        throw new Error(
          `notion: default(s) ${unresolvedDefaults.join(", ")} name no field — fields: ${schema.properties.map((p) => p.name).join(" · ")}`,
        );
      }
      raw.database = database;
      raw.spec = { aliases: resolvedAliases, defaults: resolvedDefaults, conventions: nextSpec.conventions };
      writeSettingsFile(s.file, raw);
      const after = settings();
      return {
        ok: true,
        saved: true,
        ...specView(after),
        databaseTitle: schema.title,
        fields: schema.properties.map((p) => p.key),
      };
    },
  };

  const request = {
    name: "notion.request",
    family: "remember",
    description:
      "The escape hatch: call any Notion API endpoint with the configured token attached. method GET · POST · PATCH · DELETE (default GET); path like '/v1/databases/<id>/query' or 'v1/pages/<id>' (the /v1 prefix is added if missing); body is the JSON body; version overrides Notion-Version (default 2022-06-28; file uploads use 2025-09-03). Returns the raw JSON.",
    parameters: {
      type: "object",
      properties: {
        method: { type: "string", description: "GET · POST · PATCH · DELETE (default GET)" },
        path: { type: "string", description: "e.g. /v1/databases/<id>/query or /v1/search" },
        body: { description: "JSON body (object or JSON string)" },
        version: { type: "string", description: "Notion-Version override (default 2022-06-28)" },
      },
      required: ["path"],
    },
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.request" });
      const s = settings();
      const method = (str(args.method) || "GET").toUpperCase();
      if (!["GET", "POST", "PATCH", "DELETE"].includes(method)) throw new Error(`notion: request method must be GET · POST · PATCH · DELETE — got '${method}'`);
      let path = str(args.path);
      if (!path) throw new Error("notion: request needs a path (e.g. /v1/search)");
      if (/^https?:\/\//i.test(path)) {
        const u = new URL(path);
        if (u.hostname !== "api.notion.com") throw new Error(`notion: request path must be a Notion API path on api.notion.com — got ${u.hostname}`);
        path = u.pathname + u.search;
      }
      if (path.includes("..")) throw new Error("notion: request path may not contain '..'");
      if (!path.startsWith("/")) path = `/${path}`;
      if (!path.startsWith("/v1/")) path = `/v1${path}`;
      let body = args.body;
      if (typeof body === "string") {
        try {
          body = JSON.parse(body);
        } catch {
          throw new Error("notion: request body is a string but not JSON");
        }
      }
      const version = str(args.version) || VERSION;
      return await call(s, method, path, method === "GET" || method === "DELETE" ? undefined : (body ?? {}), version);
    },
  };

  const logic = {
    name: "notion.logic",
    family: "remember",
    description:
      "Read or rewrite this plugin's own code (the LOGIC layer — plain JS in the agent's plugin dir). action 'get' (default) returns the source in a char window (offset · maxChars, default 4000); 'set' replaces it with the full `code` (import-checked in a copy first; the current file is kept as index.bak-<ms>.mjs; a broken module is refused and the old code stays); 'revert' restores the newest backup. A changed tool is live after the next app/host restart.",
    parameters: {
      type: "object",
      properties: {
        action: { type: "string", description: "get · set · revert (default get)" },
        offset: { type: "number", description: "get: char offset into the source (default 0)" },
        maxChars: { type: "number", description: "get: how many chars to return (default 4000, max 8000)" },
        code: { type: "string", description: "set: the full module source (export id · export create(options) → tools)" },
      },
    },
    async run(args, ctx) {
      ctx?.record?.({ kind: "tool", name: "notion.logic" });
      const action = (str(args.action) || "get").toLowerCase();
      if (action === "get") {
        const code = readFileSync(SELF, "utf8");
        const offset = Math.max(0, Math.floor(Number(args.offset) || 0));
        const maxChars = Math.min(8000, Math.max(200, Math.floor(Number(args.maxChars) || 4000)));
        const slice = code.slice(offset, offset + maxChars);
        const next = offset + slice.length;
        return { file: SELF, chars: code.length, offset, code: slice, more: next < code.length ? next : null };
      }
      if (action === "set") {
        const code = typeof args.code === "string" ? args.code : "";
        if (code.length < 200) throw new Error("notion: logic set needs the full module source in `code` (read it first with notion.logic get)");
        if (existsSync(SELF)) {
          try {
            statSync(SELF);
          } catch {
            /* ignore */
          }
        }
        const stamp = Date.now();
        const next = join(HERE, `index.next-${stamp}.mjs`);
        writeFileSync(next, code);
        let names;
        try {
          names = await importCheck(next);
        } catch (err) {
          try {
            unlinkSync(next);
          } catch {
            /* ignore */
          }
          throw new Error(`notion: the new code did not load — current code kept. ${err instanceof Error ? err.message : String(err)}`);
        }
        const backup = join(HERE, `index.bak-${stamp}.mjs`);
        copyFileSync(SELF, backup);
        copyFileSync(next, SELF);
        try {
          unlinkSync(next);
        } catch {
          /* ignore */
        }
        return {
          ok: true,
          saved: true,
          tools: names,
          backup,
          reload: "the host imports plugin code at start — restart Skysuit (or its hostd) to load the amended tool",
        };
      }
      if (action === "revert") {
        const backups = readdirSync(HERE)
          .filter((f) => /^index\.bak-\d+\.mjs$/.test(f))
          .sort();
        if (!backups.length) throw new Error("notion: no index.bak-*.mjs backup to revert to");
        const from = join(HERE, backups[backups.length - 1]);
        const code = readFileSync(from, "utf8");
        const probe = join(HERE, `index.next-${Date.now()}.mjs`);
        writeFileSync(probe, code);
        try {
          await importCheck(probe);
        } finally {
          try {
            unlinkSync(probe);
          } catch {
            /* ignore */
          }
        }
        copyFileSync(from, SELF);
        return { ok: true, revertedFrom: from, reload: "the host imports plugin code at start — restart Skysuit (or its hostd) to load the restored tool" };
      }
      throw new Error(`notion: unknown notion.logic action '${action}' — get · set · revert`);
    },
  };

  return [schemaTool, query, add, update, specTool, request, logic];
}

export default { id, create };
