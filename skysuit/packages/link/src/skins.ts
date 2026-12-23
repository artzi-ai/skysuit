import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { CONFIG_FILENAME, loadConfig } from "@skysuit/config";
import { loadSkins } from "@skysuit/skins";
import type { SkinManifest } from "@skysuit/contracts";
import { parseSkinIds, type SkinPickFile } from "./state.js";

/**
 * THE SKIN DECK — what the iPhone's Settings screen shows and sets.
 *
 * The skin is the MAC's (it comes from the computer), and the wearer can change
 * it from the iPhone too. The link is a door,
 * not a store: reading the deck is the same pool the Mac app loads
 * (`loadSkinPool` in state.ts — examples first, `skins/` overrides), and
 * setting a skin writes the SAME `<data>/skin-pick.json` the Mac app's menu
 * writes; the Mac app watches that file (AppController.reloadSkinPick) and
 * hot-swaps its own suit to it, so both screens change together.
 */

export interface SkinChoice {
  id: string;
  name: string;
  description?: string;
}

export interface SkinDeck {
  /** the skin the Mac is wearing right now (a mix is "a+b"; else config identity.skin) */
  active: string;
  /** every installed skin — the user's `skins/` dir over the shipped examples */
  skins: SkinChoice[];
}

export function skinPool(root: string): Map<string, SkinManifest> {
  const pool = new Map<string, SkinManifest>();
  for (const [id, skin] of loadSkins(resolve(root, "skysuit", "packages", "skins", "examples"))) pool.set(id, skin);
  for (const [id, skin] of loadSkins(resolve(root, "skins"))) pool.set(id, skin);
  return pool;
}

/** The skin the Mac is wearing: the pick file wins, else the config default. */
export function readActiveSkinId(root: string, dataDir: string): string {
  try {
    const pick = (readPickFile(dataDir)?.skin ?? "").trim();
    if (pick) return pick;
    const config = loadConfig(resolve(root, "config", CONFIG_FILENAME)).config.identity.skin ?? "";
    return config.trim() || "default";
  } catch {
    return "default";
  }
}

function readPickFile(dataDir: string): SkinPickFile | null {
  try {
    const raw = readFileSync(join(dataDir, "skin-pick.json"), "utf8");
    const obj = JSON.parse(raw) as unknown;
    return typeof obj === "object" && obj !== null ? (obj as SkinPickFile) : null;
  } catch {
    return null;
  }
}

/** The settings screen's deck: the active skin id + every installed skin, sorted by name. */
export function listSkins(root: string, dataDir: string): SkinDeck {
  const pool = skinPool(root);
  const skins: SkinChoice[] = [...pool.values()]
    .map((s) => ({ id: s.id, name: s.name || s.id, ...(s.description ? { description: s.description } : {}) }))
    .sort((a, b) => a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
  return { active: readActiveSkinId(root, dataDir), skins };
}

/**
 * Set the Mac's active skin from the phone: validate the first id of the mix
 * exists in the pool, then write `<data>/skin-pick.json` atomically ({skin: id}).
 * Returns the deck after the write; throws when no such skin is installed.
 */
export function setActiveSkin(root: string, dataDir: string, skin: string, now: Date = new Date()): SkinDeck & { at: string } {
  const mix = skin.trim();
  const ids = parseSkinIds(mix);
  if (ids.length === 0) throw new Error("skin needs an id");
  const pool = skinPool(root);
  const missing = ids.filter((id) => !pool.has(id));
  if (missing.length > 0) throw new Error(`unknown skin ${missing.join(", ")} — installed: ${[...pool.keys()].sort().join(", ")}`);
  const gate: SkinPickFile & { at: string } = { skin: ids.join("+"), at: now.toISOString() };
  const path = join(dataDir, "skin-pick.json");
  mkdirSync(dataDir, { recursive: true });
  const tmp = `${path}.tmp-${process.pid}-${Math.random().toString(36).slice(2, 8)}`;
  writeFileSync(tmp, JSON.stringify(gate));
  renameSync(tmp, path);
  return { ...listSkins(root, dataDir), at: gate.at };
}
