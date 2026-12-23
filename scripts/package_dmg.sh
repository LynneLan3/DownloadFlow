#!/bin/sh
# Builds build/DownloadFlow.app and packages it as dist/DownloadFlow-<version>.dmg
# with a styled Finder window (background art, icon positions, volume icon).
#
# Uses dmgbuild (https://github.com/dmgbuild/dmgbuild) in a local virtualenv under
# artifacts/dmgvenv, bootstrapped on first run. Without dmgbuild the script falls
# back to a plain `hdiutil` image (drag-to-install still works, just unstyled).
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
DIST="$ROOT/dist"
OUT="$DIST/DownloadFlow-$VERSION.dmg"
VENV="$ROOT/artifacts/dmgvenv"
DMGBUILD="$VENV/bin/dmgbuild"

mkdir -p "$DIST"
"$ROOT/scripts/build_app.sh"

if [ ! -x "$DMGBUILD" ]; then
  echo "==> Setting up dmgbuild in $VENV (one-time, needs network)"
  python3 -m venv "$VENV" >/dev/null 2>&1 || true
  "$VENV/bin/pip" install -q dmgbuild >/dev/null 2>&1 || true
fi

rm -f "$OUT"

if [ -x "$DMGBUILD" ]; then
  echo "==> Creating styled disk image"
  "$DMGBUILD" -s "$ROOT/scripts/dmg_settings.py" -D "root=$ROOT" "DownloadFlow" "$OUT"
else
  echo "==> dmgbuild unavailable; creating a plain disk image with hdiutil"
  STAGE="$DIST/.stage"
  rm -rf "$STAGE"; mkdir -p "$STAGE"
  cp -R "$ROOT/build/DownloadFlow.app" "$STAGE/"
  cp "$ROOT/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -quiet -volname "DownloadFlow" -srcfolder "$STAGE" -ov -format UDZO "$OUT"
  rm -rf "$STAGE"
fi

echo "Built $OUT"
