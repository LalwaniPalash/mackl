import { useSyncExternalStore, type ComponentPropsWithoutRef } from 'react';

// iOS Safari has no navigator.vibrate, and a haptic started from code is ignored (patched in iOS 26.5).
// What still buzzes (proved on the phone with probe.html 1b/1d): a real finger tap on a <label> tied to a
// <input type="checkbox" switch>. So every key is such a label; one hidden switch serves them all.
const SWITCH_ID = 'mackl-haptic';
const STORAGE_KEY = 'mackl.haptic';

const listeners = new Set<() => void>();
let enabled = localStorage.getItem(STORAGE_KEY) !== 'off';

export function setHaptics(on: boolean): void {
  enabled = on;
  localStorage.setItem(STORAGE_KEY, on ? 'on' : 'off');
  listeners.forEach((l) => l());
}

export function useHaptics(): boolean {
  return useSyncExternalStore(
    (l) => {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    () => enabled,
  );
}

/** Render once, at the app root. */
export function HapticSwitch() {
  return (
    <input
      type="checkbox"
      // React does not know the `switch` attribute yet; an empty string renders it as a boolean attribute.
      {...{ switch: '' }}
      id={SWITCH_ID}
      tabIndex={-1}
      aria-hidden="true"
      // A tap on a key label focuses this switch; hand focus back so typing keeps going to the terminal/keyboard.
      onFocus={(e) => (e.relatedTarget as HTMLElement | null)?.focus({ preventScroll: true })}
      style={{ position: 'fixed', opacity: 0, pointerEvents: 'none', width: 1, height: 1, left: -10, top: -10 }}
    />
  );
}

type KeyProps = Omit<ComponentPropsWithoutRef<'label'>, 'htmlFor'>;

/** A button that buzzes on tap and never takes focus (the iOS keyboard stays up). */
export function Key({ className, onPointerDown, onMouseDown, ...rest }: KeyProps) {
  const haptic = useHaptics();
  return (
    <label
      role="button"
      htmlFor={haptic ? SWITCH_ID : undefined}
      className={className ? `key ${className}` : 'key'}
      onPointerDown={(e) => {
        e.preventDefault();
        onPointerDown?.(e);
      }}
      onMouseDown={(e) => {
        e.preventDefault();
        onMouseDown?.(e);
      }}
      {...rest}
    />
  );
}
