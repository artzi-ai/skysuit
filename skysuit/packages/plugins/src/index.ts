import { existsSync, readdirSync, readFileSync, realpathSync } from "node:fs";
import { join, resolve, sep } from "node:path";
import { pathToFileURL } from "node:url";

/**
 * The ONE plugin manifest shape, shared by every plugin spot (driver · model ·
 * skin · tool): a directory `plugins/<name>/` holding `plugin.json` and the ES
 * module entry it names.
 *
 * ```json
 * { "id": "<id>", "kind": "driver | model | skin | tool", "entry": "./index.mjs", "description": "..." }
 * ```
 *
 * Each spot owns its own loader + registry on top of this reader
 * (`@skysuit/drivers`, `@skysuit/models`, `@skysuit/agent`) — the manifest
 * is shared so one `plugins/` directory holds every kind side by side and each
 * registry ignores the kinds it does not own.
 */
export type PluginKind = "driver" | "model" | "skin" | "tool";

export const PLUGIN_KINDS: readonly PluginKind[] = ["driver", "model", "skin", "tool"];

export interface PluginManifest {
  id: string;
  kind: PluginKind;
  entry?: string;
  description?: string;
}

/** Read and validate `plugin.json` at the root of a plugin directory. */
export function readPluginManifest(dir: string): PluginManifest {
  const file = join(dir, "plugin.json");
  if (!existsSync(file)) throw new Error(`${dir}: no plugin.json`);
  const raw = JSON.parse(readFileSync(file, "utf8")) as Partial<PluginManifest>;
  if (typeof raw.id !== "string" || !raw.id) throw new Error(`${file}: missing id`);
  if (!PLUGIN_KINDS.includes(raw.kind as PluginKind)) {
    throw new Error(`${file}: kind must be ${PLUGIN_KINDS.join(" | ")}`);
  }
  return { id: raw.id, kind: raw.kind as PluginKind, entry: raw.entry, description: raw.description };
}

export interface PluginDir {
  /** absolute-or-relative path of the plugin directory */
  dir: string;
  manifest: PluginManifest;
}

/**
 * Scan a plugins directory and return every plugin whose manifest names `kind`
 * (or every plugin when `kind` is omitted). Missing directory ⇒ `[]`.
 * Sorted by id so load order is deterministic.
 */
export function scanPlugins(pluginsDir: string, kind?: PluginKind): PluginDir[] {
  if (!existsSync(pluginsDir)) return [];
  const found: PluginDir[] = [];
  for (const entry of readdirSync(pluginsDir, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const dir = join(pluginsDir, entry.name);
    if (!existsSync(join(dir, "plugin.json"))) continue;
    const manifest = readPluginManifest(dir);
    if (kind && manifest.kind !== kind) continue;
    found.push({ dir, manifest });
  }
  return found.sort((a, b) => a.manifest.id.localeCompare(b.manifest.id));
}

/**
 * Import the ES module entry a manifest names (`entry ?? "./index.mjs"`).
 *
 * The entry must resolve (after symlinks) INSIDE the plugin's own directory: a
 * manifest's `entry` is data, and `../` or a symlink pointing out of the plugin
 * directory would otherwise import arbitrary code with the host's privileges.
 */
export async function importPluginEntry(dir: string, manifest: PluginManifest): Promise<unknown> {
  const named = manifest.entry ?? "./index.mjs";
  const entryPath = resolve(dir, named);
  if (!existsSync(entryPath)) throw new Error(`${dir}: plugin entry '${named}' not found`);
  let realDir: string;
  let realEntry: string;
  try {
    realDir = realpathSync(dir);
    realEntry = realpathSync(entryPath);
  } catch (err) {
    throw new Error(`${dir}: plugin entry '${named}' cannot be resolved — ${err instanceof Error ? err.message : String(err)}`, { cause: err });
  }
  const inside = realDir.endsWith(sep) ? realDir : `${realDir}${sep}`;
  if (realEntry !== realDir && !realEntry.startsWith(inside)) {
    throw new Error(`${dir}: plugin entry '${named}' resolves outside the plugin directory (${realEntry}) — refused`);
  }
  return import(pathToFileURL(entryPath).href);
}

/**
 * The module implementation a plugin spot expects: an object exporting
 * `create(options?)`. A module may export it as named exports (`export const id`,
 * `export function create`) or as a default export.
 */
export function pluginImpl<T extends { create: (options?: Record<string, unknown>) => unknown }>(
  mod: unknown,
): T | undefined {
  const named = mod as Partial<T> | undefined;
  if (named && typeof named.create === "function") return named as T;
  const byDefault = (mod as { default?: Partial<T> } | undefined)?.default;
  if (byDefault && typeof byDefault.create === "function") return byDefault as T;
  return undefined;
}
