#!/bin/zsh
# Builds build/release/ChargeWave-<version>.dmg: Charge Wave.app plus an Applications shortcut.
# The app is signed ad hoc (no personal certificate inside); it isn't notarized.
set -e
cd "${0:A:h}/.."
./build.sh
VER=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
R=build/release
rm -rf $R && mkdir -p $R/stage
ditto "build/Charge Wave.app" "$R/stage/Charge Wave.app"
codesign --force --deep --sign - "$R/stage/Charge Wave.app"
codesign --verify --strict "$R/stage/Charge Wave.app"
ln -s /Applications "$R/stage/Applications"
hdiutil create -quiet -volname "Charge Wave" -srcfolder $R/stage -fs HFS+ -format UDZO -ov "$R/ChargeWave-$VER.dmg"
rm -rf $R/stage
shasum -a 256 "$R/ChargeWave-$VER.dmg"
