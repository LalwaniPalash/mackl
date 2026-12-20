type AudioDecoderLike = {
  new (init: { output: (data: AudioDataLike) => void; error: (error: DOMException) => void }): AudioDecoderLike;
  configure(config: { codec: string; sampleRate: number; numberOfChannels: number }): void;
  decode(chunk: EncodedAudioChunkLike): void;
  close(): void;
  flush(): Promise<void>;
}

interface AudioDataLike {
  numberOfFrames: number;
  numberOfChannels: number;
  sampleRate: number;
  allocationSize(options: { planeIndex: number; format: 'f32-planar' }): number;
  copyTo(destination: Float32Array, options: { planeIndex: number; format: 'f32-planar' }): void;
  close(): void;
}

type EncodedAudioChunkLike = {
  new (init: { type: 'key'; timestamp: number; data: Uint8Array }): EncodedAudioChunkLike;
}

declare global {
  interface Window {
    __macklSound: {
      packets: number;
      decoded: number;
      errors: number;
      decoder: 'webcodecs' | 'none';
      lastSeq?: number;
      gaps: number;
      analyser?: AnalyserNode;
    };
  }
}

const AUDIO_CONFIG = { codec: 'opus', sampleRate: 48_000, numberOfChannels: 2 } as const;
const metrics = (window.__macklSound ??= {
  packets: 0,
  decoded: 0,
  errors: 0,
  gaps: 0,
  decoder: 'none',
});
metrics.decoder ??= 'none';
let context: AudioContext | null = null;
type DecoderBackend = {
  decode(seq: number, bytes: Uint8Array): void;
  close(): void;
};
let backend: DecoderBackend | null = null;
let attachGeneration = 0;
let nextTime = 0;
let playing = false;
let accepting = false;
let channel: RTCDataChannel | null = null;
let receive: ((event: MessageEvent) => void) | null = null;

function constructors(): { decoder: AudioDecoderLike; chunk: EncodedAudioChunkLike } | null {
  const value = globalThis as unknown as {
    AudioDecoder?: AudioDecoderLike;
    EncodedAudioChunk?: EncodedAudioChunkLike;
  };
  return value.AudioDecoder && value.EncodedAudioChunk
    ? { decoder: value.AudioDecoder, chunk: value.EncodedAudioChunk }
    : null;
}

export async function supported(): Promise<boolean> {
  return webCodecsSupported();
}

export function start(): void {
  playing = true;
  accepting = true;
  if (channel && receive) channel.onmessage = receive;
  if (!context) {
    const audioSession = (navigator as Navigator & { audioSession?: { type: string } }).audioSession;
    if (audioSession) audioSession.type = 'playback';
    context = new AudioContext();
    const analyser = context.createAnalyser();
    analyser.fftSize = 2048;
    analyser.connect(context.destination);
    metrics.analyser = analyser;
  }
  void context.resume();
  if (channel) attach(channel);
}

export function stop(): void {
  playing = false;
  accepting = false;
  if (channel) channel.onmessage = null;
  nextTime = 0;
  // Drop it: closing an already closed AudioDecoder throws, which broke the next start().
  backend?.close();
  backend = null;
}

export function attach(dc: RTCDataChannel): void {
  const generation = ++attachGeneration;
  backend?.close();
  backend = null;
  metrics.decoder = 'none';
  dc.binaryType = 'arraybuffer';
  const activeChannel = dc;
  receive = (event) => {
    if (!accepting || !backend) return;
    if (!(event.data instanceof ArrayBuffer) || event.data.byteLength < 5) return;
    metrics.packets += 1;
    const bytes = new Uint8Array(event.data);
    const seq = new DataView(event.data).getUint32(0);
    if (metrics.lastSeq !== undefined && seq !== (metrics.lastSeq + 1) >>> 0) metrics.gaps += 1;
    metrics.lastSeq = seq;
    backend.decode(seq, bytes.slice(4));
  };
  channel = activeChannel;
  void setupBackend(generation, activeChannel);
}

async function setupBackend(generation: number, activeChannel: RTCDataChannel): Promise<void> {
  if (await webCodecsSupported()) {
    const value = constructors();
    if (!value || generation !== attachGeneration) return;
    backend = webCodecsBackend(value);
    metrics.decoder = 'webcodecs';
    activeChannel.onmessage = receive;
    return;
  }
}

async function webCodecsSupported(): Promise<boolean> {
  const value = constructors();
  if (!value || !('isConfigSupported' in value.decoder)) return false;
  try {
    const result = await (
      value.decoder as unknown as {
        isConfigSupported(config: typeof AUDIO_CONFIG): Promise<unknown>;
      }
    ).isConfigSupported(AUDIO_CONFIG) as { supported?: boolean };
    return result.supported === true;
  } catch {
    return false;
  }
}

function webCodecsBackend(value: { decoder: AudioDecoderLike; chunk: EncodedAudioChunkLike }): DecoderBackend {
  let decoder: AudioDecoderLike;
  const configure = () => {
    decoder = new value.decoder({
      output: play,
      error: () => {
        metrics.errors += 1;
        decoder = configureDecoder();
      },
    });
    decoder.configure(AUDIO_CONFIG);
    return decoder;
  };
  const configureDecoder = configure;
  decoder = configure();
  return {
    decode: (seq, bytes) => decoder.decode(new value.chunk({ type: 'key', timestamp: seq * 20_000, data: bytes })),
    close: () => { void decoder.flush().catch(() => {}); decoder.close(); },
  };
}

function play(data: AudioDataLike): void {
  const channels = [];
  for (let channel = 0; channel < data.numberOfChannels; channel++) {
    const samples = new Float32Array(
      data.allocationSize({ planeIndex: channel, format: 'f32-planar' }) / Float32Array.BYTES_PER_ELEMENT);
    data.copyTo(samples, { planeIndex: channel, format: 'f32-planar' });
    channels.push(samples);
  }
  // Read sizes before close(): a closed AudioData reports 0 frames and 0 Hz.
  const frames = data.numberOfFrames;
  const rate = data.sampleRate;
  data.close();
  playChannels(channels, frames, rate);
}

function playChannels(channelData: Float32Array[], samplesDecoded: number, sampleRate: number): void {
  if (!context || !playing) {
    return;
  }
  const buffer = context.createBuffer(channelData.length, samplesDecoded, sampleRate);
  for (let channel = 0; channel < channelData.length; channel++) {
    const samples = channelData[channel];
    if (samples) buffer.copyToChannel(new Float32Array(samples), channel);
  }
  const source = context.createBufferSource();
  source.buffer = buffer;
  source.connect(metrics.analyser ?? context.destination);
  const now = context.currentTime;
  if (nextTime < now - 0.3) nextTime = 0;
  nextTime = Math.max(nextTime, now + 0.08);
  source.start(nextTime);
  nextTime += buffer.duration;
  metrics.decoded += 1;
}
