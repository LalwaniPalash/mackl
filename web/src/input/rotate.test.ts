import { expect, test } from 'vitest';
import { toLocal, toLocalDelta } from './rotate.ts';

test('maps rotated viewport corners and identity points', () => {
  expect(toLocal({ x: 0, y: 0 }, true, 390)).toEqual({ x: 0, y: 390 });
  expect(toLocal({ x: 390, y: 844 }, true, 390)).toEqual({ x: 844, y: 0 });
  expect(toLocal({ x: 12, y: 34 }, false, 390)).toEqual({ x: 12, y: 34 });
});

test('maps rotated and identity deltas', () => {
  expect(toLocalDelta({ x: 12, y: 34 }, true)).toEqual({ x: 34, y: -12 });
  expect(toLocalDelta({ x: 12, y: 34 }, false)).toEqual({ x: 12, y: 34 });
});
