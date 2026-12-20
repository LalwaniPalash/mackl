// Usage: node rotate.mjs <port> <MACKL_HOME>
// Rotation shake check: after landscape <-> portrait flips the handle must never sit outside the
// viewport (iOS refits the page to off-screen content, which fires resize again: a loop), and
// resize-driven work must settle instead of repeating.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, deviceScaleFactor: 3, isMobile: true, hasTouch: true });
const p = await ctx.newPage(); const errs = [];
p.on('pageerror', e => errs.push(e.message));
await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.waitForSelector('.mackl-handle');
await p.waitForTimeout(800);

// Sample the handle's box every frame for `ms` after a viewport change.
const sample = (ms) => p.evaluate((ms) => new Promise((done) => {
  const out = []; const t0 = performance.now();
  const tick = () => {
    const r = document.querySelector('.mackl-handle').getBoundingClientRect();
    out.push({ right: r.right, bottom: r.bottom, w: innerWidth, h: innerHeight });
    if (performance.now() - t0 < ms) requestAnimationFrame(tick); else done(out);
  };
  requestAnimationFrame(tick);
}), ms);

let fail = 0;
for (const [w, h] of [[390, 844], [844, 390], [390, 844]]) {
  await p.setViewportSize({ width: w, height: h });
  const s = await sample(400);
  const out = s.filter(f => f.right > f.w + 0.5 || f.bottom > f.h + 0.5);
  const last = s.at(-1);
  const ok = out.length === 0;
  if (!ok) fail++;
  console.log(`${ok ? 'PASS' : 'FAIL'} ${w}x${h}: ${out.length}/${s.length} frames off-screen; settled right=${last.right.toFixed(0)} bottom=${last.bottom.toFixed(0)}`);
}
console.log(errs.length ? `FAIL page errors: ${errs.join(' | ')}` : 'PASS no page errors');
await b.close();
process.exit(fail || errs.length ? 1 : 0);
