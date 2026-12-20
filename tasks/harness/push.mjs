// Usage: node push.mjs <port> <MACKL_HOME>
// Alerts button must enable (VAPID key arrives on the input channel), and tapping it must subscribe or show an error.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
const origin = `http://127.0.0.1:${port}`;
await ctx.grantPermissions(['notifications'], { origin });
// Pretend to be a Home Screen app (iOS sets navigator.standalone).
await ctx.addInitScript(() => Object.defineProperty(Navigator.prototype, 'standalone', { get: () => true }));
const p = await ctx.newPage();
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`); if (!ok) failed++; };
await p.goto(`${origin}/#t=${token}`);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.getByRole('button', { name: 'Open controls' }).click();
const turnOn = p.getByRole('switch', { name: 'Alerts' });
const enabled = await p.waitForFunction(() => document.querySelector('[role=switch][aria-label="Alerts"]')?.disabled === false, null, { timeout: 5000 }).then(() => true, () => false);
check('Alerts button enabled (vapid key received)', enabled);
if (enabled) {
  await turnOn.click();
  await p.waitForTimeout(3000);
  const note = (await p.locator('.sheet-clip-note').allTextContents()).filter((t) => /alerts|Notifications/.test(t));
  // Headless Chrome has no push service, so a push-service error is fine; a rejected key is not.
  check('VAPID key accepted by subscribe', !note.some((t) => /applicationServerKey/.test(t)), JSON.stringify(note));
  const sub = await p.evaluate(async () => !!(await (await navigator.serviceWorker.ready).pushManager.getSubscription()));
  console.log(`info: subscribed=${sub}`);
}
await b.close();
process.exit(failed ? 1 : 0);
