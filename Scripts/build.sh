#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/dist/Kadr.app"
mkdir -p .build/AppIcon.iconset "$app/Contents/MacOS" "$app/Contents/Resources"
flags=(-target arm64-apple-macosx14.0 -module-cache-path "$PWD/.build/modules")
swiftc "${flags[@]}" -O -whole-module-optimization -parse-as-library Sources/Kadr/*.swift -o .build/Kadr
swiftc "${flags[@]}" Scripts/icon.swift -o .build/icon
.build/icon
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
for locale in ru en; do
    mkdir -p "$app/Contents/Resources/$locale.lproj"
    cp "Resources/$locale.lproj/InfoPlist.strings" "$app/Contents/Resources/$locale.lproj/"
done
cp Resources/GoogleMark.png Resources/Kadr-test.mp4 "$app/Contents/Resources/"
./Scripts/bundle-google.sh "$app"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp .build/Kadr "$app/Contents/MacOS/Kadr"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements Resources/Kadr.entitlements "$app"
codesign --verify --strict --verbose=2 "$app"
file "$app/Contents/MacOS/Kadr"
ditto -c -k --norsrc --noextattr --keepParent "$app" dist/Kadr-arm64.zip
echo "$app"
