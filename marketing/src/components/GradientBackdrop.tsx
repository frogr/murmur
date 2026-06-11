import React from 'react';
import {AbsoluteFill, interpolate, useCurrentFrame} from 'remotion';
import {COLORS} from '../theme';

/**
 * The branded stage: near-black base with two soft brand-tinted corner glows,
 * mirroring MurmurBackground in the app. `glow` (0–1) scales the glow
 * intensity so scenes can fade the brand in for a reveal; the glows also
 * drift slowly so long holds never feel like a freeze-frame.
 */
export const GradientBackdrop: React.FC<{
  glow?: number;
  children?: React.ReactNode;
}> = ({glow = 1, children}) => {
  const frame = useCurrentFrame();
  const drift = Math.sin(frame / 90) * 4;
  const topGlow = interpolate(glow, [0, 1], [0, 0.2]);
  const bottomGlow = interpolate(glow, [0, 1], [0, 0.14]);

  return (
    <AbsoluteFill style={{backgroundColor: COLORS.ink}}>
      <AbsoluteFill
        style={{
          background: `radial-gradient(900px circle at ${88 + drift}% -5%, ${COLORS.accent}${alphaHex(topGlow)}, transparent 70%)`,
        }}
      />
      <AbsoluteFill
        style={{
          background: `radial-gradient(800px circle at ${2 - drift}% 105%, ${COLORS.accent2}${alphaHex(bottomGlow)}, transparent 70%)`,
        }}
      />
      {children}
    </AbsoluteFill>
  );
};

const alphaHex = (a: number): string =>
  Math.round(Math.max(0, Math.min(1, a)) * 255)
    .toString(16)
    .padStart(2, '0');
