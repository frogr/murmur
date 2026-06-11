import React from 'react';
import {AbsoluteFill, Sequence, interpolate, useCurrentFrame} from 'remotion';
import {BrandMark} from '../components/BrandMark';
import {Caption} from '../components/Caption';
import {DictationPill} from '../components/DictationPill';
import {GradientBackdrop} from '../components/GradientBackdrop';
import {Keycap} from '../components/Keycap';
import {MacWindowFrame} from '../components/MacWindowFrame';
import {TypeOn} from '../components/TypeOn';
import {ZoomPan} from '../components/ZoomPan';
import {BRAND_GRADIENT, COLORS, FONTS, sec} from '../theme';

/**
 * "Dictation Hero" — 18s product walkthrough teaser.
 * Hold right ⌘ → pill listens → refined text lands in a window →
 * the same words restyled as prose / bullets / email → lockup.
 */

const KEY_LEN = sec(3);
const LISTEN_AT = KEY_LEN;
const LISTEN_LEN = sec(3.2);
const TYPE_AT = LISTEN_AT + LISTEN_LEN;
const TYPE_LEN = sec(5);
const MODES_AT = TYPE_AT + TYPE_LEN;
const MODES_LEN = sec(4.2);
const LOCKUP_AT = MODES_AT + MODES_LEN;
export const HERO_DURATION = LOCKUP_AT + sec(2.8);

const PROSE =
  'Hey Sam — I went through the contract this morning and flagged two issues for legal to review before we sign.';
const BULLETS = '•  Reviewed the contract\n•  Flagged two issues\n•  Sent to legal before signing';
const EMAIL =
  'Hi Sam,\n\nI reviewed the contract this morning and flagged two issues. Legal should take a look before we sign.\n\nBest,\nAustin';

const MODES: {label: string; text: string}[] = [
  {label: 'Prose', text: PROSE},
  {label: 'Bullets', text: BULLETS},
  {label: 'Email', text: EMAIL},
];

const ModeShowcase: React.FC = () => {
  const frame = useCurrentFrame();
  const per = Math.floor(MODES_LEN / MODES.length);
  const active = Math.min(MODES.length - 1, Math.floor(frame / per));

  return (
    <AbsoluteFill
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 44,
      }}
    >
      <div style={{display: 'flex', gap: 16}}>
        {MODES.map((m, i) => (
          <div
            key={m.label}
            style={{
              fontFamily: FONTS.sans,
              fontSize: 30,
              fontWeight: 600,
              padding: '14px 34px',
              borderRadius: 999,
              color: i === active ? 'white' : COLORS.dim,
              background: i === active ? BRAND_GRADIENT : 'rgba(255,255,255,0.07)',
              boxShadow: i === active ? '0 6px 24px rgba(46,199,112,0.4)' : 'none',
              transform: `scale(${i === active ? 1.06 : 1})`,
            }}
          >
            {m.label}
          </div>
        ))}
      </div>
      <MacWindowFrame title="Untitled — Notes" width={1080} height={480}>
        {MODES.map((m, i) => {
          const localStart = i * per;
          const opacity =
            i === active
              ? interpolate(frame, [localStart, localStart + 8], [0, 1], {
                  extrapolateLeft: 'clamp',
                  extrapolateRight: 'clamp',
                })
              : 0;
          return (
            <AbsoluteFill key={m.label} style={{padding: 48, opacity}}>
              <div
                style={{
                  fontFamily: FONTS.sans,
                  fontSize: 34,
                  lineHeight: 1.55,
                  color: COLORS.white,
                  whiteSpace: 'pre-wrap',
                }}
              >
                {m.text}
              </div>
            </AbsoluteFill>
          );
        })}
      </MacWindowFrame>
      <Caption tone="whisper" appearAt={6}>
        Same words. One keystroke apart. Refined by a local LLM.
      </Caption>
    </AbsoluteFill>
  );
};

export const DictationHero: React.FC = () => {
  return (
    <GradientBackdrop>
      {/* Hold right ⌘ */}
      <Sequence durationInFrames={KEY_LEN + sec(0.5)}>
        <ZoomPan from={{scale: 1}} to={{scale: 1.12}} durationInFrames={KEY_LEN}>
          <AbsoluteFill
            style={{
              display: 'flex',
              flexDirection: 'column',
              alignItems: 'center',
              justifyContent: 'center',
              gap: 64,
            }}
          >
            <Keycap pressAt={sec(1.2)} />
            <Caption tone="state" appearAt={sec(0.3)} leaveAt={KEY_LEN - 5}>
              Hold right ⌘.
            </Caption>
          </AbsoluteFill>
        </ZoomPan>
      </Sequence>

      {/* Speak */}
      <Sequence from={LISTEN_AT} durationInFrames={LISTEN_LEN}>
        <AbsoluteFill
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: 56,
          }}
        >
          <DictationPill appearAt={4} width={380} height={84} />
          <Caption tone="whisper" appearAt={sec(0.8)} style={{fontStyle: 'italic'}}>
            “hey sam so I went thru the contract this morning, uh, two issues…”
          </Caption>
        </AbsoluteFill>
      </Sequence>

      {/* Text lands at the cursor */}
      <Sequence from={TYPE_AT} durationInFrames={TYPE_LEN}>
        <AbsoluteFill style={{display: 'flex', alignItems: 'center', justifyContent: 'center'}}>
          <MacWindowFrame title="Untitled — Notes" width={1080} height={520}>
            <div
              style={{
                padding: 48,
                fontFamily: FONTS.sans,
                fontSize: 36,
                lineHeight: 1.55,
                color: COLORS.white,
              }}
            >
              <TypeOn text={PROSE} mode="char" step={1} startAt={8} caret />
            </div>
            <div style={{position: 'absolute', bottom: 24, right: 28}}>
              <DictationPill appearAt={0} width={170} height={44} level={0.6} />
            </div>
          </MacWindowFrame>
        </AbsoluteFill>
      </Sequence>

      {/* Prose / Bullets / Email */}
      <Sequence from={MODES_AT} durationInFrames={MODES_LEN}>
        <ModeShowcase />
      </Sequence>

      {/* Lockup */}
      <Sequence from={LOCKUP_AT}>
        <AbsoluteFill
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            justifyContent: 'center',
            gap: 56,
          }}
        >
          <BrandMark appearAt={3} tagline="Dictation that stays home." />
        </AbsoluteFill>
      </Sequence>
    </GradientBackdrop>
  );
};
