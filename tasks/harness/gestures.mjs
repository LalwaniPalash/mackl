// Every documented touch gesture, checked by the exact messages the agent receives (dry agent, input.log).
// usage (from web/): node ../tasks/harness/gestures.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { readFileSync, existsSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const p = await ctx.newPage(); const errs = []; p.on('pageerror', (e) => errs.push(e.message));
await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.waitForTimeout(1000);

let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name} ${extra}`); if (!ok) failed++; };
const input = ['move', 'moveBy', 'down', 'up', 'click', 'scroll', 'key', 'text'];
const log = () => (existsSync(`${home}/input.log`) ? readFileSync(`${home}/input.log`, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l)).filter((m) => input.includes(m.t)) : []);
const cdp = await ctx.newCDPSession(p);
const touch = (type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) });
const X = 120, Y = 420;
const fingers = (n, x, y) => Array.from({ length: n }, (_, i) => [x + i * 45, y]);
const drag = async (n, dx, dy) => {
  await touch('touchStart', fingers(n, X, Y));
  for (let i = 1; i <= 10; i++) { await touch('touchMove', fingers(n, X + (dx * i) / 10, Y + (dy * i) / 10)); await p.waitForTimeout(12); }
  await touch('touchEnd', []);
};
const tap = async (n = 1) => { await touch('touchStart', fingers(n, X, Y)); await p.waitForTimeout(40); await touch('touchEnd', []); };
// Runs a gesture and returns what reached the agent: repeated messages of one kind are folded into one entry.
const run = async (gesture) => {
  const before = log().length; await gesture(); await p.waitForTimeout(700);
  const got = log().slice(before);
  return { got, kinds: got.map((m) => m.t).filter((t, i, a) => t !== a[i - 1]).join(',') };
};
const sum = (got, key) => got.reduce((n, m) => n + (m[key] ?? 0), 0);

let r = await run(() => tap());
check('tap = one left click', r.kinds === 'click' && r.got.length === 1 && r.got[0].b === 0 && r.got[0].n === 1, JSON.stringify(r.got));
r = await run(async () => { await tap(); await p.waitForTimeout(90); await tap(); });
check('double tap = one double click', r.got.length === 1 && r.got[0].t === 'click' && r.got[0].n === 2, JSON.stringify(r.got));
// Second touches that are not a double tap (a single tap acted as a double on the iPhone, 2026-12-20).
const clicks = (r) => r.got.filter((m) => m.t === 'click').map((m) => m.n).join();
const tapAt = async (x, hold = 40) => { await touch('touchStart', [[x, Y]]); await p.waitForTimeout(hold); await touch('touchEnd', []); };
r = await run(async () => { await tapAt(X); await p.waitForTimeout(90); await tapAt(X + 150); });
check('two quick taps far apart = two single clicks', clicks(r) === '1,1', JSON.stringify(r.got));
r = await run(async () => { await tapAt(X); await p.waitForTimeout(90); await tapAt(X, 500); });
check('tap, then a finger resting there = one single click', clicks(r) === '1' && r.got.length === 1, JSON.stringify(r.got));
// Same-task events with their own timestamps: what a busy phone or a re-touching fingertip delivers.
const synth = (steps) => p.evaluate(([steps, x, y]) => {
  const el = document.querySelector('.stream-viewport'); const t0 = performance.now();
  el.setPointerCapture = () => {}; el.releasePointerCapture = () => {};
  for (const [type, at] of steps) {
    const e = new PointerEvent(type, { bubbles: true, cancelable: true, pointerId: 77, pointerType: 'touch', isPrimary: true, clientX: x, clientY: y, buttons: type === 'pointerdown' ? 1 : 0 });
    Object.defineProperty(e, 'timeStamp', { value: t0 + at }); el.dispatchEvent(e);
  }
  delete el.setPointerCapture; delete el.releasePointerCapture;
}, [steps, X, Y]);
r = await run(() => synth([['pointerdown', 0], ['pointerup', 40], ['pointerdown', 52], ['pointerup', 80]]));
check('fingertip touching again after 12 ms = one single click', clicks(r) === '1', JSON.stringify(r.got));
r = await run(() => synth([['pointerdown', 0], ['pointerup', 40], ['pointerdown', 540], ['pointerup', 580]]));
check('two slow taps delivered late together = two single clicks', clicks(r) === '1,1', JSON.stringify(r.got));
r = await run(() => synth([['pointerdown', 0], ['pointerup', 40], ['pointerdown', 140], ['pointerup', 180]]));
check('a real double tap delivered late = one double click', clicks(r) === '2', JSON.stringify(r.got));
r = await run(async () => { await tap(); await p.waitForTimeout(90); await drag(2, 0, -120); });
check('tap, then a quick scroll = the click is not lost', clicks(r) === '1' && r.kinds === 'click,scroll', r.kinds);
r = await run(() => tap(2));
check('two-finger tap = right click', r.got.length === 1 && r.got[0].t === 'click' && r.got[0].b === 1, JSON.stringify(r.got));
r = await run(() => drag(1, 100, 40));
check('drag = the cursor moves the same way, no buttons', r.kinds === 'moveBy' && sum(r.got, 'dx') > 50 && sum(r.got, 'dy') > 20, `${r.kinds} dx=${sum(r.got, 'dx')}`);
r = await run(async () => { await tap(); await p.waitForTimeout(90); await drag(1, 100, 0); });
check('tap then drag = press, move, release', r.kinds === 'down,moveBy,up', r.kinds);
r = await run(() => drag(2, 0, -120));
const up = sum(r.got, 'dy');
check('two-finger drag = scroll only', r.kinds === 'scroll' && Math.abs(up) > 50, `${r.kinds} dy=${up}`);
r = await run(() => drag(2, 0, 120));
check('scrolling the other way is reversed', r.kinds === 'scroll' && Math.sign(sum(r.got, 'dy')) === -Math.sign(up), `dy=${sum(r.got, 'dy')}`);
for (const [name, dx, dy, code] of [['left', -100, 0, 'ArrowRight'], ['right', 100, 0, 'ArrowLeft'], ['up', 0, -120, 'ArrowUp'], ['down', 0, 120, 'ArrowDown']]) {
  r = await run(() => drag(3, dx, dy));
  check(`three-finger swipe ${name} = ctrl+${code}`, r.got.length === 2 && r.got.every((m) => m.t === 'key' && m.code === code && m.mods.join() === 'ctrl') && r.got[0].down && !r.got[1].down, JSON.stringify(r.got));
}
const width = () => p.locator('video').evaluate((v) => v.getBoundingClientRect().width);
const w0 = await width();
r = await run(async () => {
  await touch('touchStart', [[180, Y], [210, Y]]);
  for (let i = 1; i <= 10; i++) { await touch('touchMove', [[180 - i * 10, Y], [210 + i * 10, Y]]); await p.waitForTimeout(12); }
  await touch('touchEnd', []);
});
const w1 = await width();
check('pinch zooms the phone view and sends nothing', w1 > w0 * 1.3 && r.got.length === 0, `${w0.toFixed(0)} -> ${w1.toFixed(0)} ${r.kinds}`);

// Touch mode: the cursor goes to the finger.
await p.getByRole('button', { name: 'Open controls' }).click();
await p.getByText('Touch', { exact: true }).click();
await p.reload(); await p.locator('.mac-picker-item button').first().click(); // back to 1x zoom
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 }); await p.waitForTimeout(1000);
await p.getByRole('button', { name: 'Open controls' }).click(); await p.getByText('Touch', { exact: true }).click();
await p.locator('.sheet-overlay, .sheet-backdrop').first().click({ position: { x: 20, y: 20 } }).catch(() => {});
await p.waitForTimeout(600);
r = await run(() => tap());
check('touch mode: tap = move there, then click', r.kinds === 'move,click' && Math.abs(r.got[0].x - X / 390) < 0.03, JSON.stringify(r.got));
r = await run(() => drag(1, 100, 0));
check('touch mode: drag = press there, move, release', /^move,down,move,up$/.test(r.kinds), r.kinds);
check('no page errors', errs.length === 0, errs.join(' | '));
await b.close(); process.exit(failed ? 1 : 0);
