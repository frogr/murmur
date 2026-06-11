# Murmur — ideas to knock it out of the park

Opinionated, feasibility-checked against the current architecture. Tiered by
bang-for-buck. The throughline: Murmur already has a clean engine (capture →
ASR → refine → insert) and now a visible surface (notch + app). The biggest
wins make that loop *smarter*, *faster to act on*, and *yours*.

## Tier 1 — high impact, low/medium effort (do these next)

1. **Voice commands & spoken editing.** Recognize meta-phrases inside a
   dictation: "new line", "scratch that", "all caps", "send it". A small
   `CommandRefiner` in RefineKit that runs before insertion. "Scratch that"
   deleting the last sentence is the kind of magic that makes people switch.
2. **Streaming partial transcripts in the notch.** Show words as you speak
   (WhisperKit `AudioStreamTranscriber` or partial results), not just at
   release. The notch is already built for it — feels dramatically more alive.
3. **Custom style prompts.** Beyond Raw/Prose/Bullets/Email, let users write
   their own named styles ("Slack-casual", "PR description", "commit message")
   with a custom system prompt. The `LLMRefiner` already takes a prompt — this
   is mostly UI + a `[String: CustomStyle]` in settings. Huge personalization
   lever.
4. **Per-app auto-style is already there — surface it.** Auto-detect that
   you're in Slack/Mail/Terminal and preview which style will apply *in the
   notch* before you speak. Closes the loop on a feature users don't know
   exists.
5. **"Dictate anywhere" history actions.** From the History list: re-insert,
   "refine again with a different style", "copy as markdown". Turns history
   from a log into a workspace.
6. **Onboarding that teaches the hotkey.** A 20-second interactive first-run:
   "hold right ⌘ and say hello" with the notch guiding you. The pipeline works;
   discovery is the gap (this whole session was a discovery problem).

## Tier 2 — strong differentiators (medium effort)

7. **Wake-word / hands-free toggle.** Optional "start listening" without the
   key, for accessibility and driving/cooking use. Privacy-sensitive — local
   only, clearly indicated in the notch.
8. **Smart dictionary that learns.** When the user corrects an inserted word,
   offer to add it to the personal dictionary automatically. Murmur watches
   the next edit and suggests "always replace X → Y?". Compounding accuracy.
9. **Multilingual + auto-translate.** Whisper is multilingual; add "dictate in
   Spanish, insert in English" as a style. Big reach expansion, mostly a
   config + prompt change.
10. **Meeting / long-form mode.** A dedicated window that records + transcribes
    a long session (not hold-to-talk), with live transcript, speaker
    paragraphs, and an LLM summary at the end. Reuses CaptureKit +
    TranscribeKit + RefineKit; new UI only. This is a second product hiding in
    the same packages (the README already pitches it).
11. **Clipboard superpowers (the Paste half).** Smart paste: detect URLs/code/
    emails in history and offer transforms (strip tracking params, paste as
    plain text, paste code with the right fence). Pin groups / "stacks".
12. **Snippets / text expansion.** Type `;addr` → your address. ClipKit's store
    + a trigger matcher. Natural adjacency to clipboard history; competes with
    TextExpander.

## Tier 3 — ecosystem & moat (bigger bets)

13. **iCloud sync of dictionary + history across Mac and iOS.** One personal
    dictionary, one history, everywhere. This is the reason to build iOS (see
    iOS-PLAN.md) — the ecosystem lock-in.
14. **Menu-bar quick stats / streaks.** "1,240 words dictated today, ~10 min
    saved." Stats view already computes the data; gamifying it drives habit.
15. **Local API / automation hooks.** A localhost endpoint or URL scheme so
    Raycast/Alfred/Shortcuts can trigger a dictation or push text through the
    refiner. Developers will build on it.
16. **Privacy as the headline.** Everything is on-device already — make it a
    visible, verifiable selling point: a "0 network calls" badge, an offline
    self-test, a transparent "what leaves your Mac: nothing" page. This is the
    honest differentiator vs. cloud dictation tools.

## Quick wins / polish (hours, not days)

- Sound + haptic-style visual cue on insert; subtle notch entrance animation.
- Global "Murmur is listening" privacy indicator (orange dot) — trust.
- Keyboard shortcut to **redo last dictation's AI refinement** after the fact.
- Export history (markdown / CSV); "copy all today's dictations".
- Dark/light notch theming; configurable notch position (top/bottom).
- Word-error "undo insert" (⌘Z-aware) from the notch.
- Per-mic input gain + noise-gate slider (waveform already shows levels).

## How I'd sequence it

The story that sells Murmur is **"private, instant, learns you."** So:
1. Streaming notch + voice commands (#2, #1) — makes the core feel premium.
2. Custom styles + learning dictionary (#3, #8) — makes it *yours*.
3. Meeting mode (#10) — a second hero feature from existing packages.
4. iOS + sync (#13) — turn it into an ecosystem.
Everything else is opportunistic polish around those four.
