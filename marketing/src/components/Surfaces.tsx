import React from 'react';
import {AbsoluteFill, interpolate, useCurrentFrame} from 'remotion';
import {COLORS, FONTS} from '../theme';
import {MacWindowFrame} from './MacWindowFrame';
import {TypeOn} from './TypeOn';

/**
 * The "Who else is listening?" surfaces — the same uneasy question rendered
 * in the vernacular of a different app each time. Each fills its container;
 * the teaser flash-cuts between them at an accelerating tempo.
 */

const HOOK = 'Who else is listening?';

const Center: React.FC<{children: React.ReactNode}> = ({children}) => (
  <AbsoluteFill style={{display: 'flex', alignItems: 'center', justifyContent: 'center'}}>
    {children}
  </AbsoluteFill>
);

/** An incoming message bubble, like Messages. */
export const MessageSurface: React.FC = () => (
  <Center>
    <div style={{display: 'flex', flexDirection: 'column', gap: 14, alignItems: 'flex-start'}}>
      <div
        style={{
          background: '#3B3B3D',
          color: COLORS.white,
          fontFamily: FONTS.sans,
          fontSize: 42,
          padding: '22px 34px',
          borderRadius: 36,
          borderBottomLeftRadius: 8,
        }}
      >
        {HOOK}
      </div>
      <div style={{fontFamily: FONTS.sans, fontSize: 24, color: COLORS.faint, paddingLeft: 16}}>
        Delivered
      </div>
    </div>
  </Center>
);

/** A Spotlight-style search field with the question being typed. */
export const SearchSurface: React.FC = () => (
  <Center>
    <div
      style={{
        width: 900,
        display: 'flex',
        alignItems: 'center',
        gap: 22,
        background: 'rgba(40, 44, 46, 0.92)',
        border: '1px solid rgba(255,255,255,0.14)',
        borderRadius: 18,
        padding: '26px 32px',
        boxShadow: '0 30px 90px rgba(0,0,0,0.6)',
      }}
    >
      <div style={{fontSize: 40, color: COLORS.faint}}>⌕</div>
      <div style={{fontFamily: FONTS.sans, fontSize: 42, color: COLORS.white}}>
        <TypeOn text={HOOK.toLowerCase()} mode="char" step={1.2} caret />
      </div>
    </div>
  </Center>
);

/** A terminal prompt. */
export const TerminalSurface: React.FC = () => (
  <Center>
    <MacWindowFrame title="zsh — 80×24" width={920} height={420}>
      <div style={{padding: 32, fontFamily: FONTS.mono, fontSize: 32, lineHeight: 1.7}}>
        <div style={{color: COLORS.dim}}>$ lsof -i | grep mic</div>
        <div style={{color: COLORS.accent}}>
          <TypeOn text={`# ${HOOK.toLowerCase()}`} mode="char" step={1} caret />
        </div>
      </div>
    </MacWindowFrame>
  </Center>
);

/** An email compose window with the question as subject. */
export const EmailSurface: React.FC = () => (
  <Center>
    <MacWindowFrame title="New Message" width={940} height={460}>
      <div style={{padding: '26px 36px', fontFamily: FONTS.sans}}>
        {[
          ['To:', 'everyone, apparently'],
          ['Subject:', HOOK],
        ].map(([label, value], i) => (
          <div
            key={label}
            style={{
              display: 'flex',
              gap: 16,
              padding: '18px 0',
              borderBottom: '1px solid rgba(255,255,255,0.08)',
              fontSize: 32,
            }}
          >
            <span style={{color: COLORS.faint, width: 130}}>{label}</span>
            <span style={{color: i === 1 ? COLORS.white : COLORS.dim, fontWeight: i === 1 ? 700 : 400}}>
              {value}
            </span>
          </div>
        ))}
      </div>
    </MacWindowFrame>
  </Center>
);

/** A voice-assistant glow orb with a live transcription line. */
export const AssistantSurface: React.FC = () => {
  const frame = useCurrentFrame();
  const breath = interpolate(Math.sin(frame / 6), [-1, 1], [0.9, 1.08]);
  return (
    <Center>
      <div style={{display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 48}}>
        <div
          style={{
            width: 180,
            height: 180,
            borderRadius: 90,
            background:
              'radial-gradient(circle at 35% 30%, rgba(255,255,255,0.85), rgba(120,140,255,0.55) 40%, rgba(60,60,120,0.25) 75%)',
            boxShadow: '0 0 120px rgba(130, 150, 255, 0.5)',
            transform: `scale(${breath})`,
          }}
        />
        <div style={{fontFamily: FONTS.sans, fontSize: 44, fontWeight: 500, color: COLORS.white}}>
          “{HOOK}”
        </div>
        <div style={{fontFamily: FONTS.sans, fontSize: 24, color: COLORS.faint}}>
          Sending audio for processing…
        </div>
      </div>
    </Center>
  );
};

/** A notes-app sticky with the question scrawled big. */
export const StickySurface: React.FC = () => (
  <Center>
    <div
      style={{
        width: 560,
        height: 560,
        background: 'linear-gradient(180deg, #FEE978, #F8D74A)',
        boxShadow: '0 40px 100px rgba(0,0,0,0.55)',
        transform: 'rotate(-3deg)',
        padding: 52,
        display: 'flex',
        alignItems: 'center',
      }}
    >
      <div
        style={{
          fontFamily: FONTS.serif,
          fontStyle: 'italic',
          fontSize: 72,
          fontWeight: 700,
          lineHeight: 1.2,
          color: '#3A3000',
        }}
      >
        {HOOK}
      </div>
    </div>
  </Center>
);

export const ALL_SURFACES = [
  MessageSurface,
  SearchSurface,
  TerminalSurface,
  AssistantSurface,
  EmailSurface,
  StickySurface,
];
