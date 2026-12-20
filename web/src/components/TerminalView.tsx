import { useEffect, useRef, useState } from 'react';
import { Terminal } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import '@xterm/xterm/css/xterm.css';
import type { MacklSession } from '../net/session.ts';
import { TermKeys } from './TermKeys.tsx';
import { diffEdit } from '../input/dictation.ts';

interface TerminalViewProps {
  session: MacklSession;
}

const FONT_KEY = 'mackl.termFont';
const FONT_MIN = 9;
const FONT_MAX = 24;
const FONT_DEFAULT = 13;
/** The viewport loses more than this only when the iPhone keyboard is up. */
const KEYBOARD_MIN_PX = 120;

function readFontSize(): number {
  try {
    const value = Number(window.localStorage.getItem(FONT_KEY));
    return value >= FONT_MIN && value <= FONT_MAX ? value : FONT_DEFAULT;
  } catch {
    return FONT_DEFAULT;
  }
}

function saveFontSize(size: number): void {
  try {
    window.localStorage.setItem(FONT_KEY, String(size));
  } catch {
    // Storage can be unavailable; the size just won't persist.
  }
}

/** Follow the visual viewport so the terminal sits above the iOS keyboard instead of under it. */
function useVisualViewport(): { top: number; height: number } {
  const read = () => ({
    top: window.visualViewport?.offsetTop ?? 0,
    height: window.visualViewport?.height ?? window.innerHeight,
  });
  const [box, setBox] = useState(read);
  useEffect(() => {
    const vv = window.visualViewport;
    if (!vv) return;
    const update = () => setBox(read());
    vv.addEventListener('resize', update);
    vv.addEventListener('scroll', update);
    return () => {
      vv.removeEventListener('resize', update);
      vv.removeEventListener('scroll', update);
    };
  }, []);
  return box;
}

export function TerminalView({ session }: TerminalViewProps) {
  const hostRef = useRef<HTMLDivElement>(null);
  const termRef = useRef<Terminal | null>(null);
  const ctrlRef = useRef(false);
  const [ctrl, setCtrl] = useState(false);
  const [exited, setExited] = useState<number | null>(null);
  const box = useVisualViewport();
  const keyboardUp = window.innerHeight - box.height > KEYBOARD_MIN_PX;

  const armCtrl = (on: boolean) => {
    ctrlRef.current = on;
    setCtrl(on);
  };

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;
    const term = new Terminal({
      fontSize: readFontSize(),
      fontFamily: "'SF Mono', ui-monospace, Menlo, monospace",
      cursorBlink: true,
      scrollback: 5000,
      theme: { background: '#08090a', foreground: '#e6e6e6' },
    });
    const fit = new FitAddon();
    term.loadAddon(fit);
    term.open(host);
    termRef.current = term;
    // iOS would otherwise capitalise and autocorrect shell commands.
    term.textarea?.setAttribute('autocapitalize', 'off');
    term.textarea?.setAttribute('autocorrect', 'off');
    term.textarea?.setAttribute('spellcheck', 'false');
    const textarea = term.textarea;
    let keyDown = false;
    let sent = '';
    const reset = () => { sent = ''; if (textarea) textarea.value = ''; };
    const onKeyDown = (event: KeyboardEvent) => {
      keyDown = true;
      if (event.key === 'Enter' || event.key === 'Backspace' || event.key === 'Escape' || event.key === 'Tab' || event.key.startsWith('Arrow') || event.ctrlKey || event.metaKey || event.altKey) reset();
    };
    const onKeyUp = () => { keyDown = false; };
    const onInput = (event: Event) => {
      if (!textarea || keyDown) {
        queueMicrotask(() => { sent = textarea?.value ?? ''; keyDown = false; });
        return;
      }
      const input = event as InputEvent;
      if (input.isComposing) return;
      const edit = diffEdit(sent, textarea.value);
      if (edit.backspaces) session.sendTerm({ t: 'in', s: '\x7f'.repeat(edit.backspaces) });
      if (edit.text) session.sendTerm({ t: 'in', s: edit.text });
      sent = textarea.value;
      event.preventDefault();
      event.stopImmediatePropagation();
    };
    if (textarea) {
      host.addEventListener('keydown', onKeyDown, true);
      host.addEventListener('keyup', onKeyUp, true);
      host.addEventListener('input', onInput, true);
    }

    const open = () => {
      fit.fit();
      setExited(null);
      session.sendTerm({ t: 'open', cols: term.cols, rows: term.rows });
    };
    const offs = [
      session.on('termReady', open),
      session.on('termData', (bytes) => term.write(bytes)),
      session.on('termCtl', (msg) => {
        if (msg.t === 'exit') setExited(msg.code);
      }),
    ];
    const data = term.onData((input) => {
      session.sendTerm({ t: 'in', s: applyCtrl(input, ctrlRef, armCtrl) });
    });
    const resize = term.onResize(({ cols, rows }) => session.sendTerm({ t: 'size', cols, rows }));
    const observer = new ResizeObserver(() => fit.fit());
    observer.observe(host);
    const stopPinch = bindPinchFont(host, term, () => fit.fit());
    if (session.isTermReady()) open();

    return () => {
      offs.forEach((off) => off());
      data.dispose();
      resize.dispose();
      observer.disconnect();
      stopPinch();
      term.dispose();
      if (textarea) {
        host.removeEventListener('keydown', onKeyDown, true);
        host.removeEventListener('keyup', onKeyUp, true);
        host.removeEventListener('input', onInput, true);
      }
      termRef.current = null;
    };
  }, [session]);

  const sendKey = (seq: string) => {
    session.sendTerm({ t: 'in', s: seq });
    armCtrl(false);
  };

  return (
    <div
      className="term-view"
      style={{ top: box.top, height: box.height, paddingBottom: keyboardUp ? undefined : 'var(--sab)' }}
    >
      <div ref={hostRef} className="term-host" onClick={() => termRef.current?.focus()} />
      {exited !== null && (
        <button
          type="button"
          className="term-ended"
          onClick={() => {
            setExited(null);
            const term = termRef.current;
            if (term) session.sendTerm({ t: 'open', cols: term.cols, rows: term.rows });
          }}
        >
          Session ended ({exited}). Tap to restart
        </button>
      )}
      <TermKeys
        ctrl={ctrl}
        appCursor={() => termRef.current?.modes.applicationCursorKeysMode ?? false}
        onCtrl={() => armCtrl(!ctrlRef.current)}
        onKey={sendKey}
      />
    </div>
  );
}

/** With the on-screen Ctrl armed, turn the next typed character into its control code (Ctrl+C -> \x03). */
function applyCtrl(
  input: string,
  ctrlRef: { current: boolean },
  armCtrl: (on: boolean) => void,
): string {
  if (!ctrlRef.current || input.length !== 1) return input;
  armCtrl(false);
  const code = input.toUpperCase().charCodeAt(0);
  if (input === ' ') return '\x00';
  return code >= 64 && code <= 95 ? String.fromCharCode(code & 0x1f) : input;
}

/** Two-finger pinch changes the font size; fit then recomputes cols and rows. */
function bindPinchFont(host: HTMLElement, term: Terminal, refit: () => void): () => void {
  let start: { dist: number; size: number } | null = null;
  const distance = (t: TouchList) =>
    Math.hypot(t[0].clientX - t[1].clientX, t[0].clientY - t[1].clientY);
  const onStart = (e: TouchEvent) => {
    if (e.touches.length === 2)
      start = {
        dist: distance(e.touches),
        size: term.options.fontSize ?? FONT_DEFAULT,
      };
  };
  const onMove = (e: TouchEvent) => {
    if (!start || e.touches.length !== 2) return;
    e.preventDefault();
    const size = Math.round(
      Math.min(FONT_MAX, Math.max(FONT_MIN, start.size * (distance(e.touches) / start.dist))),
    );
    if (size !== term.options.fontSize) {
      term.options.fontSize = size;
      refit();
    }
  };
  const onEnd = (e: TouchEvent) => {
    if (e.touches.length < 2 && start) {
      start = null;
      saveFontSize(term.options.fontSize ?? FONT_DEFAULT);
    }
  };
  host.addEventListener('touchstart', onStart, { passive: true });
  host.addEventListener('touchmove', onMove, { passive: false });
  host.addEventListener('touchend', onEnd);
  host.addEventListener('touchcancel', onEnd);
  return () => {
    host.removeEventListener('touchstart', onStart);
    host.removeEventListener('touchmove', onMove);
    host.removeEventListener('touchend', onEnd);
    host.removeEventListener('touchcancel', onEnd);
  };
}
