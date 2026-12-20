// Usage (from web/): node ../tasks/harness/session-owner.mjs <port> <MACKL_HOME>
// M-01: an older socket closing must not end the newer session. Socket A authenticates first, browser B takes over,
// A closes; B's video must keep advancing and status.json must stay "connected".
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`); if (!ok) failed++; };

const a = new WebSocket(`ws://127.0.0.1:${port}/ws`);
await new Promise((resolve, reject) => { a.onopen = resolve; a.onerror = reject; });
a.send(JSON.stringify({ type: 'hello', token, client: { ua: 'socket-a' } }));
await new Promise((resolve) => { a.onmessage = resolve; });

const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const page = await browser.newPage({ viewport: { width: 844, height: 390 }, isMobile: true, hasTouch: true });
await page.goto(`http://127.0.0.1:${port}/#t=${token}`);
await page.locator('.mac-picker-item button').first().click();
await page.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });

a.close();
await new Promise((r) => setTimeout(r, 1500));
const t0 = await page.evaluate(() => document.querySelector('video').currentTime);
await new Promise((r) => setTimeout(r, 3000));
const t1 = await page.evaluate(() => document.querySelector('video').currentTime);
const state = JSON.parse(readFileSync(`${home}/status.json`, 'utf8')).state;
check('B video keeps playing after A closes', t1 - t0 > 2, `${(t1 - t0).toFixed(2)} s in 3 s`);
check('status stays connected', state === 'connected', state);
const clicks = () => { try { return readFileSync(`${home}/input.log`, 'utf8').split('\n').filter((l) => l.includes('"click"')).length; } catch { return 0; } };
const before = clicks();
await page.touchscreen.tap(422, 195);
await new Promise((r) => setTimeout(r, 1000));
check('B input still reaches the Mac', clicks() === before + 1, `clicks ${before} -> ${clicks()}`);
await browser.close();
process.exit(failed ? 1 : 0);
