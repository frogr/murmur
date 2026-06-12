# Manual test checklist

Integration paths that need a human (hotkeys, microphone, Accessibility,
permission dialogs). Run after `make build` with `open build/Murmur.app`.
Unit-testable logic is covered by `make test` instead.

**Before testing on a real machine, run `make setup-signing` once.** Without
it the app is ad-hoc signed and macOS drops the Accessibility grant on every
rebuild (it looks granted but isn't), so the hotkey silently stops working.
The setup creates a stable local signing identity; if you already rebuilt
once, also remove the stale "Murmur" row from System Settings → Privacy &
Security → Accessibility (− button) before re-granting.

Two headless end-to-end harnesses cover the gate *machinery* without a
human (run them first; both print PASS):

- `swift run --package-path Apps/MurmurMac murmur-smoke` — GATE 1 path:
  synthesized speech → WhisperKit → rule + dictionary refinement
  (downloads the base.en model on first run).
- `swift run --package-path Packages/LlamaEngine llama-smoke` — GATE 2
  path: rambling text → local LLM cleanup (needs the Qwen model from
  Settings → AI cleanup).

What remains below is the human part: real microphone, real hotkeys, real
permission dialogs, real target apps.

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
- [ ] **Window comes to front:** launch Murmur while another app (Chrome)
      is frontmost and onboarding is needed — the Welcome window appears
      *in front* and Murmur becomes the active app (it does not open hidden
      behind the other app). Verified live: cold launch flips frontmost
      from Chrome to Murmur.
- [ ] **Auto-dismiss + no relaunch:** with the Welcome window open, grant
      the last missing permission (e.g. toggle Accessibility on in System
      Settings) — the window shows the green "All set" confirmation and
      then closes itself within ~1.5s. No manual close needed.
- [ ] **Hotkey works without relaunch:** immediately after granting
      Accessibility (no app restart), hold right ⌘ — dictation triggers.
      (The global monitor is reinstalled on the grant; a monitor installed
      before trust would otherwise stay dead until relaunch.)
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

## M3 — WhisperKit transcription + model management

- [ ] Settings… → Transcription model lists four variants with sizes;
      none downloaded on a fresh machine.
- [ ] Dictating without a downloaded model shows an actionable alert
      pointing at Settings (not a silent failure).
- [ ] Download "Base (English)": progress bar advances to 100%, row flips
      to **Use**/**Active**. Download survives the Settings window being
      closed and reopened.
- [ ] Hold right ⌘, say "this is a murmur transcription test", release:
      pill switches to "Transcribing…", then (temporarily, until M4) the
      transcript lands on the clipboard — ⌘V it somewhere and check the
      words.
- [ ] Second dictation after the first is noticeably faster (model stays
      loaded); key-release → clipboard under ~1.5s for a 10s utterance.
- [ ] Switch the active model to Tiny and dictate again — still works.

## M4 — insertion into the frontmost app

PRD test matrix: TextEdit, Safari, Slack, a terminal.

- [ ] Copy something distinctive first (e.g. "SENTINEL"). For each of
      TextEdit, Safari (a web form), Slack message box, Terminal prompt:
      focus a text field, hold right ⌘, speak, release — the transcript
      appears at the cursor in that app.
- [ ] After insertion, press ⌘V manually: "SENTINEL" pastes — the previous
      clipboard was restored.
- [ ] Copy an image in Preview, dictate into TextEdit, then ⌘V into
      Preview/TextEdit — the image clipboard survived the round-trip.
- [ ] Dictating with Accessibility revoked (remove Murmur in System
      Settings → Accessibility while it runs) opens the permissions window
      instead of failing silently.
- [ ] Held-down right ⌘ does not interfere with the synthetic ⌘V (no "V"
      character or other shortcut firing in the target app).

## M5 — refinement + dictionary (PHASE 1 GATE)

- [ ] Settings… → Dictionary: add `wisper` → `Wispr`, `muh mur` → `Murmur`,
      and a regex row. Entries survive app relaunch.
- [ ] Dictate "um so i think the wisper app is uh great" — inserted text is
      "So I think the Wispr app is great" (fillers gone, capitalized,
      dictionary applied).
- [ ] Dictate a sentence with a decimal ("the price is three point one
      four") — no stray capitalization after the period.
- [ ] Toggling a dictionary row off stops it applying; deleting removes it.

**GATE 1 (PRD):** dictate a Slack message hands-free with your custom
words correct — start to finish without touching the keyboard except
right ⌘.

## M6 — LLM engines

Headless check (no human needed): `cd Packages/LlamaEngine && swift run
llama-smoke` — prints a cleaned version of a rambling test sentence.

- [ ] Settings… → AI cleanup: Apple Intelligence row shows the correct
      status for this build ("Needs a build with the macOS 26 SDK" when
      built with Command Line Tools).
- [ ] Qwen download: progress to 100%, flips to Ready; Delete removes it
      and the row offers Download again.

## M7 — formatting modes + per-app defaults

- [ ] With Slack frontmost, open menu bar → Mode: header reads "For Slack",
      current mode checkmarked. Pick Bullets.
- [ ] With TextEdit frontmost, Mode shows "For TextEdit" still at the
      default — Slack's choice didn't leak.
- [ ] Reopen Mode with Slack frontmost: Bullets still checked (remembered
      per bundle ID, survives relaunch).
- [ ] Settings… → Default mode changes what unconfigured apps use.

## M8 — fast-insert-then-upgrade (PHASE 2 GATE)

Prereq: Qwen model downloaded (Settings → AI cleanup) or an Apple
Intelligence build; a non-raw mode set for the target app.

- [ ] Dictate a rambling sentence ("um so basically i i think we should uh
      ship it on friday no wait thursday"): rule-cleaned text appears
      immediately (<1.5s after release), pill switches to
      "Inserted — refining…".
- [ ] Within ~3s the pill shows "AI version ready" with a **Replace**
      button; clicking it swaps the inserted text for the clean version
      ("We should ship the feature on Thursday.") without stealing focus.
- [ ] Ignore the offer: it disappears on its own (~5s); inserted text
      stays.
- [ ] In an app set to Raw: no refining phase, pill closes right after
      insertion, no LLM offer ever appears (raw mode still available).
- [ ] Bullets mode in Slack: upgraded text arrives as "- " bullets.
- [ ] With the Qwen model deleted and no Apple Intelligence: dictation
      still works exactly as in Phase 1 (insertion never blocks on the
      LLM layer).

**GATE 2 (PRD):** rambling speech becomes clean text; raw mode still
available.

## M10 — clipboard panel (and M9 capture)

- [ ] Copy text in Safari, an image in Preview, a file in Finder, and a
      URL — each appears in the panel (⌥⌘V) with the right icon: source
      app icon, link glyph, doc glyph, image thumbnail preview.
- [ ] Copy a password from a password manager (1Password/Keychain) —
      it must NOT appear in history (concealed-type exclusion).
- [ ] Copy the same text twice with other copies in between — it appears
      once, bumped to the top.
- [ ] ⌥⌘V opens the panel without stealing focus from the current app
      (its window stays key-looking); ⎋ closes it.
- [ ] Type to search; list filters live; ↑↓ moves the highlight, wraps
      around; ⏎ pastes the highlighted item into the previous app at the
      cursor and the previous clipboard is restored afterwards.
- [ ] ⌘P pins the highlighted item (pin badge, floats to top); ⌘⌫
      deletes it. Buttons on the selected row do the same by mouse.
- [ ] Pasting an image item into TextEdit inserts the image; pasting a
      file item into Finder copies the file.
- [ ] Settings → Clipboard: capture toggle stops new captures; Clear
      history removes everything except pinned; retention pickers persist.

## M11 — transcripts in history

- [ ] Dictate something; open ⌥⌘V — the transcript is in history with the
      Murmur icon as source (saved once, not double-captured by the
      insertion paste).
- [ ] Settings → Clipboard → "Save dictation transcripts to history" off:
      new dictations stop appearing in history; copies still captured.

**GATE 3 (PRD):** copy 5 things, then paste the 3rd from the panel
without touching the mouse (⌥⌘V → ↓↓ → ⏎).

## Quality bar — leak check (audio pipeline)

With the app running (`pgrep Murmur` for the pid):

- [ ] `leaks <pid>` at idle reports 0 leaks (verified automatically at
      M11: "0 leaks for 0 total leaked bytes").
- [ ] Dictate 5+ times, then `leaks <pid>` again — still 0 leaks and
      memory returns near baseline (the capture tap and engine are torn
      down per dictation).
- [ ] Key-release → inserted text < 1.5 s for a 10 s utterance (Base
      model, M-series) — timing logged in Console under subsystem
      `com.murmur`, category `Dictation`.
