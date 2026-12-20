// Installed agent, lid open: the Mac's screen goes dark; connecting wakes it, and a live session survives it.
// usage (from web/): node ../tasks/harness/dark-screen.mjs   -- turns the screen off twice and LOCKS the Mac. Moves the cursor once; a filter drops every other input.
import { createRequire } from 'node:module';
import { execSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const home = `${process.env.HOME}/Library/Application Support/Mackl`;
const sh = (c) => execSync(c, { encoding: 'utf8' });
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
if (!sh('ioreg -r -k AppleClamshellState -d 1').includes('"AppleClamshellState" = No')) { console.log('FAIL open the lid first'); process.exit(1); }
if (JSON.parse(readFileSync(`${home}/status.json`, 'utf8')).state !== 'idle') { console.log('FAIL a phone is connected'); process.exit(1); }
const active = () => Number(sh(`python3 -c "import ctypes,ctypes.util as u; c=ctypes.CDLL(u.find_library('CoreGraphics')); n=ctypes.c_uint32(); c.CGGetActiveDisplayList(0,None,ctypes.byref(n)); print(n.value)"`));
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name} ${extra}`); if (!ok) failed++; };
const dark = async (name) => { sh('pmset displaysleepnow'); await wait(6000); const n = active(); check(name, n === 0, `active displays ${n}`); };
await dark('screen is dark before connecting');
if (failed) { console.log('something woke the screen (a phone, the mouse): run it again'); process.exit(1); }
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
try {
  const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, isMobile: true, hasTouch: true });
  await ctx.addInitScript(() => {
    const send = RTCDataChannel.prototype.send;
    RTCDataChannel.prototype.send = function (data) {
      let t; try { t = JSON.parse(data).t; } catch { /* binary: dropped */ }
      if (this.label !== 'term' && ['move', 'moveBy'].includes(t)) send.call(this, data);
    };
  });
  const p = await ctx.newPage();
  const cdp = await ctx.newCDPSession(p);
  const touch = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
  await p.goto(`http://127.0.0.1:47800/#t=${readFileSync(`${home}/token`, 'utf8').trim()}`);
  const t0 = Date.now();
  await p.locator('.mac-picker-item button').first().click();
  const live = await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 }).then(() => true, () => false);
  check('connecting wakes the screen and shows it', live, `${Date.now() - t0} ms`);
  if (!live) { // still test the mid-session part, from a session that is really live
    sh('caffeinate -u -t 1');
    await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 20000 });
  }
  const frames = () => p.evaluate(() => document.querySelector('video')?.getVideoPlaybackQuality().totalVideoFrames ?? 0);
  await wait(3000);
  await dark('screen is dark again mid-session');
  const f0 = await frames();
  await touch('touchStart', 400, 200);
  for (let i = 1; i <= 12; i++) { await touch('touchMove', 400 + i * 8, 200); await wait(16); }
  await touch('touchEnd');
  await wait(8000);
  check('a finger drag turns the screen back on', active() > 0);
  if (active() === 0) { sh('caffeinate -u -t 1'); await wait(8000); } // still test the video part
  const f1 = await frames();
  check('video resumes when the screen comes back', f1 - f0 > 5, `${f1 - f0} frames`);
} finally { await b.close(); }
process.exit(failed ? 1 : 0);
