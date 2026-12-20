/** Touch times are event timestamps: the time of handling makes slow taps look fast on a busy phone. */
export interface TouchPoint {
  t: number;
  x: number;
  y: number;
}

/** Longest gap between two taps of a double tap, and the longest its second touch may last. */
export const DOUBLE_TAP_MS = 250;
/** A fingertip can lose contact for a moment; nobody lifts and taps again this fast. */
const BOUNCE_MS = 40;
/** The second tap lands near the first. */
const NEAR_PX = 40;

/** What a new touch is, given where and when the last finger was lifted. */
export function secondTouch(up: TouchPoint | null, down: TouchPoint): 'none' | 'bounce' | 'second' {
  if (!up || Math.hypot(down.x - up.x, down.y - up.y) > NEAR_PX) return 'none';
  const gap = down.t - up.t;
  if (gap < BOUNCE_MS) return 'bounce';
  return gap <= DOUBLE_TAP_MS ? 'second' : 'none';
}
