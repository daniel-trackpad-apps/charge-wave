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
# app icon: Resources/AppIcon.icon (Icon Composer) → Assets.car for macOS 26+, AppIcon.icns for older systems
xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --platform macosx --target-device mac \
  --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist build/icon-partial.plist >/dev/null
# actool's AppIcon.icns only carries 16 and 128 px; rebuild it with every size for macOS 14–15
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [[ -x "$ICTOOL" ]]; then
  rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
  "$ICTOOL" Resources/AppIcon.icon --export-image --output-file build/icon-1024.png --platform macOS \
    --rendition Default --width 1024 --height 1024 --scale 1 >/dev/null
  for px in 16 32 128 256 512; do
    sips -z $px $px build/icon-1024.png --out build/AppIcon.iconset/icon_${px}x${px}.png >/dev/null
    sips -z $((px * 2)) $((px * 2)) build/icon-1024.png --out build/AppIcon.iconset/icon_${px}x${px}@2x.png >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
fi
# stable identity → the Screen Recording permission survives rebuilds
ID=$(security find-identity -v -p codesigning | grep -m1 "Apple Development" | awk '{print $2}')
codesign --force --sign "${ID:--}" "$APP" >/dev/null 2>&1
echo "built: $APP"
