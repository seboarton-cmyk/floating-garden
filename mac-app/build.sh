#!/bin/bash
# Builds "Melody Meadow.app" (works on Apple silicon and Intel Macs) and a zip of it.
# Needs a Mac with Xcode or the Command Line Tools. Usage: mac-app/build.sh [out-dir]
set -euxo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
OUT="${1:-$ROOT/build}"
APP="$OUT/Melody Meadow.app"
rm -rf "$APP" "$OUT/obj"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT/obj"

for ARCH in arm64 x86_64; do
  xcrun swiftc -O -target "$ARCH-apple-macos11.0" -o "$OUT/obj/$ARCH" "$HERE/main.swift"
done
lipo -create -output "$APP/Contents/MacOS/Melody Meadow" "$OUT/obj/arm64" "$OUT/obj/x86_64"
rm -rf "$OUT/obj"

cp "$HERE/Info.plist" "$APP/Contents/Info.plist"
cp "$HERE/AppIcon.icns" "$HERE/server.pl" "$HERE/update-url.txt" "$APP/Contents/Resources/"
cp "$ROOT/game.html" "$APP/Contents/Resources/game.html"
cp "$ROOT/version.txt" "$APP/Contents/Resources/version.txt"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc signature (no Apple developer account), so the Mac accepts the app after "Open Anyway".
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

# The zip holds the app and a short "How to install" guide.
rm -rf "$OUT/Melody-Meadow-Mac.zip" "$OUT/zip"; mkdir "$OUT/zip"
ditto "$APP" "$OUT/zip/Melody Meadow.app"
cp "$HERE/How to install Melody Meadow.txt" "$OUT/zip/"
ditto -c -k --sequesterRsrc "$OUT/zip" "$OUT/Melody-Meadow-Mac.zip"
rm -rf "$OUT/zip"
echo "Built $APP"
echo "Zip:  $OUT/Melody-Meadow-Mac.zip"
