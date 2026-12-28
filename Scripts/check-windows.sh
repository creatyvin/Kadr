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
folder=$(cat "$root/final-dir")
check=$(mktemp -d "$root/inspect.XXXXXXXX")
seven="${SEVEN_ZIP:-$tools/tools/7zz}"
python="${PYTHON:-$tools/tools/venv/bin/python}"
"$seven" x "$exe" -o"$check" -y
"$python" - "$exe" "$folder" "$check" <<'PY'
import sys, pathlib, hashlib, pefile, os
setup, folder, tree = map(pathlib.Path,sys.argv[1:])
def digest(f):
    h = hashlib.sha256()
    with f.open('rb') as data:
        for chunk in iter(lambda: data.read(1048576), b''):
            h.update(chunk)
    return h.hexdigest()
expected = {f.relative_to(folder) for f in folder.rglob('*') if f.is_file()}
found = {f.relative_to(tree) for f in tree.rglob('*') if f.is_file() and '$PLUGINSDIR' not in f.parts}
# 7-Zip represents NSIS's dynamic output directory as literal $OUTDIR.
uninstaller = pathlib.Path('$OUTDIR/Uninstall.exe')
assert found == expected | {uninstaller}, (found-expected,expected-found)
for path in expected:
    assert digest(folder/path) == digest(tree/path), path
print('Identical files:',len(expected))
addon = tree/'resources/koffi.node'
pe = pefile.PE(str(addon),fast_load=True)
assert pe.FILE_HEADER.Machine == 0x8664 and pe.FILE_HEADER.Characteristics & 0x2000
assert b'MIT License' in (tree/'resources/LICENSE-koffi.txt').read_bytes()
pe.close()
for p,arch in [(setup,0x14c),(tree/'Kadr.exe',0x8664),(tree/uninstaller,0x14c)]:
    exe = pefile.PE(str(p),fast_load=True)
    assert exe.FILE_HEADER.Machine == arch
    signed = exe.OPTIONAL_HEADER.DATA_DIRECTORY[4].Size > 0
    if os.environ.get('KADR_WINDOWS_SIGNER'):
        assert signed, 'Missing certificate for ' + str(p)
    print(p.name, 'certificate present' if signed else 'unsigned')
    assert exe.OPTIONAL_HEADER.Subsystem == 2
    assert exe.OPTIONAL_HEADER.AddressOfEntryPoint
    exe.parse_data_directories(directories=[pefile.DIRECTORY_ENTRY['IMAGE_DIRECTORY_ENTRY_RESOURCE']])
    resources = {r.id for r in exe.DIRECTORY_ENTRY_RESOURCE.entries}
    assert {3,14}.issubset(resources)
    if p.name!='Uninstall.exe':
        infos = [entry.entries for group in exe.FileInfo for item in group if item.Key==b'StringFileInfo' for entry in item.StringTable]
        assert any(rec.get(b'ProductName')==b'Kadr' for rec in infos),infos
    print(p.name,hex(arch),'GUI, icon and entry point verified')
    exe.close()
assert digest(tree/'resources/app.asar')==digest(folder.parent.parent/'app.asar')
assert digest(tree/'resources/Kadr-test.mp4')==digest(pathlib.Path('Resources/Kadr-test.mp4'))
print('All Windows payload checks passed')
PY
