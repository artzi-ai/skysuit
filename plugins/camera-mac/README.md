# camera-mac — the suit sees the room

A `kind: "tool"` plugin (family `see`) that gives Skysuit the **webcam** as a
see-tool and a **distance → lens-focus feed**: the apparent size of the object
in front of the camera drives the lens focus (`<data>/lens.json`, the lens's
one input).

The webcam gives the suit a visual picture of the room, and the apparent size of
the object in front of the camera drives the lens focus.

## What is here

- `skysuit-camera.swift` — the macOS half: one small CLI, JSON on stdout,
  compiled once into `bin/` on first use (`swiftc -O -parse-as-library`).

  | subcommand | what it does |
  |---|---|
  | `devices` | the video cameras (name · uniqueId · model · permission) |
  | `permissions` | `{ camera: authorized \| notDetermined \| denied \| restricted }` |
  | `frame --out <png> [--max-width N]` | one webcam frame → PNG |
  | `presence [--faces <faces.json>]` | one frame read for the object in front of it + the lens focus it implies (+ `people`: each face named against the gallery) |
  | `identify --image <png\|jpg> [--faces <faces.json>] [--with-print]` | the same face identity reading from a still image (no camera: tests) |
  | `depth [--input <png>] --out <png> [--json <json>] [--model <path>]` | one monocular-depth pass → colour depth map PNG (warm = near, cool = far) + its reading; `--input` runs a still with no camera |
  | `watch --lens <lens.json> [--frame <png>] [--presence <json>] [--faces <faces.json>] [--unknown-face <json>] [--depth <png>] [--depth-json <json>] [--depth-every-ms N] [--model <path>] [--interval-ms N]` | keep capturing: write the lens focus feed `{at, focus}`, the newest frame, the reading (`people` names), the unknown-face enroll file, and the depth map |

- `index.mjs` — the plugin: `captureFrame()` · `presence()` · and `create()`
  → the two tools **`camera.look`** (one webcam frame → `<data>/camera/latest.png`
  + its reading) and **`camera.presence`** (the object + implied focus).
- `plugin.json` — `kind: "tool"`.

## Face identity

When another person appears on the camera, identify the face; if the face is
unknown, ask for the name and associate it with the name — so next time they go
out of frame and come back you can greet them by it.

- detection: `VNDetectFaceLandmarksRequest` (every face + its eye points)
- identity print: an eye-aligned face patch (eye midpoint centred, eye line
  horizontal, eye separation normalised to 160 px) printed with
  `VNGenerateImageFeaturePrintRequest` revision 2 — 768 float32 values; the
  distance is the Euclidean L2 of the vectors (measured: same face
  0.12–0.32 across frames, a different face 0.83–1.05)
- gallery `<camera>/faces.json`: `{ threshold: 0.60, faces: [{ name, at, prints }] }`
  — the watch re-reads it on mtime change, so a new name is picked up without a
  restart
- while a face is unmatched the watch keeps up to 6 of its prints in
  `<camera>/unknown-face.json` (`{ at, bbox, prints }`) — the thing `enroll`
  copies into the gallery when the name is given
- `presence.json` gains `people: [{ name|null, size, bbox, distance? }]` (biggest
  face first) and `who: <name|null>`; the existing fields are unchanged

## The distance proxy

No MacBook camera has a depth sensor, so **distance is read from the apparent
size of the object in the frame**:

1. a **face** (`VNDetectFaceRectanglesRequest`) → band far 0.10 … near 0.40,
2. else a **human body** (`VNDetectHumanRectanglesRequest`) → 0.15 … 0.60,
3. else the **attention-saliency box** (`VNGenerateAttentionBasedSaliencyImageRequest`)
   → 0.15 … 0.65,
4. nothing detectable ⇒ focus 0 (far).

`size = sqrt(bbox width × bbox height)` as a fraction of the frame;
`focus = clamp((size − far) / (near − far), 0…1)` — 0 far, 1 near.
`watch` smooths with a time-based EMA (τ 0.22 s from the elapsed interval) so a jittering box
cannot shake the lens; the Skysuit app adds the last ease on its 24 Hz tick (`LensEase`) so the
eye glides between feed steps instead of jumping.

## The depth map

No MacBook camera carries a depth sensor, so the distance map is **monocular**: Apple's Core ML
port of **Depth Anything V2 (small, F16)** (`apple/coreml-depth-anything-v2-small`, Apache-2.0).
The model is 49 MB and deliberately lives OUTSIDE the repo (data/ is git-ignored):

```bash
cd data/depth-models
B=https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/main/DepthAnythingV2SmallF16.mlpackage
mkdir -p DepthAnythingV2SmallF16.mlpackage/Data/com.apple.CoreML/weights
curl -sL "$B/Manifest.json" -o DepthAnythingV2SmallF16.mlpackage/Manifest.json
curl -sL "$B/Data/com.apple.CoreML/model.mlmodel" -o DepthAnythingV2SmallF16.mlpackage/Data/com.apple.CoreML/model.mlmodel
curl -sL "$B/Data/com.apple.CoreML/weights/weight.bin" -o DepthAnythingV2SmallF16.mlpackage/Data/com.apple.CoreML/weights/weight.bin
# (or: huggingface-cli download apple/coreml-depth-anything-v2-small --local-dir . --include "DepthAnythingV2SmallF16.mlpackage/*")
```

Put `DepthAnythingV2SmallF16.mlpackage` at `<root>/data/depth-models/` (or pass `--model <path>`).

- Input 518×392 → a 518×392 **float16 relative-depth map: larger = nearer**.
- Outputs: `<data>/camera/depth.png` — the colour map (warm red/yellow = near → indigo = far);
  `<data>/camera/depth.json` — `{at, width, height, min, max, mean, center, box}` where `box`
  is the mean depth inside the detected object's bbox (the same box the focus reader finds).
- `watch` runs a pass every `--depth-every-ms` (default 900 ms; ~8 ms on the Neural Engine).
  A missing model is NOT fatal: one log line names it and the lens focus feed keeps running.
- The WEBCAM panel paints `depth.png` over the camera picture (`Webcam depth map` menu item,
on by default; header suffix `· depth map`).

## Permission (TCC)

Camera is a TCC permission checked before the call and reported by name with
its remedy (`permissions` never prompts; `frame`/`presence`/`watch` ask once
when it is `notDetermined`). Measured: the grant follows the
**responsible process** — a helper spawned from a terminal context is
`authorized`; the same helper spawned by `launchd` reads `notDetermined` and is
refused. The continuous binder therefore runs from the same terminal context as
the grant; a `launchd` job needs the app or a GUI-launched wrapper to hold the
permission.

## Limit

`camera.look` returns the **reading** (path, size, object, focus) — the PNG
rides the file, not the text-only turn, exactly like `screen.screenshot`.
