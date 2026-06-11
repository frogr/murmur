import React from 'react';
import {COLORS, FONTS} from '../theme';

/**
 * A clean macOS window: traffic lights, title bar, soft depth shadow.
 * Content goes inside; pair with ZoomPan for the Screen-Studio pan feel.
 */
export const MacWindowFrame: React.FC<{
  title?: string;
  width?: number | string;
  height?: number | string;
  children?: React.ReactNode;
  style?: React.CSSProperties;
}> = ({title, width = 980, height = 620, children, style}) => {
  return (
    <div
      style={{
        width,
        height,
        borderRadius: 14,
        background: COLORS.surface,
        border: '1px solid rgba(255,255,255,0.09)',
        boxShadow: '0 30px 80px rgba(0,0,0,0.55), 0 4px 16px rgba(0,0,0,0.35)',
        overflow: 'hidden',
        display: 'flex',
        flexDirection: 'column',
        ...style,
      }}
    >
      <div
        style={{
          height: 46,
          flexShrink: 0,
          display: 'flex',
          alignItems: 'center',
          padding: '0 18px',
          gap: 8,
          background: COLORS.surfaceRaised,
          borderBottom: '1px solid rgba(255,255,255,0.06)',
        }}
      >
        {[COLORS.trafficRed, COLORS.trafficYellow, COLORS.trafficGreen].map((c) => (
          <div key={c} style={{width: 13, height: 13, borderRadius: 7, background: c}} />
        ))}
        {title ? (
          <div
            style={{
              flex: 1,
              textAlign: 'center',
              fontFamily: FONTS.sans,
              fontSize: 15,
              fontWeight: 600,
              color: COLORS.dim,
              // Re-center the title against the traffic lights' width.
              marginRight: 55,
            }}
          >
            {title}
          </div>
        ) : null}
      </div>
      <div style={{flex: 1, position: 'relative'}}>{children}</div>
    </div>
  );
};
