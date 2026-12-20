// Usage: node resume.mjs <port> <MACKL_HOME>
// iOS pauses the stream video (background, Low Power Mode); the video ignores touches, so its play
// button can't be tapped. A tap anywhere on the stream must resume it.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator(".mac-picker-item button").first().click();
await p.waitForFunction(() => { const v = document.querySelector('video'); return v?.videoWidth > 0 && !v.paused; }, null, { timeout: 15000 });
await p.evaluate(() => document.querySelector('video').pause());
await p.touchscreen.tap(420, 200);
const ok = await p.waitForFunction(() => !document.querySelector('video').paused, null, { timeout: 3000 }).then(() => true, () => false);
console.log(`${ok ? 'PASS' : 'FAIL'} tap resumes a paused stream`);
await b.close();
process.exit(ok ? 0 : 1);
