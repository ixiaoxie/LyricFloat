#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${LYRICFLOAT_BUILD_DIR:-$ROOT/.build-local}"
mkdir -p "$BUILD/cache"
export CLANG_MODULE_CACHE_PATH="$BUILD/cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD/cache/swift"
cd "$ROOT"
swift run --build-system native --cache-path "$BUILD/cache/spm" --scratch-path "$BUILD" --disable-sandbox LyricCoreChecks
