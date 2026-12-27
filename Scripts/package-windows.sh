#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools="$PWD/.build/share"
root="$tools"
out="$PWD/dist"
if [[ "${KADR_PUBLIC:-0}" == 1 ]]; then
    root="$tools/public"
    out="$out/public"
fi
version=$(node -p "require('./Windows/package.json').version")
exe="$out/Kadr-$version-Windows-x64-Setup.exe"
zip="$tools/downloads/verified-electron-v45.8.2-win32-x64.zip"
mkdir -p "$root/win" "$out"
test ! -e "$exe"
echo "995589212d0daceb6e37e828dcc565765c343aba9bf2b7acbc4f912c8b1be3b3  $zip" | shasum -c -a 256
nsis="$tools/nsis/makensis/3.13"
if [[ -x "$nsis/bin/makensis" ]]; then
    export NSISDIR="$nsis/share/nsis"
    export PATH="$nsis/bin:$PATH"
fi
folder=$(mktemp -d "$root/win/Kadr.XXXXXXXX")
unzip -q "$zip" -d "$folder"
node Windows/Build/stage.mjs
if [[ -e "$folder/resources/default_app.asar" ]]; then
    mv "$folder/resources/default_app.asar" "$folder.default_app.asar"
fi
cp "$root/app.asar" Resources/Kadr-test.mp4 "$folder/resources/"
node Windows/Build/brand.mjs "$folder"
printf '%s' "$folder" > "$root/final-dir"
makensis -V3 "-DICON=$root/payload/Kadr.ico" "-DFOLDER=$folder" "-DCLEAN=$root/uninstall.nsh" "-DOUT=$folder.exe" Windows/Build/Kadr.nsi
mv "$folder.exe" "$exe"
echo "$exe"
