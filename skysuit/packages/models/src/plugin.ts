import type { ModelPluginModule, ModelProvider } from "@skysuit/contracts";
import {
  importPluginEntry,
  pluginImpl,
  readPluginManifest,
  scanPlugins,
  type PluginManifest,
} from "@skysuit/plugins";

/**
 * The model plugin spot: a `plugins/<name>/plugin.json` with `kind: "model"` and
 * an ES module exporting `id` and `create(options?)` → `ModelProvider`.
 *
 * ```js
 * export const id = "my-model";
 * export function create(options = {}) {
 *   return { id, label: "My model", isConfigured: () => true, async complete(req) { ... } };
 * }
 * ```
 *
 * The three built-in providers (local · openrouter · gemini) stay in
 * `createProvider()`; a plugin is reached through a `ModelRegistry` the host
 * loads once with `loadDir("./plugins")`.
 */
export interface LoadedModelPlugin {
  manifest: PluginManifest;
  module: ModelPluginModule;
}

/** Validate the shape a model plugin's `create()` must return. */
export function assertModelProvider(value: unknown, id: string): ModelProvider {
  const p = value as Partial<ModelProvider> | undefined;
  if (
    !p ||
    typeof p.id !== "string" ||
    typeof p.label !== "string" ||
    typeof p.isConfigured !== "function" ||
    typeof p.complete !== "function"
  ) {
    throw new Error(`model plugin '${id}': create() must return a ModelProvider { id, label, isConfigured(), complete() }`);
  }
  return p as ModelProvider;
}

export async function loadModelPlugin(dir: string): Promise<LoadedModelPlugin> {
  const manifest = readPluginManifest(dir);
  if (manifest.kind !== "model") throw new Error(`${dir}: plugin kind is '${manifest.kind}', not 'model'`);
  const mod = await importPluginEntry(dir, manifest);
  const impl = pluginImpl<ModelPluginModule>(mod);
  if (!impl || typeof impl.id !== "string") {
    throw new Error(`${dir}: a model plugin must export id and create(options?)`);
  }
  return { manifest, module: impl };
}

export class ModelRegistry {
  private readonly plugins = new Map<string, ModelPluginModule>();

  /**
   * Scan a plugins directory and register every `kind: "model"` manifest it holds.
   * `options.enabled` — the plugin ids whose modules may be imported (a manifest not
   * listed is discovered and skipped WITHOUT importing its code). Omitted ⇒ all.
   */
  async loadDir(pluginsDir: string, options?: { enabled?: string[] }): Promise<string[]> {
    const allowed = Array.isArray(options?.enabled) ? new Set(options.enabled) : null;
    const loaded: string[] = [];
    for (const { dir, manifest } of scanPlugins(pluginsDir, "model")) {
      if (allowed && !allowed.has(manifest.id)) continue;
      const { module } = await loadModelPlugin(dir);
      this.plugins.set(module.id, module);
      loaded.push(module.id);
    }
    return loaded;
  }

  /** Register one already-loaded module (the programmatic registration door). */
  register(module: ModelPluginModule): void {
    this.plugins.set(module.id, module);
  }

  list(): string[] {
    return [...this.plugins.keys()];
  }

  has(id: string): boolean {
    return this.plugins.has(id);
  }

  /** Build a provider from a loaded plugin; refuses by name when it was never installed. */
  create(id: string, options: Record<string, unknown> = {}): ModelProvider {
    const module = this.plugins.get(id);
    if (!module) {
      throw new Error(
        `model provider '${id}' is not installed — loaded model plugins: ${this.list().join(", ") || "(none)"}; install a model plugin under plugins/`,
      );
    }
    return assertModelProvider(module.create(options), id);
  }
}
