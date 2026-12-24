const keyName = 'vapid';
export type VapidPair = { pub: string; priv: string };
export interface MacAlerts { count: number; alerts: { title: string; body: string; ts: number }[] }
type AlertStore = {
  openDb: () => Promise<IDBDatabase>;
  readAlerts: () => Promise<Record<string, MacAlerts>>;
  total: (db: Record<string, MacAlerts>) => number;
};
const alertStore = () => (self as unknown as { MacklAlerts: AlertStore }).MacklAlerts;

/** Per-Mac alert counts + last 3, written by the service worker (public/alerts-store.js). */
export const readAlerts = (): Promise<Record<string, MacAlerts>> => alertStore().readAlerts();

export const ALERTS_OFF_NOTE = "To turn alerts off, open your phone's notification settings for Mackl.";

/** True when opened from the iPhone Home Screen; iOS only allows web push there. */
export const isStandalone = (): boolean =>
  window.matchMedia('(display-mode: standalone)').matches ||
  (window.navigator as Navigator & { standalone?: boolean }).standalone === true;

export async function vapidPair(): Promise<VapidPair> {
  const db = await alertStore().openDb();
  const saved = await new Promise<VapidPair | undefined>((resolve, reject) => {
    const request = db.transaction('keys').objectStore('keys').get(keyName);
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  if (saved) return saved;
  const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']) as CryptoKeyPair;
  const jwk = await crypto.subtle.exportKey('jwk', pair.privateKey);
  const pub = await crypto.subtle.exportKey('raw', pair.publicKey);
  const value = {
    pub: btoa(String.fromCharCode(...new Uint8Array(pub))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''),
    priv: jwk.d!,
  };
  await new Promise<void>((resolve, reject) => {
    const request = db.transaction('keys', 'readwrite').objectStore('keys').put(value, keyName);
    request.onsuccess = () => resolve();
    request.onerror = () => reject(request.error);
  });
  return value;
}

function sameKey(subscription: PushSubscription, pub: string): boolean {
  const encoded = pub.replace(/-/g, '+').replace(/_/g, '/');
  const padded = encoded + '='.repeat((4 - encoded.length % 4) % 4);
  const expected = Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
  const actual = new Uint8Array(subscription.options.applicationServerKey ?? new ArrayBuffer(0));
  return actual.length === expected.length && actual.every((value, index) => value === expected[index]);
}

export async function turnOnAlerts(): Promise<PushSubscriptionJSON> {
  const permission = await Notification.requestPermission();
  if (permission !== 'granted') throw new Error("Notifications are blocked. Allow them in your phone's notification settings for Mackl");
  const registration = await navigator.serviceWorker.ready;
  const pair = await vapidPair();
  let subscription = await registration.pushManager.getSubscription();
  if (subscription && !sameKey(subscription, pair.pub)) {
    await subscription.unsubscribe();
    subscription = null;
  }
  if (!subscription) {
    const encoded = pair.pub.replace(/-/g, '+').replace(/_/g, '/');
    const padded = encoded + '='.repeat((4 - encoded.length % 4) % 4);
    subscription = await registration.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: Uint8Array.from(atob(padded), (c) => c.charCodeAt(0)),
    });
  }
  return subscription.toJSON();
}

export async function clearMacAlerts(id: string): Promise<void> {
  const db = await alertStore().openDb();
  await new Promise<void>((resolve) => {
    const tx = db.transaction('alerts', 'readwrite');
    const store = tx.objectStore('alerts');
    const request = store.get(id);
    request.onsuccess = () => {
      if (request.result) {
        request.result.count = 0;
        store.put(request.result, id);
      }
    };
    tx.oncomplete = () => resolve();
    tx.onerror = () => resolve();
  });
  const values = await alertStore().readAlerts();
  const badge = alertStore().total(values);
  const nav = navigator as Navigator & {
    setAppBadge?: (value: number) => Promise<void>;
    clearAppBadge?: () => Promise<void>;
  };
  if (badge) await nav.setAppBadge?.(badge); else await nav.clearAppBadge?.();
}
