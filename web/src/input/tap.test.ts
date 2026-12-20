import { expect, it } from 'vitest';
import { secondTouch } from './tap.ts';

const up = { t: 1000, x: 100, y: 100 };
it.each([
  [12, 0, 'bounce'],
  [40, 0, 'second'],
  [250, 30, 'second'],
  [251, 0, 'none'],
  [90, 41, 'none'],
  [12, 150, 'none'],
])('a touch %i ms later, %i px away: %s', (ms, px, kind) => {
  expect(secondTouch(up, { t: up.t + ms, x: up.x + px, y: up.y })).toBe(kind);
});
it('the first touch has nothing before it', () => expect(secondTouch(null, up)).toBe('none'));
