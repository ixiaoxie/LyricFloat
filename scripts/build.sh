#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${LYRICFLOAT_BUILD_DIR:-$ROOT/.build-local}"
OUT="${LYRICFLOAT_OUTPUT_DIR:-$ROOT/build-output}"
mkdir -p "$BUILD/cache" "$OUT"
export CLANG_MODULE_CACHE_PATH="$BUILD/cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD/cache/swift"
cd "$ROOT"
SOURCE_PATH_FLAGS=(-Xswiftc -file-prefix-map -Xswiftc "$ROOT=.")
swift build -c release "${SOURCE_PATH_FLAGS[@]}" --build-system native --cache-path "$BUILD/cache/spm" --scratch-path "$BUILD" --disable-sandbox --product LyricFloat
swift build -c release "${SOURCE_PATH_FLAGS[@]}" --build-system native --cache-path "$BUILD/cache/spm" --scratch-path "$BUILD" --disable-sandbox --product MusicWatcher
BIN="$(swift build -c release "${SOURCE_PATH_FLAGS[@]}" --build-system native --cache-path "$BUILD/cache/spm" --scratch-path "$BUILD" --disable-sandbox --show-bin-path)"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/lyricfloat.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/浮光歌词.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/LyricFloat" "$APP/Contents/MacOS/LyricFloat.next"
mv -f "$APP/Contents/MacOS/LyricFloat.next" "$APP/Contents/MacOS/LyricFloat"
cp "$ROOT/scripts/Info.plist" "$APP/Contents/Info.plist"
HELPER="$APP/Contents/Library/LoginItems/MusicWatcher.app"
mkdir -p "$HELPER/Contents/MacOS"
cp "$BIN/MusicWatcher" "$HELPER/Contents/MacOS/MusicWatcher"
cp "$ROOT/scripts/Watcher-Info.plist" "$HELPER/Contents/Info.plist"
# Remove linker debug maps containing local build paths before signing.
for binary in "$APP/Contents/MacOS/LyricFloat" "$HELPER/Contents/MacOS/MusicWatcher"; do
    /usr/bin/strip -S "$binary"
done
# A new binary must receive a fresh SM launch constraint on locally signed updates.
FINGERPRINT="$(cat "$HELPER/Contents/MacOS/MusicWatcher" "$ROOT/scripts/Watcher-Info.plist" | shasum -a 256 | cut -c1-16)"
HELPER_ID="local.youhao.LyricFloat.MusicWatcher.v$FINGERPRINT"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $HELPER_ID" "$HELPER/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LFWatcherIdentifier string $HELPER_ID" "$HELPER/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LFWatcherIdentifier string $HELPER_ID" "$APP/Contents/Info.plist"
# Finder may add display metadata when a prior build is opened. Only remove
# these generated-bundle attributes that codesign explicitly rejects.
/usr/bin/xattr -dr com.apple.FinderInfo "$APP" 2>/dev/null || true
/usr/bin/xattr -dr com.apple.ResourceFork "$APP" 2>/dev/null || true
/usr/bin/codesign --force --sign - --identifier "$HELPER_ID" "$HELPER"
/usr/bin/codesign --force --sign - --identifier local.youhao.LyricFloat "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
/usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$APP" "$OUT/浮光歌词.zip"
echo "Built: $OUT/浮光歌词.zip (extract into ~/Applications)"
