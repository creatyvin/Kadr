#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
stage="$PWD/.build/share/mac-$version"
out="$PWD/dist"
if [[ "${KADR_PUBLIC:-0}" == 1 ]]; then
    stage="$PWD/.build/share/public/mac-$version"
    out="$PWD/dist/public"
fi
mkdir -p "$stage" "$out"
dmg="$out/Kadr-$version-macOS-Universal.dmg"
app="$stage/Kadr.app"
test ! -e "$app"
test ! -e "$dmg"
for arch in arm64 x86_64; do
    if [[ -z "${KADR_CACHE:-}" || ! -f "$stage/Kadr-$arch" ]]; then
        swiftc -target "$arch-apple-macosx14.0" -module-cache-path "$PWD/.build/modules" -O -whole-module-optimization -parse-as-library Sources/Kadr/*.swift -o "$stage/Kadr-$arch"
    fi
done
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/"
cp Resources/{Kadr-test.mp4,GoogleMark.png} LICENSE "$app/Contents/Resources/"
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
for locale in ru en; do
    mkdir -p "$app/Contents/Resources/$locale.lproj"
    cp "Resources/$locale.lproj/InfoPlist.strings" "$app/Contents/Resources/$locale.lproj/"
done
if [[ "${KADR_PUBLIC:-0}" == 1 ]]; then
    node Scripts/public-client.mjs "$app/Contents/Resources"
    cp Resources/UpdateKey.txt "$app/Contents/Resources/"
else
    export KADR_GOOGLE_DESKTOP="${KADR_GOOGLE_DESKTOP:-$PWD/dist/Kadr.app/Contents/Resources/GoogleDesktop.json}"
    export KADR_GOOGLE_PROJECT=kadr-desktop
    ./Scripts/bundle-google.sh "$app"
fi
lipo -create "$stage/Kadr-arm64" "$stage/Kadr-x86_64" -output "$app/Contents/MacOS/Kadr"
archs="$(lipo -archs "$app/Contents/MacOS/Kadr")"
[[ "$archs" == "x86_64 arm64" || "$archs" == "arm64 x86_64" ]]
codesign --force --sign - --options runtime --entitlements Resources/Kadr.entitlements "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
swiftc -module-cache-path "$PWD/.build/modules" Scripts/installer-art.swift -o "$stage/installer-art"
"$stage/installer-art" "$stage/background.png"
"${DMGBUILD:-.build/share/tools/venv/bin/dmgbuild}" -s Scripts/dmg-settings.py -D app="$app" -D background="$stage/background.png" "Kadr $version" "$dmg"
hdiutil verify "$dmg"
