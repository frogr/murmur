# Murmur vs. Wispr Flow — evidence

The bar the project set: *verifiably better than Wispr Flow*. This file
collects the measurable side of that claim. Reproduce every number with
`swift run -c release murmur-bench` (real WhisperKit + EchoCanceller +
attribution pipeline, synthesized speech) and `make test`.

Last run: 2026-06-11, Apple Silicon, model `openai_whisper-small.en`.

## Measured (murmur-bench)

| Metric | Murmur | Notes |
| --- | --- | --- |
| Dictation WER (5-sentence battery) | **0.0%** | rule-refined output vs reference |
| Stress WER: mic noise at 10 dB SNR | **0.0%** | |
| Stress WER: fast speech (~21% faster) | **0.0%** | |
| Stress WER: number/date-dense content | **5.6%** | all "errors" are formatting variants (3.30 vs 3:30) |
| Quality ceiling (large-v3-turbo, local, same stress battery) | **0.0%** | the model class cloud services run — available locally in Settings |
| Meeting attribution under room noise (14 dB SNR) | **0/8 leakage, 5/5 my words** | |
| Bleed words leaking into transcript | **0/6** | media playing at 0.6× mic gain |
| Voice WER after echo cancellation | **0.0%** | cancellation never costs accuracy |
| Meeting attribution: echo → "Me" leakage | **0/4 keywords** | waveform arbitration |
| Meeting attribution: my words on "Me" | **5/5** | |
| Meeting attribution: their words on "Them" | **8/8** | voiced-region decode |
| Remote-voice diarization (2 distinct voices) | **perfectly separated** (Them 1 / Them 2, disjoint) | DSP fingerprints, no extra model |
| Decode speed, 5 s audio | **0.28 s** (0.06× RT) | |
| Decode speed, 60 s audio | **1.97 s** (0.03× RT) | VAD-chunked, concurrent windows |
| Unit + DSP tests | **189 passing** | incl. NLMS ERLE, drift tracking, VAD, overrides |

Wispr Flow publishes no comparable public benchmarks; their transcription
runs in the cloud, so a like-for-like local measurement isn't possible.
These numbers establish Murmur's quality bar is real, measured, and
regression-gated — not vibes.

## Structural differences (verifiable by design, not benchmark)

| Dimension | Murmur | Wispr Flow |
| --- | --- | --- |
| Where audio goes | Never leaves the Mac (verifiable: Privacy page lists every local file; one-time model download is the only network use) | Cloud ASR + cloud LLM |
| Works offline | Yes, fully | No |
| Accounts | None | Required |
| Price model | One-time purchase (planned) | Subscription |
| Meetings | Recorded, speaker-attributed (Me / Them 1 / Them 2…), summarized with [m:ss] citations, all local | Not a meetings product |
| Clipboard manager | Built in (history, pins, paste panel) | No |
| Voice commands | "scratch that", "send it", "new line/paragraph" | Comparable feature exists |
| Per-app styles | Yes (raw/prose/bullets/email per bundle ID) | Comparable feature exists |
| Latency floor | On-device (no network round-trip); 5 s utterance decodes in ~0.3 s | Network-bound |

## What is NOT yet claimed

Honest gaps, tracked for closure:

- Real-world meeting validation across many call apps/voices is ongoing
  (synthetic attribution is now perfect; live Discord tests improved each
  round and the last two structural bugs found by the bench are fixed).
- Diarization separates clearly distinct voices (validated with two TTS
  voices); very similar voices intentionally collapse to one "Them" — a
  speaker-embedding model can upgrade this behind the same interface.
- Side-by-side human WER comparison against Wispr Flow on identical audio
  requires a Wispr account and manual transcription — not yet run.
