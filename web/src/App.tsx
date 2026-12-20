import { useCallback, useEffect, useRef, useState } from 'react';
import { HapticSwitch } from './components/Key.tsx';
import { MotionConfig } from 'motion/react';
import { ConnectScreen } from './components/ConnectScreen.tsx';
import { MacsScreen } from './components/MacsScreen.tsx';
import { ControlSheet } from './components/ControlSheet.tsx';
import { Handle } from './components/Handle.tsx';
import { KeyboardBar } from './components/KeyboardBar.tsx';
import { StreamView } from './components/StreamView.tsx';
import { TerminalView } from './components/TerminalView.tsx';
import { getInitialSnapshot, MacklSession, type SessionSnapshot } from './net/session.ts';
import type { AppView, InputMessage, InputMode, QualityPreset, PushSubscriptionMessage } from './protocol.ts';
import * as sound from './net/sound.ts';
import { addMac, ensureServingMac, parsePairingLink, patchMac, readMacs, renameMac, selectedMacUrl, selectMac, type Mac, writeMacs } from './net/macs.ts';
import { initToken } from './net/token.ts';
import { vapidPair } from './net/alerts.ts';

/** Heights of the bottom key rows (CSS .term-keys and .keyboard-bar), so the handle sits above them. */
const TERM_KEYS_PX = 44;
const KEY_BAR_PX = 48;

export function App() {
  const [initial] = useState(() => {
    let next = ensureServingMac(initToken());
    let error = false;
    const add = new URLSearchParams(window.location.hash.slice(1)).get('add');
    const pairing = add ? parsePairingLink(add) : null;
    if (add && !pairing) error = true;
    // Already saved (e.g. the same link reopened): no prompt. The link stays in the URL after Add because
    // iOS "Add to Home Screen" saves the current URL and the Home Screen app starts with empty storage.
    const known = pairing && next.some((mac) => mac.url === pairing.url && mac.token === pairing.token);
    return { macs: next, pairingError: error, pendingPairing: known ? null : pairing };
  });
  const pairingError = initial.pairingError;
  const [macs, setMacs] = useState<Mac[]>(initial.macs);
  const [pendingPairing, setPendingPairing] = useState(initial.pendingPairing);
  const [selectedUrl, setSelectedUrl] = useState(() => {
    const id = new URLSearchParams(window.location.search).get('mac');
    const saved = selectedMacUrl();
    const available = readMacs();
    const fromAlert = available.find((mac) => mac.id === id)?.url;
    if (fromAlert) selectMac(fromAlert);
    return fromAlert ?? (saved && available.some((mac) => mac.url === saved) ? saved : available[0]?.url ?? '');
  });
  const [activeUrl, setActiveUrl] = useState<string | null>(() => {
    const id = new URLSearchParams(window.location.search).get('mac');
    const url = readMacs().find((mac) => mac.id === id)?.url ?? null;
    if (url) window.history.replaceState({}, '', window.location.pathname + window.location.hash);
    return url;
  });
  const selectedMac = macs.find((mac) => mac.url === selectedUrl) ?? macs[0] ?? null;
  const sessionRef = useRef<MacklSession | null>(null);
  const [snapshot, setSnapshot] = useState<SessionSnapshot>(() => getInitialSnapshot(selectedMac?.token ?? null));
  const [controlsOpen, setControlsOpen] = useState(false);
  const [mode, setMode] = useState<InputMode>('trackpad');
  const [quality, setQuality] = useState<QualityPreset>('auto');
  const [keepAwake, setKeepAwake] = useState(false);
  const [kbdOpen, setKbdOpen] = useState(false);
  const [view, setView] = useState<AppView>('screen');
  const [soundOn, setSoundOn] = useState(false);
  const [soundSupported, setSoundSupported] = useState(false);
  const [rotate, setRotate] = useState(() => window.localStorage.getItem('mackl.rotate') === 'on');
  const [vapidKey, setVapidKey] = useState<string | null>(null);
  const [windows, setWindows] = useState<SessionSnapshot['windows']>([]);
  const [liveSession, setLiveSession] = useState<MacklSession | null>(null);
  const kbdInputRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    void navigator.serviceWorker?.register('/sw.js', { scope: '/' }).then(() =>
      navigator.serviceWorker.ready.then((registration) => {
        registration.active?.postMessage({ type: 'mackl-url', url: window.location.href });
      }),
    );
    const clearBadge = () => { (navigator as Navigator & { clearAppBadge?: () => Promise<void> }).clearAppBadge?.(); };
    clearBadge();
    document.addEventListener('visibilitychange', clearBadge);
    return () => document.removeEventListener('visibilitychange', clearBadge);
  }, []);

  useEffect(() => {
    void sound.supported().then(setSoundSupported);
  }, []);

  useEffect(() => {
    if (!selectedMac || selectedMac.url !== activeUrl) return;
    selectMac(selectedMac.url);
    const session = new MacklSession(selectedMac.url, selectedMac.token);
    sessionRef.current = session;

    const unsubscribe = session.on('change', (next) => {
      setSnapshot(next);
      setWindows(next.windows);
      setLiveSession(session);
      if (next.macName && next.macName !== selectedMac.name) {
        setMacs((current) => renameMac(current, selectedMac.url, next.macName!));
      }
      const { macId } = next;
      if (macId) {
        setMacs((current) => patchMac(current, selectedMac.url, {
          id: macId,
          protocol: next.protocol ?? undefined,
          alerts: next.alerts ?? undefined,
        }));
      }
      if (next.status) {
        setKeepAwake(next.status.keepAwake);
        setQuality(next.status.preset);
      }
      if (next.state !== 'live') {
        setControlsOpen(false);
        setKbdOpen(false);
      }
    });
    const unsubscribeVapid = session.on('vapid', setVapidKey);
    session.connect();

    return () => {
      unsubscribe();
      unsubscribeVapid();
      session.destroy();
      sessionRef.current = null;
    };
  }, [activeUrl, selectedMac?.url, selectedMac?.token]);

  const handleSelectMac = (url: string) => {
    if (url === selectedUrl && activeUrl === url) return;
    selectMac(url);
    setSelectedUrl(url);
    setActiveUrl(url);
  };

  const handleMacsChange = (next: Mac[]) => {
    writeMacs(next);
    setMacs(next);
    if (!next.some((mac) => mac.url === selectedUrl)) {
      const fallback = next[0]?.url ?? '';
      selectMac(fallback);
      setSelectedUrl(fallback);
    }
  };

  /** The link goes into the URL too, as if the iPhone camera had opened it: "Add to Home Screen" saves the URL. */
  const handleScan = (pairing: Omit<Mac, 'name'>) => {
    const params = new URLSearchParams(window.location.hash.slice(1));
    params.set('add', `${pairing.url}/#t=${pairing.token}`);
    window.history.replaceState({}, '', `${window.location.pathname}#${params}`);
    setPendingPairing(pairing);
  };

  const clearAddLink = () => {
    const params = new URLSearchParams(window.location.hash.slice(1));
    params.delete('add');
    window.history.replaceState({}, '', `${window.location.pathname}${params.toString() ? `#${params}` : ''}`);
    setPendingPairing(null);
  };

  const send = useCallback((msg: InputMessage) => {
    sessionRef.current?.send(msg);
  }, []);
  const requestWindows = useCallback(() => send({ t: 'windows' }), [send]);
  const selectedWindow = snapshot.status?.source?.window ?? null;

  const sendPushSubscription = useCallback((sub: PushSubscriptionJSON) => {
    if (sub.endpoint && sub.keys?.p256dh && sub.keys.auth) {
      const message = { endpoint: sub.endpoint, keys: { p256dh: sub.keys.p256dh, auth: sub.keys.auth } };
      void vapidPair().then((vapid) => send({ t: 'push', sub: message, vapid } as PushSubscriptionMessage));
    }
  }, [send]);

  const handleQualityChange = (preset: QualityPreset) => {
    setQuality(preset);
    send({ t: 'quality', preset });
  };

  const handleKeepAwakeChange = (on: boolean) => {
    setKeepAwake(on);
    send({ t: 'power', a: 'keepAwake', on });
  };

  const handleSoundChange = (on: boolean) => {
    setSoundOn(on);
    if (on) {
      sound.start();
      sessionRef.current?.sendAudio(true);
    } else {
      sound.stop();
      sessionRef.current?.sendAudio(false);
    }
  };

  const handleRotateChange = (on: boolean) => {
    setRotate(on);
    window.localStorage.setItem('mackl.rotate', on ? 'on' : 'off');
  };

  const handleDisplaySleep = () => {
    send({ t: 'power', a: 'displaySleep' });
  };

  const handleLock = () => {
    send({ t: 'power', a: 'lock' });
  };

  const handleCopyMacClip = async (): Promise<string> => {
    try {
      await navigator.clipboard.writeText(snapshot.clip ?? '');
      return 'Copied';
    } catch {
      return 'Clipboard blocked';
    }
  };

  const handlePasteToMac = async (): Promise<string> => {
    try {
      const text = await navigator.clipboard.readText();
      if (!text) return 'Phone clipboard empty';
      if (new TextEncoder().encode(text).length > 61440) return 'Too long';
      send({ t: 'clip', s: text });
      if (view === 'screen') {
        send({ t: 'key', code: 'KeyV', down: true, mods: ['meta'] });
        send({ t: 'key', code: 'KeyV', down: false, mods: ['meta'] });
      } else {
        sessionRef.current?.sendTerm({ t: 'in', s: text });
      }
      return 'Pasted';
    } catch {
      return 'Clipboard blocked';
    }
  };

  const handleDisconnect = () => {
    setControlsOpen(false);
    setKbdOpen(false);
    sessionRef.current?.disconnect();
    setActiveUrl(null);
  };

  const handleToggleKeyboard = () => {
    const next = !kbdOpen;
    setKbdOpen(next);
    if (next) {
      kbdInputRef.current?.focus();
    } else {
      kbdInputRef.current?.blur();
    }
  };

  return (
    <MotionConfig reducedMotion="user">
      <HapticSwitch />
      {snapshot.state === 'live' ? (
        <div className="mackl-app" data-source-window={snapshot.status?.source?.window ?? ''}>
          {view === 'terminal' && liveSession ? (
            <TerminalView session={liveSession} />
          ) : (
            <>
              <StreamView
                stream={snapshot.stream}
                screen={snapshot.screen}
                mode={mode}
                rotate={rotate}
                send={send}
              />
              <KeyboardBar open={kbdOpen} inputRef={kbdInputRef} send={send} />
            </>
          )}

          <Handle
            open={controlsOpen}
            onToggle={() => setControlsOpen((prev) => !prev)}
            ariaLabel={controlsOpen ? 'Close controls' : 'Open controls'}
            bottomInset={view === 'terminal' ? TERM_KEYS_PX : kbdOpen ? KEY_BAR_PX : 0}
          />

          <ControlSheet
            open={controlsOpen}
            onOpenChange={setControlsOpen}
            view={view}
            onViewChange={(next) => {
              setKbdOpen(false);
              setView(next);
            }}
            mode={mode}
            onModeChange={setMode}
            kbdOpen={kbdOpen}
            onToggleKeyboard={handleToggleKeyboard}
            quality={quality}
            onQualityChange={handleQualityChange}
            keepAwake={keepAwake}
            onKeepAwakeChange={handleKeepAwakeChange}
            onDisplaySleep={handleDisplaySleep}
            onLock={handleLock}
            onCopyMacClip={handleCopyMacClip}
            onPasteToMac={handlePasteToMac}
            clip={snapshot.clip}
            onDisconnect={handleDisconnect}
            status={snapshot.status}
            rtt={snapshot.rtt}
            soundOn={soundOn}
            soundSupported={soundSupported}
            onSoundChange={handleSoundChange}
            rotate={rotate}
            onRotateChange={handleRotateChange}
            vapidKey={vapidKey}
            onPushSubscription={sendPushSubscription}
            send={send}
            windows={windows}
            selectedWindow={selectedWindow}
            onRequestWindows={requestWindows}
            onSelectWindow={(window) => send({ t: 'source', window })}
            mac={selectedMac}
          />
        </div>
      ) : activeUrl ? (
        <ConnectScreen
          state={snapshot.state}
          macName={snapshot.macName}
          lastSeen={snapshot.lastSeen}
          retryInSeconds={snapshot.retryInSeconds}
          error={snapshot.error}
          onRetry={() => sessionRef.current?.retryNow()}
          onConnect={() => sessionRef.current?.retryNow()}
          onMacs={handleDisconnect}
        />
      ) : <MacsScreen macs={macs} onChange={handleMacsChange} onSelect={handleSelectMac} pairingError={pairingError}
        pendingPairing={pendingPairing} onScan={handleScan}
        onConfirmPairing={(pairing) => { handleMacsChange(addMac(macs, pairing)); setPendingPairing(null); }}
        onCancelPairing={clearAddLink} />}
    </MotionConfig>
  );
}
