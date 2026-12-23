import { existsSync, readdirSync, readFileSync, watch, type FSWatcher } from "node:fs";
import { join } from "node:path";
import type { SkinFace, SkinManifest, SkinSlot, SkinVoice } from "@skysuit/contracts";

/** Validate a skin's optional `voice` block; a wrong type is refused by name. */
export function validateVoice(raw: unknown, source = "skin"): SkinVoice | undefined {
  if (raw === undefined) return undefined;
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) throw new Error(`${source}: voice must be an object`);
  const v = raw as Record<string, unknown>;
  if (v.engine !== undefined && v.engine !== "say" && v.engine !== "chatterbox" && v.engine !== "bridge") {
    throw new Error(`${source}: voice.engine must be "say", "chatterbox" or "bridge"`);
  }
  if (v.voice !== undefined && (typeof v.voice !== "string" || !v.voice)) {
    throw new Error(`${source}: voice.voice must be a non-empty string`);
  }
  if (v.url !== undefined && (typeof v.url !== "string" || !v.url)) {
    throw new Error(`${source}: voice.url must be a non-empty string`);
  }
  if (v.say !== undefined && (typeof v.say !== "string" || !v.say)) throw new Error(`${source}: voice.say must be a non-empty string`);
  if (v.rate !== undefined && (typeof v.rate !== "number" || !Number.isFinite(v.rate) || v.rate <= 0)) {
    throw new Error(`${source}: voice.rate must be a positive number`);
  }
  if (v.pitch !== undefined && (typeof v.pitch !== "number" || !Number.isFinite(v.pitch))) {
    throw new Error(`${source}: voice.pitch must be a number`);
  }
  return {
    ...(v.engine !== undefined ? { engine: v.engine as SkinVoice["engine"] } : {}),
    ...(v.say !== undefined ? { say: v.say as string } : {}),
    ...(v.rate !== undefined ? { rate: v.rate as number } : {}),
    ...(v.pitch !== undefined ? { pitch: v.pitch as number } : {}),
    ...(v.voice !== undefined ? { voice: v.voice as string } : {}),
    ...(v.url !== undefined ? { url: v.url as string } : {}),
  };
}

/** Validate a skin's optional `slot` block (the avatar slot the face is drawn in); a wrong type is refused by name. */
export function validateSlot(raw: unknown, source = "skin"): SkinSlot | undefined {
  if (raw === undefined) return undefined;
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) throw new Error(`${source}: slot must be an object`);
  const s = raw as Record<string, unknown>;
  if (s.width !== undefined) {
    if (typeof s.width === "number") {
      if (!Number.isFinite(s.width) || s.width <= 0) throw new Error(`${source}: slot.width must be a positive number or "notch"`);
    } else if (s.width !== "notch") {
      throw new Error(`${source}: slot.width must be a positive number or "notch"`);
    }
  }
  if (s.span !== undefined) {
    if (typeof s.span !== "number" || !Number.isFinite(s.span) || s.span <= 0) {
      throw new Error(`${source}: slot.span must be a positive number`);
    }
  }
  return {
    ...(s.width !== undefined ? { width: s.width as SkinSlot["width"] } : {}),
    ...(s.span !== undefined ? { span: s.span as number } : {}),
  };
}

/** Validate a skin's optional `face` block (its own face artwork); a wrong type is refused by name. */
export function validateFace(raw: unknown, source = "skin"): SkinFace | undefined {
  if (raw === undefined) return undefined;
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) throw new Error(`${source}: face must be an object`);
  const f = raw as Record<string, unknown>;
  if (typeof f.image !== "string" || !f.image) throw new Error(`${source}: face.image must be a non-empty string`);
  if (f.idle !== undefined && (typeof f.idle !== "string" || !f.idle)) {
    throw new Error(`${source}: face.idle must be a non-empty string`);
  }
  if (f.idleSpan !== undefined && (typeof f.idleSpan !== "number" || !Number.isFinite(f.idleSpan) || f.idleSpan <= 0)) {
    throw new Error(`${source}: face.idleSpan must be a positive number`);
  }
  if (f.expand !== undefined && typeof f.expand !== "boolean") {
    throw new Error(`${source}: face.expand must be a boolean`);
  }
  let states: Record<string, string> | undefined;
  if (f.states !== undefined) {
    if (typeof f.states !== "object" || f.states === null || Array.isArray(f.states)) {
      throw new Error(`${source}: face.states must be an object`);
    }
    states = {};
    for (const [k, v] of Object.entries(f.states as Record<string, unknown>)) {
      if (typeof v !== "string" || !v) throw new Error(`${source}: face.states.${k} must be a non-empty string`);
      states[k] = v;
    }
  }
  return {
    image: f.image,
    ...(states !== undefined ? { states } : {}),
    ...(f.idle !== undefined ? { idle: f.idle as string } : {}),
    ...(f.idleSpan !== undefined ? { idleSpan: f.idleSpan as number } : {}),
    ...(f.expand !== undefined ? { expand: f.expand as boolean } : {}),
  };
}

/** Validate a parsed skin.json. A bad manifest is refused by name, never defaulted. */
export function validateSkin(raw: unknown, source = "skin"): SkinManifest {
  if (typeof raw !== "object" || raw === null) throw new Error(`${source}: skin must be a JSON object`);
  const s = raw as Partial<SkinManifest>;
  if (typeof s.id !== "string" || !s.id) throw new Error(`${source}: missing id`);
  if (typeof s.name !== "string" || !s.name) throw new Error(`${source}: missing name`);
  if (typeof s.version !== "string" || !s.version) throw new Error(`${source}: missing version`);
  if (typeof s.palette !== "object" || s.palette === null) throw new Error(`${source}: missing palette`);
  const voice = validateVoice((raw as { voice?: unknown }).voice, source);
  const slot = validateSlot((raw as { slot?: unknown }).slot, source);
  const face = validateFace((raw as { face?: unknown }).face, source);
  return {
    id: s.id,
    name: s.name,
    version: s.version,
    ...(s.description ? { description: s.description } : {}),
    palette: s.palette,
    ...(s.states ? { states: s.states } : {}),
    ...(s.actions ? { actions: s.actions } : {}),
    ...(s.behaviours ? { behaviours: s.behaviours } : {}),
    ...(voice ? { voice } : {}),
    ...(slot ? { slot } : {}),
    ...(face ? { face } : {}),
  };
}

export function readSkinDir(dir: string): SkinManifest {
  const file = join(dir, "skin.json");
  if (!existsSync(file)) throw new Error(`${dir}: no skin.json`);
  return validateSkin(JSON.parse(readFileSync(file, "utf8")), file);
}

/** Load every `<dir>/<id>/skin.json` under a skins directory. */
export function loadSkins(skinsDir: string): Map<string, SkinManifest> {
  const out = new Map<string, SkinManifest>();
  if (!existsSync(skinsDir)) return out;
  for (const entry of readdirSync(skinsDir, { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const file = join(skinsDir, entry.name, "skin.json");
    if (!existsSync(file)) continue;
    const skin = validateSkin(JSON.parse(readFileSync(file, "utf8")), file);
    out.set(skin.id, skin);
  }
  return out;
}

/**
 * Mix skins in realtime: later layers override palette keys, states by
 * key, actions and behaviours by id; everything else is kept.
 */
export function mixSkins(base: SkinManifest, ...layers: SkinManifest[]): SkinManifest {
  if (layers.length === 0) return base;
  let palette = { ...base.palette };
  const states: NonNullable<SkinManifest["states"]> = { ...(base.states ?? {}) };
  const actions = new Map((base.actions ?? []).map((a) => [a.id, a]));
  const behaviours = new Map((base.behaviours ?? []).map((b) => [b.id, b]));
  // the voice: later layers override field by field (a layer with no voice keeps the base)
  let voice: SkinVoice | undefined = base.voice;
  // the avatar slot: the last layer that declares one wins (a slot-less layer keeps the base)
  let slot: SkinSlot | undefined = base.slot;
  // the face artwork: the last layer that names one wins
  let face: SkinFace | undefined = base.face;
  for (const layer of layers) {
    if (layer.voice) voice = { ...(voice ?? {}), ...layer.voice };
    if (layer.slot) slot = layer.slot;
    if (layer.face) face = layer.face;
    palette = { ...palette, ...layer.palette };
    for (const [k, v] of Object.entries(layer.states ?? {})) {
      states[k] = { look: { ...(states[k]?.look ?? {}), ...v.look } };
    }
    for (const a of layer.actions ?? []) actions.set(a.id, a);
    for (const b of layer.behaviours ?? []) behaviours.set(b.id, b);
  }
  return {
    id: `${base.id}+${layers.map((l) => l.id).join("+")}`,
    name: `${base.name} (mixed)`,
    version: base.version,
    palette,
    states,
    actions: [...actions.values()],
    behaviours: [...behaviours.values()],
    ...(voice ? { voice } : {}),
    ...(slot ? { slot } : {}),
    ...(face ? { face } : {}),
  };
}

/**
 * The live skin registry: the active id list, the resolved (mixed) skin, and
 * an optional directory watcher so a file edit hot-swaps the skin in place.
 */
export class SkinRegistry {
  private available = new Map<string, SkinManifest>();
  private activeIds: string[] = [];

  constructor(initial?: SkinManifest[]) {
    for (const s of initial ?? []) this.available.set(s.id, s);
  }

  add(skin: SkinManifest): void {
    this.available.set(skin.id, skin);
  }

  list(): string[] {
    return [...this.available.keys()];
  }

  /** Activate one skin, or a mix list (base first, then layers). */
  activate(ids: string | string[]): SkinManifest {
    const list = Array.isArray(ids) ? ids : [ids];
    if (list.length === 0) throw new Error("activate: no skin id given");
    for (const id of list) if (!this.available.has(id)) throw new Error(`skin '${id}' is not available — installed: ${this.list().join(", ")}`);
    this.activeIds = list;
    return this.resolve();
  }

  resolve(): SkinManifest {
    const ids = this.activeIds.length ? this.activeIds : [...this.available.keys()].slice(0, 1);
    const first = ids[0];
    if (!first) throw new Error("no skins installed");
    const base = this.available.get(first)!;
    return mixSkins(base, ...ids.slice(1).map((id) => this.available.get(id)!));
  }

  /** Watch a skins directory; every change reloads and re-resolves, then calls back. */
  watchDir(skinsDir: string, onChange: (resolved: SkinManifest) => void): () => void {
    let timer: NodeJS.Timeout | undefined;
    const watcher: FSWatcher = watch(skinsDir, { recursive: true }, () => {
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => {
        try {
          for (const [id, skin] of loadSkins(skinsDir)) this.available.set(id, skin);
          if (this.activeIds.length) onChange(this.resolve());
        } catch {
          // a half-written file is not an error state for the running skin; the next save retries
        }
      }, 150);
    });
    return () => {
      if (timer) clearTimeout(timer);
      watcher.close();
    };
  }
}
