#!/bin/bash
# Builds "Skysuit.app" from the SwiftPM package — the same shape the companion
# app ships: `swift build` plus a hand-written Info.plist, no .xcodeproj.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(cd ../../.. && pwd)"

CONFIG="${CONFIGURATION:-release}"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
swift build -c "$CONFIG"

APP="$PWD/build/Skysuit.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/skysuit" "$APP/Contents/MacOS/skysuit"
cp "$ROOT/assets/brand/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# the app wings menu-bar icon (the "app wings icon" skin option):
# MenuBarIcon.wingsImage looks at <root>/assets/brand/menubar-wings.png, so a
# self-contained bundle carries it under Resources/assets/brand/ too.
mkdir -p "$APP/Contents/Resources/assets/brand"
cp "$ROOT/assets/brand/menubar-wings.png" "$APP/Contents/Resources/assets/brand/menubar-wings.png"

# Self-contained runtime root: the app carries its own config example, the
# shipped skins and the skin examples inside Contents/Resources, so a lone
# Skysuit.app dragged into /Applications runs (SkysuitPaths.root() falls back
# to the bundle Resources; runtime data then lives in
# ~/Library/Application Support/Skysuit).
RESROOT="$APP/Contents/Resources"
mkdir -p "$RESROOT/config" "$RESROOT/skins" "$RESROOT/skysuit/packages/skins"
cp "$ROOT/config/skysuit.config.example.json" "$RESROOT/config/"
cp -R "$ROOT/skins/." "$RESROOT/skins/"
cp -R "$ROOT/skysuit/packages/skins/examples" "$RESROOT/skysuit/packages/skins/"
cp "$ROOT/LICENSE" "$RESROOT/LICENSE"

# THE AUDIO-MODELS INSTALLER + ITS RUNTIME: the Audio models… window spawns
# <root>/skysuit/apps/skysuit-cli/dist/cli.js with `node` (AudioModelsPanel.swift,
# AudioModelsCLI), the in-app listener spawns dist/listen.js (ListenerProcess.swift) and
# the in-app agent host spawns dist/host.js (HostProcess.swift).
# A DMG opened on a fresh Mac has neither — so the CLI's dist rides in Contents/Resources
# (whatever `yarn workspace @skysuit/cli build` produced: tsc + the esbuild listen/host
# bundles).
# THE NODE RUNTIME IS NOT BUNDLED: the user provides
# Node 22.13+ on the Mac as part of the system bring-up. The app searches
# SKYSUIT_NODE, then Contents/Resources/bin/node, then PATH (AudioModelsCLI.nodeExecutable).
# SKYSUIT_BUNDLE_NODE=1 bundles the build's own node (`node -p process.execPath` — not
# `command -v node`, which may be a shim), or set it to an explicit node path — opt-in,
# in case bundling returns later.
CLI_DIST="$ROOT/skysuit/apps/skysuit-cli/dist"
if [ -f "$CLI_DIST/cli.js" ]; then
  mkdir -p "$RESROOT/skysuit/apps/skysuit-cli/dist"
  for f in "$CLI_DIST"/*.js; do
    case "$(basename "$f")" in *.test.js) continue ;; esac
    cp "$f" "$RESROOT/skysuit/apps/skysuit-cli/dist/"
  done
  # the CLI is ESM: without a "type": "module" package.json beside dist/ node reparses
  # every bundled entry as CommonJS first and prints a MODULE_TYPELESS_PACKAGE_JSON warning
  printf '%s\n' '{ "name": "@skysuit/cli", "private": true, "type": "module" }' \
    > "$RESROOT/skysuit/apps/skysuit-cli/package.json"
  echo "bundled skysuit-cli dist → Contents/Resources/skysuit/apps/skysuit-cli/dist"
  if [ ! -f "$RESROOT/skysuit/apps/skysuit-cli/dist/listen.js" ]; then
    echo "warn: listen.js is not in $CLI_DIST — run \`yarn workspace @skysuit/cli build\`; the in-app listener needs it in the app" >&2
  fi
  if [ ! -f "$RESROOT/skysuit/apps/skysuit-cli/dist/host.js" ]; then
    echo "warn: host.js is not in $CLI_DIST — run \`yarn workspace @skysuit/cli build\`; the in-app agent host needs it in the app" >&2
  fi
else
  echo "warn: skysuit-cli dist is missing ($CLI_DIST) — run \`yarn workspace @skysuit/cli build\`; the Audio models… window needs it in the app" >&2
fi
if [ "${SKYSUIT_BUNDLE_NODE:-0}" != "0" ]; then
  NODE_BIN="${SKYSUIT_BUNDLE_NODE:-}"
  if [ -z "$NODE_BIN" ] || [ "$NODE_BIN" = "1" ]; then
    NODE_BIN="$(node -p 'process.execPath' 2>/dev/null || true)"
  fi
  if [ -n "$NODE_BIN" ] && [ -x "$NODE_BIN" ]; then
    mkdir -p "$RESROOT/bin"
    cp -L "$NODE_BIN" "$RESROOT/bin/node"
    chmod +x "$RESROOT/bin/node"
    echo "bundled node → Contents/Resources/bin/node"
  else
    echo "warn: no node binary to bundle — set SKYSUIT_BUNDLE_NODE=<path to node>" >&2
  fi
fi

# THE AUDIO ENGINES: whisper-cli rides inside the bundle with its dylibs so the ASR
# stage (Echo tests, the listener) runs on a fresh Mac with no Homebrew. The Brew
# binary links libwhisper/libggml/libomp by ABSOLUTE path, so each dylib is copied
# to Contents/Resources/lib and every install name is rewritten to @rpath (the
# binary carries LC_RPATH @loader_path/../lib; the libs get it added).
# SKYSUIT_BUNDLE_AUDIO=0 skips; SKYSUIT_WHISPER_BIN=<path> picks the binary.
if [ "${SKYSUIT_BUNDLE_AUDIO:-1}" != "0" ]; then
  WSRC="${SKYSUIT_WHISPER_BIN:-}"
  if [ -z "$WSRC" ]; then
    for d in /opt/homebrew/bin /usr/local/bin; do
      if [ -x "$d/whisper-cli" ]; then WSRC="$d/whisper-cli"; break; fi
    done
  fi
  if [ -z "$WSRC" ]; then
    WSRC="$(command -v whisper-cli 2>/dev/null || true)"
  fi
  if [ -n "$WSRC" ] && [ -x "$WSRC" ]; then
    mkdir -p "$RESROOT/bin" "$RESROOT/lib"
    cp -L "$WSRC" "$RESROOT/bin/whisper-cli"
    chmod u+w,go+rX "$RESROOT/bin/whisper-cli"
    queue="$RESROOT/bin/whisper-cli"
    while [ -n "$queue" ]; do
      # shellcheck disable=SC2086
      set -- $queue
      queue=""
      for f in "$@"; do
        for dep in $(otool -L "$f" | tail -n +2 | awk '{print $1}'); do
          case "$dep" in
            /usr/lib/*|/System/*|@loader_path/*) continue ;;
          esac
          base="$(basename "$dep")"
          dest="$RESROOT/lib/$base"
          if [ ! -f "$dest" ]; then
            real="$dep"
            case "$dep" in
              @rpath/*)
                real=""
                for rp in $(otool -l "$f" | awk '/LC_RPATH/{getline; getline; print $2}'); do
                  cand="${rp/@loader_path/$(dirname "$f")}/$base"
                  if [ -f "$cand" ]; then real="$cand"; break; fi
                done
                if [ -z "$real" ]; then
                  for d in /opt/homebrew/lib /usr/local/lib; do
                    if [ -f "$d/$base" ]; then real="$d/$base"; break; fi
                  done
                fi
                ;;
            esac
            if [ -f "$real" ]; then
              cp -L "$real" "$dest"
              chmod u+w,go+rX "$dest"
              install_name_tool -id "@rpath/$base" "$dest" 2>/dev/null || true
              queue="$queue $dest"
            else
              echo "warn: dylib $dep not found for the whisper-cli bundle" >&2
            fi
          fi
          install_name_tool -change "$dep" "@rpath/$base" "$f" 2>/dev/null || true
        done
        if [ "$f" != "$RESROOT/bin/whisper-cli" ] && ! otool -l "$f" | grep -q LC_RPATH; then
          install_name_tool -add_rpath "@loader_path/../lib" "$f" 2>/dev/null || true
        fi
      done
    done
    if ! otool -l "$RESROOT/bin/whisper-cli" | grep -q LC_RPATH; then
      install_name_tool -add_rpath "@loader_path/../lib" "$RESROOT/bin/whisper-cli" 2>/dev/null || true
    fi
    remaining=""
    for f in "$RESROOT/bin/whisper-cli" "$RESROOT/lib"/*.dylib; do
      [ -f "$f" ] || continue
      remaining="$remaining$(otool -L "$f" | grep -E '/opt/homebrew|/usr/local' || true)"
    done
    if [ -n "$remaining" ]; then
      echo "warn: whisper-cli bundle still carries an absolute dylib path:" >&2
      echo "$remaining" >&2
    fi
    # install_name_tool invalidates the linker signature and arm64 macOS kills an
    # unsigned binary on launch (`Killed: 9`) — ad-hoc sign each copy
    for f in "$RESROOT/bin/whisper-cli" "$RESROOT/lib"/*.dylib; do
      [ -f "$f" ] || continue
      if ! codesign --force --sign - "$f" >/dev/null 2>&1; then
        echo "error: codesign failed for $f — the build is NOT valid" >&2
        exit 1
      fi
    done
    echo "bundled whisper-cli (+ $(ls "$RESROOT/lib" | wc -l | tr -d ' ') dylibs) → Contents/Resources/bin"
  else
    echo "warn: whisper-cli not found — set SKYSUIT_WHISPER_BIN=<path>, or SKYSUIT_BUNDLE_AUDIO=0 to skip" >&2
  fi

  # THE GGML BACKEND PLUGINS: ggml 1.2.0 loads its
  # compute backends as PLUGINS (`libggml-{cpu-apple_m1,cpu-apple_m2_m3,cpu-apple_m4,metal,blas}.so`)
  # from a build-time dir baked into libggml (`/opt/homebrew/Cellar/ggml/1.2.0/libexec`) plus the
  # WHISPER-CLI EXECUTABLE'S OWN DIR (`get_executable_path()`, ggml-backend-reg.cpp:499). A fresh
  # Mac has no such Homebrew path ⇒ `failed to enumerate` then `GGML_ASSERT(device)` in whisper_init
  # (`whisper-cli exited null`). So copy them BESIDE whisper-cli in Contents/Resources/bin: they
  # carry rpath @loader_path/../lib, which resolves to our Contents/Resources/lib (libggml-base,
  # libomp). Their only absolute dep is /opt/homebrew/opt/libomp/lib/libomp.dylib → rewritten to
  # @rpath/libomp.dylib; each copy is ad-hoc signed after install_name_tool.
  # SKYSUIT_GGML_PLUGIN_DIR=<dir> overrides the source dir; a dir with no libggml-*.so is a warn.
  if [ -x "$RESROOT/bin/whisper-cli" ]; then
    PLUGDIR="${SKYSUIT_GGML_PLUGIN_DIR:-}"
    if [ -z "$PLUGDIR" ]; then
      for d in /opt/homebrew/opt/ggml/libexec /usr/local/opt/ggml/libexec /opt/homebrew/Cellar/ggml/*/libexec /usr/local/Cellar/ggml/*/libexec; do
        if [ -d "$d" ] && ls "$d"/libggml-*.so >/dev/null 2>&1; then PLUGDIR="$d"; break; fi
      done
    fi
    if [ -n "$PLUGDIR" ] && ls "$PLUGDIR"/libggml-*.so >/dev/null 2>&1; then
      for src in "$PLUGDIR"/libggml-*.so; do
        base="$(basename "$src")"
        dest="$RESROOT/bin/$base"
        cp -L "$src" "$dest"
        chmod u+w,go+rX "$dest"
        for dep in $(otool -L "$dest" | tail -n +2 | awk '{print $1}'); do
          case "$dep" in
            /opt/homebrew/*|/usr/local/*)
              install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$dest" 2>/dev/null || true ;;
          esac
        done
        install_name_tool -id "@rpath/$base" "$dest" 2>/dev/null || true
        if ! otool -l "$dest" | grep -q LC_RPATH; then
          install_name_tool -add_rpath "@loader_path/../lib" "$dest" 2>/dev/null || true
        fi
        if ! codesign --force --sign - "$dest" >/dev/null 2>&1; then
          echo "error: codesign failed for ggml plugin $dest — the build is NOT valid" >&2
          exit 1
        fi
      done
      plugleft=""
      for f in "$RESROOT/bin"/libggml-*.so; do
        plugleft="$plugleft$(otool -L "$f" | grep -E '/opt/homebrew|/usr/local' || true)"
      done
      if [ -n "$plugleft" ]; then
        echo "warn: ggml plugins still carry an absolute dylib path:" >&2
        echo "$plugleft" >&2
      fi
      echo "bundled ggml backend plugins ($(ls "$RESROOT/bin"/libggml-*.so | wc -l | tr -d ' ') .so beside whisper-cli) → Contents/Resources/bin"
    else
      echo "warn: ggml backend plugins not found (looked in ${PLUGDIR:-the brew libexec dirs}) — whisper-cli will fail on a Mac without Homebrew; set SKYSUIT_GGML_PLUGIN_DIR=<dir>" >&2
    fi
  fi
fi

# THE TTS ENGINE: piper is a PYTHON CLI (the piper_tts wheel + onnxruntime + numpy), so
# the bundle carries a self-contained CPython (python-build-standalone, aarch64) with
# those packages installed at $SKYSUIT_PIPER_PY (default ~/.cache/skysuit-bundle/python-arm64),
# plus a thin `bin/piper` wrapper that runs `<Resources>/python/bin/python3 -m piper_tts`.
# The voice .onnx models are NOT bundled — Audio models… downloads them at runtime.
# Recipe for the runtime dir:
#   curl -sSL -o pbs.tgz '<python-build-standalone ...-aarch64-apple-darwin-install_only.tar.gz>'
#   mkdir -p $PYDIR && tar -xzf pbs.tgz -C "$(dirname $PYDIR)" && mv python $PYDIR
#   $PYDIR/bin/python3 -m pip install piper-tts
# SKYSUIT_BUNDLE_PIPER=0 skips.
if [ "${SKYSUIT_BUNDLE_AUDIO:-1}" != "0" ] && [ "${SKYSUIT_BUNDLE_PIPER:-1}" != "0" ]; then
  PYDIR="${SKYSUIT_PIPER_PY:-$HOME/.cache/skysuit-bundle/python-arm64}"
  if [ -x "$PYDIR/bin/python3" ] && "$PYDIR/bin/python3" -c 'import piper_tts, onnxruntime' >/dev/null 2>&1; then
    rm -rf "$RESROOT/python"
    mkdir -p "$RESROOT/python"
    for part in bin lib share; do
      [ -e "$PYDIR/$part" ] || continue
      cp -R "$PYDIR/$part" "$RESROOT/python/"
    done
    # build-time-only bits: pip/ensurepip/idle found nowhere in the shipped runtime
    rm -rf "$RESROOT/python/lib/python3."*/site-packages/pip \
      "$RESROOT/python/lib/python3."*/site-packages/pip-*.dist-info \
      "$RESROOT/python/lib/python3."*/site-packages/ensurepip \
      "$RESROOT/python/lib/python3."*/site-packages/ensurepip-*.dist-info \
      "$RESROOT/python/lib/python3."*/ensurepip \
      "$RESROOT/python/lib/python3."*/idlelib \
      "$RESROOT/python/bin/pip"* "$RESROOT/python/bin/idle"* 2>/dev/null || true
    cat > "$RESROOT/bin/piper" <<'WRAP'
#!/bin/sh
# the bundled piper: <Resources>/python/bin/python3 -m piper_tts (written by build-app.sh)
# PYTHONDONTWRITEBYTECODE: never write __pycache__ into the signed app bundle
DIR="$(cd "$(dirname "$0")/.." && pwd)"
PYTHONDONTWRITEBYTECODE=1 exec "$DIR/python/bin/python3" -m piper_tts "$@"
WRAP
    chmod +x "$RESROOT/bin/piper"
    # precompile before the app is signed: pyc are sealed at build time, none are written at runtime
    PYTHONDONTWRITEBYTECODE=1 "$RESROOT/python/bin/python3" -m compileall -q "$RESROOT/python/lib" >/dev/null 2>&1 || true
    echo "bundled piper + python runtime ($(du -sh "$RESROOT/python" | awk '{print $1}')) → Contents/Resources/bin/piper"
  else
    echo "warn: piper python runtime not found at $PYDIR — set SKYSUIT_PIPER_PY=<dir>, or SKYSUIT_BUNDLE_PIPER=0 to skip" >&2
  fi
fi

VERSION="$(/usr/bin/tr -d '[:space:]' < version.txt 2>/dev/null || true)"
[ -n "${VERSION:-}" ] || VERSION=0.0.0
LAST_BUILD="$(/usr/bin/tr -dc '0-9' < build.txt 2>/dev/null || true)"
BUILD=$(( ${LAST_BUILD:-0} + 1 ))
printf '%s\n' "$BUILD" > build.txt

# THE CHANGELOG: the version label's hover floaty reads it. Built
# from the repo's own history (one section per version bump) into build/CHANGELOG.json
# and carried in Contents/Resources so the app ships what changed. A missing git
# writes an empty list — the label still builds, the floaty just has nothing to show.
if node Scripts/write-changelog.mjs 2>/dev/null; then
  cp build/CHANGELOG.json "$RESROOT/CHANGELOG.json"
  echo "bundled CHANGELOG.json → Contents/Resources/CHANGELOG.json"
else
  echo "warn: write-changelog.mjs failed — the app's changelog floaty will be empty" >&2
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.skysuit.mac</string>
<key>CFBundleName</key><string>Skysuit</string>
<key>CFBundleDisplayName</key><string>Skysuit</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>skysuit</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${VERSION}</string>
<key>CFBundleVersion</key><string>${BUILD}</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<!-- the Dock shows the app's AppIcon -->
<key>LSUIElement</key><false/>
<key>NSHighResolutionCapable</key><true/>
<!-- the overlay itself needs no network; ScreenCaptureKit + mic ask at runtime -->
<key>NSMicrophoneUsageDescription</key><string>Skysuit listens to the room and the computer's audio so its agent can follow the conversation.</string>
<!-- the webcam (room view) — stopped while the suit is muted -->
<key>NSCameraUsageDescription</key><string>Skysuit looks at the room with the webcam so its agent can see; the camera is off while the suit is muted.</string>
</dict></plist>
PLIST

# THE SWIFT HELPERS the app spawns directly (camera watch · screen capture): the
# app looks for plugins/<plugin>/bin/<helper> and does NOT compile it — the
# plugin's own ensureHelper only runs on a tool call. A rename or a fresh build
# left bin/skysuit-camera absent and the webcam froze on a day-old frame
# Build both here when missing or stale.
build_helper() {
  local src="$ROOT/plugins/$1/$2.swift" bin="$ROOT/plugins/$1/bin/$2"
  [ -f "$src" ] || return 0
  if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
    mkdir -p "$(dirname "$bin")"
    if swiftc -O -parse-as-library "$src" -o "$bin.tmp-$$" && mv -f "$bin.tmp-$$" "$bin"; then
      echo "built helper $bin"
    else
      rm -f "$bin.tmp-$$"
      echo "warn: could not build helper $bin"
    fi
  fi
}
build_helper camera-mac skysuit-camera
build_helper screen-mac skysuit-screen

# THE DRIVER PLUGINS: a fresh DMG carried NO plugins/, so hostd's
# default driver.adapter ("null") could never be satisfied — WHAT I SEE showed the desktop
# (the app's own ScreenCaptureKit capture, LiveScreen.swift) while the agent's screen.* tools
# answered "driver null". Bundle the two Mac plugins (screen driver + webcam tool, self-
# contained: plugin.json + index.mjs + the compiled Swift helper) under Contents/Resources/
# plugins — the host resolves <root>/plugins relative to the bundle root — and the app
# writes driver.adapter="screen-mac" + model.vision=true when the agent activates or the
# Computer-vision toggle turns on (SettingsConfigStore.ensureLocalDriver).
for plug in screen-mac camera-mac notion; do
  if [ -f "$ROOT/plugins/$plug/plugin.json" ]; then
    rm -rf "$RESROOT/plugins/$plug"
    mkdir -p "$RESROOT/plugins"
    cp -R "$ROOT/plugins/$plug" "$RESROOT/plugins/$plug"
    for f in "$RESROOT/plugins/$plug/bin/"*; do
      [ -f "$f" ] && chmod +x "$f"
    done
    echo "bundled plugin $plug → Contents/Resources/plugins/$plug"
  else
    echo "warn: plugin $plug not found at $ROOT/plugins/$plug — the DMG's agent will be on the null driver" >&2
  fi
done

# Code signing lives in the CLI (`yarn skysuit sign mac`): ad-hoc by default with a
# STABLE designated requirement:
# a plain ad-hoc signature's designated requirement is its cdhash, which
# changes on EVERY rebuild — so macOS TCC dropped the Screen Recording and
# Accessibility grants whenever the app was rebuilt. Signing with an explicit
# identifier-only requirement keeps those grants across rebuilds.
# SKYSUIT_SIGN_IDENTITY=<name> signs with a real identity instead (hardened
# runtime + timestamp — the Developer ID shape a distribution build needs).
# A signing or verification failure FAILS THE BUILD: a broken signature is not
# a successful build, and a warning followed by "built" reported one.
SIGN_ARGS=(sign mac --app "$APP")
if [ -n "${SKYSUIT_SIGN_IDENTITY:-}" ]; then
  SIGN_ARGS+=(--identity "$SKYSUIT_SIGN_IDENTITY")
fi
if ! (cd "$ROOT" && node --import tsx skysuit/apps/skysuit-cli/src/cli.ts "${SIGN_ARGS[@]}"); then
  echo "error: code signing failed — the build is NOT valid" >&2
  exit 1
fi
echo "built $APP — v$VERSION (build $BUILD)"
echo "open it with:  open '$APP'"
