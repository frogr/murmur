import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {COLORS, FONTS} from '../theme';

/**
 * An animated keyboard key. Presses down at `pressAt` and pops back up at
 * `releaseAt` (frames, relative to the enclosing Sequence). While held, a
 * brand glow breathes underneath — this sells the "hold right ⌘" gesture.
 */
export const Keycap: React.FC<{
  symbol?: string;
  label?: string;
  size?: number;
  pressAt?: number;
  releaseAt?: number;
}> = ({symbol = '⌘', label = 'command', size = 150, pressAt, releaseAt}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();

  let press = 0;
  if (pressAt !== undefined) {
    press = spring({frame: frame - pressAt, fps, config: {damping: 18, stiffness: 300}});
    if (releaseAt !== undefined && frame >= releaseAt) {
      press = 1 - spring({frame: frame - releaseAt, fps, config: {damping: 12, stiffness: 220}});
    }
  }

  const depth = interpolate(press, [0, 1], [0, size * 0.05]);
  const held = press > 0.5;
  const glowBreath = held ? interpolate(Math.sin(frame / 7), [-1, 1], [0.35, 0.6]) : 0;

  return (
    <div
      style={{
        width: size,
        height: size,
        borderRadius: size * 0.16,
        background: 'linear-gradient(180deg, #2A2E30, #1B1F21)',
        border: '1px solid rgba(255,255,255,0.12)',
        boxShadow: `0 ${interpolate(press, [0, 1], [10, 3])}px 0 #0D0F10, 0 ${interpolate(press, [0, 1], [22, 8])}px 40px rgba(0,0,0,0.5), 0 0 ${size * 0.5}px rgba(46, 199, 112, ${glowBreath})`,
        transform: `translateY(${depth}px)`,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'flex-end',
        justifyContent: 'space-between',
        padding: size * 0.11,
        fontFamily: FONTS.sans,
        color: held ? COLORS.accent : COLORS.white,
      }}
    >
      <div style={{fontSize: size * 0.34, fontWeight: 500, lineHeight: 1}}>{symbol}</div>
      <div style={{fontSize: size * 0.115, fontWeight: 500, opacity: 0.75, alignSelf: 'flex-start'}}>
        {label}
      </div>
    </div>
  );
};
