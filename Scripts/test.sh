#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
sources=()
for file in Sources/Kadr/*.swift; do
  if [[ "$file" != */App.swift ]]; then sources+=("$file"); fi
done
swiftc -target arm64-apple-macosx14.0 -parse-as-library -module-cache-path "$PWD/.build/modules" \
    "${sources[@]}" Tests/KadrTests/*.swift -o .build/KadrTests
.build/KadrTests
