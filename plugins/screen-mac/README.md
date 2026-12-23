# screen-mac — the first real ScreenDriver

A `kind: "driver"` plugin for the `ScreenDriver` seam (`skysuit/packages/contracts/src/driver.ts`), behind
`NullDriver`. It sits in `plugins/screen-mac/` so `DriverRegistry.loadDir(pluginsDir)` picks it up
and `config.driver.adapter: "screen-mac"` selects it.

| file | what |
|---|---|
| `plugin.json` | the manifest (`id: screen-mac`, `kind: driver`, `entry: ./index.mjs`) |
| `index.mjs` | the `ScreenDriver` implementation (self-contained: `node:` builtins only) |
| `skysuit-screen.swift` | the macOS half: a small Swift CLI (ScreenCaptureKit · AXUIElement · CGEvent) |
| `bin/skysuit-screen` | compiled on first use (`swiftc -O -parse-as-library`), gitignored |

## Capabilities

| capability | helper | notes |
|---|---|---|
| `displays()` | `displays` | CoreGraphics active displays: id, frame (points), scale, primary. No permission needed. |
| `screenshot(displayId?)` | `screenshot [id] --out <png>` | ScreenCaptureKit (`SCShareableContent` → `SCContentFilter(display:)` → `SCScreenshotManager.captureImage`), PNG bytes + width/height/scale/takenAt. Needs **Screen Recording**. |
| `accessibilityTree({limit, depth})` | `ax-tree [--limit N] [--depth D]` | the frontmost app's AXUIElement tree: role, title, description, value, identifier, frame, children. Needs **Accessibility**. |
| `movePointer` / `click` / `drag(from, to, {steps, durationMs, button})` | `move --x --y` / `click --x --y [--button] [--modifiers ctrl,shift,cmd,opt]` / `drag --x1 --y1 --x2 --y2 [--steps N] [--duration MS] [--button]` | CGEvent pointer; `drag` is press → interpolated dragged events → release (holds a slider, a resize grip or a window edge). Needs **Accessibility**. |
| `key(combo)` / `typeText(text)` | `key <combo>` / `type <text>` | CGEvent input (`cmd+shift+4` style combos). Needs **Accessibility**. |
| `windows()` | `windows` | the on-screen normal app windows (CGWindowListCopyWindowInfo: layer 0, opaque, ≥80 pt, never the suit's own panels) in z-order — id, app, title, frame, front — plus the usable screen area (`NSScreen.visibleFrame`, menu bar + Dock excluded). Needs **Screen Recording** for window titles. |
| `placeWindow(id, rect)` | `place --id ID --x N --y N --w N --h N` | sets one window's frame directly through the accessibility API (`AXUIElementSetAttributeValue` position + size) — no pointer drag; returns `requested`, the frame the window actually holds (`actual`) and `matched` (within 2 px; an app may clamp to its minimum size). Needs **Accessibility**. |
| `permissions()` | `permissions` | `{ screenRecording, accessibility }` — `CGPreflightScreenCaptureAccess()` + `AXIsProcessTrusted()`. Never prompts. |

## Permissions (TCC)

A call the process is not allowed to make refuses **by name**, with the remedy — never a silent
empty result:

```
driver screen-mac: screenshot is not available — System Settings → Privacy & Security → Screen Recording → enable the app that runs Skysuit (node / the app), then quit and relaunch it
driver screen-mac: accessibilityTree is not available — System Settings → Privacy & Security → Accessibility → enable the app that runs Skysuit (node / the app), then quit and relaunch it
```

Both grants are per-app: grant them to whatever runs Skysuit (`node` for `yarn turn`, or the
Skysuit app itself) and relaunch that process. `displays()` works without either.

## Enabling

1. Build once (`yarn build` — the helper compiles itself on the first `create()` call; the Xcode
   command line tools are needed for `swiftc`).
2. In `config/skysuit.config.json`:
   ```json
   { "driver": { "adapter": "screen-mac" } }
   ```
3. `yarn turn "what is on my screen?"` — the model can call `screen.screenshot` (a reading:
   display, size, scale, bytes) and `screen.ax` (a bounded text outline of the frontmost app's
   accessibility tree).

## Tests

`skysuit/packages/drivers/src/screen-mac.test.ts` runs the plugin against a fake helper
(`SKYSUIT_SCREEN_HELPER=<path>` points `create()` at another executable with the same JSON
contract — used by the proof script too; nothing else sets it).
