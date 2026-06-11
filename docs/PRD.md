GOAL: Build "Murmur" — a local-first voice & text utility suite that replaces
Wispr Flow and Paste. macOS first, then iOS. Done means: (1) on Mac, I hold a
hotkey anywhere, speak, and refined text appears at my cursor; (2) my clipboard
history is searchable and pasteable from a hotkey panel; (3) on iPhone, a custom
keyboard gives me the same dictation with the same personal dictionary;
(4) the codebase is a set of reusable Swift packages that future apps
(grammar checker, meeting notes) can import directly.

ARCHITECTURE (non-negotiable)
Monorepo with local Swift packages — apps are thin shells over packages:

- MurmurCore: shared models, settings store, personal dictionary, logging
- CaptureKit: audio capture (AVAudioEngine), level metering, device selection
- TranscribeKit: ASR behind a `Transcriber` protocol. Implementations:
  WhisperKitTranscriber (macOS, argmaxinc/WhisperKit, model download manager)
  and AppleSpeechTranscriber (SFSpeechRecognizer, on-device mode — primary on iOS)
- RefineKit: text post-processing pipeline behind a `TextRefiner` protocol,
  refiners are composable in an ordered chain:
  RuleRefiner (filler-word strip, capitalization, punctuation spacing)
  DictionaryRefiner (user find→replace pairs, regex-capable)
  LLMRefiner (on-device LLM cleanup — see LLM LAYER)
- InsertKit (macOS only): text insertion at cursor (pasteboard + CGEvent Cmd+V,
  restore prior clipboard), Accessibility permission management
- ClipKit: clipboard history engine — NSPasteboard polling via changeCount,
  SQLite (GRDB) persistence, text/image/link/file-ref types, search, pins,
  configurable retention, MUST skip transient/concealed pasteboard types
  (org.nspasteboard.ConcealedType — never store password manager output)
- Apps: MurmurMac (menu bar app, LSUIElement), MurmurKeyboard + MurmurIOS later
  Every package gets unit tests where logic is pure (RefineKit and ClipKit
  especially). Builds headlessly via xcodebuild/XcodeGen. Commit per milestone.

LLM LAYER

- Default: Apple Foundation Models framework (macOS/iOS 26) when available —
  free on-device inference, use guided generation for structured cleanup
- Fallback (macOS): llama.cpp running Qwen3-4B 4-bit, Apache-2.0 (or
  comparable), downloadable in settings like ASR models
- LLM jobs: filler/false-start cleanup, punctuation, "smart formatting" modes
  (prose / bullets / email tone), all behind TextRefiner so the chain works
  identically with LLM off
- Hard rule: never block insertion on the LLM. Insert rule-refined text fast
  (<1.5s), then offer LLM-refined replacement via the HUD if it finishes
  within 3s, else discard. Latency is the product.

PHASE 1 — macOS dictation core

1. Menu bar scaffold, idle/recording icon states, builds from CLI
2. Hold-to-talk global hotkey (default right-Cmd, KeyboardShortcuts lib),
   floating HUD pill with live waveform, mic permission onboarding [HUMAN TEST]
3. WhisperKit transcription, model picker + download UI, streaming if supported
4. InsertKit insertion into any frontmost app, Accessibility onboarding with
   live grant detection [HUMAN TEST: TextEdit, Safari, Slack, a terminal]
5. RefineKit v1: RuleRefiner + DictionaryRefiner, dictionary editor UI
   GATE: I dictate a Slack message hands-free with my custom words correct.

PHASE 2 — LLM refinement 6. Foundation Models integration w/ availability check; MLX fallback path 7. Formatting modes (prose/bullets/email) selectable from menu bar + per-app
defaults (remember mode per frontmost bundle ID) 8. The fast-insert-then-upgrade flow described above [HUMAN TEST]
GATE: rambling speech becomes clean text; raw mode still available.

PHASE 3 — clipboard history 9. ClipKit engine + history capture, concealed-type exclusion, app-source icons 10. Hotkey panel (default Cmd+Shift+V): searchable list, arrow-key nav,
Enter pastes via InsertKit, pin/delete, image previews 11. Dictation transcripts auto-saved to history (toggleable)
GATE: I copy 5 things and paste the 3rd from the panel without touching mouse.

PHASE 4 — iOS 12. MurmurIOS container app: settings, dictionary (synced via CloudKit private
DB with MurmurCore models), model management 13. Custom keyboard extension: mic button, hold-to-dictate. CONSTRAINT:
keyboard ext memory cap ~60MB — use AppleSpeechTranscriber (on-device
SFSpeechRecognizer) inside the extension; RefineKit rule+dictionary chain
runs in-extension (it's pure Swift, tiny). LLM refinement on iOS only in
the container app's share-sheet "clean up this text" flow, not the keyboard. 14. App Group shared settings/dictionary between app and keyboard [HUMAN TEST
via my provisioned device — pause for signing setup]
GATE: same personal dictionary works in a text field on my phone.

SCOPE GUARDS — do NOT build

- No cloud ASR/LLM, no API keys, no accounts, no payments/licensing
- No Windows, no menu bar AI chat, no meeting-notes features (architecture
  must merely not preclude them)

QUALITY BAR

- Key-release → inserted text < 1.5s for 10s utterance (M-series)
- Every permission-denied path has a visible, actionable error state
- No retain-cycle leaks in audio pipeline (verify with leaks/Instruments CLI)
- README: architecture map, package dependency graph, build instructions,
  and a "future apps" section showing how RefineKit/InsertKit get reused

At each GATE: stop, summarize what was built, list known rough edges, wait
for my confirmation before the next phase.
