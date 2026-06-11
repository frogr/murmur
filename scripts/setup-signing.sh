#!/bin/bash
# Creates a stable, self-signed code-signing identity in the login keychain so
# that macOS TCC grants (Accessibility, Microphone) survive rebuilds.
#
# Why this is needed: ad-hoc signing (`codesign -s -`) keys the app's
# "designated requirement" to the binary's cdhash, which changes on every code
# change. TCC ties the Accessibility grant to that requirement, so each rebuild
# silently invalidates the grant — the app appears toggled-on in System
# Settings but is not actually trusted, and toggling the stale entry does
# nothing. A self-signed certificate makes the requirement identity-based
# (`identifier "com.murmur.mac" and certificate leaf = <cert>`), which is
# stable across rebuilds, so you grant Accessibility once and it sticks.
#
# Run once: `make setup-signing` (or `./scripts/setup-signing.sh`).
# Idempotent: does nothing if the identity already exists.
set -euo pipefail

IDENTITY="Murmur Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$IDENTITY"; then
    echo "Signing identity '$IDENTITY' already present."
    exit 0
fi

echo "Creating self-signed code-signing identity '$IDENTITY'…"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.conf" <<EOF
[ req ]
distinguished_name = dn
prompt = no
x509_extensions = ext
[ dn ]
CN = $IDENTITY
[ ext ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.conf" 2>/dev/null

# macOS `security import` cannot verify OpenSSL 3.x's default PKCS12 MAC, so
# emit a legacy-compatible bundle (SHA1 MAC + 3DES PBE).
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/identity.p12" -passout pass:murmur -name "$IDENTITY" \
    -legacy -macalg sha1 -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES 2>/dev/null

# -T pre-authorizes codesign to use the key. macOS may still prompt once on
# first use ("codesign wants to use a key…") — choose Always Allow.
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P murmur \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null

# Trust the cert for code signing so codesign accepts it. Use the USER trust
# domain (no -d): the admin domain (-d) needs an admin authorization that
# fails silently in a script, leaving the identity untrusted
# (CSSMERR_TP_NOT_TRUSTED) so codesign can't use it. User-domain trust for the
# codeSign policy is enough and needs no admin.
if ! security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" \
        "$TMP/cert.pem" >/dev/null 2>&1; then
    echo "warning: could not mark the cert trusted for code signing." >&2
    echo "         If 'make build' reports 'no identity found', run:" >&2
    echo "         security add-trusted-cert -r trustRoot -p codeSign \\" >&2
    echo "             -k \"$KEYCHAIN\" <cert.pem>" >&2
fi

# Verify the identity is now valid for codesigning.
if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null \
        | grep -q "$IDENTITY"; then
    echo "'$IDENTITY' added to your login keychain and trusted for codesigning."
else
    echo "'$IDENTITY' added, but not yet valid for codesigning — see warning above." >&2
fi

# Authorize codesign to use the new key without a GUI prompt on every build.
# This needs your login keychain password (the one you log in to the Mac
# with). If you skip it, the first `make build` will instead show a
# "codesign wants to use a key" dialog — click "Always Allow" once.
echo
printf "Enter your macOS login password to finish setup (or press Return to skip): "
read -rs LOGIN_PW
echo
if [ -n "$LOGIN_PW" ]; then
    if security set-key-partition-list -S apple-tool:,apple:,codesign: \
        -s -k "$LOGIN_PW" "$KEYCHAIN" >/dev/null 2>&1; then
        echo "codesign authorized — builds will sign silently."
    else
        echo "Could not authorize automatically; on first build click \"Always Allow\"."
    fi
else
    echo "Skipped. On first build, click \"Always Allow\" on the codesign prompt."
fi

echo
echo "Next:"
echo "  1. make build"
echo "  2. If Murmur was already in System Settings > Accessibility, remove its"
echo "     stale entry (select it, click −) so the new signed app can be added."
echo "  3. Launch Murmur and grant Accessibility once — it now persists across"
echo "     rebuilds."
