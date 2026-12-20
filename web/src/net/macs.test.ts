import { expect, test } from 'vitest';
import { addMac, parsePairingLink, patchMac } from './macs.ts';

const token = 'a'.repeat(64);

test('accepts only supported pairing origins and exact tokens', () => {
  expect(parsePairingLink(`https://mac-a.example/#t=${token}`)).toEqual({
    url: 'https://mac-a.example', token,
  });
  expect(parsePairingLink(`http://127.0.0.1:47825/#t=${token}`)).toEqual({
    url: 'http://127.0.0.1:47825', token,
  });
  expect(parsePairingLink(`http://mac-a.example/#t=${token}`)).toBeNull();
  expect(parsePairingLink(`https://mac-a.example/#t=${token.slice(2)}`)).toBeNull();
});

test('reads the link inside a QR code', () => {
  const link = `https://mac-a.example/#t=${token}`;
  expect(parsePairingLink(`https://app.example/#add=${encodeURIComponent(link)}`)).toEqual({
    url: 'https://mac-a.example', token,
  });
  expect(parsePairingLink('https://app.example/#add=garbage')).toBeNull();
  expect(parsePairingLink('https://example.com/menu')).toBeNull();
});

test('re-adding a Mac returns a new list with the new token', () => {
  const before = [{ name: 'A', url: 'https://mac-a.example', token }];
  const after = addMac(before, { url: 'https://mac-a.example', token: 'b'.repeat(64) });
  expect(after).not.toBe(before);
  expect(after).toEqual([{ name: 'A', url: 'https://mac-a.example', token: 'b'.repeat(64) }]);
  expect(before[0].token).toBe(token);
});

test('patchMac returns the same array when nothing changed, a new one otherwise', () => {
  const before = [{ name: 'A', url: 'https://mac-a.example', token, id: 'x', protocol: 2 }];
  expect(patchMac(before, 'https://mac-a.example', { id: 'x', protocol: 2 })).toBe(before);
  const after = patchMac(before, 'https://mac-a.example', { alerts: 'rejected' });
  expect(after).not.toBe(before);
  expect(after[0].alerts).toBe('rejected');
  expect(before[0]).not.toHaveProperty('alerts');
});

test('pairing links are idempotent', () => {
  const first = addMac([], { url: 'https://mac-a.example', token });
  expect(addMac(first, { url: 'https://mac-a.example', token })).toHaveLength(1);
  expect(parsePairingLink('not a link')).toBeNull();
});
