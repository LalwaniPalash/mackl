importScripts('/alerts-store.js');
const CACHE = 'mackl-push';
const URL_KEY = '/__mackl_url';
async function alerts() { return self.MacklAlerts.readAlerts(); }
async function save(alert) {
  const db = await self.MacklAlerts.openDb();
  const values = await alerts();
  self.MacklAlerts.addAlert(values, alert);
  return new Promise((resolve, reject) => {
    const tx = db.transaction('alerts', 'readwrite');
    tx.objectStore('alerts').put(values[alert.mac.id], alert.mac.id);
    tx.oncomplete = resolve;
    tx.onerror = () => reject(tx.error);
  });
}

// A fixed worker must take over at once: iOS rarely closes a Home Screen app, so a waiting worker could stay waiting.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('message', (event) => {
  if (event.data?.type !== 'mackl-url' || typeof event.data.url !== 'string') return;
  event.waitUntil(caches.open(CACHE).then((cache) => cache.put(URL_KEY, new Response(event.data.url))));
});

self.addEventListener('push', (event) => {
  let payload = {};
  try { payload = event.data?.json() ?? {}; } catch { /* malformed push */ }
  const mac = payload.mac ?? { id: 'unknown', name: 'Mac' };
  // Show first: iOS drops the subscription if pushes do not show a notification, so bookkeeping must never block it.
  const show = self.registration.showNotification(`${mac.name}: ${payload.title ?? 'Mackl'}`, {
    body: payload.body ?? '',
    tag: `mackl-${mac.id}`,
    data: payload,
  });
  const count = save({ ...payload, mac })
    .then(() => alerts())
    .then((values) => self.navigator.setAppBadge?.(self.MacklAlerts.total(values)))
    .catch(() => { /* badge/store are best effort */ });
  event.waitUntil(Promise.all([show, count]));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil((async () => {
    const clients = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const id = event.notification.data?.mac?.id ?? '';
    if (clients.length) { await clients[0].focus(); return clients[0].navigate(`/?mac=${encodeURIComponent(id)}`); }
    return self.clients.openWindow(`/?mac=${encodeURIComponent(id)}`);
  })());
});
