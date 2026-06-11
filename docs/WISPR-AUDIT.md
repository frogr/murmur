# Wispr Flow audit — where Murmur stands

An honest comparison of Wispr Flow's feature set against Murmur, the gaps
worth closing, and where Murmur already wins. Goal: take "all of that
functionality" and surpass it on the things that matter (privacy, depth).

## Scorecard

| Capability | Wispr Flow | Murmur today |
| --- | --- | --- |
| Hold-to-talk dictation anywhere | ✅ | ✅ right ⌘ hold |
| Hands-free toggle | ✅ | ✅ double-click right ⌘ |
| Always-visible floating mic | ✅ | ✅ proximity-grow pill, draggable |
| Insert at cursor in any app | ✅ | ✅ (paste + clipboard restore) |
| AI cleanup (fillers, false starts) | ✅ | ✅ rule + on-device LLM |
| Formatting modes (prose/bullets/email) | ✅ | ✅ + per-app defaults |
| Personal dictionary / vocabulary | ✅ | ✅ literal + regex |
| Dictation history | ✅ | ✅ searchable + stats |
| Real-time streaming transcript | ✅ | ✅ live partial in the notch |
| Voice/command mode ("scratch that") | ✅ | ✅ scratch that / send it / new line |
| Self-learning dictionary (from edits) | ✅ | ❌ manual only |
| Multilingual + auto-detect + translate | ✅ 100+ | ⚠️ Whisper is multilingual; not exposed |
| Tone matching to context/recipient | ✅ | ⚠️ per-app style only |
| Whisper/quiet mode | ✅ | ❌ |
| Cross-platform (Mac/Win/iOS) | ✅ | ⚠️ Mac only; iOS planned |
| Cloud sync of dictionary/settings | ✅ | ❌ planned (CloudKit) |
| **Fully on-device / private** | ❌ cloud | ✅ **nothing leaves the Mac** |
| **Meeting capture + summary** | ❌ | ✅ **mic + system audio + AI notes** |
| **Clipboard manager (Paste replacement)** | ❌ | ✅ **history, pins, panel** |

## Where Murmur already wins

1. **Privacy.** Wispr sends your audio to its servers. Murmur is 100%
   on-device — Whisper + a local LLM, no account, no network. This is the
   single biggest differentiator and the headline of the Privacy page.
2. **Meeting mode.** Long-form capture of *system audio + mic* (Zoom, Meet,
   YouTube) with an on-device summary and action items. Wispr doesn't do this.
3. **Clipboard history.** A full Paste-style manager (⌘⇧V), which Wispr
   doesn't bundle — Murmur is two products in one.
4. **No subscription pressure.** On-device means no per-seat cloud cost.

## Gaps worth closing (prioritized)

### P0 — makes dictation feel premium
1. ~~**Streaming partial transcript.**~~ **Done (2026-06-11).** A rolling
   re-transcribe of the growing buffer shows live words in the notch while
   recording; the final transcribe on release stays authoritative.
2. ~~**Voice commands.**~~ **Partially done (2026-06-11).** Shipped: "scratch
   that"/"never mind" (discard), "send it"/"press enter" (submit), "new
   line"/"new paragraph" (breaks), via `VoiceCommand` in RefineKit. Still
   open: "delete last sentence"/"all caps" (need to read+edit existing text
   via AX, not just the current dictation).
3. **Onboarding that teaches (P0 now).** A 20-second first run — hold right ⌘,
   say hello, watch the notch — so the "is it even working?" problem can't
   reach a paying user. The last premium-core gap before charging.

### P1 — makes it personal
3. **Self-learning dictionary.** Watch the edit right after an insertion; if
   the user fixes a word, offer "always replace X → Y?". Turns the manual
   dictionary into a compounding accuracy engine.
4. **Multilingual + translate.** Expose Whisper's language setting; add a
   "dictate in language A, insert in language B" style. Mostly config + a
   prompt; big reach expansion.
5. **Tone matching.** Beyond per-app modes, let a style carry a custom prompt
   ("match the tone of a Slack reply", "formal email"). The `LLMRefiner`
   already takes a prompt — this is UI for custom named styles.

### P2 — ecosystem & reach
6. **CloudKit sync** of dictionary + history across Mac and iOS (see
   iOS-PLAN.md). The reason to build iOS.
7. **iOS app** with the Action-Button trigger (iOS-PLAN.md).
8. **Quiet/whisper mode.** A capture/ASR profile tuned for low-volume input —
   accessibility and shared-space use.
9. **Onboarding that teaches.** A 20-second first-run that has you hold right
   ⌘ and say hello, with the notch guiding you. Discovery is currently the
   weakest link (the whole "is it even working?" confusion early on).

## Suggested sequence

The story is **"private, instant, learns you, and does meetings."** So:
1. Streaming notch + voice commands (P0) — premium core.
2. Self-learning dictionary + custom-style prompts (P1) — makes it yours.
3. Polish onboarding so all of the above is discoverable.
4. iOS + CloudKit sync (P2) — turn it into an ecosystem.

Everything Wispr does that we lack is P0–P1 and individually small on top of
the architecture we have. The things we lead on (privacy, meetings, clipboard)
are the hard parts, and they're already built.
