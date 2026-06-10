#!/bin/bash
# Fetches the prebuilt llama.cpp xcframework (pinned release) into
# Packages/LlamaEngine/llama.xcframework. SwiftPM can't consume the GitHub
# release zip as a URL binaryTarget because the xcframework is nested under
# build-apple/, so it's a path binaryTarget populated by this script.
# No-op when already present.
set -euo pipefail

TAG="b9585"
SHA256="bfa379e61ced7fdc3615bb96bbc6983b6d834e76e31dc2e966bc7583338ab53b"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Packages/LlamaEngine/llama.xcframework"

[ -d "$DEST" ] && exit 0

echo "Fetching llama.cpp $TAG xcframework (~200 MB)…"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ZIP="$TMP/llama.zip"
curl -L --fail -o "$ZIP" \
    "https://github.com/ggml-org/llama.cpp/releases/download/$TAG/llama-$TAG-xcframework.zip"

ACTUAL="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
if [ "$ACTUAL" != "$SHA256" ]; then
    echo "checksum mismatch for llama-$TAG-xcframework.zip" >&2
    echo "  expected $SHA256" >&2
    echo "  actual   $ACTUAL" >&2
    exit 1
fi

unzip -q "$ZIP" -d "$TMP/unzipped"
mv "$TMP/unzipped/build-apple/llama.xcframework" "$DEST"
echo "Installed $DEST"
