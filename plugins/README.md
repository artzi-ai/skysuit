# plugins/ — the drop-in plugin spot

Each plugin is one directory here with a `plugin.json` beside an ES module entry:

```json
{
  "id": "<id>",
  "kind": "driver | model | skin | tool",
  "entry": "./index.mjs",
  "description": "..."
}
```

The manifest shape is read by `skysuit/packages/plugins/src/index.ts` (`readPluginManifest` + `scanPlugins`),
shared by every plugin spot. Each spot's registry loads the kind it owns and ignores the rest, so
all four kinds sit side by side in this one directory:

- **driver** — `DriverRegistry.loadDir()` (a module exporting `id` and `create(options?)` → `ScreenDriver`)
- **model** — `ModelRegistry.loadDir()` (a module exporting `id` and `create(options?)` → `ModelProvider`)
- **tool** — `ToolRegistry.loadDir()` (a module exporting `id` and `create(options?)` → one `AgentTool` or an array)
- **skin** is wired as its own directory of `<id>/skin.json` under `skins/` (see `skysuit/packages/skins`)

Examples here: `screen-mac` (`kind: "driver"` — the first real ScreenDriver: ScreenCaptureKit
frames + the accessibility tree + CGEvent input via a Swift helper), `example-hello`
(`kind: "tool"` — `example.hello`), `example-model` (`kind: "model"` — `example-echo`). See `docs/PLUGIN-SPOTS.md` for the shape each kind exports.

User-created code uses the same
manifest idea, but its RUNTIME store is beside the suit's data: `<data>/user-code/<id>/code.json`
+ files — untrusted until the user trusts its bytes, and it travels as one
`skysuit.user-code/1` bundle. See `docs/USER-CODE.md` and `skysuit/packages/user-code` (`yarn code`).
