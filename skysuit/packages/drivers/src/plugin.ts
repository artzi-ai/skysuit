import type { DriverPluginModule, ScreenDriver } from "@skysuit/contracts";
import {
  importPluginEntry,
  pluginImpl,
  readPluginManifest,
  scanPlugins,
  type PluginManifest,
} from "@skysuit/plugins";
import { NullDriver } from "./null-driver.js";

/** The ONE manifest shape lives in `@skysuit/plugins`; re-exported here for the driver spot. */
export type { PluginManifest } from "@skysuit/plugins";
export { readPluginManifest } from "@skysuit/plugins";

/** Load a driver plugin: plugin.json + an ES module exporting { id, create }. */
export async function loadDriverPlugin(dir: string): Promise<{ manifest: PluginManifest; module: DriverPluginModule }> {
  const manifest = readPluginManifest(dir);
  if (manifest.kind !== "driver") throw new Error(`${dir}: plugin kind is '${manifest.kind}', not 'driver'`);
  const mod = await importPluginEntry(dir, manifest);
  const impl = pluginImpl<DriverPluginModule>(mod);
  if (!impl || typeof impl.id !== "string") {
    throw new Error(`${dir}: a driver plugin must export id and create(options?)`);
  }
  return { manifest, module: impl };
}

export class DriverRegistry {
  private readonly drivers = new Map<string, ScreenDriver>();

  constructor() {
    this.drivers.set("null", new NullDriver());
  }

  register(driver: ScreenDriver): void {
    this.drivers.set(driver.id, driver);
  }

  list(): string[] {
    return [...this.drivers.keys()];
  }

  get(id: string): ScreenDriver | undefined {
    return this.drivers.get(id);
  }

  /** The configured adapter, refusing by name when it was never installed. */
  require(id: string): ScreenDriver {
    const driver = this.drivers.get(id);
    if (!driver) {
      throw new Error(`driver adapter '${id}' is not installed — available: ${this.list().join(", ")}; install a driver plugin under plugins/`);
    }
    return driver;
  }

  /**
   * Scan a plugins directory and register every `kind: "driver"` manifest it holds.
   * `options.enabled` — the plugin ids whose modules may be imported (a manifest not
   * listed is discovered and skipped WITHOUT importing its code). Omitted ⇒ all.
   */
  async loadDir(pluginsDir: string, options?: { enabled?: string[] }): Promise<string[]> {
    const allowed = Array.isArray(options?.enabled) ? new Set(options.enabled) : null;
    const loaded: string[] = [];
    for (const { dir, manifest } of scanPlugins(pluginsDir, "driver")) {
      if (allowed && !allowed.has(manifest.id)) continue;
      const { module } = await loadDriverPlugin(dir);
      this.register(await module.create());
      loaded.push(module.id);
    }
    return loaded;
  }
}
