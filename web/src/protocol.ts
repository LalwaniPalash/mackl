export type InputMode = 'trackpad' | 'touch';

export type QualityPreset = 'saver' | 'auto' | 'sharp' | 'smooth';

export type ModifierKey = 'ctrl' | 'alt' | 'meta';

export type WireModifierKey = 'meta' | 'ctrl' | 'alt' | 'shift';

type MouseButton = 0 | 1 | 2;

export interface ScreenInfo {
  w: number;
  h: number;
  scale: number;
}

export interface StatusMessage {
  t: 'status';
  battery: number;
  charging: boolean;
  keepAwake: boolean;
  cursor: { x: number; y: number };
  fps: number;
  preset: QualityPreset;
  headless: boolean;
  source: { window: number; app: string; title: string } | null;
}

export interface WindowInfo { id: number; app: string; title: string; w: number; h: number }

export type InputMessage =
  | { t: 'move'; x: number; y: number }
  | { t: 'moveBy'; dx: number; dy: number }
  | { t: 'down'; b: MouseButton }
  | { t: 'up'; b: MouseButton }
  | { t: 'click'; b: MouseButton; n: 1 | 2 }
  | { t: 'scroll'; dx: number; dy: number }
  | { t: 'key'; code: string; down: boolean; mods: WireModifierKey[] }
  | { t: 'text'; s: string }
  | { t: 'clip'; s: string }
  | { t: 'quality'; preset: QualityPreset }
  | { t: 'power'; a: 'lock' | 'displaySleep' }
  | { t: 'power'; a: 'keepAwake'; on: boolean; sticky?: boolean }
  | { t: 'audio'; on: boolean }
  | { t: 'windows' }
  | { t: 'source'; window: number | null }
  | PushSubscriptionMessage;

export type PushSubscriptionMessage = {
  t: 'push';
  sub: { endpoint: string; keys: { p256dh: string; auth: string } };
  vapid?: { pub: string; priv: string };
};

export type AppView = 'screen' | 'terminal';


/** Terminal channel `term` (see tasks/protocol.md, "Terminal"). */
export type TermClientMessage =
  | { t: 'open'; cols: number; rows: number }
  | { t: 'in'; s: string }
  | { t: 'size'; cols: number; rows: number };

export type TermServerMessage = { t: 'opened'; tmux: boolean } | { t: 'exit'; code: number };

export type ErrorCode = 'auth' | 'busy' | 'capture' | 'permission' | 'paused';

export type ClientSignallingMessage =
  | {
      type: 'hello';
      token: string;
      client: { w: number; h: number; dpr: number; ua: string };
    }
  | { type: 'answer'; sdp: string }
  | {
      type: 'ice';
      candidate: string;
      sdpMid?: string | null;
      sdpMLineIndex?: number | null;
    }
  | { type: 'ping'; t: number };

export type ServerSignallingMessage =
  | {
      type: 'welcome';
      mac: { name: string; id: string };
      screen: ScreenInfo;
      version: string;
      protocol: number;
      headless: boolean;
      alerts?: 'rejected';
    }
  | { type: 'offer'; sdp: string }
  | {
      type: 'ice';
      candidate: string;
      sdpMid?: string | null;
      sdpMLineIndex?: number | null;
    }
  | { type: 'pong'; t: number }
  | {
      type: 'error';
      code: ErrorCode;
      message?: string;
      missing?: string[];
    };
