#!/bin/bash
# Assembles build/Murmur.app from the SwiftPM build products.
# Usage: scripts/bundle.sh [debug|release]   (default: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_PKG="$ROOT/Apps/MurmurMac"

if [ -z "${SWIFTPM_CUSTOM_LIBS_DIR:-}" ]; then
    FIX="$("$ROOT/scripts/clt-fix.sh" libs-dir)"
    [ -n "$FIX" ] && export SWIFTPM_CUSTOM_LIBS_DIR="$FIX"
fi
SWIFT_FLAGS=()
VFS="$("$ROOT/scripts/clt-fix.sh" vfsoverlay)"
[ -n "$VFS" ] && SWIFT_FLAGS=(
    -Xswiftc -vfsoverlay -Xswiftc "$VFS"
    -Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc "$VFS"
)
swift build --package-path "$APP_PKG" -c "$CONFIG" "${SWIFT_FLAGS[@]}"
BIN_PATH="$(swift build --package-path "$APP_PKG" -c "$CONFIG" --show-bin-path)"
BUNDLE="$ROOT/build/Murmur.app"

rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"

cp "$BIN_PATH/MurmurMac" "$BUNDLE/Contents/MacOS/Murmur"
cp "$APP_PKG/Info.plist" "$BUNDLE/Contents/Info.plist"

# Copy any SwiftPM resource bundles (e.g. model configs from dependencies).
find "$BIN_PATH" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$BUNDLE/Contents/Resources/" \;

# Embed dynamic frameworks from binary targets (llama.cpp).
LLAMA_FW="$ROOT/Packages/LlamaEngine/llama.xcframework/macos-arm64_x86_64/llama.framework"
if [ -d "$LLAMA_FW" ]; then
    mkdir -p "$BUNDLE/Contents/Frameworks"
    cp -R "$LLAMA_FW" "$BUNDLE/Contents/Frameworks/"
    install_name_tool -add_rpath "@executable_path/../Frameworks" \
        "$BUNDLE/Contents/MacOS/Murmur" 2>/dev/null || true
    codesign --force --sign - "$BUNDLE/Contents/Frameworks/llama.framework"
fi

# Ad-hoc sign so TCC permissions (mic, Accessibility) persist across rebuilds
# of the same identifier. --force replaces any prior signature.
codesign --force --sign - "$BUNDLE"

echo "Built $BUNDLE"
