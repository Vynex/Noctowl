#!/bin/sh
# Builds build/Noctowl.app (universal, menu bar only, no Dock icon) with its background helper.
set -e
cd "$(dirname "$0")"
OUT="${BUILD_DIR:-build}"
APP="$OUT/Noctowl.app"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons" "$OUT/tmp"

for arch in arm64 x86_64; do
  T="$arch-apple-macosx13.0"
  swiftc -O -swift-version 5 -target "$T" Sources/App/main.swift Sources/App/Settings.swift Sources/Shared/Protocol.swift \
    -o "$OUT/tmp/app-$arch"
  swiftc -O -swift-version 5 -target "$T" Sources/Helper/main.swift Sources/Shared/Protocol.swift \
    -o "$OUT/tmp/helper-$arch"
done
lipo -create "$OUT"/tmp/app-arm64 "$OUT"/tmp/app-x86_64 -output "$APP/Contents/MacOS/Noctowl"
lipo -create "$OUT"/tmp/helper-arm64 "$OUT"/tmp/helper-x86_64 -output "$APP/Contents/MacOS/noctowl-helper"
rm -rf "$OUT/tmp"

cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns Resources/Menu*.png "$APP/Contents/Resources/"
cp Resources/vynex.noctowl.helper.plist "$APP/Contents/Library/LaunchDaemons/"
codesign --force --sign - --identifier vynex.noctowl.helper "$APP/Contents/MacOS/noctowl-helper"
codesign --force --sign - --identifier vynex.noctowl.app "$APP"
echo "Built $APP"
