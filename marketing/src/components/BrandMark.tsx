import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {BRAND_GRADIENT, COLORS, FONTS} from '../theme';

/**
 * The Murmur lockup: gradient waveform chip + wordmark, springing in at
 * `appearAt`. Mirrors the brandMark in MainWindow.swift. Set
 * `showWordmark={false}` for unbranded teasers — icon only.
 */
export const BrandMark: React.FC<{
  appearAt?: number;
  size?: number;
  tagline?: string;
  showWordmark?: boolean;
}> = ({appearAt = 0, size = 96, tagline, showWordmark = true}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();
  const enter = spring({
    frame: frame - appearAt,
    fps,
    config: {damping: 13, stiffness: 140, mass: 0.9},
  });
  const taglineIn = spring({
    frame: frame - appearAt - 12,
    fps,
    config: {damping: 16, stiffness: 130},
  });

  const chipBars = [0.4, 0.75, 1, 0.6, 0.85, 0.45];

  return (
    <div style={{display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 20}}>
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: size * 0.28,
          opacity: enter,
          transform: `scale(${interpolate(enter, [0, 1], [0.85, 1])})`,
        }}
      >
        <div
          style={{
            width: size,
            height: size,
            borderRadius: size * 0.24,
            background: BRAND_GRADIENT,
            boxShadow: `0 ${size * 0.08}px ${size * 0.4}px rgba(46, 199, 112, 0.45)`,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            gap: size * 0.045,
          }}
        >
          {chipBars.map((h, i) => (
            <div
              key={i}
              style={{
                width: size * 0.06,
                height: size * 0.5 * h,
                borderRadius: size * 0.03,
                background: 'white',
              }}
            />
          ))}
        </div>
        {showWordmark ? (
          <div
            style={{
              fontFamily: FONTS.rounded,
              fontSize: size * 0.78,
              fontWeight: 800,
              color: COLORS.white,
              letterSpacing: '-0.02em',
            }}
          >
            Murmur
          </div>
        ) : null}
      </div>
      {tagline ? (
        <div
          style={{
            fontFamily: FONTS.sans,
            fontSize: size * 0.24,
            fontWeight: 500,
            color: COLORS.dim,
            opacity: taglineIn,
            transform: `translateY(${interpolate(taglineIn, [0, 1], [10, 0])}px)`,
          }}
        >
          {tagline}
        </div>
      ) : null}
    </div>
  );
};
