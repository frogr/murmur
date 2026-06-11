import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {BRAND_GRADIENT, COLORS} from '../theme';

/**
 * Recreation of Murmur's floating HUD pill: frosted dark capsule, brand
 * gradient hairline, soft glow, live waveform bars. `appearAt` (frames,
 * relative to the enclosing Sequence) springs it in; `level` (0–1) scales
 * how excited the waveform is.
 */
export const DictationPill: React.FC<{
  appearAt?: number;
  level?: number;
  width?: number;
  height?: number;
}> = ({appearAt = 0, level = 1, width = 320, height = 76}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();

  const enter = spring({
    frame: frame - appearAt,
    fps,
    config: {damping: 14, stiffness: 160, mass: 0.8},
  });

  const barCount = 22;
  const bars = Array.from({length: barCount}, (_, i) => {
    // Two incommensurate sines per bar reads as live audio but stays
    // deterministic across renders.
    const t = frame / fps;
    const wobble =
      Math.abs(Math.sin(t * 7.3 + i * 1.7)) * 0.6 +
      Math.abs(Math.sin(t * 11.9 + i * 0.9)) * 0.4;
    const envelope = Math.sin((i / (barCount - 1)) * Math.PI) * 0.7 + 0.3;
    return 0.14 + wobble * envelope * level * 0.86;
  });

  const glowPulse = interpolate(Math.sin(frame / 9), [-1, 1], [0.22, 0.38]);

  return (
    <div
      style={{
        width,
        height,
        borderRadius: height / 2,
        background: 'rgba(22, 25, 27, 0.86)',
        border: '1.5px solid transparent',
        backgroundImage: `linear-gradient(rgba(22,25,27,0.86), rgba(22,25,27,0.86)), ${BRAND_GRADIENT}`,
        backgroundOrigin: 'border-box',
        backgroundClip: 'padding-box, border-box',
        boxShadow: `0 6px 28px rgba(46, 199, 112, ${glowPulse}), 0 18px 50px rgba(0,0,0,0.45)`,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 4,
        transform: `scale(${interpolate(enter, [0, 1], [0.6, 1])}) translateY(${interpolate(enter, [0, 1], [24, 0])}px)`,
        opacity: enter,
      }}
    >
      {bars.map((h, i) => (
        <div
          key={i}
          style={{
            width: 5,
            height: Math.round(h * (height - 32)),
            borderRadius: 3,
            background:
              i % 3 === 0 ? COLORS.accent3 : i % 3 === 1 ? COLORS.accent : COLORS.accent2,
            opacity: 0.95,
          }}
        />
      ))}
    </div>
  );
};
