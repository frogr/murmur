#!/bin/bash
# Packages build/Murmur.app into a distributable disk image at
# build/Murmur.dmg (drag-to-Applications layout).
#
# Local/unsigned use works out of the box but Gatekeeper will warn on other
# Macs ("can't be opened because Apple cannot check it"). For real internet
# distribution, sign with a Developer ID and notarize — see
# docs/DISTRIBUTION.md. This script will use a Developer ID automatically if
# DEVID_APP is set (e.g. DEVID_APP="Developer ID Application: Your Name (TEAMID)").
set -euo pipefail

APP="build/Murmur.app"
DMG="build/Murmur.dmg"
VOL_NAME="Murmur"

if [ ! -d "$APP" ]; then
    echo "error: $APP not found. Run 'make build' first." >&2
    exit 1
fi

# Read the marketing version from the app's Info.plist when available.
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "$APP/Contents/Info.plist" 2>/dev/null || echo '0.1.0')"

echo "Packaging Murmur $VERSION → $DMG"

# Optional Developer ID re-sign (hardened runtime) before packaging.
if [ -n "${DEVID_APP:-}" ]; then
    echo "Re-signing app with Developer ID: $DEVID_APP"
    codesign --force --deep --options runtime --timestamp \
        --sign "$DEVID_APP" "$APP"
    codesign --verify --deep --strict "$APP"
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$STAGE" \
    -ov -format UDZO \
    "$DMG" >/dev/null

echo "Built $DMG"

# Notarize + staple when an Apple notarytool keychain profile is provided.
# Set up once: xcrun notarytool store-credentials murmur-notary \
#   --apple-id you@example.com --team-id TEAMID --password <app-specific-pw>
if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "Submitting $DMG for notarization (profile: $NOTARY_PROFILE)…"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    echo "Notarized + stapled."
else
    echo "Note: unsigned/un-notarized DMG. Other Macs will show a Gatekeeper"
    echo "warning. See docs/DISTRIBUTION.md to set DEVID_APP + NOTARY_PROFILE."
fi
