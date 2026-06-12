# Decisions & deviations

Deviations from the PRD, with rationale. Newest first.

## 2026-06-11 — FluidAudio for meeting ASR (Parakeet) and ML diarization

Meetings now prefer two FluidAudio (Apache-2.0, Swift/CoreML) engines in
the final pass, both behind graceful fallbacks:

- **ASR**: Parakeet TDT v3 — conversational-tuned, lower English WER than
  Whisper large-v3 on call audio (6.32% vs 7.44% Open ASR Leaderboard),
  ~10x faster, no repetition loops on music beds. Explicit ~1 GB download
  in Settings → Meeting engine; until then the best downloaded Whisper is
  used. Dictation stays on Whisper (prompt-biased custom vocabulary).
  Exposed through a new `SegmentTranscriber` protocol both engines adopt.
- **Diarization**: the pyannote community-1 CoreML pipeline
  (OfflineDiarizerManager, ~10.6% DER AMI-SDM) labels "Them" turns by
  majority overlap with its spans; the DSP fingerprint clusterer remains
  the fallback when models aren't available (e.g. first use offline).
  Offline-only by design — streaming diarization is 2-4x worse everywhere,
  and the final pass already rebuilds the transcript.

## 2026-06-11 — OS echo canceller REVERTED after real-meeting test

The voice-processing path below shipped and was reverted the same day: on
the primary test machine it engaged without error but delivered a silent
mic (a meeting recorded zero "Me" turns while system audio was fine) and
left the input device in a state that broke subsequent dictation captures
process-wide. This is the documented VPIO fragility failing closed. The
plumbing remains in AudioCapture behind `voiceProcessing` (default off,
now also cleaned up in `stop()`); meetings are back on the NLMS canceller
+ waveform arbitration, which the bench validates. Re-test VP only with a
known-good repro on the target hardware first.

## 2026-06-11 — Meetings use the OS echo canceller; dictation stays raw

Research (docs/MEETING-QUALITY-PLAN.md) showed production meeting apps
don't hand-roll AEC: they use macOS voice processing (the FaceTime/Chrome
path, hardware-tuned by Apple) or WebRTC AEC3. Murmur's meeting capture
now enables `setVoiceProcessingEnabled(true)` so the speakers' audio never
reaches the mic buffer — attacking Me/Them misattribution at the root —
with ducking minimized on macOS 14+. Safeguards: skipped when the default
output is headphones (no echo to cancel; checked via Core Audio transport
+ data source), engine start retries raw if VP fails on the hardware, and
the NLMS canceller + waveform arbitration remain as the fallback path
whenever VP isn't active. Dictation still captures raw: VP's comms mode
ducks other system audio, unacceptable while dictating over media.

## 2026-06-11 — Echo prefix trimming at the text layer

When the user starts talking the instant the call audio ends, the echo tail
and the genuine speech land in one voiced region. Every audio-level defense
correctly passes that region (it IS mostly real speech): whole-region echo
correlation is diluted below the drop threshold, and `dropEchoDuplicates`'
bigram containment keeps the turn because most of it is original. The
result was transcripts like "Me: luxurious timeless okay so that was the
ad…" — the first words belong to "Them".

The fix exploits that the leaked words are *verbatim* in the reference
channel transcript: `SpeakerTurn.trimEchoPrefixes` strips the longest run
of leading mic words that appears contiguously in a time-adjacent (±6 s)
"Them" turn, requiring ≥2 consecutive matching words so genuine one-word
acknowledgements survive. A turn whose remainder is ≤2 words was all echo
(the leftover is ASR-misheard echo debris that didn't match verbatim) and
is dropped. Runs in both the live pass and the final pass, before
diarization.

## 2026-06-11 — Remote-speaker diarization via DSP fingerprints, not a model

Splitting "Them" into individual remote voices uses MFCC-statistics
fingerprints (Accelerate FFT → mel filterbank → DCT, mean+spread over voiced
frames) and conservative average-linkage clustering — no speaker-embedding
model, no extra download, fully unit-testable with synthetic voices. The
clustering threshold is deliberately strict: similar voices collapse into one
"Them" (the safe failure) rather than one person splitting in two. A
pyannote-style CoreML embedding model would separate similar voices better
and can replace the fingerprint later behind the same SpeakerClusterer
interface; the fingerprint ships the structural feature now at zero size
cost, validated end-to-end in murmur-bench with two distinct TTS voices.

## 2026-06-11 — Meetings: live transcript is a preview; the saved one is a full re-pass

The live meeting transcript decodes 10-second pause-aligned slices for
immediacy. That's the right latency tradeoff while recording, but the wrong
quality ceiling for the artifact you keep: slice-local context, per-slice
echo-canceller state, and boundary fuzz. On stop the recorder now rebuilds
the transcript from scratch: the complete mic channel echo-cancelled against
the complete system channel (drift-tracked, 30 s contiguous chunks through a
fresh stream), both channels decoded whole with VAD chunking (Whisper sees
full context; windows decode concurrently — macOS default is 16 workers),
per-segment waveform echo arbitration, dedup, interleave. Live turns are
display-only; processing publishes step labels so long meetings don't look
frozen. Cost: roughly real-time ÷ 10 of extra processing on stop — worth it
for the saved transcript and the summary built on it.

## 2026-06-11 — Meetings: channels never mixed; turns are the unit of a transcript

Meeting mode used to sum mic + system audio into one mono stream and
transcribe 10-second slices of the blend. That design is unfixable by tuning:
overlapping speech sums to mush, speaker identity is destroyed at the moment
of mixing, arbitrary slice boundaries cut words in half, and silent stretches
get hallucinated filler. Replaced with a dual-channel pipeline:

- Each channel is transcribed separately, with timestamps: mic → "Me",
  system audio → "Them". Channel separation *is* the speaker diarization —
  it's exact, free, and on-device (per-voice diarization of the remote side
  can layer on later).
- Chunks are cut at the quietest moment in the trailing seconds
  (`VoiceActivityGate.quietestCut`), not at fixed boundaries.
- The mic chunk is echo-cancelled against the system stream (the streams are
  aligned via the mic sample count at system-capture start), so a call played
  over speakers isn't also attributed to "Me".
- Chunks with no detected voice are skipped outright — transcribing silence
  is where hallucinated filler came from.
- Summaries prompt over "[m:ss] Speaker: text" lines and must cite moments;
  long meetings condense per-block then summarize the notes (map-reduce) to
  fit the local model's context.

## 2026-06-11 — Hands-free auto-stop measured by a dedicated fast loop

Hands-free dictation auto-stopped at ~30 s even mid-sentence. Root cause: the
streaming-preview loop re-transcribed the *entire* growing buffer every pass
and only updated `lastVoiceAt` once per pass — once a preview pass took longer
than the 2.5 s silence threshold (≈30 s of audio with tiny.en), the auto-stop
check always read a stale timestamp. Fixes, structural rather than tuned:

- Voice activity + auto-stop now live in their own 250 ms loop that looks at
  just the trailing 1.2 s (no transcription, so it can't fall behind).
- The preview transcribes a bounded trailing window (~12 s), committing older
  text at a natural pause, so preview latency is constant at any length.

A coordinated pass on transcription quality and speaker bleed (the goal: "don't
transcribe system audio, stay accurate, stay fast").

- **Model.** Default Whisper variant is now **large-v3-turbo** (was base.en) —
  the single biggest accuracy lever, ANE-accelerated so still fast for short
  dictations. Decoding forces English (turbo is multilingual; auto-detect
  misfires on short clips) and drops timestamps.
- **Decoupled live preview.** The streaming preview re-transcribes the growing
  buffer; running that on the *same* model/actor as the authoritative pass risks
  contention. Previews now run on a separate **tiny.en** pipeline (auto-
  provisioned in the background), so the final transcribe is always full-quality
  and uncontended.
- **Echo cancellation, done right.** After VPIO was abandoned (it ducks all
  system audio — see below), the non-ducking approach is reference-based
  cancellation, made tractable by push-to-talk: we capture the system audio as a
  reference during dictation and cancel **offline** on the recorded buffers
  after release. `EchoCanceller` (Accelerate) estimates the bulk speaker→mic
  delay by cross-correlation, then runs an NLMS adaptive filter with a **block
  coherence double-talk detector** (adapt only when the mic correlates with the
  delay-aligned reference; freeze when the user's voice decorrelates it, so the
  voice is never distorted). It never touches audio output, so nothing ducks,
  and it falls back to the raw mic whenever there's no usable reference. Gated by
  a "Cancel speaker audio" setting + Screen Recording permission; reference is
  transient, never stored.
- **Testability.** The whole point of the offline DSP approach is that it's
  verifiable without hardware: `EchoCancellerTests` proves echo-only ERLE >12 dB
  and double-talk ERLE >6 dB with voice preserved, using synthetic mixtures. The
  `murmur-bench` headless tool runs a battery of `say`-synthesized recordings
  through the real WhisperKit + EchoCanceller and reports WER and bleed
  rejection end to end.

## 2026-06-11 — Voice-processing AEC abandoned entirely (ducks all system audio)

Final word on the echo-cancellation saga. Even wired correctly (output node
engaged), macOS VPIO is unusable for this product: enabling it puts the device
into a **communications audio mode that ducks all other system audio** (music,
video, calls drop in volume while dictating), and it failed to start on the
test hardware — surfacing as a spurious "grant permission" screen (the start()
failure was misreported). Both are dealbreakers for a tool used *over* media.

Decision: **no voice processing at all.** `AudioCapture` is raw mic only; the
`voiceProcessing` property, self-heal, and "Reduce echo" setting are removed.
Speaker bleed is treated as an acoustic issue (headphones). A future, optional
mitigation would be a custom echo canceller that uses our ScreenCaptureKit
system-audio stream as the reference (NLMS adaptive filter) — it would not duck
other audio — but that's a significant DSP project, deferred until requested.

Also fixed: a mic `start()` failure now surfaces via `onError` (a real error
message) instead of `onPermissionProblem` (the permission screen), so a device
problem is never misreported as a missing grant. The `[BLANK_AUDIO]` marker
sanitizer (below) stays — it's independent and worth keeping.

The two superseded VPIO attempts from earlier today are recorded below for
history.

## 2026-06-11 — Voice-processing AEC re-enabled correctly (output node + self-heal)

Follow-up to the blank-audio regression below. Root cause of the silence was
identified: VPIO (`kAudioUnitSubType_VoiceProcessingIO`) is a single input+output
audio unit, and per Apple's docs/forums it "only works when input and output are
routed via the same engine." Our engine engaged only the input half, so the tap
received pure silence. Apple also documents that VPIO's echo canceller removes
"any audio coming from the device" — the whole speaker output mix, including
other apps — which is exactly the bleed we want gone (YouTube/Zoom/music).

Fix: enable voice processing **and** touch `engine.mainMixerNode` so the output
graph renders (silence; nothing is connected, so no feedback), giving VPIO its
echo reference. Re-enabled by default, behind a "Reduce echo & background audio"
setting (General settings).

Safety net so this can never silently break dictation again: `AudioCapture`
tracks the max input RMS per capture and, if a >1s capture comes back as exact
digital silence (`maxRMS < 1e-6` — a real mic always has a noise floor), marks
voice processing as failed and falls back to raw capture for the rest of the
session. Combined with the marker stripping below, a broken VPIO setup yields
(at worst) one empty dictation, then auto-recovers — never inserted garbage,
never permanently silent.

## 2026-06-11 — Voice-processing AEC disabled (caused "[BLANK_AUDIO]"); marker stripping added

Enabling AVAudioEngine voice processing (`setVoiceProcessingEnabled(true)`) on
the mic to cancel speaker bleed backfired: on a **capture-only** engine with no
running output node to supply the echo-cancellation reference, VPIO delivered
silent buffers, and Whisper reported the silence as the literal marker
`[BLANK_AUDIO]`. Dictation appeared to "stop working."

Two fixes:
1. **AEC off by default** (`AudioCapture.voiceProcessing = false`), restoring the
   exact prior capture path. A correct AEC implementation needs the output node
   driven; deferred until it can be verified on real hardware. (Note: dictation
   is mic-only by code regardless — `SystemAudioCapture` is meeting-only — so
   speaker bleed is acoustic, a minor nuisance vs. a broken core feature.)
2. **Non-speech marker stripping** (`TranscriptSanitizer`): WhisperKit emits
   `[BLANK_AUDIO]`, `(silence)`, `[MUSIC]`, etc. as *text*, not tokenizer
   special tokens, so `skipSpecialTokens` never removed them. The sanitizer
   drops bracketed/parenthesized chunks whose inner text is a known non-speech
   marker (preserving legitimate parentheticals), so the literal string can
   never be inserted again. Pure + unit-tested (the live-capture regression
   itself isn't unit-testable; this hardens the observable symptom).

## 2026-06-11 — Default LLM swapped to Qwen3-4B (Apache-2.0) for commercial use

The PRD and the original llama.cpp fallback shipped **Qwen2.5-3B-Instruct**.
That specific size is a licensing trap: Qwen2.5's 3B and 72B checkpoints are
released under the **Qwen Research License (non-commercial)**, while the other
sizes got Apache-2.0. Murmur is heading for paid distribution, so a flagship
feature depending on a non-commercial model is a real blocker — even though the
user downloads the GGUF at runtime rather than us redistributing it.

New default: **Qwen3-4B** (`Qwen/Qwen3-4B-GGUF`, `Qwen3-4B-Q4_K_M.gguf`,
~2.5 GB), which is **Apache-2.0** (commercial use permitted) and an official,
ungated Qwen GGUF on the same llama.cpp path — a one-URL/filename change.

One wrinkle: Qwen3 is a *hybrid reasoning* model that emits a `<think>…</think>`
trace by default, which would corrupt cleanup output and add latency. We run it
with thinking off — the `/no_think` soft switch appended to the system prompt —
and strip any residual think block in `LlamaEngine.stripThinking` (the template
still emits an empty block even with thinking disabled). Cleanup stays fast and
deterministic (greedy decode). The `LLMEngine` seam is unchanged.

(Alternatives considered: Qwen3-1.7B-GGUF — Apache-2.0 but Qwen only ships a
Q8_0 build, ~1.8 GB, and it's a weaker model; Llama 3.2 3B — fine commercially
under its community license but the official GGUF repo is gated, breaking the
no-auth runtime download. Qwen3-4B is the clean, ungated, Apache-2.0 pick.)

## 2026-06-11 — Single insertion instead of fast-insert-then-upgrade

The PRD's M8 flow inserts the rule-cleaned text immediately, then offers a
one-click LLM "upgrade" that *replaces* the inserted text (via ⌘Z + re-paste).
In real use this felt wrong: it pasted twice (the fast text, then the AI text
on top), the ⌘Z replace was unreliable across apps (sometimes leaving both),
and a stale offer could fire into the *next* dictation's context.

New behavior: each dictation inserts **exactly once**. Raw mode inserts the
accurate rule-cleaned transcript instantly. An AI mode (Prose/Bullets/Email)
runs the LLM *before* inserting — the notch keeps showing "Transcribing…"
during the brief wait (the local model returns in ~1 s here) — and inserts the
single cleaned result, falling back to the accurate transcript if the model
isn't ready within the budget or fails. No second paste, no ⌘Z, no stale
offers. The text always also lands on the clipboard.

The LLM cleanup prompt was also tightened to forbid summarizing, shortening,
or omitting content (it previously let a small model over-compress, which read
as "the AI truncated my message"). Users who want strictly verbatim output use
Raw mode, where the LLM never runs.

## 2026-06-10 — LLM layer: llama.cpp instead of MLX; Foundation Models compile-gated

The PRD's LLM layer names Apple Foundation Models as default with an MLX
Swift fallback (Qwen2.5-3B-Instruct 4-bit). Two environment constraints on
this machine force deviations in *engine plumbing*, not behavior:

1. **Foundation Models — compile-gated, not dropped.** The framework exists
   at runtime (macOS 26.1) but not in the build SDK (CLT ships the macOS
   15.4 SDK; FoundationModels needs the macOS 26 SDK from Xcode 26).
   `FoundationModelsEngine` is implemented behind
   `#if canImport(FoundationModels)` with the PRD's availability check; on
   this build it compiles to a stub that reports unavailable, and lights up
   automatically when the project is built with a macOS 26 SDK.

2. **MLX → llama.cpp.** MLX Swift compiles its Metal kernels at build time,
   which requires the Metal toolchain — not part of the Command Line Tools
   (`xcrun metal` does not exist here). Instead the fallback engine is
   llama.cpp via its official prebuilt xcframework (pinned release,
   sha256-verified by `scripts/fetch-llama.sh`), running the same
   PRD-named model (later swapped to Qwen3-4B for licensing — see the
   2026-06-11 entry above), a GGUF q4_k_m official Qwen build downloadable in
   Settings like the ASR models. Same architecture
   seam (`LLMEngine` protocol behind `LLMRefiner`/`TextRefiner`), so an
   MLXEngine can be swapped in later without touching the chain.

The xcframework can't be a SwiftPM URL binaryTarget because the release zip
nests it under `build-apple/`; it's a path binaryTarget populated by
`make deps` (automatic from `make build`/`make test`).

## 2026-06-10 — Stable self-signed identity so Accessibility survives rebuilds

Bug: granting Murmur Accessibility "did nothing" — the app stayed untrusted,
the onboarding screen never advanced, and toggling Murmur in System Settings
had no effect.

Cause: the app was ad-hoc signed (`codesign -s -`). An ad-hoc signature's
designated requirement is the binary's cdhash (verified:
`designated => cdhash H"27fe…"`), which changes whenever the binary changes.
macOS TCC keys the Accessibility grant to that requirement, so every rebuild
with real code changes silently invalidated the grant. The stale System
Settings entry pointed at an old cdhash, so toggling it never re-trusted the
new binary.

Fix: an optional stable self-signed code-signing identity ("Murmur Local
Signing"), created once by `make setup-signing` (scripts/setup-signing.sh).
Signing with a named certificate makes the designated requirement
identity-based and cdhash-independent — proven by signing two binaries with
different content and getting the same requirement:
`identifier "com.murmur.mac" and certificate leaf = H"fb5e…"`. The grant
therefore persists across rebuilds. `bundle.sh` uses the identity when
present and falls back to ad-hoc otherwise (so a clean clone still builds
with no keychain setup). After running `make setup-signing` the user removes
any stale Murmur entry from System Settings → Accessibility (− button) and
grants once.

## 2026-06-10 — WhisperKit caches pinned to Application Support

WhisperKit loads the tokenizer from the HuggingFace Hub via
swift-transformers' HubApi, which defaults its cache to
`~/Documents/huggingface`. Reading there trips the macOS "wants to access
your Documents folder" TCC prompt on launch — confusing for a dictation
app. `WhisperKitTranscriber.prepare()` now sets `downloadBase` and
`tokenizerFolder` to Murmur's Application Support models tree, so nothing
touches Documents. Verified: after clearing `~/Documents/huggingface`, a
full transcribe run does not recreate it.

## 2026-06-10 — Batch transcription first; streaming deferred

The PRD's M3 says "streaming if supported". WhisperKit supports streaming
(`AudioStreamTranscriber`), but it owns its own audio pipeline, which
conflicts with CaptureKit's capture → would need a custom audio source.
Hold-to-talk utterances are short (seconds), so batch transcription at
key-release meets the <1.5s latency bar without partial results. Streaming
can be added later behind the same `Transcriber` protocol; not part of any
GATE criterion.

## 2026-06-10 — KeyboardShortcuts vendored; right ⌘ handled natively

Two related deviations around the hotkey:

1. **Vendored dependency.** `sindresorhus/KeyboardShortcuts` v2.4.0 is
   vendored at `Packages/Vendor/KeyboardShortcuts` (MIT) instead of fetched
   from GitHub, because its `Recorder.swift` uses the `#Preview` macro and
   the SwiftUI previews macro plugin (`PreviewsMacros`) only ships with full
   Xcode — not the Command Line Tools this machine builds with. The vendored
   copy wraps the preview block in `#if ENABLE_KEYBOARDSHORTCUTS_PREVIEWS`;
   that is the only change.

2. **Bare-modifier hotkey.** The PRD's default hold-to-talk key is right ⌘ —
   a bare modifier, which the KeyboardShortcuts library cannot represent
   (it requires key+modifier combos). Right ⌘ hold/release is therefore
   detected via `NSEvent` global+local `flagsChanged` monitors (keyCode 54),
   which requires Accessibility trust — the same permission InsertKit needs
   anyway. KeyboardShortcuts is still used for the user-customizable
   alternative shortcut, per the PRD.

## 2026-06-10 — Swift Testing instead of XCTest

Command Line Tools do not ship `XCTest.framework` (it comes with full Xcode),
but they do ship Swift Testing (`Testing.framework`). All unit tests use
`import Testing` / `@Test` / `#expect`. They still run via plain
`swift test`, so the CLI-testability requirement is unchanged.

## 2026-06-10 — CLT repair shim (`scripts/clt-fix.sh`)

This machine's Command Line Tools 16.3 install is internally inconsistent —
an earlier CLT upgrade left stale files behind. Two independent breakages:

1. `PackageDescription.swiftmodule/*.private.swiftinterface` files date from
   Swift 5.10 (CLT 15.x, where `SwiftVersion` was a nominal enum) while the
   public interfaces and `libPackageDescription.dylib` are Swift 6.1. The
   compiler prefers the private interface, so *every* SwiftPM manifest fails
   to link with `Undefined symbols ... swiftLanguageVersions:
   [SwiftVersion]?`. Worked around by a user-space copy of the SwiftPM lib
   dir (stale private interfaces removed) exported as
   `SWIFTPM_CUSTOM_LIBS_DIR`.

2. `usr/include/swift/module.modulemap` (Aug 2023, orphaned — pkgutil shows
   no owning package) coexists with the current `bridging.modulemap`; both
   define `module SwiftBridging`, so every clang module build fails
   ("redefinition of module 'SwiftBridging'", surfaced misleadingly as
   "failed to build module 'Foundation'; this SDK is not supported by the
   compiler"). Worked around with a compiler VFS overlay that hides the
   stale file, passed as `-Xswiftc -vfsoverlay <yaml>`.

The system files are root-owned, so fixing them in place needs admin. Both
workarounds are generated on demand by `scripts/clt-fix.sh` into
`~/.swiftpm-clt-fix/` and applied automatically by the Makefile and
`scripts/bundle.sh`. The script detects each symptom and prints nothing on
healthy machines, so the repo builds cleanly elsewhere with no flags.

Permanent fix for this machine (optional, needs admin):
`sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install`.

## 2026-06-10 — SwiftPM + bundle script instead of XcodeGen/xcodebuild

The PRD says "Builds headlessly via xcodebuild/XcodeGen". This machine has
only the Command Line Tools — no Xcode installation — so `xcodebuild` is
unavailable. Instead:

- Every package and the app build with plain SwiftPM (`swift build` /
  `swift test`).
- `make build` assembles `build/Murmur.app` via `scripts/bundle.sh` (copies
  the SwiftPM binary + `Apps/MurmurMac/Info.plist` into a bundle and ad-hoc
  codesigns it).

This keeps the monorepo/packages architecture intact and still produces a
runnable `.app` from a clean clone with one command. If Xcode is installed
later, an XcodeGen project can be added without restructuring.
