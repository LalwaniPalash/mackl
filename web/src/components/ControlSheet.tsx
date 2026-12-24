import { useEffect, useState } from 'react';
import { setHaptics, useHaptics } from './Key.tsx';
import type { AppView, InputMode, QualityPreset, StatusMessage } from '../protocol.ts';
import { Drawer } from 'vaul';
import { StatusLine } from './StatusLine.tsx';
import { NavRow, SegmentedControl, Switch } from './Controls.tsx';
import { QuickActions } from './QuickActions.tsx';
import { WindowPicker } from './WindowPicker.tsx';
import type { WindowInfo } from '../protocol.ts';
import { Files } from './Files.tsx';
import type { Mac } from '../net/macs.ts';
import { ALERTS_OFF_NOTE, isStandalone, turnOnAlerts as subscribeAlerts } from '../net/alerts.ts';

interface ControlSheetProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  view: AppView;
  onViewChange: (view: AppView) => void;
  mode: InputMode;
  onModeChange: (mode: InputMode) => void;
  kbdOpen: boolean;
  onToggleKeyboard: () => void;
  quality: QualityPreset;
  onQualityChange: (preset: QualityPreset) => void;
  keepAwake: boolean;
  onKeepAwakeChange: (on: boolean) => void;
  onDisplaySleep: () => void;
  onLock: () => void;
  onCopyMacClip: () => Promise<string>;
  onPasteToMac: () => Promise<string>;
  clip: string | null;
  onDisconnect: () => void;
  status: StatusMessage | null;
  rtt: number | null;
  soundOn: boolean;
  soundSupported: boolean;
  onSoundChange: (on: boolean) => void;
  rotate: boolean;
  onRotateChange: (on: boolean) => void;
  vapidKey: string | null;
  onPushSubscription: (sub: PushSubscriptionJSON) => void;
  send: (msg: import('../protocol.ts').InputMessage) => void;
  windows: WindowInfo[];
  selectedWindow: number | null;
  onRequestWindows: () => void;
  onSelectWindow: (id: number | null) => void;
  mac: Mac;
}

const VIEW_OPTIONS = [
  { value: 'screen', label: 'Screen' },
  { value: 'terminal', label: 'Terminal' },
] as const;

const MODE_OPTIONS = [
  { value: 'trackpad', label: 'Trackpad' },
  { value: 'touch', label: 'Touch' },
] as const;

const QUALITY_OPTIONS = [
  { value: 'saver', label: 'Saver' },
  { value: 'auto', label: 'Auto' },
  { value: 'sharp', label: 'Sharp' },
  { value: 'smooth', label: 'Smooth' },
] as const;

export function ControlSheet({
  open,
  onOpenChange,
  view,
  onViewChange,
  mode,
  onModeChange,
  kbdOpen,
  onToggleKeyboard,
  quality,
  onQualityChange,
  keepAwake,
  onKeepAwakeChange,
  onDisplaySleep,
  onLock,
  onCopyMacClip,
  onPasteToMac,
  clip,
  onDisconnect,
  status,
  rtt,
  soundOn,
  soundSupported,
  onSoundChange,
  rotate,
  onRotateChange,
  vapidKey,
  onPushSubscription,
  send,
  windows,
  selectedWindow,
  onRequestWindows,
  onSelectWindow,
  mac,
}: ControlSheetProps) {
  const haptics = useHaptics();
  const [clipNote, setClipNote] = useState('');
  const [alertsOn, setAlertsOn] = useState(false);
  const [filesOpen, setFilesOpen] = useState(false);
  const standalone = isStandalone();
  const onScreen = view === 'screen';
  const alertsSupported = standalone && 'PushManager' in window && 'serviceWorker' in navigator;
  const [alertsNote, setAlertsNote] = useState('');
  const [windowPickerOpen, setWindowPickerOpen] = useState(false);
  useEffect(() => {
    if (!alertsSupported) return;
    void navigator.serviceWorker.ready
      .then((registration) => registration.pushManager.getSubscription())
      .then((sub) => {
        if (!sub) return;
        setAlertsOn(true);
      });
  }, [alertsSupported, onPushSubscription]);
  const turnOnAlerts = async () => {
    if (!alertsSupported) return;
    try {
      onPushSubscription(await subscribeAlerts());
      setAlertsOn(true);
      setAlertsNote('');
    } catch (error) {
      setAlertsNote(`Could not turn on alerts: ${error instanceof Error ? error.message : String(error)}`);
    }
  };
  const runClipAction = (action: () => Promise<string>) => {
    void action().then((note) => {
      setClipNote(note);
      window.setTimeout(() => setClipNote(''), 1500);
    });
  };
  return (
    <Drawer.Root open={open} onOpenChange={onOpenChange} shouldScaleBackground={false} noBodyStyles>
      <Drawer.Portal>
        <Drawer.Overlay className="sheet-overlay" />
        <Drawer.Content
          className="sheet-content"
          onCloseAutoFocus={(e) => {
            if (kbdOpen) {
              e.preventDefault();
            }
          }}
        >
          <Drawer.Title className="sr-only">Mac controls</Drawer.Title>
          <Drawer.Description className="sr-only">
            Input mode, keyboard, stream quality, and power actions.
          </Drawer.Description>

          <div className="sheet-grab-bar" aria-hidden="true" />
          <div className="sheet-scroll">

          <div className="sheet-header">
            <div className="sheet-header-main">
              <strong>{mac.nickname ?? mac.name}</strong>
              <button
                type="button"
                className="sheet-text-btn sheet-text-btn--danger"
                onClick={() => {
                  onOpenChange(false);
                  onDisconnect();
                }}
              >
                Disconnect
              </button>
            </div>
            <StatusLine status={status} rtt={rtt} />
            {status?.headless && <div className="sheet-header-note">Lid closed: streaming macOS's headless screen</div>}
          </div>

          {onScreen && <QuickActions send={send} />}

          <div className="ios-section-title">View</div>
          <div className="ios-group">
            <div className="sheet-row">
              <span className="sheet-row-label">View</span>
              <SegmentedControl
                options={VIEW_OPTIONS}
                value={view}
                onChange={(next) => {
                  onViewChange(next);
                  onOpenChange(false);
                }}
                label="View"
              />
            </div>
            {onScreen && (
              <NavRow
                label="Show"
                value={selectedWindow === null
                  ? 'Whole screen'
                  : windows.find((window) => window.id === selectedWindow)?.title ?? 'Window'}
                onClick={() => setWindowPickerOpen(true)}
              />
            )}
            <div className="sheet-row">
              <span className="sheet-row-label">Quality</span>
              <SegmentedControl options={QUALITY_OPTIONS} value={quality} onChange={onQualityChange} label="Stream quality" />
            </div>
            {onScreen && (
              <div className="sheet-row">
                <span className="sheet-row-label">Rotate</span>
                <Switch checked={rotate} onChange={onRotateChange} label="Rotate" />
              </div>
            )}
          </div>

          {onScreen && (
            <>
              <div className="ios-section-title">Input</div>
              <div className="ios-group">
                <div className="sheet-row">
                  <span className="sheet-row-label">Mode</span>
                  <SegmentedControl options={MODE_OPTIONS} value={mode} onChange={onModeChange} label="Input mode" />
                </div>
                <NavRow
                  label="Keyboard"
                  expanded={kbdOpen}
                  onClick={() => {
                    onToggleKeyboard();
                    onOpenChange(false);
                  }}
                />
                <div className="sheet-row">
                  <span className="sheet-row-label">Haptics</span>
                  <Switch checked={haptics} onChange={setHaptics} label="Haptics" />
                </div>
              </div>
            </>
          )}

          <div className="ios-section-title">Mac</div>
          <div className="ios-group">
            {onScreen && (
              <div className="sheet-row">
                <span className="sheet-row-label">Sound</span>
                <Switch checked={soundOn} onChange={onSoundChange} label="Sound" disabled={!soundSupported} />
              </div>
            )}
            <div className="sheet-row">
              <span className="sheet-row-label">Keep awake</span>
              <Switch checked={keepAwake} onChange={onKeepAwakeChange} label="Keep awake" />
            </div>
            <NavRow label="Files" expanded={filesOpen} onClick={() => setFilesOpen((value) => !value)} />
            {filesOpen && <Files mac={mac} />}
            <button type="button" className="sheet-row sheet-action-row" disabled={!clip} onClick={() => runClipAction(onCopyMacClip)}>
              Copy from Mac
            </button>
            {clip && (
              <div className="sheet-clip-preview" title={clip}>
                {clip.slice(0, 80)}
              </div>
            )}
            <button type="button" className="sheet-row sheet-action-row" onClick={() => runClipAction(onPasteToMac)}>
              Paste on Mac
            </button>
            {onScreen && (
              <div className="sheet-row">
                <span className="sheet-row-label">Alerts</span>
                <Switch
                  checked={alertsOn}
                  onChange={(on) => (on ? void turnOnAlerts() : setAlertsNote(ALERTS_OFF_NOTE))}
                  label="Alerts"
                  disabled={!alertsSupported || !vapidKey}
                />
              </div>
            )}
          </div>
          {clipNote && <p className="group-foot" role="status">{clipNote}</p>}
          {onScreen && !soundSupported && <p className="group-foot">Sound needs a newer browser: iOS 26 or later on an iPhone.</p>}
          {onScreen && alertsNote && <p className="group-foot" role="status">{alertsNote}</p>}
          {onScreen && !standalone && <p className="group-foot">Open Mackl from your Home Screen to turn on alerts.</p>}
          {onScreen && standalone && !alertsSupported && <p className="group-foot">Alerts unavailable in this browser</p>}

          <div className="ios-section-title">Power</div>
          <div className="ios-group">
            <button type="button" className="sheet-row sheet-action-row" onClick={onDisplaySleep}>Display sleep</button>
            <button type="button" className="sheet-row sheet-action-row sheet-text-btn--danger" onClick={onLock}>Lock</button>
          </div>

          <WindowPicker open={windowPickerOpen} windows={windows} selected={selectedWindow}
            onRequest={onRequestWindows}
            onSelect={(id) => { onSelectWindow(id); setWindowPickerOpen(false); onOpenChange(false); }}
            onClose={() => setWindowPickerOpen(false)} />
          </div>
        </Drawer.Content>
      </Drawer.Portal>
    </Drawer.Root>
  );
}
