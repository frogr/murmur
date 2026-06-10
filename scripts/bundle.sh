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

# Pick a signing identity. A stable self-signed identity (from
# `make setup-signing`) keeps TCC grants — Accessibility especially — valid
# across rebuilds. Without it we fall back to ad-hoc, whose designated
# requirement is the cdhash and so changes every build, silently breaking the
# Accessibility grant. See scripts/setup-signing.sh / docs/DECISIONS.md.
SIGN_IDENTITY="Murmur Local Signing"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$SIGN_IDENTITY" \
   || security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_IDENTITY"; then
    SIGN_ARGS=(--sign "$SIGN_IDENTITY")
    echo "Signing with stable identity '$SIGN_IDENTITY' (TCC grants persist)."
else
    SIGN_ARGS=(--sign -)
    echo "Signing ad-hoc (run 'make setup-signing' so Accessibility survives rebuilds)."
fi

# Embed dynamic frameworks from binary targets (llama.cpp).
LLAMA_FW="$ROOT/Packages/LlamaEngine/llama.xcframework/macos-arm64_x86_64/llama.framework"
if [ -d "$LLAMA_FW" ]; then
    mkdir -p "$BUNDLE/Contents/Frameworks"
    cp -R "$LLAMA_FW" "$BUNDLE/Contents/Frameworks/"
    install_name_tool -add_rpath "@executable_path/../Frameworks" \
        "$BUNDLE/Contents/MacOS/Murmur" 2>/dev/null || true
    codesign --force "${SIGN_ARGS[@]}" "$BUNDLE/Contents/Frameworks/llama.framework"
fi

# Sign the app last (after nested code). --force replaces any prior signature.
codesign --force "${SIGN_ARGS[@]}" "$BUNDLE"

echo "Built $BUNDLE"
