import type {
  ClientSignallingMessage,
  ErrorCode,
  InputMessage,
  ScreenInfo,
  ServerSignallingMessage,
  StatusMessage,
  TermClientMessage,
  TermServerMessage,
  WindowInfo,
} from '../protocol.ts';
import * as sound from './sound.ts';
import { clearMacAlerts, vapidPair } from './alerts.ts';

export type SessionState = 'connecting' | 'live' | 'offline' | 'error' | 'disconnected';

export interface SessionError {
  code: ErrorCode | 'connection';
  message?: string;
  missing?: string[];
}

export interface SessionSnapshot {
  state: SessionState;
  macName: string | null;
  screen: ScreenInfo;
  stream: MediaStream | null;
  status: StatusMessage | null;
  clip: string | null;
  rtt: number | null;
  lastSeen: number | null;
  retryInSeconds: number | null;
  error: SessionError | null;
  windows: WindowInfo[];
  macId: string | null;
  protocol: number | null;
  alerts: 'rejected' | null;
  headless: boolean;
}

export interface SessionEventMap {
  state: SessionState;
  stream: MediaStream | null;
  status: StatusMessage;
  rtt: number;
  change: SessionSnapshot;
  /** The `term` channel of a (re)connected session opened: the terminal must send `open` again. */
  termReady: true;
  termData: Uint8Array;
  termCtl: TermServerMessage;
  vapid: string;
  windows: WindowInfo[];
}

type EventKey = keyof SessionEventMap;
type Listener<K extends EventKey> = (payload: SessionEventMap[K]) => void;

const LAST_SEEN_KEY = 'mackl.lastSeen';
const MAC_NAME_KEY = 'mackl.macName';
const PING_INTERVAL_MS = 5000;
const BACKOFF_SECONDS = [1, 2, 5, 5, 5] as const;
const DEFAULT_SCREEN: ScreenInfo = { w: 1440, h: 900, scale: 2 };

function readNumberStorage(key: string): number | null {
  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) return null;
    const parsed = Number(raw);
    return Number.isFinite(parsed) && parsed > 0 ? parsed : null;
  } catch {
    return null;
  }
}

function readStringStorage(key: string): string | null {
  try {
    const raw = window.localStorage.getItem(key);
    return raw && raw.length > 0 ? raw : null;
  } catch {
    return null;
  }
}

function writeStorage(key: string, value: string): void {
  try {
    window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage errors.
  }
}

export function getInitialSnapshot(token: string | null): SessionSnapshot {
  return {
    state: token ? 'connecting' : 'error',
    macName: readStringStorage(MAC_NAME_KEY),
    screen: DEFAULT_SCREEN,
    stream: null,
    status: null,
    clip: null,
    rtt: null,
    lastSeen: readNumberStorage(LAST_SEEN_KEY),
    retryInSeconds: null,
    error: token ? null : { code: 'auth', message: 'Missing pairing token' },
    windows: [],
    macId: null,
    protocol: null,
    alerts: null,
    headless: false,
  };
}

export class MacklSession {
  private readonly baseUrl: string | null;
  private readonly token: string | null;
  private state: SessionState = 'connecting';
  private macName: string | null = readStringStorage(MAC_NAME_KEY);
  private screen: ScreenInfo = DEFAULT_SCREEN;
  private stream: MediaStream | null = null;
  private status: StatusMessage | null = null;
  private clip: string | null = null;
  private rtt: number | null = null;
  private lastSeen: number | null = readNumberStorage(LAST_SEEN_KEY);
  private retryInSeconds: number | null = null;
  private error: SessionError | null = null;
  private windows: WindowInfo[] = [];
  private macId: string | null = null;
  private protocol: number | null = null;
  private alerts: 'rejected' | null = null;
  private headless = false;

  private ws: WebSocket | null = null;
  private pc: RTCPeerConnection | null = null;
  private dc: RTCDataChannel | null = null;
  private termDc: RTCDataChannel | null = null;
  private audioDc: RTCDataChannel | null = null;
  private soundOn = false;
  private pendingRemoteIce: RTCIceCandidateInit[] = [];
  private connId = 0;
  private backoffIndex = 0;

  private pingTimer: number | null = null;
  private retryTimer: number | null = null;
  private countdownTimer: number | null = null;

  private listeners: { [K in EventKey]: Set<Listener<K>> } = {
    state: new Set(),
    stream: new Set(),
    status: new Set(),
    rtt: new Set(),
    change: new Set(),
    termReady: new Set(),
    termData: new Set(),
    termCtl: new Set(),
    vapid: new Set(),
    windows: new Set(),
  };

  constructor(baseUrl: string | null, token: string | null) {
    this.baseUrl = baseUrl;
    this.token = token;
  }

  on<K extends EventKey>(event: K, listener: Listener<K>): () => void {
    this.listeners[event].add(listener);
    return () => {
      this.listeners[event].delete(listener);
    };
  }

  getSnapshot(): SessionSnapshot {
    return {
      state: this.state,
      macName: this.macName,
      screen: this.screen,
      stream: this.stream,
      status: this.status,
      clip: this.clip,
      rtt: this.rtt,
      lastSeen: this.lastSeen,
      retryInSeconds: this.retryInSeconds,
      error: this.error,
      windows: this.windows,
      macId: this.macId,
      protocol: this.protocol,
      alerts: this.alerts,
      headless: this.headless,
    };
  }

  connect(): void {
    this.clearTimers();
    this.closeTransport();
    this.connId += 1;
    const currentConnId = this.connId;

    const token = this.token;
    if (!this.baseUrl || !token) {
      this.stream = null;
      this.status = null;
      this.rtt = null;
      this.retryInSeconds = null;
      this.error = { code: 'auth', message: 'Missing pairing token' };
      this.state = 'error';
      this.emit('stream', null);
      this.emit('state', 'error');
      this.emit('change', this.getSnapshot());
      return;
    }

    this.stream = null;
    this.status = null;
    this.rtt = null;
    this.retryInSeconds = null;
    this.error = null;
    this.state = 'connecting';
    this.emit('stream', null);
    this.emit('state', 'connecting');
    this.emit('change', this.getSnapshot());

    const proto = this.baseUrl.startsWith('https:') ? 'wss:' : 'ws:';
    const ws = new WebSocket(`${proto}//${new URL(this.baseUrl).host}/ws`);
    this.ws = ws;

    ws.onopen = () => {
      if (currentConnId !== this.connId) return;
      this.sendWs({
        type: 'hello',
        token,
        client: {
          w: Math.round(window.innerWidth),
          h: Math.round(window.innerHeight),
          dpr: window.devicePixelRatio || 1,
          ua: navigator.userAgent,
        },
      });
    };

    ws.onmessage = (event) => {
      if (currentConnId !== this.connId) return;
      if (typeof event.data !== 'string') return;
      let msg: ServerSignallingMessage;
      try {
        msg = JSON.parse(event.data) as ServerSignallingMessage;
      } catch {
        return;
      }
      void this.handleSignallingMessage(currentConnId, msg);
    };

    ws.onerror = () => {
      // onclose handles offline transition if needed.
    };

    ws.onclose = () => {
      if (currentConnId !== this.connId) return;
      if (this.state === 'error' || this.state === 'disconnected' || this.state === 'offline') {
        return;
      }
      this.goOffline();
    };
  }

  retryNow(): void {
    this.backoffIndex = 0;
    this.connect();
  }

  disconnect(): void {
    this.clearTimers();
    this.connId += 1;
    this.closeTransport();
    this.backoffIndex = 0;
    this.stream = null;
    this.status = null;
    this.rtt = null;
    this.retryInSeconds = null;
    this.error = null;
    this.state = 'disconnected';
    this.emit('stream', null);
    this.emit('state', 'disconnected');
    this.emit('change', this.getSnapshot());
  }

  send(msg: InputMessage): void {
    if (!this.dc || this.dc.readyState !== 'open') return;
    try {
      this.dc.send(JSON.stringify(msg));
    } catch {
      // Ignore send errors on closing channel.
    }
  }

  isTermReady(): boolean {
    return this.termDc?.readyState === 'open';
  }

  sendAudio(on: boolean): void {
    this.soundOn = on;
    this.send({ t: 'audio', on });
  }

  sendTerm(msg: TermClientMessage): void {
    if (!this.termDc || this.termDc.readyState !== 'open') return;
    try {
      this.termDc.send(JSON.stringify(msg));
    } catch {
      // Ignore send errors on closing channel.
    }
  }

  destroy(): void {
    this.clearTimers();
    this.connId += 1;
    this.closeTransport();
    this.listeners.state.clear();
    this.listeners.stream.clear();
    this.listeners.status.clear();
    this.listeners.rtt.clear();
    this.listeners.change.clear();
    this.listeners.termReady.clear();
    this.listeners.termData.clear();
    this.listeners.termCtl.clear();
    this.listeners.vapid.clear();
  }

  private emit<K extends EventKey>(event: K, payload: SessionEventMap[K]): void {
    for (const listener of this.listeners[event]) {
      listener(payload);
    }
  }

  private sendWs(msg: ClientSignallingMessage): void {
    if (!this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    this.ws.send(JSON.stringify(msg));
  }

  private startPingLoop(currentConnId: number): void {
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
    }
    const sendPing = () => {
      if (currentConnId !== this.connId) return;
      this.sendWs({ type: 'ping', t: Date.now() });
    };
    sendPing();
    this.pingTimer = window.setInterval(sendPing, PING_INTERVAL_MS);
  }

  private async handleSignallingMessage(
    currentConnId: number,
    msg: ServerSignallingMessage,
  ): Promise<void> {
    switch (msg.type) {
      case 'welcome': {
        this.backoffIndex = 0;
        this.macName = msg.mac.name;
        this.macId = msg.mac.id;
        this.protocol = msg.protocol;
        this.alerts = msg.alerts ?? null;
        this.headless = msg.headless;
        void clearMacAlerts(msg.mac.id);
        this.screen = msg.screen;
        writeStorage(MAC_NAME_KEY, msg.mac.name);
        this.startPingLoop(currentConnId);
        this.emit('change', this.getSnapshot());
        break;
      }

      case 'offer': {
        await this.handleOffer(currentConnId, msg.sdp);
        break;
      }

      case 'ice': {
        if (!msg.candidate) return;
        const candidate: RTCIceCandidateInit = {
          candidate: msg.candidate,
          sdpMid: msg.sdpMid ?? undefined,
          sdpMLineIndex: msg.sdpMLineIndex ?? undefined,
        };
        if (this.pc && this.pc.remoteDescription) {
          this.pc.addIceCandidate(candidate).catch(() => {});
        } else {
          this.pendingRemoteIce.push(candidate);
        }
        break;
      }

      case 'pong': {
        if (typeof msg.t === 'number') {
          const nextRtt = Math.max(0, Math.round(Date.now() - msg.t));
          this.rtt = nextRtt;
          this.emit('rtt', nextRtt);
          this.emit('change', this.getSnapshot());
        }
        break;
      }

      case 'error': {
        this.clearTimers();
        this.connId += 1;
        this.closeTransport();
        this.stream = null;
        this.status = null;
        this.rtt = null;
        this.retryInSeconds = null;
        this.error = {
          code: msg.code,
          message: msg.message,
          missing: msg.missing,
        };
        this.state = 'error';
        this.emit('stream', null);
        this.emit('state', 'error');
        this.emit('change', this.getSnapshot());
        break;
      }
    }
  }

  private async handleOffer(currentConnId: number, sdp: string): Promise<void> {
    if (this.pc) {
      this.pc.close();
      this.pc = null;
    }
    if (this.dc) {
      this.dc.close();
      this.dc = null;
    }

    const pc = new RTCPeerConnection({ iceServers: [] });
    this.pc = pc;

    pc.onicecandidate = (event) => {
      if (currentConnId !== this.connId) return;
      if (event.candidate && event.candidate.candidate) {
        this.sendWs({
          type: 'ice',
          candidate: event.candidate.candidate,
          sdpMid: event.candidate.sdpMid,
          sdpMLineIndex: event.candidate.sdpMLineIndex,
        });
      }
    };

    pc.ontrack = (event) => {
      if (currentConnId !== this.connId) return;
      let nextStream = event.streams[0] ?? null;
      if (!nextStream) {
        nextStream = this.stream ?? new MediaStream();
        nextStream.addTrack(event.track);
      }
      this.stream = nextStream;
      this.emit('stream', nextStream);
      this.maybeGoLive();
      this.emit('change', this.getSnapshot());
    };

    pc.ondatachannel = (event) => {
      if (currentConnId !== this.connId) return;
      if (event.channel.label === 'term') {
        this.attachTermChannel(currentConnId, event.channel);
        return;
      }
      if (event.channel.label === 'audio') {
        this.audioDc = event.channel;
        sound.attach(event.channel);
        event.channel.onopen = () => {
          if (currentConnId === this.connId && this.soundOn) this.sendAudio(true);
        };
        return;
      }
      if (event.channel.label !== 'input') return;
      const dc = event.channel;
      this.dc = dc;

      dc.onopen = () => {
        if (currentConnId !== this.connId) return;
        this.maybeGoLive();
        void navigator.serviceWorker?.ready.then(async (registration) => {
          const sub = await registration.pushManager.getSubscription();
          if (sub) {
            const pair = await vapidPair();
            const encoded = pair.pub.replace(/-/g, '+').replace(/_/g, '/');
            const padded = encoded + '='.repeat((4 - encoded.length % 4) % 4);
            const expected = Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
            const actual = new Uint8Array(sub.options.applicationServerKey ?? new ArrayBuffer(0));
            const vapid = actual.length === expected.length && actual.every((value, index) => value === expected[index]) ? pair : undefined;
            this.send({ t: 'push', sub: { endpoint: sub.endpoint, keys: { p256dh: sub.toJSON().keys!.p256dh!, auth: sub.toJSON().keys!.auth! } }, ...(vapid ? { vapid } : {}) });
          }
        }).catch(() => {});
        if (this.soundOn) this.sendAudio(true);
      };

      dc.onmessage = (ev) => {
        if (currentConnId !== this.connId) return;
        if (typeof ev.data !== 'string') return;
        try {
          const payload = JSON.parse(ev.data) as Partial<StatusMessage> & { t?: string; s?: unknown; key?: unknown };
          if (payload.t === 'status') {
            const status = payload as StatusMessage;
            const now = Date.now();
            this.status = status;
            this.headless = status.headless;
            this.lastSeen = now;
            writeStorage(LAST_SEEN_KEY, String(now));
            this.emit('status', status);
            this.emit('change', this.getSnapshot());
          } else if (payload.t === 'clip' && typeof payload.s === 'string') {
            this.clip = payload.s;
            this.emit('change', this.getSnapshot());
          } else if (payload.t === 'windows' && Array.isArray((payload as { list?: unknown }).list)) {
            this.windows = (payload as { list: WindowInfo[] }).list;
            this.emit('windows', this.windows);
            this.emit('change', this.getSnapshot());
          } else if (payload.t === 'vapid' && typeof payload.key === 'string') {
            this.emit('vapid', payload.key);
          }
        } catch {
          // Ignore malformed data channel frames.
        }
      };
    };

    const handlePeerState = () => {
      if (currentConnId !== this.connId) return;
      if (
        pc.connectionState === 'connected' ||
        pc.iceConnectionState === 'connected' ||
        pc.iceConnectionState === 'completed'
      ) {
        this.maybeGoLive();
      } else if (pc.connectionState === 'failed' || pc.connectionState === 'closed') {
        if (this.state !== 'error' && this.state !== 'disconnected' && this.state !== 'offline') {
          this.goOffline();
        }
      }
    };

    pc.onconnectionstatechange = handlePeerState;
    pc.oniceconnectionstatechange = handlePeerState;

    try {
      await pc.setRemoteDescription({ type: 'offer', sdp });
      if (currentConnId !== this.connId) return;

      const queued = this.pendingRemoteIce;
      this.pendingRemoteIce = [];
      for (const candidate of queued) {
        await pc.addIceCandidate(candidate).catch(() => {});
        if (currentConnId !== this.connId) return;
      }

      const answer = await pc.createAnswer();
      if (currentConnId !== this.connId) return;

      await pc.setLocalDescription(answer);
      if (currentConnId !== this.connId) return;

      const finalSdp = pc.localDescription?.sdp ?? answer.sdp;
      if (finalSdp) {
        this.sendWs({ type: 'answer', sdp: finalSdp });
      }
    } catch {
      if (currentConnId !== this.connId) return;
      if (this.state !== 'error' && this.state !== 'disconnected') {
        this.goOffline();
      }
    }
  }

  private maybeGoLive(): void {
    if (this.state !== 'connecting') return;
    if (!this.stream) return;
    const pcReady =
      this.pc !== null &&
      (this.pc.connectionState === 'connected' ||
        this.pc.iceConnectionState === 'connected' ||
        this.pc.iceConnectionState === 'completed');
    const dcReady = this.dc !== null && this.dc.readyState === 'open';
    if (!pcReady && !dcReady) return;

    this.backoffIndex = 0;
    this.state = 'live';
    this.emit('state', 'live');
    this.emit('change', this.getSnapshot());
  }

  private goOffline(): void {
    this.clearTimers();
    this.connId += 1;
    this.closeTransport();

    const delaySec = BACKOFF_SECONDS[Math.min(this.backoffIndex, BACKOFF_SECONDS.length - 1)];
    this.backoffIndex += 1;

    this.stream = null;
    this.status = null;
    this.rtt = null;
    this.error = null;
    this.retryInSeconds = delaySec;
    this.state = 'offline';

    this.emit('stream', null);
    this.emit('state', 'offline');
    this.emit('change', this.getSnapshot());

    this.countdownTimer = window.setInterval(() => {
      if (this.retryInSeconds === null || this.retryInSeconds <= 1) return;
      this.retryInSeconds -= 1;
      this.emit('change', this.getSnapshot());
    }, 1000);

    this.retryTimer = window.setTimeout(() => {
      this.connect();
    }, delaySec * 1000);
  }

  private clearTimers(): void {
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
    if (this.retryTimer !== null) {
      window.clearTimeout(this.retryTimer);
      this.retryTimer = null;
    }
    if (this.countdownTimer !== null) {
      window.clearInterval(this.countdownTimer);
      this.countdownTimer = null;
    }
  }

  private attachTermChannel(currentConnId: number, dc: RTCDataChannel): void {
    this.termDc = dc;
    dc.binaryType = 'arraybuffer';
    dc.onopen = () => {
      if (currentConnId !== this.connId) return;
      this.emit('termReady', true);
    };
    dc.onmessage = (ev) => {
      if (currentConnId !== this.connId) return;
      if (ev.data instanceof ArrayBuffer) {
        this.emit('termData', new Uint8Array(ev.data));
        return;
      }
      if (typeof ev.data !== 'string') return;
      try {
        const payload = JSON.parse(ev.data) as Partial<TermServerMessage>;
        if (payload.t === 'opened' || payload.t === 'exit') {
          this.emit('termCtl', payload as TermServerMessage);
        }
      } catch {
        // Ignore malformed terminal control frames.
      }
    };
  }

  private closeTransport(): void {
    this.pendingRemoteIce = [];
    if (this.termDc) {
      this.termDc.onopen = null;
      this.termDc.onmessage = null;
      try {
        this.termDc.close();
      } catch {
        // Ignore close errors.
      }
      this.termDc = null;
    }
    if (this.audioDc) {
      this.audioDc.onopen = null;
      this.audioDc.onmessage = null;
      try {
        this.audioDc.close();
      } catch {
        // Ignore close errors.
      }
      this.audioDc = null;
    }
    if (this.dc) {
      this.dc.onopen = null;
      this.dc.onclose = null;
      this.dc.onmessage = null;
      try {
        this.dc.close();
      } catch {
        // Ignore close errors.
      }
      this.dc = null;
    }
    if (this.pc) {
      this.pc.onicecandidate = null;
      this.pc.ontrack = null;
      this.pc.ondatachannel = null;
      this.pc.onconnectionstatechange = null;
      this.pc.oniceconnectionstatechange = null;
      try {
        this.pc.close();
      } catch {
        // Ignore close errors.
      }
      this.pc = null;
    }
    if (this.ws) {
      this.ws.onopen = null;
      this.ws.onmessage = null;
      this.ws.onerror = null;
      this.ws.onclose = null;
      try {
        this.ws.close();
      } catch {
        // Ignore close errors.
      }
      this.ws = null;
    }
  }
}
