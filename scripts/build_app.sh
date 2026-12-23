#!/bin/sh
# Builds build/DownloadFlow.app from Sources/DownloadFlow (no external dependencies).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="$ROOT/build/DownloadFlow.app"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  -framework AppKit -framework CoreGraphics -framework CryptoKit -lz \
  "$ROOT"/Sources/DownloadFlow/*.swift \
  -o "$BUNDLE/Contents/MacOS/DownloadFlow"
cp "$ROOT/Resources/Info.plist" "$BUNDLE/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$BUNDLE/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$BUNDLE" >/dev/null 2>&1 || true
echo "Built $BUNDLE"
