import { Command, LayoutGrid, Monitor, Search } from 'lucide-react';
import type { InputMessage, WireModifierKey } from '../protocol.ts';
import { Key } from './Key.tsx';

interface QuickActionsProps {
  send: (msg: InputMessage) => void;
}

const ACTIONS = [
  { label: 'Spotlight', code: 'Space', mods: ['meta'], Icon: Search },
  { label: 'Mission Control', code: 'ArrowUp', mods: ['ctrl'], Icon: LayoutGrid },
  { label: 'Last app', code: 'Tab', mods: ['meta'], Icon: Command },
  { label: 'Show desktop', code: 'F11', mods: [], Icon: Monitor },
] satisfies ReadonlyArray<{ label: string; code: string; mods: WireModifierKey[]; Icon: typeof Search }>;

export function QuickActions({ send }: QuickActionsProps) {
  const sendKey = (code: string, mods: WireModifierKey[]) => {
    send({ t: 'key', code, down: true, mods });
    send({ t: 'key', code, down: false, mods });
  };

  return (
    <div className="ios-group" role="toolbar" aria-label="Quick actions">
      {ACTIONS.map(({ label, code, mods, Icon }) => (
        <Key key={label} className="sheet-row quick-action" aria-label={label} onClick={() => sendKey(code, mods)}>
          <span className="row-icon"><Icon size={18} aria-hidden="true" /></span>
          <span>{label}</span>
        </Key>
      ))}
    </div>
  );
}
