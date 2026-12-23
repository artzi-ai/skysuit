import { resolve } from "node:path";
import type { SkinManifest, SkinVoice, SkysuitConfig } from "@skysuit/contracts";
import { loadSkins, mixSkins } from "@skysuit/skins";

/**
 * THE SKIN THE HOST WEARS (a skin can give the agent its own synthesized
 * voice). A skin is not a dumb palette — it carries looks, states, actions,
 * behaviours AND a voice (`SkinManifest.voice`: macOS `say` voice · rate ·
 * pitch). The host reads the active skin the same way the Mac app does —
 * `config.identity.skin` is one id or an "a+b" mix list — and `voice.speak`
 * speaks in that skin's voice through `sayArguments`.
 *
 * An unknown id, a broken skin file or a skin with no voice block is never an
 * error: the host just falls back to its default `say` voice.
 */

/** The pool the app also reads: `skysuit/packages/skins/examples` under the root + the config's skins dir. */
export function skinPool(root: string, config: SkysuitConfig): Map<string, SkinManifest> {
  const pool = new Map<string, SkinManifest>();
  const dirs = [resolve(root, "skysuit/packages/skins/examples"), resolve(root, config.directories.skins)];
  for (const dir of dirs) {
    try {
      for (const [id, skin] of loadSkins(dir)) pool.set(id, skin);
    } catch {
      // one malformed skin must never stop a turn — the pool keeps what loaded
    }
  }
  return pool;
}

/** The active skin for `config.identity.skin` (one id or an "a+b" mix), else undefined. */
export function resolveActiveSkin(root: string, config: SkysuitConfig): SkinManifest | undefined {
  const ids = config.identity.skin
    .split("+")
    .map((s) => s.trim())
    .filter(Boolean);
  const pool = skinPool(root, config);
  const base = ids[0] ? pool.get(ids[0]) : undefined;
  if (!base) return undefined;
  const layers = ids
    .slice(1)
    .map((id) => pool.get(id))
    .filter((skin): skin is SkinManifest => skin !== undefined);
  return layers.length > 0 ? mixSkins(base, ...layers) : base;
}

/** The voice the active skin declares — undefined when it declares none. */
export function resolveSkinVoice(root: string, config: SkysuitConfig): SkinVoice | undefined {
  return resolveActiveSkin(root, config)?.voice;
}
