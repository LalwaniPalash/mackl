// Usage: node e2e.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { readFileSync, existsSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const O = (process.env.SHOTS ?? '/tmp') + '';
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const p = await ctx.newPage(); const errs = []; const cspViolations = [];
p.on('pageerror', e => errs.push('pageerror: ' + e.message));
p.on('console', m => { if (m.type() === 'error') errs.push(m.text().slice(0, 160)); });
p.on('securitypolicyviolation', e => cspViolations.push(`${e.violatedDirective}: ${e.blockedURI}`));
await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator(".mac-picker-item button").first().click();
const ok = await p.waitForFunction(() => { const v = document.querySelector('video'); return v && v.videoWidth > 0 && !v.paused; }, null, { timeout: 15000 }).then(() => true, () => false);
const dims = await p.evaluate(() => { const v = document.querySelector('video'); return v ? `${v.videoWidth}x${v.videoHeight}` : 'none'; });
console.log('video playing:', ok, dims);
await p.waitForTimeout(2500);
await p.screenshot({ path: `${O}/e2e-live.png` });
console.log('status line:', (await p.locator('body').innerText()).replace(/\s+/g, ' ').slice(0, 200));
// trackpad tap -> click; drag -> moveBy
await p.touchscreen.tap(420, 200);
await p.waitForTimeout(400);
const cdp = await ctx.newCDPSession(p);
const tp = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
await tp('touchStart', 300, 200); for (let i = 1; i <= 10; i++) await tp('touchMove', 300 + i * 8, 200 + i * 3); await tp('touchEnd');
await p.waitForTimeout(600);
const log = existsSync(`${home}/input.log`) ? readFileSync(`${home}/input.log`, 'utf8').trim().split('\n') : [];
const kinds = {}; for (const l of log) { try { const t = JSON.parse(l).t; kinds[t] = (kinds[t] || 0) + 1; } catch { kinds.bad = (kinds.bad || 0) + 1; } }
console.log('input.log kinds:', JSON.stringify(kinds));
console.log('video after 8s:', await p.evaluate(() => { const v = document.querySelector('video'); return v.videoWidth + 'x' + v.videoHeight; }));
console.log('errors:', errs.length ? errs.slice(0, 5).join(' | ') : 'none');
console.log('CSP violations:', cspViolations.length ? cspViolations.join(' | ') : 'none');
if (!ok || !kinds.click || !kinds.moveBy || kinds.bad || errs.length || cspViolations.length) { console.log('FAIL e2e: need video, a click, cursor moves and no errors'); process.exitCode = 1; }
await b.close();
