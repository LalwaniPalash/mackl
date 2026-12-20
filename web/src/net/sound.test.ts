import { expect, test } from 'vitest';

test('supported rejects an explicitly unsupported Opus decoder', async () => {
  (globalThis as unknown as { window: Window }).window = {
    __macklSound: { packets: 0, decoded: 0, errors: 0, gaps: 0 },
  } as Window;
  class FakeDecoder {
    static isConfigSupported = async () => ({ supported: false });
  }
  (globalThis as unknown as { AudioDecoder: typeof FakeDecoder }).AudioDecoder = FakeDecoder;
  (globalThis as unknown as { EncodedAudioChunk: typeof FakeDecoder }).EncodedAudioChunk = FakeDecoder;
  const { supported } = await import('./sound.ts');
  expect(await supported()).toBe(false);
});
