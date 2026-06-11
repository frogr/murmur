# Murmur for iOS — implementation plan

The Mac app's value is "hold a key, speak, text appears in any app." iOS
forbids global hotkeys and cross-app insertion, so the iOS product takes a
different shape — a **custom keyboard** (exactly how Wispr Flow ships on iOS)
plus a main app for history, dictionary, and settings. The good news: the
hard parts of Murmur — the refinement pipeline, the personal dictionary, the
settings model — are already platform-neutral Swift and port as-is.

## What changes vs. macOS

| Capability | macOS | iOS |
| --- | --- | --- |
| Trigger | Hold right ⌘ (global) | Mic button **inside the Murmur keyboard** |
| Insertion | Synthetic ⌘V at cursor in any app | `UITextDocumentProxy.insertText` (keyboard only) |
| ASR | WhisperKit (CoreML) | Apple Speech (on-device) first; WhisperKit-tiny later |
| LLM cleanup | Qwen via llama.cpp / Foundation Models | Apple Foundation Models (Apple Intelligence) first |
| Clipboard history | Full panel | Main-app history + recents row in keyboard |

The keyboard is the product; the main app is the control center.

## The trigger: Action Button (the Wispr-Flow feel)

The single best iOS trigger is the **iPhone Action Button** — the closest
thing to "hold a key and talk" that iOS allows, and the flow worth designing
around first. iOS exposes the Action Button only via **Shortcuts / App
Intents**, so Murmur ships an **App Intent** ("Dictate with Murmur") that the
user assigns to the Action Button once.

Two flows, pick per testing:

1. **Press → record → press → done.** First press launches Murmur (or wakes a
   lightweight recording surface) and starts capture; the second press stops,
   transcribes + refines on-device, and drops the result on the **clipboard**
   (and into the keyboard's recents). Paste anywhere. Simple, reliable, no
   Full Access needed.
2. **Press-and-hold (where supported) / Live Activity.** Show a Dynamic
   Island / Live Activity "Murmur is listening" while recording, ending on
   release — the closest analog to the Mac's hold-to-talk. More moving parts;
   build after flow 1 works.

Because it's an App Intent, the same trigger also drops into the **Shortcuts**
app and **"Hey Siri, dictate with Murmur"** for free — and on Apple Watch /
CarPlay later. Design the intent so its result is *both* returned to Shortcuts
(for chaining) and placed on the clipboard, so the Action Button path and the
keyboard path share one engine.

This is M2-parallel: stand up the `AppIntent` + clipboard hand-off alongside
the keyboard's mic button; they call the same capture→ASR→refine code.

## Architecture — what ports unchanged

These packages are already iOS-clean (no AppKit, minimal deps) and are the
whole reason this is tractable:

- **MurmurCore** — `SettingsStore`, `PersonalDictionary`, `ModePolicy`,
  `FormattingMode`, logging. Zero dependencies. Ports verbatim. Move its
  storage to an **App Group** container so the app and keyboard extension
  share settings + dictionary.
- **RefineKit** — `RuleRefiner` + `DictionaryRefiner` are pure Swift and tiny
  (designed for exactly this). `LLMRefiner` ports; swap the engine.
- **TranscribeKit** — the `Transcriber` protocol + `AppleSpeechTranscriber`
  (SFSpeechRecognizer) port directly. `WhisperKitTranscriber` is iOS-capable
  but memory-heavy for an extension (see below).

What does **not** port: everything in `Apps/MurmurMac` (AppKit), `CaptureKit`
(AVAudioEngine specifics differ on iOS — needs a thin iOS capture type),
`InsertKit` (CGEvent/pasteboard — replaced by `UITextDocumentProxy`),
`ClipKit`'s pasteboard monitor (iOS has no background clipboard polling — but
the GRDB **store** ports for transcript history).

```
        MurmurCore ── RefineKit ── TranscribeKit        (shared, unchanged)
             │            │              │
   ┌─────────┴────────────┴──────────────┴─────────┐
   │                                                │
  MurmurApp (SwiftUI)                    MurmurKeyboard (extension)
  history · dictionary · settings        mic button · ASR · refine · insert
   │                                                │
   └──────────────── App Group container ───────────┘
        (shared SettingsStore, dictionary, transcript SQLite)
```

## The memory wall (the central iOS constraint)

Keyboard extensions are killed past ~60–70 MB. This dictates the ASR choice:

- **Phase 1 — Apple Speech framework.** `SFSpeechRecognizer` with
  `requiresOnDeviceRecognition = true` (iOS 13+, quality varies by device/
  locale) runs out-of-process and is light enough for an extension. Already
  abstracted behind `TranscribeKit.Transcriber`, so the keyboard just calls
  the protocol. This is the fastest path to a working keyboard.
- **Phase 2 — WhisperKit tiny/base.** Higher quality, fully offline and
  consistent. Risk: model + CoreML runtime may blow the extension budget. Two
  outs: (a) do ASR in the **main app** via a lightweight XPC-ish handoff when
  full-access is on, or (b) ship Whisper only for the in-app "record a note"
  flow and keep Apple Speech in the keyboard. Decide with a memory spike, not
  upfront.

LLM cleanup: **Apple Foundation Models** (Apple Intelligence, iOS 18.1+,
A17/M-class devices) is the right default — no model to bundle, on-device,
and Murmur already has a `FoundationModelsEngine` behind the `LLMEngine`
protocol. llama.cpp/Qwen on iOS is possible but ~2 GB RAM — main-app only,
never the keyboard.

## Targets & project setup

iOS needs a real Xcode project (SwiftPM alone can't express app + extension
targets + entitlements). Two options:

1. **XcodeGen** (`project.yml`) checked into the repo — keeps the
   "generate from spec" ethos, no `.xcodeproj` churn in git. Recommended.
2. A committed `.xcodeproj`.

Targets:

- **MurmurApp** — SwiftUI app. Reuses the Mac's view *concepts* (History,
  Dictionary, Styles, Stats) rebuilt with iOS-idiomatic SwiftUI.
- **MurmurKeyboard** — Custom Keyboard Extension. Mic button, waveform,
  inline transcript, recents row, "tap to refine" toggle.
- **(later) MurmurShare** — Share Extension to dictate-append into notes/
  messages from the share sheet.
- **App Group** `group.com.murmur` — shared container for all three.

## Permissions / entitlements

- **Speech recognition** — `NSSpeechRecognitionUsageDescription`.
- **Microphone** — `NSMicrophoneUsageDescription`. From a keyboard extension
  this requires the user to enable **"Allow Full Access"** for the keyboard
  (Settings → General → Keyboard → Keyboards → Murmur). Onboarding in the
  main app must explain this clearly — it's the #1 user-confusion point for
  dictation keyboards.
- **App Group** capability on all targets.

## Milestones

**M1 — Skeleton + shared core.** XcodeGen project; MurmurApp + MurmurKeyboard
targets building; App Group wired; MurmurCore/RefineKit added as local
package deps. Keyboard shows a static mic button and can `insertText("hello")`.

**M2 — Dictation in the keyboard + Action Button.** Mic button →
AVAudioSession record → `AppleSpeechTranscriber` →
`RuleRefiner`+`DictionaryRefiner` → `insertText`. Live waveform. In parallel,
the **"Dictate with Murmur" App Intent** (Action Button / Shortcuts / Siri):
press → record → press → result on the clipboard, sharing the exact same
engine. This is the MVP: a working dictation keyboard *and* the Action-Button
flow, with the user's dictionary applied.

**M3 — Main app.** Onboarding (enable keyboard + Full Access walkthrough),
Dictionary editor (writes the App-Group dictionary the keyboard reads),
Settings (default mode, mic), Transcript history (GRDB store in the App
Group; keyboard appends, app browses).

**M4 — AI cleanup.** `FoundationModelsEngine` behind `LLMRefiner` in the
keyboard, gated on Apple Intelligence availability; "Raw / Prose / Bullets"
toggle in the keyboard's accessory row. Same fast-insert-then-upgrade rule as
macOS where latency allows (or a "✨ Refine" button for an explicit pass).

**M5 — Polish + sync.** Recents row in the keyboard; haptics; per-locale ASR;
**CloudKit sync** of dictionary + transcript history so the Mac and iOS share
one personal dictionary and one history. This is the "ecosystem" payoff.

**M6 — Ship.** TestFlight beta → App Store. (Keyboard extensions *are*
allowed on the App Store; "Full Access" keyboards get extra review scrutiny —
privacy policy required, must function without network since all processing
is on-device, which is a Murmur strength to lead with.)

## Distribution

iOS is App Store / TestFlight only (no DMG equivalent). Needs the same Apple
Developer Program account as macOS notarization. App Store Connect record,
privacy nutrition labels (lead with "on-device, no data collected"), and a
keyboard privacy policy URL.

## Risks & open questions

- **Keyboard memory budget** — validate Apple Speech fits early (M2); have
  the main-app-does-ASR fallback ready.
- **Full Access friction** — many users hesitate; onboarding must sell the
  on-device privacy story. Consider a degraded no-full-access mode (type-only,
  dictionary on pasted text) so the keyboard isn't dead without it.
- **On-device Speech quality** vs WhisperKit — may push WhisperKit-tiny into
  the keyboard sooner than planned; keep the `Transcriber` seam clean.
- **Foundation Models availability** — only newer devices; older devices get
  rule+dictionary only (still useful), or an explicit cloud opt-in (breaks the
  on-device promise — probably skip).
- **Latency** — Speech framework final results can lag; design the UI around
  partial results streaming into the notch-equivalent.

## First concrete step

Stand up the XcodeGen `project.yml` with MurmurApp + MurmurKeyboard + App
Group, add MurmurCore + RefineKit + TranscribeKit as local package
dependencies, and prove `AppleSpeechTranscriber` → `RuleRefiner` →
`insertText` end-to-end in the keyboard. Everything else builds on that loop.
