import React from 'react';
import {AbsoluteFill, interpolate, useCurrentFrame, Easing} from 'remotion';

/**
 * The Ken Burns / Screen-Studio move: animate scale + translate over the
 * children between `from` and `to` across the enclosing Sequence's length
 * (or `durationInFrames` if given). Works over recreated UI today and real
 * screen recordings later — wrap an <OffthreadVideo> in it unchanged.
 */
export type CameraPose = {scale?: number; x?: number; y?: number};

export const ZoomPan: React.FC<{
  from?: CameraPose;
  to?: CameraPose;
  durationInFrames?: number;
  children?: React.ReactNode;
}> = ({from = {}, to = {}, durationInFrames = 60, children}) => {
  const frame = useCurrentFrame();
  const t = interpolate(frame, [0, durationInFrames], [0, 1], {
    extrapolateLeft: 'clamp',
    extrapolateRight: 'clamp',
    easing: Easing.bezier(0.33, 0, 0.15, 1),
  });

  const scale = interpolate(t, [0, 1], [from.scale ?? 1, to.scale ?? 1]);
  const x = interpolate(t, [0, 1], [from.x ?? 0, to.x ?? 0]);
  const y = interpolate(t, [0, 1], [from.y ?? 0, to.y ?? 0]);

  return (
    <AbsoluteFill
      style={{
        transform: `scale(${scale}) translate(${x}px, ${y}px)`,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
      }}
    >
      {children}
    </AbsoluteFill>
  );
};
