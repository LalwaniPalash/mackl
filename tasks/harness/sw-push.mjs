// Usage (from web/): node ../tasks/harness/sw-push.mjs <app url, e.g. http://127.0.0.1:47883/>
// Delivers two pushes to the app's service worker (CDP ServiceWorker.deliverPushMessage) and checks that each shows
// a notification and that the per-Mac alert store counts them. Chrome cannot receive Apple pushes; this covers
// everything after the push service hands the payload to the service worker.
import { createRequire } from 'node:module';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [url] = process.argv.slice(2);
const origin = new URL(url).origin;
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`); if (!ok) failed++; };
const within = (promise, ms) => Promise.race([promise, new Promise((resolve) => setTimeout(() => resolve('TIMEOUT'), ms))]);

const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await browser.newContext();
await ctx.grantPermissions(['notifications'], { origin });
const page = await ctx.newPage();
const cdp = await ctx.newCDPSession(page);
await cdp.send('ServiceWorker.enable');
let registrationId = null;
cdp.on('ServiceWorker.workerRegistrationUpdated', (e) => { for (const r of e.registrations) if (!r.isDeleted) registrationId = r.registrationId; });
await page.goto(url);
await page.evaluate(() => navigator.serviceWorker.ready);
await page.waitForTimeout(500);
const sw = ctx.serviceWorkers()[0];
check('service worker registered', Boolean(sw && registrationId !== null));

for (const n of [1, 2]) {
  const data = JSON.stringify({ title: `Done ${n}`, body: `body ${n}`, mac: { id: 'mac-a', name: 'Test Mac' }, ts: Date.now() });
  await cdp.send('ServiceWorker.deliverPushMessage', { origin, registrationId, data });
  await page.waitForTimeout(800);
  const titles = await within(page.evaluate(async () => (await (await navigator.serviceWorker.ready).getNotifications()).map((x) => x.title)), 3000);
  check(`push ${n} shows "Test Mac: Done ${n}"`, Array.isArray(titles) && titles.includes(`Test Mac: Done ${n}`), JSON.stringify(titles));
}
const store = await within(sw.evaluate(() => self.MacklAlerts.readAlerts()), 3000);
check('store counts 2 alerts for mac-a, newest first', store !== 'TIMEOUT' && store['mac-a']?.count === 2 && store['mac-a'].alerts[0].title === 'Done 2', JSON.stringify(store).slice(0, 160));
const fromPage = await within(page.evaluate(() => self.MacklAlerts.readAlerts().then((v) => v['mac-a']?.count)), 3000);
check('page reads the same store', fromPage === 2, String(fromPage));
await browser.close();
process.exit(failed ? 1 : 0);
