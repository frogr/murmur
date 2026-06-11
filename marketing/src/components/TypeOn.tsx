import React from 'react';
import {interpolate, spring, useCurrentFrame, useVideoConfig} from 'remotion';
import {COLORS} from '../theme';

/**
 * Murmur's hero move — text appearing as if dictated. Two modes:
 *  - 'word': each word springs in with a rise + de-blur (the flashy ad look)
 *  - 'char': character-by-character typing (the literal "text at your cursor" look)
 * `startAt` is in frames relative to the enclosing Sequence. An optional
 * blinking caret trails the reveal.
 */
export const TypeOn: React.FC<{
  text: string;
  mode?: 'word' | 'char';
  startAt?: number;
  /** Frames between unit reveals. */
  step?: number;
  caret?: boolean;
  style?: React.CSSProperties;
}> = ({text, mode = 'word', startAt = 0, step = mode === 'word' ? 5 : 1.6, caret = false, style}) => {
  const frame = useCurrentFrame();
  const {fps} = useVideoConfig();

  const units = mode === 'word' ? text.split(' ') : [...text];
  const revealed = Math.max(0, Math.floor((frame - startAt) / step));
  const caretOn = Math.floor(frame / 8) % 2 === 0;
  const allDone = revealed >= units.length;

  return (
    <span style={{display: 'inline', ...style}}>
      {units.map((unit, i) => {
        if (mode === 'char') {
          return (
            <span key={i} style={{opacity: i < revealed ? 1 : 0}}>
              {unit}
            </span>
          );
        }
        const enter = spring({
          frame: frame - startAt - i * step,
          fps,
          config: {damping: 16, stiffness: 180, mass: 0.6},
        });
        return (
          <span
            key={i}
            style={{
              display: 'inline-block',
              opacity: enter,
              transform: `translateY(${interpolate(enter, [0, 1], [14, 0])}px)`,
              filter: `blur(${interpolate(enter, [0, 1], [8, 0])}px)`,
              whiteSpace: 'pre',
            }}
          >
            {unit}
            {i < units.length - 1 ? ' ' : ''}
          </span>
        );
      })}
      {caret ? (
        <span
          style={{
            display: 'inline-block',
            width: '0.09em',
            height: '1.05em',
            marginLeft: '0.06em',
            verticalAlign: 'text-bottom',
            backgroundColor: COLORS.accent,
            opacity: allDone ? (caretOn ? 1 : 0) : 1,
          }}
        />
      ) : null}
    </span>
  );
};
