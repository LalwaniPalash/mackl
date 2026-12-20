// Usage (from web/): node sheet-scroll.mjs <port> <home>
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
const cdp = await ctx.newCDPSession(p);
const touch = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
await p.goto(`http://127.0.0.1:${port}/#t=${readFileSync(home + '/token', 'utf8').trim()}`);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.getByRole('button', { name: 'Open controls' }).click();
await p.waitForTimeout(800);
const box = await p.locator('.sheet-content').boundingBox();
const m = () => p.evaluate(() => { const els = [...document.querySelectorAll('.sheet-content, .sheet-scroll')]; return els.map((e) => ({ c: e.className, top: e.scrollTop, sh: e.scrollHeight, ch: e.clientHeight })); });
console.log('before', JSON.stringify(m && await m()), 'box', JSON.stringify(box));
// The longest status line must not push Disconnect out of the sheet (landscape, then a 375px phone).
const fits = () => p.evaluate(() => {
  document.querySelector('.sheet-header .status-line').firstChild.data = 'Connected · 60 fps · 120 ms · battery 100%, charging';
  const edge = document.querySelector('.sheet-scroll').getBoundingClientRect().right;
  return [...document.querySelectorAll('.sheet-header button, .sheet-header .status-line')].every((e) => { const r = document.createRange(); r.selectNodeContents(e); return r.getBoundingClientRect().right <= edge - 8; });
});
let header = await fits();
await p.setViewportSize({ width: 375, height: 667 }); await p.waitForTimeout(600); header = (await fits()) && header;
await p.setViewportSize({ width: 844, height: 390 }); await p.waitForTimeout(600);
console.log(header ? 'PASS Disconnect fits beside the longest status line' : 'FAIL Disconnect is cut off by the status line');
const x = box.x + box.width / 2, y0 = box.y + box.height - 40;
await touch('touchStart', x, y0);
for (let i = 1; i <= 10; i++) { await touch('touchMove', x, y0 - i * 20); await p.waitForTimeout(16); }
await touch('touchEnd');
await p.waitForTimeout(800);
const after = await m();
const open = await p.locator('.sheet-content').count();
console.log('after', JSON.stringify(after), 'sheet open', open);
const scrolled = after.some((e) => e.top > 50);
console.log(scrolled ? 'PASS sheet scrolls in landscape' : 'FAIL sheet does not scroll in landscape');
await b.close(); process.exit(scrolled && header ? 0 : 1);
