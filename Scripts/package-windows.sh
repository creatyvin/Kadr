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
# Pinned Windows x64 Node-API binary, plus its MIT notice. No install hooks.
koffi="$tools/koffi"
mkdir -p "$koffi"
if [[ ! -f "$koffi/koromix-koffi-win32-x64-3.5.1.tgz" || ! -f "$koffi/koffi-3.5.1.tgz" ]]; then
    npm pack --ignore-scripts --silent --pack-destination "$koffi" @koromix/koffi-win32-x64@3.5.1 koffi@3.5.1
fi
echo "1261fef8911fd2507733bab0d1d3e4a975beb936e5b86f116fdd55630cdd2ecb  $koffi/koromix-koffi-win32-x64-3.5.1.tgz" | shasum -c -a 256
echo "e12040e2224a40a01f8422fd2c7d9333dbd4757f935dc09974024af510b74f93  $koffi/koffi-3.5.1.tgz" | shasum -c -a 256
folder=$(mktemp -d "$root/win/Kadr.XXXXXXXX")
unzip -q "$zip" -d "$folder"
node Windows/Build/stage.mjs
if [[ -e "$folder/resources/default_app.asar" ]]; then
    mv "$folder/resources/default_app.asar" "$folder.default_app.asar"
fi
cp "$root/app.asar" Resources/Kadr-test.mp4 "$folder/resources/"
tar -xOf "$koffi/koromix-koffi-win32-x64-3.5.1.tgz" package/win32_x64/koffi.node > "$folder/resources/koffi.node"
tar -xOf "$koffi/koffi-3.5.1.tgz" package/LICENSE.txt > "$folder/resources/LICENSE-koffi.txt"
node Windows/Build/brand.mjs "$folder"
if [[ -n "${KADR_WINDOWS_SIGNER:-}" ]]; then
    test -x "$KADR_WINDOWS_SIGNER"
    command -v osslsigncode >/dev/null
    bash Scripts/windows-sign.sh "$folder/Kadr.exe"
    bash Scripts/windows-sign.sh "$folder/resources/koffi.node"
    export KADR_SIGN_SCRIPT="$PWD/Scripts/windows-sign.sh"
else
    unset KADR_SIGN_SCRIPT
    echo "Windows preview only. No Authenticode publisher signature." >&2
fi
printf '%s' "$folder" > "$root/final-dir"
makensis -V3 "-DSIGN_SCRIPT=${KADR_SIGN_SCRIPT:-}" "-DICON=$root/payload/Kadr.ico" "-DFOLDER=$folder" "-DCLEAN=$root/uninstall.nsh" "-DOUT=$folder.exe" Windows/Build/Kadr.nsi
if [[ -n "${KADR_WINDOWS_SIGNER:-}" ]]; then bash Scripts/windows-sign.sh "$folder.exe"; fi
mv "$folder.exe" "$exe"
echo "$exe"
