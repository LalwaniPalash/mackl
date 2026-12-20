import { Key } from './Key.tsx';

interface TermKeysProps {
  ctrl: boolean;
  /** vim, less and tmux switch arrows to application mode (ESC O A instead of ESC [ A). */
  appCursor: () => boolean;
  onCtrl: () => void;
  onKey: (seq: string) => void;
}

const ARROWS = [
  { label: '←', name: 'Left', final: 'D' },
  { label: '↑', name: 'Up', final: 'A' },
  { label: '↓', name: 'Down', final: 'B' },
  { label: '→', name: 'Right', final: 'C' },
] as const;

const PLAIN = [
  { label: 'esc', seq: '\x1b' },
  { label: 'tab', seq: '\t' },
] as const;

const SYMBOLS = ['|', '~', '/', '-', '`'] as const;

/** Keys the iOS keyboard lacks or hides, in one row above it. Keys never take focus from xterm and buzz on tap (Key.tsx). */
export function TermKeys({ ctrl, appCursor, onCtrl, onKey }: TermKeysProps) {
  return (
    <div className="term-keys" role="toolbar" aria-label="Terminal keys">
      {PLAIN.map((k) => (
        <Key
          key={k.label}
          onClick={() => onKey(k.seq)}
        >
          {k.label}
        </Key>
      ))}
      <Key
        aria-pressed={ctrl}
        className={ctrl ? 'is-on' : undefined}
        onClick={onCtrl}
      >
        ctrl
      </Key>
      {ARROWS.map((k) => (
        <Key
          key={k.name}
          aria-label={`${k.name} arrow`}
          onClick={() => onKey(`\x1b${appCursor() ? 'O' : '['}${k.final}`)}
        >
          {k.label}
        </Key>
      ))}
      {SYMBOLS.map((s) => (
        <Key
          key={s}
          onClick={() => onKey(s)}
        >
          {s}
        </Key>
      ))}
    </div>
  );
}
