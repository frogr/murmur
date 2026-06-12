# Meeting quality: how the competition does it, and the plan to match them

Research synthesized 2026-06-11 from first-party docs, engineering blogs, and
benchmarks (sources cited inline). Trigger: real-world meetings still show
heavy mishearing and speaker misattribution despite the bench passing.

## What the competition actually does

### Speaker attribution — the surprise finding

**Granola desktop does NO ML speaker diarization.** Their own help center:
"Me" = your microphone channel, "Them" = the system-audio channel, rendered
as green/right and grey/left bubbles. Per-speaker recognition exists only in
their iPhone app for in-person meetings. (docs.granola.ai/help-center/
taking-notes/transcription)

**Notion AI Meeting Notes** is the same dual-channel architecture (desktop
app, macOS 13+, mic + system audio), plus: it detects speaker *changes* to
break lines, and names the other side using **calendar-event attendees** —
explicitly "works best for virtual one-on-one meetings", English-only,
"may be limited in group meetings". (notion.com/help/ai-meeting-notes)

**Zoom** gets perfect labels because it's the platform: server-side
per-participant audio streams. Anonymous guests degrade to "Unknown
Speaker"; cloud transcripts famously lack punctuation. Not reachable from
a desktop recorder.

**Otter** is the only one doing real acoustic diarization — cloud-side,
**as a post-processing pass after recording ends** (not live), plus
enrollment: manual tags build server-side voice profiles reused across a
workspace; live Zoom labels come from participant metadata, not audio.

Conclusion: **Murmur's channel-separation architecture is already the
Granola/Notion architecture.** Their attribution feels better for two
reasons, neither of which is a smarter diarizer: (1) cleaner channels —
echo never reaches the transcript, so "Me" is never polluted; (2) better
ASR on the call channel, so what's there reads coherently.

### ASR stacks

| Product | ASR | Where |
| --- | --- | --- |
| Granola | Deepgram + AssemblyAI Universal (streaming) | Cloud |
| Notion | OpenAI / Fireworks / Baseten / X.AI sub-processors | Cloud |
| Wispr Flow | Custom context-conditioned ASR (speaker/history-conditioned) | Cloud (200ms network budget in their own latency math) |
| Zoom | Proprietary server ASR ("ASR Scribe") | Cloud |
| Otter | Proprietary | Cloud |
| superwhisper / MacWhisper / Dictato / Whisper Notes | WhisperKit, Parakeet (FluidAudio CoreML), Apple SpeechAnalyzer | On-device |

Every product the user compared us to ships **cloud conversational ASR**.
None of them are on-device. The on-device gap has closed, though:

- **Parakeet TDT 0.6B v3** (CoreML via FluidAudio): 6.32% WER vs Whisper
  large-v3's 7.44% on the Open ASR Leaderboard; ~10x faster than
  large-v3-turbo on Apple Silicon (35-min file: 18s vs ~3min); tuned to
  drop fillers and reconstruct sentences — i.e. *conversational* audio is
  its home turf. 25 languages. (whispernotes.app, dicta.to 13k-recording
  benchmark, FluidAudio Benchmarks.md)
- **WhisperKit large-v3-turbo**: 2.2% WER / 0.46s latency in Argmax's
  streaming benchmark (vendor-run, but reproducible harness), best-in-class
  custom-vocab via prompt biasing.
- **Apple SpeechAnalyzer** (macOS 26): best clean-speech WER in several
  non-English languages; English trails WhisperKit.

### Echo handling

Nobody hand-rolls NLMS. The canonical stacks (Recall.ai engineering blog,
Chrome team, project-raven):

1. **macOS native AEC** — `AVAudioEngine.setVoiceProcessingEnabled(true)`
   (kAudioUnitSubType_VoiceProcessingIO). Chrome switched to it on macOS
   because Apple tunes it per-hardware and it tolerates pipeline glitches
   better than software AEC. Gotchas (Apple forums, build logs): expected
   gain reduction on mic+speakers, both IO nodes flip modes together, input
   format can change (9-ch), other-audio ducking — controllable on
   macOS 14+ via `setOtherAudioDuckingConfiguration` (.min).
2. **WebRTC AEC3** in-process — delay estimation by cross-correlation +
   partitioned-block frequency-domain adaptive filter + double-talk
   detection (what our NLMS canceller approximates, with 20+ years of
   production hardening we can't match).
3. **Conditional AEC**: detect headphone output and bypass cancellation
   entirely — echo only exists on speakers.

### Post-processing for consistency

- Granola: rough user notes + transcript fused by cloud LLMs (OpenAI/
  Anthropic); the *summary* layer absorbs transcript noise.
- Wispr: personalized LLM formatting pass; token-level style learning.
- Zoom: "Z-Scorer" quality gate that re-runs summarization on a bigger
  model when the first pass scores low.
- Measured locally (dicta.to): an LLM "proofread" pass over the transcript
  **halves WER on technical jargon (~20% → ~10%)** using on-device models.
- Custom vocabulary: Granola exposes "Internal Jargon"; WhisperKit prompt
  biasing hits ~100% brand-name recall in tests.

### Local diarization state of the art (for "Them 1/Them 2")

- **pyannote community-1** (open-source, pyannote.audio 4.0): 17.0% DER
  AMI-IHM, with an "exclusive diarization" mode built for aligning ASR
  word timestamps to speakers.
- **FluidAudio** (Swift/CoreML, open source): community-1 port at ~10.6%
  DER on AMI SDM, ~70x real-time on M4 Pro; correct speaker count in 12/16
  meetings. Also ships Parakeet ASR + VAD (1230x RT).
- **SpeakerKit** (Argmax, commercial): pyannote-class DER, 9.6x faster,
  ~10MB models — the licensed alternative.
- **Streaming diarization is still bad everywhere** (43% DER streaming vs
  10.6% offline in FluidAudio's own numbers) → diarize only in the final
  pass, never live. Our existing live=preview / final=re-pass split is the
  right shape.

## The plan

Ordered by expected impact on the user's two complaints (mishearing,
misattribution):

1. **OS-grade echo cancellation on the meeting mic path** (~1-2 days)
   Meeting capture (not dictation) switches to AVAudioEngine voice
   processing with ducking minimized (macOS 14+), keeping our NLMS as the
   macOS 13 fallback and the correlation arbitration as a safety net.
   Skip AEC entirely when output is headphones. This attacks "it says a
   lot of these are mine" at the root: echo never reaches the mic buffer.

2. **Parakeet v3 (FluidAudio) as the meeting final-pass ASR** (~1-2 days)
   Conversational-tuned, beats Whisper large-v3 on English WER, 10x faster
   — the re-pass gets better *and* cheaper. Behind the existing
   `Transcriber` protocol; Whisper stays for dictation (prompt-biased
   custom vocab is stronger there).

3. **Real diarization in the final pass** (~1 day)
   FluidAudio's community-1 CoreML pipeline replaces the MFCC fingerprint
   clusterer for splitting "Them" (same conservative fallback). Live view
   stays channel-only, like Granola.

4. **LLM proofread pass on the final transcript** (~half day)
   Run the local LLM over the final turns with the user's dictionary as
   context — evidence says this halves jargon errors. Add an
   "Internal jargon" feel: the dictionary already exists, feed it to both
   Whisper's prompt biasing and the proofread pass.

5. **Name the other side when possible** (later)
   Notion's trick is calendar attendees; Otter's is enrollment. A local
   voice-profile store ("tag once, recognized next time") is the
   differentiator-grade version — entirely doable with the same speaker
   embeddings, stored locally.

What we deliberately keep: channel separation as the attribution backbone
(it is literally what Granola and Notion ship), the live-preview/final-
re-pass split (Otter diarizes post-hoc too), and the cited map-reduce
summary.
