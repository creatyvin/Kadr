#!/bin/bash
# Called for the main binary, native module, NSIS uninstaller and final setup.
set -euo pipefail
file="${1:?Expected a Windows executable}"
"${KADR_WINDOWS_SIGNER:?Missing Authenticode signing tool}" "$file"
osslsigncode verify -in "$file"
