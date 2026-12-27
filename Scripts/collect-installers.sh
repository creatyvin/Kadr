#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
test "$version" = "$(node -p "require('./Windows/package.json').version")"
out=dist
if [[ "${KADR_PUBLIC:-0}" == 1 ]]; then out=dist/public; fi
release="$out/Kadr-$version"
mac="Kadr-$version-macOS-Universal.dmg"
win="Kadr-$version-Windows-x64-Setup.exe"
test -s "$out/$mac" && test -s "$out/$win" || exit 1
mkdir "$release"
cp "$out/$mac" "$out/$win" "$release/"
cp Docs/Start.ru.txt "$release/Инструкция.txt"
cd "$release"
shasum -a 256 "$mac" "$win" > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
ls -lh
