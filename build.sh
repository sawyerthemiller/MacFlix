#!/bin/bash
# Builds MacFlix.app into ./build. Usage: ./build.sh [debug|release|universal]
# "universal" makes the app that gets published: Apple Silicon and Intel in one, in
# build/universal, with a zip next to it.
set -euo pipefail
cd "$(dirname "$0")"
MODE="${1:-release}"
if [ "$MODE" = universal ]; then
  FLAGS=(-c release --arch arm64 --arch x86_64)
  APP="build/universal/MacFlix.app"
else
  FLAGS=(-c "$MODE")
  APP="build/MacFlix.app"
fi
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/Macflix"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Macflix"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
if [ ! -f build/AppIcon.icns ]; then
  SET="build/AppIcon.iconset"; mkdir -p "$SET"
  swiftc -O Tools/makeicon.swift -o build/makeicon
  for s in 16 32 128 256 512; do
    ./build/makeicon $s "$SET/icon_${s}x${s}.png"
    ./build/makeicon $((s*2)) "$SET/icon_${s}x${s}@2x.png"
  done
  iconutil -c icns "$SET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [ "$MODE" = universal ]; then
  # Signed ad hoc: a development certificate would put its owner's name and email in the
  # download. Stripped because the debug symbols hold this Mac's folder names.
  strip -S -x "$APP/Contents/MacOS/Macflix"
  codesign --force --sign - "$APP"
  VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
  ZIP="build/universal/MacFlix-$VERSION-mac-universal.zip"
  rm -f "$ZIP"
  ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
  echo "Built $APP and $ZIP"
  exit
fi
# A stable signing identity keeps macOS permissions (keychain, etc.) across rebuilds.
IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
