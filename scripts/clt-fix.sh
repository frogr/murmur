#!/bin/bash
# Detects and works around a broken Command Line Tools install where stale
# files from an older CLT survived an upgrade. Two symptoms, both fatal:
#
#  1. Stale *.private.swiftinterface files shadow the current
#     PackageDescription/PackagePlugin modules, so every SwiftPM manifest
#     fails to link ("Undefined symbols ... swiftLanguageVersions:
#     [SwiftVersion]?"). Fixed by a user-space copy of the SwiftPM lib dir
#     (use as SWIFTPM_CUSTOM_LIBS_DIR).
#
#  2. A stale usr/include/swift/module.modulemap coexists with the current
#     bridging.modulemap, both defining module SwiftBridging, which breaks
#     every clang module build ("redefinition of module 'SwiftBridging'",
#     surfaced as "failed to build module 'Foundation'; this SDK is not
#     supported by the compiler"). Fixed by a VFS overlay that hides the
#     stale file (pass as `-vfsoverlay <yaml>` to swiftc).
#
# Usage: clt-fix.sh libs-dir | vfsoverlay
# Prints the relevant path, or nothing if that fix isn't needed (healthy CLT).
set -euo pipefail

MODE="${1:-libs-dir}"
CLT="$(xcode-select -p)"
FIXROOT="$HOME/.swiftpm-clt-fix"

ver() { sed -n 's|^// swift-compiler-version: ||p' "$1" | head -1; }

libs_dir() {
    local pm="$CLT/usr/lib/swift/pm"
    local mod="$pm/ManifestAPI/PackageDescription.swiftmodule"
    local arch; arch="$(uname -m)"
    local priv="$mod/$arch-apple-macos.private.swiftinterface"
    local pub="$mod/$arch-apple-macos.swiftinterface"
    [ -f "$priv" ] && [ -f "$pub" ] || return 0
    [ "$(ver "$priv")" != "$(ver "$pub")" ] || return 0

    local fix="$FIXROOT/pm"
    local stamp="$fix/.source-version"
    local want; want="$(ver "$pub")"
    if [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$want" ]; then
        rm -rf "$fix"
        mkdir -p "$fix"
        cp -R "$pm/ManifestAPI" "$fix/ManifestAPI"
        [ -d "$pm/PluginAPI" ] && cp -R "$pm/PluginAPI" "$fix/PluginAPI"
        # Drop any private interface whose compiler version differs from its
        # public sibling — those are the stale leftovers.
        find "$fix" -name '*.private.swiftinterface' | while read -r private; do
            public="${private%.private.swiftinterface}.swiftinterface"
            if [ ! -f "$public" ] || [ "$(ver "$private")" != "$(ver "$public")" ]; then
                rm "$private"
            fi
        done
        echo "$want" > "$stamp"
    fi
    echo "$fix"
}

vfsoverlay() {
    local inc="$CLT/usr/include/swift"
    [ -f "$inc/module.modulemap" ] && [ -f "$inc/bridging.modulemap" ] || return 0
    grep -q 'module SwiftBridging' "$inc/module.modulemap" || return 0
    grep -q 'module SwiftBridging' "$inc/bridging.modulemap" || return 0

    local yaml="$FIXROOT/hide-stale-modulemap.yaml"
    if [ ! -f "$yaml" ]; then
        mkdir -p "$FIXROOT"
        touch "$FIXROOT/empty.modulemap"
        cat > "$yaml" <<EOF
{
  "version": 0,
  "roots": [
    {
      "name": "$inc",
      "type": "directory",
      "contents": [
        {
          "name": "module.modulemap",
          "type": "file",
          "external-contents": "$FIXROOT/empty.modulemap"
        }
      ]
    }
  ]
}
EOF
    fi
    echo "$yaml"
}

case "$MODE" in
    libs-dir)   libs_dir ;;
    vfsoverlay) vfsoverlay ;;
    *) echo "usage: clt-fix.sh libs-dir|vfsoverlay" >&2; exit 2 ;;
esac
