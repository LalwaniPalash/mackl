// Usage (from web/): node ../tasks/harness/hosted-extra.mjs <port-a> <home-a> <port-b> <home-b> <agent-b-pid>
// Agents need MACKL_APP_ORIGINS=http://127.0.0.1:<port-a> and MACKL_PUSH_DRY=1. B's Desktop gets a test file.
// Covers h1-hosted acceptance 3 (files over CORS), 4 (push signed with the phone's key), 6 (offline card), IndexedDB stores.
import { createRequire } from 'node:module';
import { readFileSync, existsSync, mkdirSync, writeFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [portA, homeA, portB, homeB, pidB] = process.argv.slice(2);
const token = (home) => readFileSync(`${home}/token`, 'utf8').trim();
const urlA = `http://127.0.0.1:${portA}`;
const urlB = `http://127.0.0.1:${portB}`;
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`); if (!ok) failed++; };

const fileName = `from-b-${Date.now()}.txt`;
const fileBytes = `bytes-of-b-${Date.now()}`;
mkdirSync(`${homeB}/Desktop`, { recursive: true });
writeFileSync(`${homeB}/Desktop/${fileName}`, fileBytes);

const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
// Chrome cannot hold a real Apple push subscription: fake getSubscription. Its applicationServerKey is the phone pub
// the app stored in IndexedDB (so the app must send vapid), created with the app's own vapidPair() via "Turn on alerts".
await ctx.addInitScript(() => {
  const b64 = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - s.length % 4) % 4)), (c) => c.charCodeAt(0));
  const url = (u8) => btoa(String.fromCharCode(...u8)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  let fake = null;
  window.__fakeSub = async () => {
    if (fake) return fake;
    const db = await self.MacklAlerts.openDb();
    const pair = await new Promise((r) => { const q = db.transaction('keys').objectStore('keys').get('vapid'); q.onsuccess = () => r(q.result); });
    if (!pair) return null;
    const client = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
    const p256dh = url(new Uint8Array(await crypto.subtle.exportKey('raw', client.publicKey)));
    const auth = url(crypto.getRandomValues(new Uint8Array(16)));
    const json = { endpoint: 'https://web.push.apple.com/fake-harness', keys: { p256dh, auth } };
    fake = { endpoint: json.endpoint, options: { applicationServerKey: b64(pair.pub).buffer }, toJSON: () => json, unsubscribe: async () => true };
    return fake;
  };
  PushManager.prototype.getSubscription = function () { return window.__fakeSub(); };
  PushManager.prototype.subscribe = function () { return window.__fakeSub(); };
  Notification.requestPermission = async () => 'granted';
});
const page = await ctx.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));

await page.goto(`${urlA}/#t=${token(homeA)}`);
await page.locator('.mac-picker-item').first().waitFor({ timeout: 10000 });
await page.getByRole('button', { name: 'Paste a pairing link' }).click();
await page.getByLabel('Pairing link for another Mac').fill(`${urlB}/#t=${token(homeB)}`);
await page.getByRole('button', { name: 'Add Mac' }).click();
await page.waitForFunction(() => document.querySelectorAll('.mac-picker-item').length === 2);

// IndexedDB: one db with both stores; "Turn on alerts" makes the phone pair, and it is stable.
await page.getByRole('switch', { name: 'Alerts' }).click();
await page.getByText('Alerts on').waitFor({ timeout: 5000 }).catch(() => {});
const idb = await page.evaluate(async () => {
  const db = await self.MacklAlerts.openDb();
  const get = () => new Promise((r) => { const q = db.transaction('keys').objectStore('keys').get('vapid'); q.onsuccess = () => r(q.result); });
  const one = await get(); const two = await get();
  return { stores: [...db.objectStoreNames].sort(), pub: one?.pub, same: one?.pub === two?.pub, version: db.version };
});
check('IndexedDB has alerts + keys stores', JSON.stringify(idb.stores) === '["alerts","keys"]', JSON.stringify(idb));
check('phone VAPID pair exists and is stable', Boolean(idb.pub) && idb.same);
check('"Turn on alerts" reports on', await page.getByText('Alerts on').count() === 1);

// (3) Files of B while the app is served from A: list + download over CORS, with B's token.
const files = await page.evaluate(async ([u, t, name]) => {
  const list = await fetch(`${u}/api/files`, { headers: { Authorization: `Bearer ${t}` } }).then((r) => r.json());
  const item = list.files.find((f) => f.name === name);
  const body = item ? await fetch(`${u}/api/file?dir=${item.dir}&name=${encodeURIComponent(name)}`, { headers: { Authorization: `Bearer ${t}` } }).then((r) => r.text()) : null;
  return { listed: Boolean(item), body };
}, [urlB, token(homeB), fileName]).catch((e) => ({ error: String(e) }));
check('B Desktop file listed from A origin', files.listed === true, JSON.stringify(files).slice(0, 120));
check('B file downloads with B bytes from A origin', files.body === fileBytes);
const evil = await fetch(`${urlB}/healthz`, { headers: { Origin: 'https://evil.example' } });
check('other origins get no Allow-Origin', !evil.headers.get('access-control-allow-origin'));

// (4) Open each Mac once so it receives sub + vapid, then notify each and read the dry push.log.
const openMac = async (index) => {
  await page.locator('.mac-picker-item').nth(index).locator('button').first().click();
  await page.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
  await page.waitForTimeout(1500);
  await page.getByRole('button', { name: 'Open controls' }).click();
  await page.waitForTimeout(400);
  await page.getByRole('button', { name: 'Disconnect' }).dispatchEvent('click');
  await page.locator('.mac-picker-item').first().waitFor();
};
await openMac(0);
await openMac(1);
for (const [port, home] of [[portA, homeA], [portB, homeB]]) {
  const health = await fetch(`http://127.0.0.1:${port}/healthz`).then((r) => r.json());
  const res = await fetch(`http://127.0.0.1:${port}/api/notify`, { method: 'POST', headers: { Authorization: `Bearer ${token(home)}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ title: 'Done', body: `from ${port}` }) });
  await new Promise((r) => setTimeout(r, 800));
  const lines = existsSync(`${home}/push.log`) ? readFileSync(`${home}/push.log`, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l)) : [];
  const last = lines.at(-1);
  check(`push on ${port}: notify ${res.status}, signed with phone pub`, res.ok && last?.k === idb.pub, `k=${last?.k?.slice(0, 12)} pub=${idb.pub?.slice(0, 12)}`);
  check(`push on ${port}: payload mac.id is that Mac`, last?.payload?.mac?.id === health.id && typeof last?.payload?.ts === 'number');
}

// (6) Kill B: its card shows Offline within 15 s.
process.kill(Number(pidB), 'SIGTERM');
const t0 = Date.now();
const offline = await page.locator('.mac-picker-item').nth(1).getByText('Offline').waitFor({ timeout: 15000 }).then(() => true).catch(() => false);
check('B card Offline within 15 s', offline, `${((Date.now() - t0) / 1000).toFixed(1)} s`);
check('no page errors', errors.length === 0, errors.join(' | '));
await browser.close();
process.exit(failed ? 1 : 0);
