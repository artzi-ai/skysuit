# Plugin spots

Skysuit has four plugin spots — driver, model, skin and tool — with one manifest shape and one
directory each under `plugins/`:

```json
{
  "id": "<id>",
  "kind": "driver | model | skin | tool",
  "entry": "./index.mjs",
  "description": "..."
}
```

A plugin is a directory `plugins/<name>/` holding `plugin.json` and the ES module entry it names.
`readPluginManifest()` and `scanPlugins()` (`@skysuit/plugins`) are the shared reader every spot
uses; each registry ignores the kinds it does not own, so one `plugins/` directory holds all of them
side by side.

**Load policy — discovery reads manifests; execution needs an explicit opt-in.** The host scans both
`<directories.plugins>` and `~/.skysuit/plugins` **by manifest only** — a plugin's module is
imported (its top-level code runs) only when its manifest `id` is listed in
`config.plugins.enabled` (default: the shipped `camera-mac` · `screen-mac`). Installing a plugin you
do not list never executes it. In addition, a manifest's `entry` must resolve — after symlinks —
INSIDE the plugin's own directory (`../` or a symlink pointing out is refused), because the entry
path is data and would otherwise import arbitrary code with the host's privileges.

| spot | contract | loader | baseline status |
|---|---|---|---|
| **driver** | `ScreenDriver` — `skysuit/packages/contracts/src/driver.ts` | `DriverRegistry.loadDir()` / `loadDriverPlugin()` | **WIRED** — a `kind: "driver"` module exports `id` and `create(options?)` returning a `ScreenDriver`; `NullDriver` stays the fallback · shipped example: `plugins/screen-mac` (ScreenCaptureKit frames + AX tree + CGEvent, a Swift helper) |
| **model** | `ModelProvider` — `skysuit/packages/contracts/src/model.ts` | `ModelRegistry.loadDir()` / `loadModelPlugin()` · reached through `createProvider(…, registry)` | **WIRED** — a `kind: "model"` module exports `id` and `create(options?)` returning a `ModelProvider`; the built-in providers (local · openrouter · gemini) stay in `skysuit/packages/models` |
| **skin** | `SkinManifest` — `skysuit/packages/contracts/src/skin.ts` | `loadSkins(dir)` / `SkinRegistry.watchDir()` (TS) · `Skins.loadDir` / `SkinController` (the Mac app's Swift mirror) | **WIRED** as a DIRECTORY of `<id>/skin.json` (not `plugin.json`); examples in `skysuit/packages/skins/examples/` and `skins/` (`hal-9000`, `b13`, …) |
| **tool** | `AgentTool` — `skysuit/packages/contracts/src/agent.ts` | `ToolRegistry.loadDir()` / `loadToolPlugin()` | **WIRED** — a `kind: "tool"` module exports `id` and `create(options?)` returning one `AgentTool` or an array; the built-in tools stay in `skysuit/packages/agent/src/tools.ts` |

## Adding a driver

1. `plugins/my-driver/plugin.json` → `{ "id": "my-driver", "kind": "driver", "entry": "./index.mjs" }`
2. `plugins/my-driver/index.mjs`:

```js
export const id = "my-driver";
export function create(options = {}) {
  return {
    id,
    capabilities: { screenshot: true, pointer: true, keyboard: true, accessibilityTree: false },
    async displays() { return []; },
    async screenshot(displayId) { /* PNG bytes + size + scale + takenAt */ },
    async click(point) { /* ... */ },
  };
}
```

3. Set `driver.adapter` to `"my-driver"` in `skysuit.config.json` and call
   `await new DriverRegistry().loadDir("./plugins")`.

A capability the driver does not implement stays `false` in `capabilities`, and its method is
absent — the host must check `capabilities` rather than call a missing method.

## Adding a model

1. `plugins/my-model/plugin.json` → `{ "id": "my-model", "kind": "model", "entry": "./index.mjs" }`
2. `plugins/my-model/index.mjs`:

```js
export const id = "my-model";
export function create(options = {}) {
  // options: { model, baseUrl, env, fetchImpl } — passed by createProvider()
  return {
    id,
    label: `My model (${options.model ?? "default"})`,
    isConfigured: () => true,
    async complete(request) {
      return { text: "…" };
    },
  };
}
```

3. Load the directory once and pick the plugin by its manifest id:

```js
import { createProvider, ModelRegistry } from "@skysuit/models";

const plugins = new ModelRegistry();
await plugins.loadDir("./plugins");
const provider = createProvider({ provider: "my-model", model: "my-model-1" }, process.env, undefined, plugins);
```

`createProvider` keeps its three built-in ids (`local`, `openrouter`, `gemini`) and falls through to
the registry for anything else; an unknown id refuses by name and lists the loaded plugins.
`skysuit/packages/models` ships `plugins/example-model` — a runnable echo provider showing the shape.

## Adding a tool

1. `plugins/my-tool/plugin.json` → `{ "id": "my-tool", "kind": "tool", "entry": "./index.mjs" }`
2. `plugins/my-tool/index.mjs` (one tool, or return an array of them):

```js
export const id = "my-tool";
export function create(options = {}) {
  return {
    name: "my.tool",
    family: "remember", // see | act | draw | speak | remember | handoff
    description: "What this tool does",
    parameters: { type: "object", properties: {} },
    async run(args, ctx) {
      ctx.record({ kind: "tool", name: "my.tool" });
      return { ok: true };
    },
  };
}
```

3. Load the plugins and compose them with the built-ins + the config's family gate:

```js
import { ToolRegistry, createBuiltinTools } from "@skysuit/agent";

const tools = new ToolRegistry();
await tools.loadDir("./plugins");
tools.register(...createBuiltinTools(impls));
const enabled = tools.select(config.tools.enabled); // families: see · act · draw · speak · remember · handoff
```

A tool's family is what `config.tools.enabled` gates (`selectTools` / `ToolRegistry.select`), so a
plugin tool is switched off by the same config as a built-in. A duplicate tool name is refused,
naming the clash. `plugins/example-hello` is a runnable example tool plugin.

## Adding a skin

Drop `skins/<id>/skin.json` (same schema as `skysuit/packages/skins/examples/*/skin.json`). Set
`identity.skin` to its id, or a mix list joined by `+` (`"b13+hal-9000"`): later layers
override palette keys, states by key, actions and behaviours by id, and everything else is kept
(`mixSkins`). `SkinRegistry.watchDir()` re-loads on a file change and re-resolves.

The **Mac app** reads the same files (`skysuit/apps/skysuit-mac/Sources/SkysuitApp/Skins/Skin.swift` is the
Swift mirror; `SkinController.swift` watches `skins/`, `skysuit/packages/skins/examples/` and `config/`),
paints the bubble + overlay from the palette and hot-swaps on a saved file — no rebuild. `skysuit
--skins` / `skysuit --skin <mix>` print what it resolved.

## User-created code

`plugins/` holds the static plugin spots. User-created code defined at runtime — its store,
transport and trust gate — is documented in [User-created code](user-code).
