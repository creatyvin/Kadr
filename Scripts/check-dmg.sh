#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
dmg="dist/Kadr-$version-macOS-Universal.dmg"
if [[ "${KADR_PUBLIC:-0}" == 1 ]]; then
    dmg="dist/public/Kadr-$version-macOS-Universal.dmg"
fi
mount=$(mktemp -d "$PWD/.build/check-dmg.XXXXXXXX")
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg"
trap 'hdiutil detach "$mount" && rmdir "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --strict --all-architectures --verbose=2 "$mount/Kadr.app"
test -f "$mount/.DS_Store"
ls -la "$mount"
if [[ "${KADR_PUBLIC:-0}" == 1 ]]; then
    test ! -e "$mount/Kadr.app/Contents/Resources/GoogleDesktop.json"
    cmp "$mount/Kadr.app/Contents/Resources/UpdateKey.txt" Resources/UpdateKey.txt
else
    cmp "$mount/Kadr.app/Contents/Resources/GoogleDesktop.json" "dist/Kadr.app/Contents/Resources/GoogleDesktop.json"
fi
cmp "$mount/Kadr.app/Contents/Resources/Kadr-test.mp4" Resources/Kadr-test.mp4
find "$mount/Kadr.app" -type f -print
lipo -archs "$mount/Kadr.app/Contents/MacOS/Kadr"
arch -arm64 "$mount/Kadr.app/Contents/MacOS/Kadr" --check-access
arch -x86_64 "$mount/Kadr.app/Contents/MacOS/Kadr" --check-access
