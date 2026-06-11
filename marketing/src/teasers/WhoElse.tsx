import React from 'react';
import {AbsoluteFill, Sequence, interpolate, useCurrentFrame} from 'remotion';
import {BrandMark} from '../components/BrandMark';
import {Caption} from '../components/Caption';
import {DictationPill} from '../components/DictationPill';
import {GradientBackdrop} from '../components/GradientBackdrop';
import {ALL_SURFACES} from '../components/Surfaces';
import {TypeOn} from '../components/TypeOn';
import {ZoomPan} from '../components/ZoomPan';
import {COLORS, FONTS, sec} from '../theme';

/**
 * "Who else is listening?" — 24s privacy-hook teaser.
 *
 * Beats: quiet setup → the question flash-cut across app surfaces at an
 * accelerating tempo → hard black beat → "Murmur doesn't." → green reveal
 * with the live pill → lockup. Works in 16:9 and 9:16.
 *
 * `branded={false}` (the default compositions) keeps the product nameless:
 * "This one doesn't.", icon-only mark, "Coming soon."
 */

// Accelerating cut lengths (frames) for the surface montage.
const CUTS = [34, 30, 26, 22, 18, 15, 12, 10, 9, 8, 7, 7, 6];
const MONTAGE_START = sec(4.5);
const MONTAGE_LEN = CUTS.reduce((a, b) => a + b, 0);
const BEAT_AT = MONTAGE_START + MONTAGE_LEN; // hard cut to black
const ANSWER_AT = BEAT_AT + sec(3);
const REVEAL_AT = ANSWER_AT + sec(2);
const LOCKUP_AT = REVEAL_AT + sec(4);
export const WHO_ELSE_DURATION = LOCKUP_AT + sec(3.7);

const Montage: React.FC = () => {
  const frame = useCurrentFrame();
  let start = 0;
  const cuts = CUTS.map((len, i) => {
    const cut = {start, len, Surface: ALL_SURFACES[i % ALL_SURFACES.length], index: i};
    start += len;
    return cut;
  });

  // Subtle full-frame flicker keeps the montage feeling unstable.
  const flicker = 0.92 + 0.08 * Math.abs(Math.sin(frame * 1.7));

  return (
    <AbsoluteFill style={{backgroundColor: COLORS.ink}}>
      {cuts.map(({start: s, len, Surface, index}) => (
        <Sequence key={index} from={s} durationInFrames={len}>
          <AbsoluteFill style={{filter: `saturate(0.65) contrast(1.08) brightness(${flicker})`}}>
            <ZoomPan
              from={{scale: index % 2 === 0 ? 1.32 : 1.52, x: (index % 3) * 14 - 14}}
              to={{scale: index % 2 === 0 ? 1.52 : 1.32, x: 14 - (index % 3) * 14}}
              durationInFrames={len}
            >
              <Surface />
            </ZoomPan>
          </AbsoluteFill>
        </Sequence>
      ))}
      {/* Vignette to push focus center and add unease. */}
      <AbsoluteFill
        style={{
          background: 'radial-gradient(ellipse at center, transparent 55%, rgba(0,0,0,0.55) 100%)',
        }}
      />
    </AbsoluteFill>
  );
};

const Reveal: React.FC = () => {
  const frame = useCurrentFrame();
  const glow = interpolate(frame, [0, sec(1.2)], [0, 1], {extrapolateRight: 'clamp'});
  return (
    <GradientBackdrop glow={glow}>
      <AbsoluteFill
        style={{
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          justifyContent: 'center',
          gap: 70,
        }}
      >
        <DictationPill appearAt={sec(0.3)} />
        <div style={{fontFamily: FONTS.sans, fontSize: 84, fontWeight: 700, color: COLORS.white}}>
          <TypeOn text="Nothing leaves your Mac." startAt={sec(1.1)} caret />
        </div>
      </AbsoluteFill>
    </GradientBackdrop>
  );
};

export const WhoElse: React.FC<{branded?: boolean}> = ({branded = false}) => {
  return (
    <AbsoluteFill style={{backgroundColor: COLORS.ink}}>
      {/* Quiet setup */}
      <Sequence durationInFrames={MONTAGE_START}>
        <AbsoluteFill
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: 36,
          }}
        >
          <Caption tone="whisper" appearAt={sec(0.3)}>
            You talk to your computer.
          </Caption>
          <Caption tone="whisper" appearAt={sec(2.2)}>
            It types what you say.
          </Caption>
        </AbsoluteFill>
      </Sequence>

      {/* The question, everywhere */}
      <Sequence from={MONTAGE_START} durationInFrames={MONTAGE_LEN}>
        <Montage />
      </Sequence>

      {/* Black beat */}
      <Sequence from={BEAT_AT} durationInFrames={ANSWER_AT - BEAT_AT}>
        <AbsoluteFill
          style={{display: 'flex', alignItems: 'center', justifyContent: 'center'}}
        >
          <Caption tone="state" appearAt={sec(0.4)} style={{maxWidth: 1100}}>
            Most dictation apps stream your voice to the cloud.
          </Caption>
        </AbsoluteFill>
      </Sequence>

      {/* The answer */}
      <Sequence from={ANSWER_AT} durationInFrames={REVEAL_AT - ANSWER_AT}>
        <AbsoluteFill
          style={{display: 'flex', alignItems: 'center', justifyContent: 'center'}}
        >
          <Caption tone="shout" appearAt={2} color={COLORS.accent}>
            {branded ? 'Murmur doesn’t.' : 'This one doesn’t.'}
          </Caption>
        </AbsoluteFill>
      </Sequence>

      {/* Green reveal */}
      <Sequence from={REVEAL_AT} durationInFrames={LOCKUP_AT - REVEAL_AT}>
        <Reveal />
      </Sequence>

      {/* Lockup */}
      <Sequence from={LOCKUP_AT}>
        <GradientBackdrop>
          <AbsoluteFill
            style={{
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              justifyContent: 'center',
              gap: 60,
            }}
          >
            {branded ? (
              <>
                <BrandMark appearAt={3} tagline="On-device dictation for macOS" />
                <Caption tone="whisper" appearAt={sec(1.2)}>
                  Hold right ⌘ · speak · it’s typed.
                </Caption>
              </>
            ) : (
              <>
                <BrandMark appearAt={3} size={130} showWordmark={false} />
                <Caption tone="state" appearAt={sec(0.9)}>
                  Coming soon.
                </Caption>
              </>
            )}
          </AbsoluteFill>
        </GradientBackdrop>
      </Sequence>
    </AbsoluteFill>
  );
};
