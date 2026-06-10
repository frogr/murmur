# Manual test checklist

Integration paths that need a human (hotkeys, microphone, Accessibility,
permission dialogs). Run after `make build` with `open build/Murmur.app`.
Unit-testable logic is covered by `make test` instead.

## M2 — hotkey, HUD, mic onboarding

Setup: launch the app fresh (first launch: `tccutil reset Microphone
com.murmur.mac` and remove the app from System Settings → Privacy &
Security → Accessibility to simulate a clean machine).

- [ ] App appears in the menu bar with a waveform icon; no Dock icon.
- [ ] First launch with missing permissions opens the "Welcome to Murmur"
      window listing Microphone and Accessibility.
- [ ] Clicking **Allow** next to Microphone triggers the system mic prompt;
      after granting, the row flips to green within ~1s without relaunching.
- [ ] Clicking **Open Settings** next to Accessibility opens System
      Settings → Accessibility; toggling Murmur on flips the row green
      within ~1s (live grant detection).
- [ ] With both granted: hold **right ⌘** — menu bar icon switches to the
      recording state and a floating pill appears bottom-center with a live
      waveform that reacts when you speak.
- [ ] Release right ⌘ — pill disappears, icon returns to idle.
- [ ] Hold right ⌘ while another app (e.g. Safari) is frontmost — pill still
      appears and focus stays in that app (its window stays key).
- [ ] Regular ⌘ shortcuts (⌘C, ⌘Tab, left ⌘ anything) do NOT trigger
      recording.
- [ ] Settings… → record a custom "Extra shortcut", hold it — same
      record/release behavior as right ⌘.
- [ ] Settings… → Microphone picker lists your input devices; selecting one
      makes the next recording use it (check waveform reacts to that mic).
- [ ] With mic permission denied (`tccutil reset Microphone com.murmur.mac`,
      then deny): holding right ⌘ does not crash; the permissions window
      opens showing the denied state with an actionable button.
