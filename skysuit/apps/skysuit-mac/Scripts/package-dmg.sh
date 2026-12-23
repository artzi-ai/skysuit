#!/bin/bash
# Packages Skysuit.app as a downloadable DMG.
#
# The DMG opens as the classic "drag to Applications" window: the Skysuit.app
# icon (left) and an Applications alias (right) over the Skysuit background
# (assets/brand/dmg-background.png — logo, arrow, "Drag Skysuit into
# Applications"), laid out with Finder through the disk's .DS_Store.
#
# The app is SELF-CONTAINED: build-app.sh puts its runtime root (config example,
# skins, skysuit/packages/skins/examples) inside Contents/Resources, so Skysuit.app can
# be dragged into /Applications on its own (SkysuitPaths.root() falls back to
# the bundle Resources; its data dir becomes ~/Library/Application Support/Skysuit).
#
#   bash Scripts/package-dmg.sh                 # rebuild the app, stage, hdiutil → build/Skysuit-<version>.dmg
#   SKIP_BUILD=1 bash Scripts/package-dmg.sh    # package the existing build/Skysuit.app as it stands
#
# The app is ad-hoc code-signed (the CLI's `sign mac`): on another Mac the first
# launch is right-click → Open (or `xattr -dr com.apple.quarantine Skysuit.app`).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(cd ../../.. && pwd)"

VERSION="$(tr -d '[:space:]' < version.txt 2>/dev/null || true)"
[ -n "${VERSION:-}" ] || VERSION=0.0.0

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  bash Scripts/build-app.sh
fi
APP="$PWD/build/Skysuit.app"
[ -d "$APP" ] || { echo "no app at $APP — run Scripts/build-app.sh first" >&2; exit 1; }
BUILD="$(tr -dc '0-9' < build.txt 2>/dev/null || true)"
[ -d "$APP/Contents/Resources/skysuit/packages" ] || {
  echo "Skysuit.app has no bundled runtime root (Contents/Resources/skysuit/packages) — rebuild with Scripts/build-app.sh" >&2; exit 1
}

# SIGNATURE GATE: a DMG is a distribution build. The app must carry a valid
# signature (verify --deep --strict). With SKYSUIT_SIGN_IDENTITY set the signed
# authority must be that identity; SKYSUIT_REQUIRE_DEVELOPER_ID=1 requires a
# Developer ID Application certificate. A missing or wrong signature FAILS the
# package instead of shipping an unsigned build.
if ! codesign --verify --deep --strict --verbose=2 "$APP"; then
  echo "FAIL: $APP does not verify — sign it first (Scripts/build-app.sh or: yarn skysuit sign mac)" >&2
  exit 1
fi
if [ -n "${SKYSUIT_SIGN_IDENTITY:-}" ]; then
  if ! codesign -dv --verbose=2 "$APP" 2>&1 | grep -q "Authority=${SKYSUIT_SIGN_IDENTITY}"; then
    echo "FAIL: $APP is not signed by the expected identity '${SKYSUIT_SIGN_IDENTITY}' — refusing to package" >&2
    codesign -dv --verbose=2 "$APP" >&2 || true
    exit 1
  fi
fi
if [ "${SKYSUIT_REQUIRE_DEVELOPER_ID:-0}" = "1" ]; then
  if ! codesign -dv --verbose=2 "$APP" 2>&1 | grep -q "Authority=Developer ID Application"; then
    echo "FAIL: SKYSUIT_REQUIRE_DEVELOPER_ID=1 but $APP is not signed with a Developer ID Application certificate" >&2
    exit 1
  fi
fi

VOLNAME="Skysuit ${VERSION}"
OUT="$PWD/build/Skysuit-${VERSION}.dmg"
BG="$ROOT/assets/brand/dmg-background.png"
[ -f "$BG" ] || { echo "missing DMG background $BG (render it: python3 Scripts/make-dmg-background.py)" >&2; exit 1; }

WORK="$(mktemp -d)"
STAGE="$WORK/stage"
MNT=""
RW="$WORK/Skysuit-rw.dmg"
cleanup() {
  [ -n "$MNT" ] && mount | grep -q "on ${MNT} " && hdiutil detach "$MNT" -force >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

# the volume: the app, the Applications drop-link, and the hidden background
mkdir -p "$STAGE/.background"
cp -R "$APP" "$STAGE/Skysuit.app"
ln -s /Applications "$STAGE/Applications"
cp "$BG" "$STAGE/.background/background.png"
[ -f "$ROOT/assets/brand/dmg-background@2x.png" ] && cp "$ROOT/assets/brand/dmg-background@2x.png" "$STAGE/.background/background@2x.png"

rm -f "$RW"
hdiutil create -volname "$VOLNAME" -srcfolder "$STAGE" -ov -format UDRW "$RW" >/dev/null
# attach where Finder sees it (/Volumes/<volname>) — Finder cannot address a
# volume mounted at a private mountpoint
MNT="$(hdiutil attach "$RW" -readwrite -noverify -noautoopen | awk -F'\t' 'END{print $NF}')"
[ -d "$MNT" ] || { echo "attach failed (mount: '$MNT')" >&2; exit 1; }

# the Finder window: 600x400 pt content (the background's size), icon view,
# Skysuit.app at the left, Applications at the right — the arrow between them.
osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "${VOLNAME}"
    open
    tell container window
      set current view to icon view
      set toolbar visible to false
      set statusbar visible to false
      set pathbar visible to false
      -- bounds are the whole window (content + title bar) in screen space
      set bounds to {200, 140, 800, 568}
    end tell
    tell the icon view options of container window
      set arrangement to not arranged
      set icon size to 128
      set background picture to (POSIX file "${MNT}/.background/background.png")
    end tell
    set position of item "Skysuit.app" of container window to {150, 205}
    set position of item "Applications" of container window to {450, 205}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT

sync
[ -f "$MNT/.DS_Store" ] || echo "warn: no .DS_Store on the volume — the installer window layout may not stick" >&2
hdiutil detach "$MNT" >/dev/null
MNT=""

rm -f "$OUT"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null

# prove the finished image carries the layout + the drop link
MNT="$(hdiutil attach "$OUT" -readonly -noverify -noautoopen | awk -F'\t' 'END{print $NF}')"
[ -d "$MNT" ] || { echo "FAIL: could not mount $OUT" >&2; exit 1; }
test -f "$MNT/.DS_Store" || { echo "FAIL: $OUT has no .DS_Store (window layout)" >&2; exit 1; }
test -L "$MNT/Applications" || { echo "FAIL: $OUT has no Applications link" >&2; exit 1; }
test -d "$MNT/Skysuit.app/Contents/Resources/skysuit/packages" || { echo "FAIL: $OUT's app is not self-contained" >&2; exit 1; }
# the driver plugins ride in the DMG (a fresh install otherwise runs on the null driver)
test -f "$MNT/Skysuit.app/Contents/Resources/plugins/screen-mac/plugin.json" || { echo "FAIL: $OUT carries no screen-mac driver plugin" >&2; exit 1; }
test -f "$MNT/Skysuit.app/Contents/Resources/plugins/camera-mac/plugin.json" || { echo "FAIL: $OUT carries no camera-mac plugin" >&2; exit 1; }
test -f "$MNT/Skysuit.app/Contents/Resources/plugins/notion/plugin.json" || { echo "FAIL: $OUT carries no notion tool plugin" >&2; exit 1; }
hdiutil detach "$MNT" >/dev/null
MNT=""

echo "packaged $OUT — Skysuit v$VERSION (build ${BUILD:-?})"
echo "mount it with:  open '$OUT'"
