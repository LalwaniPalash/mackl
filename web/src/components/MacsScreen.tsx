import { useEffect, useState, type FormEvent } from 'react';
import { Laptop } from 'lucide-react';
import type { Mac } from '../net/macs.ts';
import { addMac, parsePairingLink, removeMac, renameMac } from '../net/macs.ts';
import { ALERTS_OFF_NOTE, isStandalone, readAlerts, turnOnAlerts, type MacAlerts } from '../net/alerts.ts';
import { Switch } from './Controls.tsx';
import { ScanScreen } from './ScanScreen.tsx';

/** What GET <mac>/healthz returns; empty when the Mac is unreachable. */
interface Health { id?: string; name?: string; protocol?: number; alerts?: 'rejected' }

const INTRO_STEPS = [
  ['Install Mackl on your Mac', 'Download it from GitHub. Needs macOS 15 or later.'],
  ['Turn on Tailscale on both', 'Your phone reaches the Mac over your tailnet, so the Mac and the phone both need Tailscale.'],
  ['Scan the code', "Click Mackl in the Mac's menu bar and scan its code, here or with the phone's camera. Then add Mackl to the Home Screen: Share on an iPhone, the browser menu on Android."],
] as const;

const POLL_MS = 10_000;
const HEALTH_TIMEOUT_MS = 3_000;

async function fetchHealth(mac: Mac): Promise<Health> {
  try {
    const response = await fetch(`${mac.url}/healthz`, { signal: AbortSignal.timeout(HEALTH_TIMEOUT_MS) });
    return response.ok ? (await response.json()) as Health : {};
  } catch {
    return {};
  }
}

/** Copies what each reachable Mac reports onto its entry; a phone nickname always wins over the Mac's name. */
function withHealth(macs: Mac[], health: Record<string, Health>): Mac[] {
  return macs.map((mac) => {
    const info = health[mac.url];
    if (!info?.id) return mac;
    return { ...mac, id: info.id, name: mac.nickname ?? info.name ?? mac.name, protocol: info.protocol, alerts: info.alerts };
  });
}

interface MacsScreenProps {
  macs: Mac[];
  onChange: (macs: Mac[]) => void;
  onSelect: (url: string) => void;
  pairingError?: boolean;
  pendingPairing?: Omit<Mac, 'name'> | null;
  onConfirmPairing?: (pairing: Omit<Mac, 'name'>) => void;
  onCancelPairing?: () => void;
  onScan: (pairing: Omit<Mac, 'name'>) => void;
}

export function MacsScreen({ macs, onChange, onSelect, pairingError = false, pendingPairing, onConfirmPairing, onCancelPairing, onScan }: MacsScreenProps) {
  const [health, setHealth] = useState<Record<string, Health>>({});
  const [alertValues, setAlertValues] = useState<Record<string, MacAlerts>>({});
  const [editing, setEditing] = useState<string | null>(null);
  const [editMode, setEditMode] = useState(false);
  const [draft, setDraft] = useState('');
  const [link, setLink] = useState('');
  const [showPairing, setShowPairing] = useState(false);
  const [scanning, setScanning] = useState(false);
  const [alertsOn, setAlertsOn] = useState(false);
  const [alertsNote, setAlertsNote] = useState('');

  useEffect(() => { void readAlerts().then(setAlertValues); }, []);

  useEffect(() => {
    if (!('serviceWorker' in navigator) || !('PushManager' in window)) return;
    void navigator.serviceWorker.ready
      .then((registration) => registration.pushManager.getSubscription())
      .then((subscription) => setAlertsOn(subscription !== null));
  }, []);

  useEffect(() => {
    let alive = true;
    const poll = async () => {
      const entries = await Promise.all(macs.map(async (mac) => [mac.url, await fetchHealth(mac)] as const));
      if (!alive) return;
      const next = Object.fromEntries(entries);
      setHealth(next);
      const updated = withHealth(macs, next);
      if (JSON.stringify(updated) !== JSON.stringify(macs)) onChange(updated);
    };
    void poll();
    const timer = window.setInterval(poll, POLL_MS);
    return () => {
      alive = false;
      window.clearInterval(timer);
    };
  }, [macs, onChange]);

  const add = (event: FormEvent) => {
    event.preventDefault();
    const pairing = parsePairingLink(link);
    if (!pairing) return;
    onChange(addMac(macs, pairing));
    setLink('');
    setShowPairing(false);
  };

  const turnOn = async () => {
    try {
      await turnOnAlerts();
      setAlertsOn(true);
      setAlertsNote('Alerts on');
    } catch (error) {
      setAlertsNote(error instanceof Error ? error.message : 'Alerts unavailable');
    }
  };

  const saveName = (event: FormEvent, url: string) => {
    event.preventDefault();
    const name = draft.trim();
    if (name.length < 1 || name.length > 40) return;
    onChange(renameMac(macs, url, name));
    setEditing(null);
  };

  const pairForm = showPairing && (
    <form className="connect-pair-form" onSubmit={add}>
      <input
        className="connect-pair-input"
        aria-label="Pairing link for another Mac"
        value={link}
        onChange={(event) => setLink(event.target.value)}
        placeholder="Pairing link"
      />
      <button type="submit" className="connect-retry-btn">Add Mac</button>
    </form>
  );
  const scanner = scanning && (
    <ScanScreen
      onFound={(pairing) => { setScanning(false); onScan(pairing); }}
      onClose={() => setScanning(false)}
    />
  );
  const pairingErrorNote = pairingError && <p className="screen-error">That pairing link is not valid</p>;

  if (macs.length === 0 && !pendingPairing) return (
    <main className="intro-screen">
      <div className="intro-mark" aria-hidden="true">⌘</div>
      <h1>Mackl</h1>
      <p>Your Mac&apos;s screen on your phone. Control it, hear it, move files, open a terminal.</p>
      {pairingErrorNote}
      <ol className="intro-steps">
        {INTRO_STEPS.map(([title, body], index) => (
          <li key={title}><i aria-hidden="true">{index + 1}</i><b>{title}</b><span>{body}</span></li>
        ))}
      </ol>
      <a className="intro-primary" href="https://github.com/LalwaniPalash/mackl" target="_blank" rel="noreferrer">Get Mackl on GitHub</a>
      <button type="button" className="intro-link" onClick={() => setScanning(true)}>Scan the code</button>
      <button type="button" className="intro-link" onClick={() => setShowPairing(true)}>Paste a pairing link</button>
      {pairForm}
      {scanner}
    </main>
  );

  const reachable = macs.some((mac) => health[mac.url]?.id);
  return (
    <main className="macs-screen">
      <div className="macs-nav">
        {macs.length > 0 && (
          <button type="button" onClick={() => { setEditMode((value) => !value); setEditing(null); }}>{editMode ? 'Done' : 'Edit'}</button>
        )}
      </div>
      <h1 className="macs-title">Macs</h1>
      {pairingErrorNote}
      {pendingPairing && (
        <div className="confirm-card" role="dialog" aria-label="Add Mac">
          <h2>Add {new URL(pendingPairing.url).hostname}?</h2>
          <p>This phone will see and control this Mac.</p>
          <div>
            <button type="button" className="sheet-text-btn" onClick={onCancelPairing}>Cancel</button>
            <button type="button" className="sheet-text-btn" onClick={() => onConfirmPairing?.(pendingPairing)}>Add Mac</button>
          </div>
        </div>
      )}
      <div className="ios-group">
        {macs.map((mac) => {
          const info = health[mac.url];
          const online = Boolean(info?.id);
          const name = mac.nickname ?? info?.name ?? mac.name;
          const alert = alertValues[info?.id ?? mac.id ?? ''];
          return (
            <div key={mac.url} className="mac-row mac-picker-item">
              <button type="button" className="mac-row-main" disabled={!online} onClick={() => onSelect(mac.url)}>
                <span className="row-icon"><Laptop size={20} aria-hidden="true" /></span>
                <span className="mac-row-text">
                  <b>{name}</b>
                  <small>
                    <i className={online ? 'online-dot' : 'offline-dot'} />
                    {online ? 'Online' : 'Offline'}
                    {alert?.count ? ` · ${alert.count} alert${alert.count === 1 ? '' : 's'}` : ''}
                  </small>
                </span>
                <span className="sheet-chevron" aria-hidden="true">›</span>
              </button>
              {info?.protocol !== undefined && info.protocol < 2 && <small className="mac-foot">Update Mackl on this Mac</small>}
              {info?.alerts === 'rejected' && <small className="mac-foot">Open this Mac once to refresh alerts</small>}
              {alert?.alerts.map((item) => (
                <small key={`${item.ts}-${item.title}`} className="mac-foot">
                  {item.title}: {item.body} · {new Date(item.ts).toLocaleString()}
                </small>
              ))}
              {editMode && (editing === mac.url ? (
                <form className="rename-form" onSubmit={(event) => saveName(event, mac.url)}>
                  <input aria-label="Name" value={draft} onChange={(event) => setDraft(event.target.value)} maxLength={40} autoFocus />
                </form>
              ) : (
                <div className="mac-edit-actions">
                  <button
                    type="button"
                    className="sheet-text-btn"
                    onClick={() => { setEditing(mac.url); setDraft(mac.nickname ?? mac.name); }}
                  >
                    Rename
                  </button>
                  <button
                    type="button"
                    className="sheet-text-btn sheet-text-btn--danger"
                    onClick={() => {
                      if (window.confirm(`Remove ${name} from this phone? You can add it again by scanning its code.`)) {
                        onChange(removeMac(macs, mac.url));
                      }
                    }}
                  >
                    Remove
                  </button>
                </div>
              ))}
            </div>
          );
        })}
        <button type="button" className="sheet-row sheet-action-row" onClick={() => setScanning(true)}>Add a Mac</button>
        <button type="button" className="sheet-row sheet-action-row" aria-expanded={showPairing} onClick={() => setShowPairing((value) => !value)}>Paste a pairing link</button>
      </div>
      {!reachable && macs.length > 0 && <p className="group-foot">Can&apos;t reach any Mac. Is Tailscale on?</p>}
      {pairForm}
      <div className="ios-section-title">Alerts</div>
      <div className="ios-group">
        <div className="sheet-row">
          <span className="sheet-row-label">Alerts</span>
          <Switch checked={alertsOn} label="Alerts" onChange={(on) => (on ? void turnOn() : setAlertsNote(ALERTS_OFF_NOTE))} />
        </div>
      </div>
      <p className="group-foot">Notifications from your Macs, for example when Claude Code finishes.</p>
      {!isStandalone() && <p className="group-foot">Open Mackl from your Home Screen to turn on alerts.</p>}
      {alertsNote && <p className="group-foot" role="status">{alertsNote}</p>}
      {scanner}
    </main>
  );
}
