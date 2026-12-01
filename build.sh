#!/bin/sh
set -eu
cd "$(dirname "$0")"
app_name="Dial Timer.app"
app="build/$app_name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun swiftc -O -swift-version 6 -target "$(uname -m)-apple-macos26.0" \
    -module-cache-path build/ModuleCache \
    ./*.swift -o "$app/Contents/MacOS/DialTimer"
cp Info.plist "$app/Contents/Info.plist"
cp DialTimer.icns Tick.wav "$app/Contents/Resources/"
codesign --force --sign - "$app"
printf 'Built %s\n' "$app"

dmg="build/DialTimer.dmg"
dmg_work="$(mktemp -d build/dmg.XXXXXXXX)"
trap 'rm -rf "$dmg_work"' EXIT
stage="$dmg_work/stage"
mkdir "$stage"
ditto "$app" "$stage/$app_name"
codesign --verify --deep --strict "$stage/$app_name"
ln -s /Applications "$stage/Applications"

hdiutil makehybrid -hfs -hfs-volume-name "Dial Timer" -o "$dmg_work/staging.dmg" "$stage"
hdiutil convert "$dmg_work/staging.dmg" -format UDZO -o "$dmg_work/DialTimer.dmg"
hdiutil verify "$dmg_work/DialTimer.dmg"
mv -f "$dmg_work/DialTimer.dmg" "$dmg"
printf 'Built %s\n' "$dmg"
