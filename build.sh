#!/bin/zsh
# Builds "Charge Wave.app" inside ./build — nothing is written outside the project folder.
set -e
cd "${0:A:h}"
APP="build/Charge Wave.app"
mkdir -p build/ModuleCache "$APP/Contents/MacOS" "$APP/Contents/Resources"
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
  -module-cache-path build/ModuleCache \
  -framework AppKit -framework Metal -framework MetalKit -framework IOKit -framework QuartzCore -framework ServiceManagement -framework ScreenCaptureKit \
  Sources/*.swift -o "$APP/Contents/MacOS/ChargeWave"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# stable identity → the Screen Recording permission survives rebuilds
ID=$(security find-identity -v -p codesigning | grep -m1 "Apple Development" | awk '{print $2}')
codesign --force --sign "${ID:--}" "$APP" >/dev/null 2>&1
echo "built: $APP"
