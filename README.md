# Murmur

A local-first voice & text utility suite for macOS — a self-hosted
replacement for Wispr Flow and Paste.

- **Dictation anywhere.** Hold **right ⌘**, speak, release: refined text
  appears at your cursor in whatever app is frontmost.
- **Clipboard history.** **⌥⌘V** opens a searchable panel of everything
  you've copied; Enter pastes without touching the mouse.
- **Fully on-device.** Whisper ASR, an optional local LLM for cleanup,
  SQLite history. No cloud, no API keys, no accounts.

## Quick start

```sh
make build          # produces build/Murmur.app (clean clone, one command)
open build/Murmur.app
```

Requirements: Apple Silicon Mac, macOS 14+, Swift toolchain (Command Line
Tools are enough — no Xcode needed). First build fetches Swift package
dependencies and the pinned llama.cpp xcframework (~200 MB), so it needs
network access.

On first launch Murmur asks for **Microphone** (recording) and
**Accessibility** (global hotkey + typing text at your cursor), then
download a Whisper model in *Settings → Transcription model* (Base
English, ~290 MB, is a good default). Optionally download the Qwen LLM
(*Settings → AI cleanup*) to enable prose/bullets/email modes.

> **Make Accessibility stick across rebuilds.** Run `make setup-signing`
> once before building. Without it the app is ad-hoc signed, whose identity
> changes every build, so macOS silently drops the Accessibility grant each
> time you rebuild (it looks granted in System Settings but isn't). The
> setup creates a stable local signing identity so you grant once. If you
> rebuilt before setting this up, remove the stale "Murmur" entry from
> System Settings → Privacy & Security → Accessibility (− button) and
> re-grant.

Other targets:

```sh
make test           # unit tests for every package
make run            # build + launch
make clean
```

`swift test` on a package directly also works, e.g.
`swift test --package-path Packages/RefineKit`. (On machines with a broken
Command Line Tools install, the Makefile auto-applies workarounds — see
`scripts/clt-fix.sh` and docs/DECISIONS.md.)

## How a dictation flows

```
hold right ⌘ ──▶ CaptureKit (AVAudioEngine → 16 kHz mono, live levels → HUD)
release      ──▶ TranscribeKit (WhisperKit, on-device)
             ──▶ RefineKit: RuleRefiner → DictionaryRefiner   ⎫ fast path
             ──▶ InsertKit: paste at cursor, restore clipboard ⎭ < 1.5 s
                  ╲
                   ╲ (non-raw mode, LLM available, 3 s budget)
                    ──▶ RefineKit: LLMRefiner (Apple Intelligence or Qwen)
                    ──▶ HUD offers "Replace" — one click swaps the text
```

Insertion **never** waits for the LLM. If the model misses the 3-second
budget, its output is discarded.

## Architecture

Monorepo of local Swift packages; the app is a thin shell that wires them
together. Anything with logic lives in a package, UI-only glue lives in
`Apps/MurmurMac`.

| Package | What it owns |
| --- | --- |
| `MurmurCore` | Shared models (settings store, personal dictionary, formatting-mode policy), logging |
| `CaptureKit` | AVAudioEngine capture, level metering, input-device selection, mic permission |
| `TranscribeKit` | `Transcriber` protocol; WhisperKit + Apple Speech implementations; model catalog/download |
| `RefineKit` | `TextRefiner` pipeline: `RuleRefiner`, `DictionaryRefiner`, `LLMRefiner` (+ `LLMEngine` protocol, prompts, Foundation Models engine) |
| `LlamaEngine` | llama.cpp-backed `LLMEngine` (Qwen3-4B GGUF, Apache-2.0), model downloader |
| `InsertKit` | Text/image/file insertion at cursor (pasteboard + synthetic ⌘V, clipboard restore), Accessibility permission |
| `ClipKit` | Clipboard history: pasteboard polling, classification, concealed-type exclusion, GRDB/SQLite store, search/pins/retention |
| `Apps/MurmurMac` | Menu bar shell: status item, HUD, panels, settings windows, controllers wiring packages together |

### Package dependency graph

```
                         ┌────────────┐
                         │ MurmurCore │
                         └─────▲──────┘
        ┌───────────┬──────────┼───────────┬───────────┐
   ┌────┴─────┐ ┌───┴──────┐ ┌─┴────────┐ ┌┴────────┐ ┌┴────────┐
   │CaptureKit│ │Transcribe│ │RefineKit │ │InsertKit│ │ ClipKit │
   └────▲─────┘ │   Kit    │ └────▲─────┘ └────▲────┘ └────▲────┘
        │       └────▲─────┘      │            │           │
        │            │       ┌────┴───────┐    │           │
        │            │       │LlamaEngine │    │           │
        │            │       └────▲───────┘    │           │
        └────────────┴────────────┴────────────┴───────────┘
                                  │
                           ┌──────┴──────┐
                           │  MurmurMac  │   (+ vendored KeyboardShortcuts)
                           └─────────────┘

External: TranscribeKit → WhisperKit · ClipKit → GRDB · LlamaEngine → llama.cpp (binary)
```

No package depends on an app; packages never reach "up". `MurmurCore` has
zero dependencies, so iOS targets (Phase 4) can import it — and RefineKit's
rule+dictionary chain is pure Swift, small enough for a keyboard extension.

## Testing

```sh
make test
```

Unit tests cover all pure logic: the refiner chain, rule cleanup,
dictionary replacement (literal + regex), LLM prompt/response handling,
mode policy, level metering, model catalogs, pasteboard snapshot/restore,
clip store persistence/search/pins/retention, and concealed-type exclusion.
Tests use Swift Testing and named pasteboards / in-memory SQLite, so they
run headless from the CLI.

Integration paths that need a human (hotkeys, microphone, permission
grants, cross-app insertion) are scripted as a manual checklist in
[docs/TESTING.md](docs/TESTING.md). Two end-to-end checks run headless:
`swift run --package-path Apps/MurmurMac murmur-smoke` (speech → ASR →
refinement) and `swift run --package-path Packages/LlamaEngine llama-smoke`
(LLM cleanup).

## Building future apps on these packages

The packages are the product; Murmur.app is one consumer. Examples:

- **Grammar checker.** Import `RefineKit` + `InsertKit`: run selected text
  through a `RefinerChain` ending in an `LLMRefiner` with a
  grammar-focused prompt, and `TextInserter.replaceLastInsertion` writes
  the fix back. No audio code involved.
- **Meeting notes.** Import `CaptureKit` + `TranscribeKit` for long-form
  capture and transcription, then `RefineKit` with a summarizing
  `TextRefiner` appended to the chain. `ClipKit`'s GRDB patterns are a
  template for the notes store.
- **iOS keyboard (planned Phase 4).** `MurmurCore` (settings + dictionary)
  and RefineKit's rule/dictionary refiners are platform-portable and tiny;
  `TranscribeKit`'s `AppleSpeechTranscriber` fits the keyboard-extension
  memory cap.

New refiners conform to `TextRefiner` (one async method); new ASR engines
conform to `Transcriber`; new LLM backends conform to `LLMEngine`. Each
slots into the existing chain without touching callers.

## Repository layout

```
Apps/MurmurMac/        thin menu bar app (SwiftPM executable)
Packages/              the seven packages above (+ Vendor/KeyboardShortcuts)
scripts/               bundle.sh (app assembly), fetch-llama.sh, clt-fix.sh
docs/                  PRD.md · DECISIONS.md (deviations) · TESTING.md (manual tests)
```

Decisions that deviate from the PRD — and why — are recorded in
[docs/DECISIONS.md](docs/DECISIONS.md).
