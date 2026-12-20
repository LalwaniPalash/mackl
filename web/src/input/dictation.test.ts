import { expect, test } from 'vitest';
import { diffEdit } from './dictation.ts';

test('diffs dictation replacements by code point', () => {
  expect(diffEdit('', 'tes')).toEqual({ backspaces: 0, text: 'tes' });
  expect(diffEdit('tes', 'testing')).toEqual({ backspaces: 0, text: 'ting' });
  expect(diffEdit('testing', 'testing,')).toEqual({ backspaces: 0, text: ',' });
  expect(diffEdit('tesr', 'test')).toEqual({ backspaces: 1, text: 't' });
  expect(diffEdit('hello', '')).toEqual({ backspaces: 5, text: '' });
  expect(diffEdit('a😀', 'a')).toEqual({ backspaces: 1, text: '' });
});
