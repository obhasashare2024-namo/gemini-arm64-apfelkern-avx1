#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT_DIR:-$ROOT/build}"
mkdir -p "$OUT"

echo "[1/2] Building universal libnoglass.dylib (x86_64 + arm64)"
clang -arch arm64 -shared -O2 -fobjc-arc \
  -framework AppKit -framework QuartzCore -framework Foundation \
  "$ROOT/src/noglass_univ.m" -o "$OUT/libnoglass_arm64.dylib"
clang -arch x86_64 -shared -O2 \
  "$ROOT/src/noglass_univ.m" -o "$OUT/libnoglass_x64.dylib"
lipo -create "$OUT/libnoglass_arm64.dylib" "$OUT/libnoglass_x64.dylib" \
  -output "$OUT/libnoglass.dylib"

echo "[2/2] Building universal gai_shim.dylib (x86_64 + arm64)"
clang -arch x86_64 -shared -O2 -Wall \
  "$ROOT/src/gai_shim.c" -o "$OUT/gai_shim_x64.dylib"
clang -arch arm64 -shared -O2 -Wall \
  "$ROOT/src/gai_shim.c" -o "$OUT/gai_shim_arm64.dylib"
lipo -create "$OUT/gai_shim_x64.dylib" "$OUT/gai_shim_arm64.dylib" \
  -output "$OUT/gai_shim.dylib"

file "$OUT/libnoglass.dylib" "$OUT/gai_shim.dylib"
shasum -a 256 "$OUT/libnoglass.dylib" "$OUT/gai_shim.dylib"
