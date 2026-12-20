import { useEffect } from 'react';
import type { WindowInfo } from '../protocol.ts';

interface WindowPickerProps {
  open: boolean;
  windows: WindowInfo[];
  selected: number | null;
  onRequest: () => void;
  onSelect: (id: number | null) => void;
  onClose: () => void;
}

export function WindowPicker({ open, windows, selected, onRequest, onSelect, onClose }: WindowPickerProps) {
  useEffect(() => { if (open) onRequest(); }, [open, onRequest]);
  if (!open) return null;
  return <div className="window-picker" role="dialog" aria-label="Choose window">
    <div className="window-picker-card">
      <div className="window-picker-title">Show</div>
      <button type="button" className="window-picker-option" onClick={() => { onSelect(null); onClose(); }}>
        <span>Whole screen</span>{selected === null && <span aria-label="chosen">✓</span>}
      </button>
      {windows.map((window) => <button type="button" className="window-picker-option" key={window.id}
        onClick={() => { onSelect(window.id); onClose(); }}>
        <span>{window.app} — {window.title}</span>{selected === window.id && <span aria-label="chosen">✓</span>}
      </button>)}
      <button type="button" className="window-picker-close" onClick={onClose}>Cancel</button>
    </div>
  </div>;
}
