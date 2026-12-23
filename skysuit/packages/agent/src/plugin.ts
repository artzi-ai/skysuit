import type { AgentTool, ToolFamily, ToolPluginModule } from "@skysuit/contracts";
import {
  importPluginEntry,
  pluginImpl,
  readPluginManifest,
  scanPlugins,
  type PluginManifest,
} from "@skysuit/plugins";

/**
 * The tool plugin spot: a `plugins/<name>/plugin.json` with `kind: "tool"` and an
 * ES module exporting `id` and `create(options?)` → one `AgentTool` or an array.
 *
 * ```js
 * export const id = "my-tool";
 * export function create() {
 *   return {
 *     name: "my.tool", family: "remember", description: "…",
 *     parameters: { type: "object", properties: {} },
 *     async run(args, ctx) { ctx.record({ kind: "tool", name: "my.tool" }); return { ok: true }; },
 *   };
 * }
 * ```
 *
 * A tool names one of the six families (`see · act · draw · speak · remember ·
 * handoff`) so `selectTools` / `config.tools.enabled` gates it like any built-in.
 */
export const TOOL_FAMILIES: readonly ToolFamily[] = ["see", "act", "draw", "speak", "remember", "handoff", "feedback", "skins", "update"];

export interface LoadedToolPlugin {
  manifest: PluginManifest;
  module: ToolPluginModule;
}

/** Validate the shape of one tool a plugin produced. */
export function assertAgentTool(value: unknown, pluginId: string): AgentTool {
  const t = value as Partial<AgentTool> | undefined;
  if (!t || typeof t.name !== "string" || !t.name) {
    throw new Error(`tool plugin '${pluginId}': a tool needs a name`);
  }
  if (typeof t.family !== "string" || !TOOL_FAMILIES.includes(t.family as ToolFamily)) {
    throw new Error(`tool plugin '${pluginId}': tool '${t.name}' family must be ${TOOL_FAMILIES.join(" | ")}`);
  }
  if (typeof t.description !== "string") {
    throw new Error(`tool plugin '${pluginId}': tool '${t.name}' needs a description`);
  }
  if (typeof t.parameters !== "object" || t.parameters === null || Array.isArray(t.parameters)) {
    throw new Error(`tool plugin '${pluginId}': tool '${t.name}' parameters must be a JSON-schema object`);
  }
  if (typeof t.run !== "function") {
    throw new Error(`tool plugin '${pluginId}': tool '${t.name}' needs a run(args, ctx) function`);
  }
  return t as AgentTool;
}

export async function loadToolPlugin(dir: string): Promise<LoadedToolPlugin> {
  const manifest = readPluginManifest(dir);
  if (manifest.kind !== "tool") throw new Error(`${dir}: plugin kind is '${manifest.kind}', not 'tool'`);
  const mod = await importPluginEntry(dir, manifest);
  const impl = pluginImpl<ToolPluginModule>(mod);
  if (!impl || typeof impl.id !== "string") {
    throw new Error(`${dir}: a tool plugin must export id and create(options?)`);
  }
  return { manifest, module: impl };
}

export class ToolRegistry {
  private readonly tools = new Map<string, AgentTool>();
  /** tool names each plugin id produced — a later plugin dir may replace its own earlier copy */
  private readonly byPlugin = new Map<string, string[]>();

  /** Register tools; a duplicate tool name is refused, naming both owners. */
  register(...tools: AgentTool[]): void {
    for (const tool of tools) {
      if (this.tools.has(tool.name)) {
        throw new Error(`tool '${tool.name}' is already registered — a tool name must be unique across built-ins and plugins`);
      }
      this.tools.set(tool.name, tool);
    }
  }

  /**
   * Scan a plugins directory and register the tools every `kind: "tool"` manifest produces.
   *
   * `options.enabled` — the plugin ids whose modules may be imported. A manifest not
   * listed there is discovered and skipped WITHOUT importing it (no top-level code
   * runs). Omitted ⇒ every plugin imports (library default; the host always passes
   * config.plugins.enabled).
   */
  async loadDir(pluginsDir: string, options?: Record<string, unknown>): Promise<string[]> {
    const { enabled, ...createOptions } = (options ?? {}) as { enabled?: string[] } & Record<string, unknown>;
    const allowed = Array.isArray(enabled) ? new Set(enabled) : null;
    const loaded: string[] = [];
    for (const { dir, manifest } of scanPlugins(pluginsDir, "tool")) {
      if (allowed && !allowed.has(manifest.id)) continue;
      const { module } = await loadToolPlugin(dir);
      const produced = module.create(createOptions);
      const list = Array.isArray(produced) ? produced : [produced];
      const tools = list.map((t) => assertAgentTool(t, module.id));
      // The SAME plugin id loaded from a later directory REPLACES the earlier one
      // (the user's own plugins dir loads last ⇒ the user's copy of a bundled
      // plugin wins, like ModelRegistry/DriverRegistry). A DIFFERENT id claiming
      // a tool name is still refused — a tool name is unique across owners.
      const previous = this.byPlugin.get(module.id) ?? [];
      const previousSet = new Set(previous);
      for (const t of tools) {
        if (this.tools.has(t.name) && !previousSet.has(t.name)) {
          throw new Error(`tool '${t.name}' is already registered — a tool name must be unique across built-ins and plugins`);
        }
      }
      for (const name of previous) this.tools.delete(name);
      this.register(...tools);
      this.byPlugin.set(module.id, tools.map((t) => t.name));
      loaded.push(module.id);
    }
    return loaded;
  }

  list(): string[] {
    return [...this.tools.keys()];
  }

  get(name: string): AgentTool | undefined {
    return this.tools.get(name);
  }

  all(): AgentTool[] {
    return [...this.tools.values()];
  }

  /** The tools whose family the config enables (same rule as `selectTools`). */
  select(enabledFamilies: string[]): AgentTool[] {
    const set = new Set(enabledFamilies);
    return this.all().filter((t) => set.has(t.family));
  }
}
