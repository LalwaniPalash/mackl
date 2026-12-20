import { useEffect, useRef, useState, type RefObject } from 'react';
import { Key } from './Key.tsx';
import { ArrowDown, ArrowLeft, ArrowRight, ArrowUp, Keyboard, KeyboardOff } from 'lucide-react';
import { AnimatePresence, motion } from 'motion/react';
import type { InputMessage, ModifierKey, WireModifierKey } from '../protocol.ts';
import { diffEdit } from '../input/dictation.ts';

interface KeyboardBarProps {
  open: boolean;
  inputRef: RefObject<HTMLInputElement | null>;
  send: (msg: InputMessage) => void;
}

const MODIFIERS: ReadonlyArray<{ key: ModifierKey; label: string }> = [
  { key: 'ctrl', label: 'ctrl' },
  { key: 'alt', label: 'opt' },
  { key: 'meta', label: 'cmd' },
];

const ARROWS = [
  { code: 'ArrowLeft', label: 'Left arrow', Icon: ArrowLeft },
  { code: 'ArrowUp', label: 'Up arrow', Icon: ArrowUp },
  { code: 'ArrowDown', label: 'Down arrow', Icon: ArrowDown },
  { code: 'ArrowRight', label: 'Right arrow', Icon: ArrowRight },
] as const;

const SENTINEL = ' ';

const CHAR_TO_CODE: Record<string, { code: string; shift?: boolean }> = {
  ' ': { code: 'Space' },
  '-': { code: 'Minus' },
  _: { code: 'Minus', shift: true },
  '=': { code: 'Equal' },
  '+': { code: 'Equal', shift: true },
  '[': { code: 'BracketLeft' },
  '{': { code: 'BracketLeft', shift: true },
  ']': { code: 'BracketRight' },
  '}': { code: 'BracketRight', shift: true },
  '\\': { code: 'Backslash' },
  '|': { code: 'Backslash', shift: true },
  ';': { code: 'Semicolon' },
  ':': { code: 'Semicolon', shift: true },
  "'": { code: 'Quote' },
  '"': { code: 'Quote', shift: true },
  ',': { code: 'Comma' },
  '<': { code: 'Comma', shift: true },
  '.': { code: 'Period' },
  '>': { code: 'Period', shift: true },
  '/': { code: 'Slash' },
  '?': { code: 'Slash', shift: true },
  '`': { code: 'Backquote' },
  '~': { code: 'Backquote', shift: true },
  '!': { code: 'Digit1', shift: true },
  '@': { code: 'Digit2', shift: true },
  '#': { code: 'Digit3', shift: true },
  $: { code: 'Digit4', shift: true },
  '%': { code: 'Digit5', shift: true },
  '^': { code: 'Digit6', shift: true },
  '&': { code: 'Digit7', shift: true },
  '*': { code: 'Digit8', shift: true },
  '(': { code: 'Digit9', shift: true },
  ')': { code: 'Digit0', shift: true },
};

function mapCharToKey(char: string): { code: string; shift: boolean } | null {
  if (char.length !== 1) return null;
  const codePoint = char.charCodeAt(0);
  if (codePoint >= 97 && codePoint <= 122) {
    return { code: `Key${char.toUpperCase()}`, shift: false };
  }
  if (codePoint >= 65 && codePoint <= 90) {
    return { code: `Key${char}`, shift: true };
  }
  if (codePoint >= 48 && codePoint <= 57) {
    return { code: `Digit${char}`, shift: false };
  }
  const special = CHAR_TO_CODE[char];
  if (special) {
    return { code: special.code, shift: Boolean(special.shift) };
  }
  return null;
}

function resetSentinel(input: HTMLInputElement): void {
  input.value = SENTINEL;
  try {
    input.setSelectionRange(SENTINEL.length, SENTINEL.length);
  } catch {
    // Ignore selection errors on unfocused inputs.
  }
}

function readViewportBottomOffset(): number {
  const vv = window.visualViewport;
  if (!vv) return 0;
  return Math.max(0, Math.round(window.innerHeight - vv.height - vv.offsetTop));
}

export function KeyboardBar({ open, inputRef, send }: KeyboardBarProps) {
  const [activeMods, setActiveMods] = useState<ModifierKey[]>([]);
  const [bottomOffset, setBottomOffset] = useState(0);
  const skipNextInputRef = useRef(false);
  const keyDownRef = useRef(false);
  const sentRef = useRef('');
  const [typing, setTyping] = useState(false);

  const effectiveMods = open ? activeMods : [];
  const effectiveBottomOffset = open ? bottomOffset : 0;

  useEffect(() => {
    if (!open) return;
    const vv = window.visualViewport;
    if (!vv) return;

    const updateOffset = () => {
      setBottomOffset(readViewportBottomOffset());
    };

    const rafId = window.requestAnimationFrame(updateOffset);
    vv.addEventListener('resize', updateOffset);
    vv.addEventListener('scroll', updateOffset);
    return () => {
      window.cancelAnimationFrame(rafId);
      vv.removeEventListener('resize', updateOffset);
      vv.removeEventListener('scroll', updateOffset);
    };
  }, [open]);

  const toggleModifier = (mod: ModifierKey) => {
    setActiveMods((prev) =>
      prev.includes(mod) ? prev.filter((item) => item !== mod) : [...prev, mod],
    );
  };

  const sendKey = (code: string) => {
    const mods: WireModifierKey[] = [...effectiveMods];
    send({ t: 'key', code, down: true, mods });
    send({ t: 'key', code, down: false, mods });
    if (mods.length > 0) {
      setActiveMods([]);
    }
    sentRef.current = '';
  };

  const sendTypedText = (text: string) => {
    if (!text) return;
    if (effectiveMods.length > 0) {
      const mapped = mapCharToKey(text);
      const mods: WireModifierKey[] = [...effectiveMods];
      if (mapped) {
        if (mapped.shift && !mods.includes('shift')) {
          mods.push('shift');
        }
        send({ t: 'key', code: mapped.code, down: true, mods });
        send({ t: 'key', code: mapped.code, down: false, mods });
      } else {
        send({ t: 'text', s: text });
      }
      setActiveMods([]);
      return;
    }

    send({ t: 'text', s: text });
  };

  const handleKeyDown = (event: React.KeyboardEvent<HTMLInputElement>) => {
    keyDownRef.current = true;
    if (event.nativeEvent.isComposing) return;
    if (event.key === 'Backspace') {
      event.preventDefault();
      skipNextInputRef.current = true;
      window.queueMicrotask(() => {
        skipNextInputRef.current = false;
      });
      sendKey('Backspace');
    } else if (event.key === 'Enter') {
      event.preventDefault();
      skipNextInputRef.current = true;
      window.queueMicrotask(() => {
        skipNextInputRef.current = false;
      });
      sendKey('Enter');
    }
  };

  const handleBeforeInput = (event: React.FormEvent<HTMLInputElement>) => {
    const native = event.nativeEvent as InputEvent;
    if (skipNextInputRef.current) {
      event.preventDefault();
      return;
    }
    if (native.isComposing) return;

    if (native.inputType === 'deleteContentBackward') {
      event.preventDefault();
      sendKey('Backspace');
      return;
    }

    if (native.inputType === 'insertLineBreak' || native.inputType === 'insertParagraph') {
      event.preventDefault();
      sendKey('Enter');
      return;
    }

    if (native.inputType === 'insertText' && native.data) {
      if (!keyDownRef.current) return;
      event.preventDefault();
      sendTypedText(native.data);
      sentRef.current = '';
    }
  };

  const handleCompositionEnd = (event: React.CompositionEvent<HTMLInputElement>) => {
    if (event.data) {
      sendTypedText(event.data);
    }
    sentRef.current = '';
    resetSentinel(event.currentTarget);
  };

  const handleInput = (event: React.FormEvent<HTMLInputElement>) => {
    const native = event.nativeEvent as InputEvent;
    if (native.isComposing) return;
    const input = event.currentTarget;
    if (skipNextInputRef.current) {
      keyDownRef.current = false;
      resetSentinel(input);
      return;
    }

    if (!keyDownRef.current) {
      const value = input.value.startsWith(SENTINEL) ? input.value.slice(SENTINEL.length) : input.value;
      const edit = diffEdit(sentRef.current, value);
      for (let i = 0; i < edit.backspaces; i += 1) sendKey('Backspace');
      sendTypedText(edit.text);
      sentRef.current = value;
      return;
    }
    keyDownRef.current = false;

    const value = input.value;
    if (value.length === 0) {
      sendKey('Backspace');
    } else if (value !== SENTINEL) {
      const inserted = value.startsWith(SENTINEL) ? value.slice(SENTINEL.length) : value;
      if (inserted.length > 0) {
        sendTypedText(inserted);
      }
    }
    resetSentinel(input);
  };

  return (
    <>
      <input
        ref={inputRef}
        type="text"
        className="keyboard-hidden-input"
        defaultValue={SENTINEL}
        tabIndex={-1}
        aria-hidden="true"
        autoComplete="off"
        autoCorrect="off"
        autoCapitalize="none"
        spellCheck={false}
        enterKeyHint="send"
        onKeyDown={handleKeyDown}
        onKeyUp={() => { keyDownRef.current = false; }}
        onBeforeInput={handleBeforeInput}
        onCompositionEnd={handleCompositionEnd}
        onInput={handleInput}
        onFocus={() => setTyping(true)}
        onBlur={(event) => { setTyping(false); sentRef.current = ''; event.currentTarget.value = SENTINEL; }}
      />

      <AnimatePresence>
        {open ? (
          <motion.div
            className="keyboard-dock"
            style={{
              bottom: `${effectiveBottomOffset}px`,
              paddingBottom: effectiveBottomOffset === 0 ? 'var(--sab)' : undefined,
            }}
            initial={{ opacity: 0, y: 16 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 16 }}
            transition={{ duration: 0.16, ease: [0.22, 1, 0.36, 1] }}
          >
            <div
              className="keyboard-bar"
              role="toolbar"
              aria-label="Mac modifier and navigation keys"
              // Keep whatever focus the hidden input has: keys work with or without the iOS keyboard up.
              onPointerDown={(e) => e.preventDefault()}
              onMouseDown={(e) => e.preventDefault()}
            >
              <div className="keyboard-group">
                <Key className="kbd-key" onClick={() => sendKey('Escape')}>
                  esc
                </Key>
                <Key className="kbd-key" onClick={() => sendKey('Tab')}>
                  tab
                </Key>
                {MODIFIERS.map(({ key, label }) => {
                  const active = effectiveMods.includes(key);
                  return (
                    <Key
                      key={key}
                      className="kbd-key"
                      aria-pressed={active}
                      data-active={active}
                      onClick={() => toggleModifier(key)}
                    >
                      <span>{label}</span>
                      {active ? <span className="kbd-key-underline" aria-hidden="true" /> : null}
                    </Key>
                  );
                })}
              </div>

              <div className="keyboard-group">
                {ARROWS.map(({ code, label, Icon }) => (
                  <Key
                    key={code}
                    className="kbd-key"
                    aria-label={label}
                    onClick={() => sendKey(code)}
                  >
                    <Icon size={16} strokeWidth={1.75} aria-hidden="true" />
                  </Key>
                ))}
                <Key
                  className="kbd-key"
                  aria-label={typing ? 'Hide iPhone keyboard' : 'Show iPhone keyboard'}
                  aria-pressed={typing}
                  onClick={() => {
                    const input = inputRef.current;
                    if (!input) return;
                    if (typing) input.blur();
                    else input.focus();
                  }}
                >
                  {typing ? (
                    <KeyboardOff size={16} strokeWidth={1.75} aria-hidden="true" />
                  ) : (
                    <Keyboard size={16} strokeWidth={1.75} aria-hidden="true" />
                  )}
                </Key>
              </div>
            </div>
          </motion.div>
        ) : null}
      </AnimatePresence>
    </>
  );
}
