# Murmur Marketing

Remotion-based video toolkit: promos, teasers, and (eventually) App Store
previews are React components rendered to MP4 — every cut, spring, and pan
is code you can tweak and re-render.

## Quick start

```sh
npm install
npm run studio          # live-preview editor at localhost:3000
npm run render:who-else # render the teaser to out/
```

Renders happen in an offscreen headless browser; nothing takes over your
screen.

## Compositions

| ID | Format | What it is |
|----|--------|------------|
| `WhoElse` | 1920×1080, ~25s | "Who else is listening?" privacy-hook teaser, **unbranded**: the question flash-cut across app surfaces at accelerating tempo → black beat → "This one doesn't." → green reveal → icon-only mark + "Coming soon." |
| `WhoElseVertical` | 1080×1920 | Same unbranded teaser for Reels/TikTok/Shorts |
| `WhoElseBranded` | 1920×1080 | Same film with the full Murmur lockup and tagline, for after launch |
| `DictationHero` | 1920×1080, ~18s | Product walkthrough: hold right ⌘ → pill listens → refined text lands → prose/bullets/email modes → lockup |

## Component kit (`src/components/`)

- **GradientBackdrop** — the branded stage: near-black + drifting corner glows (mirrors `MurmurBackground`)
- **DictationPill** — recreation of the HUD pill: frosted capsule, gradient hairline, live deterministic waveform
- **TypeOn** — text-appears-as-dictated; `word` mode (springy ad look) or `char` mode (literal typing + caret)
- **Caption** — kinetic typography in three tones: `whisper` / `state` / `shout`
- **MacWindowFrame** — traffic lights + title bar + depth shadow
- **Keycap** — pressable ⌘ key with held-glow
- **BrandMark** — gradient waveform chip + wordmark lockup
- **ZoomPan** — Ken Burns camera moves; wraps recreated UI now, real `<OffthreadVideo>` recordings later
- **Surfaces** — the "Who else is listening?" vignettes (message bubble, search bar, terminal, assistant orb, email, sticky note)

## Conventions

- Brand colors live in `src/theme.ts` and mirror
  `Apps/MurmurMac/Sources/MurmurMac/Theme.swift` — keep them in sync.
- Fonts are the system stack (SF on a Mac) so videos feel native to macOS.
- All timings derive from `FPS` in `theme.ts` via the `sec()` helper.
- Scene timing constants live at the top of each teaser file; durations are
  exported so `Root.tsx` never drifts out of sync.

## Adding real screen recordings

Record at 2x retina, drop the file in `public/`, then:

```tsx
<ZoomPan from={{scale: 1}} to={{scale: 1.3, x: -120}} durationInFrames={90}>
  <OffthreadVideo src={staticFile('capture.mp4')} />
</ZoomPan>
```

## iOS later

Same kit; add a `PhoneFrame` component and feed it `xcrun simctl io booted
recordVideo` captures. Everything else (theme, typography, transitions)
carries over.

## Licensing note

Remotion is source-available: free for individuals and companies of up to
3 people; larger companies need a paid license (remotion.dev/license).
Revisit before any company growth.
