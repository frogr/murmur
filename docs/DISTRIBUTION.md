# Distributing Murmur

How to turn `build/Murmur.app` into a disk image people can download and run
without scary warnings. Three tiers, cheapest first.

## Tier 0 — local / unsigned DMG (works today, no account)

```sh
make dmg            # → build/Murmur.dmg (drag-to-Applications layout)
```

This is what `scripts/make-dmg.sh` produces today: the app, an `Applications`
symlink, compressed (UDZO). It installs fine on **your** machine.

The catch: on anyone else's Mac, Gatekeeper blocks it — *"Murmur can't be
opened because Apple cannot check it for malicious software."* The local
signing identity (`make setup-signing`) is self-signed, so the system doesn't
trust it. Users *can* bypass (right-click → Open, or `xattr -dr
com.apple.quarantine /Applications/Murmur.app`), but that is not something to
ask strangers on the internet to do. Fine for sending to a few teammates.

## Tier 1 — Developer ID signed + notarized (the real answer)

This is how indie macOS apps ship. Requirements:

1. **Apple Developer Program membership** — $99/year
   (<https://developer.apple.com/programs/>).
2. A **Developer ID Application** certificate (create in Xcode → Settings →
   Accounts → Manage Certificates, or the developer portal). This is
   different from the local self-signed cert; only Apple can issue it, and
   it's what makes other Macs trust the app.
3. An **app-specific password** for notarization
   (<https://appleid.apple.com> → Sign-In & Security → App-Specific
   Passwords).

One-time setup of a notarization profile in your keychain:

```sh
xcrun notarytool store-credentials murmur-notary \
    --apple-id you@example.com \
    --team-id   YOURTEAMID \
    --password  abcd-efgh-ijkl-mnop      # the app-specific password
```

Then every release is one command — the script already supports it:

```sh
make build
DEVID_APP="Developer ID Application: Your Name (YOURTEAMID)" \
NOTARY_PROFILE="murmur-notary" \
  ./scripts/make-dmg.sh
```

What that does (all wired in `scripts/make-dmg.sh`):

- Re-signs the app with the Developer ID cert, **hardened runtime**
  (`--options runtime`) and a secure timestamp. Hardened runtime is mandatory
  for notarization.
- Builds the DMG.
- Submits it to Apple's notary service and **waits** for the result
  (usually a few minutes; Apple scans for malware, it's automated — not human
  review like the App Store).
- **Staples** the notarization ticket onto the DMG so it validates even
  offline.

Result: `build/Murmur.dmg` opens with no warnings on any Mac. Host it on a
website, GitHub Releases, etc.

### Entitlements note

Murmur uses the microphone and Accessibility/CGEvent APIs. Under hardened
runtime you may need an entitlements plist with:

- `com.apple.security.device.audio-input` (microphone)
- keep it **non-sandboxed** — App Sandbox would block the global hotkey
  monitor and synthetic-paste insertion, so Murmur ships as a Developer
  ID app (direct distribution), **not** Mac App Store.

Add `--entitlements path/to/Murmur.entitlements` to the `codesign` call in
`make-dmg.sh` if Apple's notary log flags a missing entitlement. (A bare
hardened-runtime sign with no entitlements is the usual starting point and
often passes.)

## Tier 2 — auto-update + a real website

Once notarized DMGs flow, polish the distribution:

- **Sparkle** (<https://sparkle-project.org>) for in-app auto-update. Needs
  an appcast XML feed and EdDSA-signed updates. This is the standard for
  non-App-Store macOS apps.
- **GitHub Releases** as the host (free, versioned, direct download URLs the
  appcast can point at).
- A landing page with the download button, a short demo GIF/video, and the
  permissions explainer. The README's "How a dictation flows" diagram is good
  source material.
- Version bumps: edit `CFBundleShortVersionString` / `CFBundleVersion` in
  `Apps/MurmurMac/Info.plist` before `make dmg`; the script reads the version
  into the DMG name/volume.

## Checklist for a public v0.1

- [ ] Apple Developer Program enrolled; Developer ID Application cert in
      keychain.
- [ ] `notarytool` profile stored (`murmur-notary`).
- [ ] `DEVID_APP` + `NOTARY_PROFILE` set; `make build && ./scripts/make-dmg.sh`
      produces a stapled DMG.
- [ ] Verify on a *second* Mac (or a fresh user account) that it opens with
      no Gatekeeper prompt and that mic + Accessibility prompts appear
      correctly.
- [ ] Models download on first run (Whisper base.en ~290 MB, Qwen optional) —
      confirm the in-app download UX on a clean machine; they are **not**
      bundled in the DMG (keeps it small).
- [ ] Landing page + GitHub Release with the DMG attached.
