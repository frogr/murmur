/**
 * Murmur's visual identity, mirrored from
 * Apps/MurmurMac/Sources/MurmurMac/Theme.swift — keep the two in sync.
 */
export const COLORS = {
  /** Primary brand accent — vivid emerald. */
  accent: '#2EC770',
  /** Secondary gradient stop — deeper teal-green. */
  accent2: '#12AD8C',
  /** Tertiary highlight — fresh lime. */
  accent3: '#8CD94D',

  /** Near-black with a faint green cast; the video "stage". */
  ink: '#070B09',
  /** Dark surface (windows, cards) on the stage. */
  surface: '#16191B',
  surfaceRaised: '#1E2224',
  /** Primary text on dark. */
  white: '#F4F7F5',
  dim: 'rgba(244, 247, 245, 0.55)',
  faint: 'rgba(244, 247, 245, 0.28)',

  trafficRed: '#FF5F57',
  trafficYellow: '#FEBC2E',
  trafficGreen: '#28C840',
} as const;

/** Matches the app's top-leading → bottom-trailing brand gradient. */
export const BRAND_GRADIENT = `linear-gradient(135deg, ${COLORS.accent}, ${COLORS.accent2}, ${COLORS.accent3})`;

/**
 * SF via the system stack — the videos should feel native to macOS.
 * Headless Chrome on a Mac resolves these to the real SF Pro.
 */
export const FONTS = {
  sans: '-apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", sans-serif',
  rounded: 'ui-rounded, -apple-system, BlinkMacSystemFont, sans-serif',
  mono: 'ui-monospace, "SF Mono", Menlo, monospace',
  serif: '"New York", ui-serif, Georgia, serif',
} as const;

/** One place for frame rate so every composition + timing constant agrees. */
export const FPS = 30;

export const sec = (s: number): number => Math.round(s * FPS);
