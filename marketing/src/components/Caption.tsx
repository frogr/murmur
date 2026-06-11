import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {COLORS, FONTS} from '../theme';

/**
 * Kinetic caption typography. `tone` picks the treatment:
 *  - 'whisper': small, light, dim — asides and setup lines
 *  - 'state':   medium statements
 *  - 'shout':   huge, heavy — the money lines
 * Fades up with a spring at `appearAt`; optionally leaves at `leaveAt`.
 */
export const Caption: React.FC<{
  children: React.ReactNode;
  tone?: 'whisper' | 'state' | 'shout';
  appearAt?: number;
  leaveAt?: number;
  color?: string;
  style?: React.CSSProperties;
}> = ({children, tone = 'state', appearAt = 0, leaveAt, color, style}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();

  const enter = spring({
    frame: frame - appearAt,
    fps,
    config: {damping: 15, stiffness: 150, mass: 0.7},
  });
  const exit =
    leaveAt !== undefined && frame >= leaveAt
      ? interpolate(frame, [leaveAt, leaveAt + 10], [0, 1], {
          extrapolateRight: 'clamp',
        })
      : 0;

  const tones = {
    whisper: {fontSize: 44, fontWeight: 400, color: COLORS.dim, letterSpacing: '0.01em'},
    state: {fontSize: 72, fontWeight: 600, color: COLORS.white, letterSpacing: '-0.015em'},
    shout: {fontSize: 132, fontWeight: 800, color: COLORS.white, letterSpacing: '-0.03em'},
  } as const;

  return (
    <div
      style={{
        fontFamily: FONTS.sans,
        textAlign: 'center',
        lineHeight: 1.12,
        ...tones[tone],
        ...(color ? {color} : {}),
        opacity: enter * (1 - exit),
        transform: `translateY(${interpolate(enter, [0, 1], [26, 0]) - exit * 18}px)`,
        filter: `blur(${interpolate(enter, [0, 1], [10, 0]) + exit * 8}px)`,
        ...style,
      }}
    >
      {children}
    </div>
  );
};
