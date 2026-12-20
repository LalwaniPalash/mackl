export interface Mac {
  name: string;
  url: string;
  token: string;
  id?: string;
  nickname?: string;
  protocol?: number;
  alerts?: 'rejected';
}

const MACS_KEY = 'mackl.macs';
const SELECTED_MAC_KEY = 'mackl.selectedMac';

function readStorage(key: string): string | null {
  try { return window.localStorage.getItem(key); } catch { return null; }
}

function writeStorage(key: string, value: string): void {
  try { window.localStorage.setItem(key, value); } catch { /* Ignore storage restrictions. */ }
}

function validOrigin(value: string): boolean {
  try {
    const url = new URL(value);
    return url.pathname === '/' && url.search === '' &&
      (url.protocol === 'https:' || (url.protocol === 'http:' && url.hostname === '127.0.0.1'));
  } catch { return false; }
}

/** Takes the Mac's own link or the one in its QR code, which carries that link in #add=. */
export function parsePairingLink(value: string): Omit<Mac, 'name'> | null {
  try {
    const outer = new URL(value.trim());
    const url = new URL(new URLSearchParams(outer.hash.slice(1)).get('add') ?? outer);
    const token = new URLSearchParams(url.hash.slice(1)).get('t');
    if (!validOrigin(url.origin) || !token || !/^[0-9a-f]{64}$/i.test(token)) return null;
    return { url: url.origin, token };
  } catch { return null; }
}

export function readMacs(): Mac[] {
  try {
    const value = JSON.parse(readStorage(MACS_KEY) ?? '[]') as unknown;
    if (!Array.isArray(value)) return [];
    return value.filter((item): item is Mac =>
      !!item && typeof item === 'object' && typeof (item as Mac).name === 'string' &&
      validOrigin((item as Mac).url) && /^[0-9a-f]{64}$/i.test((item as Mac).token));
  } catch { return []; }
}

export function writeMacs(macs: Mac[]): void {
  writeStorage(MACS_KEY, JSON.stringify(macs));
}

export function ensureServingMac(token: string | null): Mac[] {
  const macs = readMacs();
  if (!token || !/^[0-9a-f]{64}$/i.test(token)) return macs;
  const url = window.location.origin;
  const existing = macs.find((mac) => mac.url === url);
  if (existing) {
    if (existing.token === token) return macs;
    const next = macs.map((mac) => mac.url === url ? { ...mac, token } : mac);
    writeMacs(next);
    return next;
  }
  const serving = { name: window.location.hostname || 'Mac', url, token };
  const next = [...macs, serving];
  writeMacs(next);
  return next;
}

export function selectedMacUrl(): string | null { return readStorage(SELECTED_MAC_KEY); }
export function selectMac(url: string): void { writeStorage(SELECTED_MAC_KEY, url); }

export function addMac(macs: Mac[], pairing: Omit<Mac, 'name'>): Mac[] {
  const next = macs.some((mac) => mac.url === pairing.url)
    ? macs.map((mac) => mac.url === pairing.url ? { ...mac, token: pairing.token } : mac)
    : [...macs, { ...pairing, name: new URL(pairing.url).hostname || 'Mac' }];
  writeMacs(next);
  return next;
}

export function renameMac(macs: Mac[], url: string, name: string): Mac[] {
  const next = macs.map((mac) => mac.url === url ? { ...mac, nickname: name, name } : mac);
  writeMacs(next);
  return next;
}

/** Applies facts the Mac reported (id, protocol, alerts). Returns the same array when nothing changed. */
export function patchMac(macs: Mac[], url: string, patch: Partial<Pick<Mac, 'id' | 'protocol' | 'alerts'>>): Mac[] {
  const changed = macs.some((mac) => mac.url === url
    && (Object.keys(patch) as (keyof typeof patch)[]).some((key) => mac[key] !== patch[key]));
  if (!changed) return macs;
  const next = macs.map((mac) => mac.url === url ? { ...mac, ...patch } : mac);
  writeMacs(next);
  return next;
}

export function removeMac(macs: Mac[], url: string): Mac[] {
  const next = macs.filter((mac) => mac.url !== url);
  writeMacs(next);
  return next;
}
