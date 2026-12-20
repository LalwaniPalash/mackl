// Installed agent, view + sound + cursor only. A filter in the page drops every other message (no clicks, keys, terminal).
// usage (from web/): node ../tasks/harness/live.mjs [hosted app url; default is the agent's own copy of the app]
// ponytail: connects as the one phone, so it refuses to run while a phone is on
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const home = process.env.HOME + '/Library/Application Support/Mackl';
const status = () => JSON.parse(readFileSync(home + '/status.json', 'utf8'));
if (status().state !== 'idle') { console.log('FAIL a phone is connected; not touching it'); process.exit(1); }
const token = readFileSync(home + '/token', 'utf8').trim();
const link = `${status().pairingURL}#t=${token}`;
const url = process.argv[2] ? `${process.argv[2]}/#add=${encodeURIComponent(link)}` : link;
let failed = 0;
const check = (name, ok, extra = '') => { console.log((ok ? 'PASS ' : 'FAIL ') + name + ' ' + extra); if (!ok) failed++; };
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', args: ['--autoplay-policy=no-user-gesture-required'] });
try {
  const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, isMobile: true, hasTouch: true });
  // Chrome asks before a public site may reach a tailnet address; headless refuses by itself. Safari has no such prompt.
  if (process.argv[2]) await ctx.grantPermissions(['local-network-access'], { origin: process.argv[2] });
  await ctx.addInitScript(() => {
    window.__sent = []; window.__dropped = []; window.__cursor = null;
    const send = RTCDataChannel.prototype.send;
    RTCDataChannel.prototype.send = function (data) {
      let t; try { t = JSON.parse(data).t; } catch { /* binary: dropped */ }
      const ok = this.label !== 'term' && ['audio', 'move', 'moveBy'].includes(t);
      (ok ? window.__sent : window.__dropped).push(t ?? 'binary');
      if (ok) send.call(this, data);
    };
    const O = window.RTCPeerConnection;
    window.RTCPeerConnection = class extends O {
      constructor(...a) {
        super(...a); window.__pc = this;
        this.addEventListener('datachannel', (e) => e.channel.addEventListener('message', (m) => {
          try { const s = JSON.parse(m.data); if (s.t === 'status') window.__cursor = s.cursor; } catch { /* audio */ }
        }));
      }
    };
  });
  const p = await ctx.newPage(); const errs = [];
  p.on('pageerror', (e) => errs.push(e.message));
  await p.goto(url);
  if (process.argv[2]) await p.getByRole('dialog').getByRole('button', { name: 'Add Mac' }).click();
  const card = p.locator('.mac-picker-item button').first();
  await card.click({ timeout: 10000 }).catch(() => {}); // one saved Mac may open by itself
  const live = await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 20000 }).then(() => true, () => false);
  check('video has a size', live, live ? await p.evaluate(() => { const v = document.querySelector('video'); return v.videoWidth + 'x' + v.videoHeight; }) : (await p.locator('body').innerText()).replace(/\s+/g, ' ').slice(0, 200));
  if (live) {
    const frames = () => p.evaluate(async () => { for (const s of (await window.__pc.getStats()).values()) if (s.type === 'inbound-rtp' && s.kind === 'video') return s.framesDecoded; return 0; });
    const brightness = await p.evaluate(() => { const v = document.querySelector('video'); const c = document.createElement('canvas'); c.width = 64; c.height = 40; const g = c.getContext('2d'); g.drawImage(v, 0, 0, 64, 40); const d = g.getImageData(0, 0, 64, 40).data; let lo = 255, hi = 0; for (let i = 0; i < d.length; i += 4) { const y = (d[i] + d[i + 1] + d[i + 2]) / 3; lo = Math.min(lo, y); hi = Math.max(hi, y); } return [lo, hi]; });
    check('picture is not blank', brightness[1] - brightness[0] > 20, brightness.map(Math.round).join('..'));

    const cdp = await ctx.newCDPSession(p);
    const touch = (type, x, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y }] });
    const drag = async (dir) => { await touch('touchStart', 400, 200); for (let i = 1; i <= 12; i++) { await touch('touchMove', 400 + dir * i * 8, 200); await p.waitForTimeout(16); } await touch('touchEnd'); await p.waitForTimeout(2500); return p.evaluate(() => window.__cursor); };
    await p.waitForFunction(() => window.__cursor, null, { timeout: 5000 }).catch(() => {});
    const c0 = await p.evaluate(() => window.__cursor);
    const f0 = await frames();
    const dir = c0 && c0.x > 0.6 ? -1 : 1; // status.cursor is a 0..1 fraction of the screen
    const c1 = await drag(dir), c2 = await drag(-dir);
    check('the real cursor moves and comes back', c0 && c1 && (c1.x - c0.x) * dir > 0.05 && Math.abs(c2.x - c0.x) < 0.02, JSON.stringify([c0, c1, c2]));
    check('new frames arrive while it moves', (await frames()) - f0 > 5, `frames=${(await frames()) - f0}`);

    await p.getByRole('button', { name: 'Open controls' }).click();
    const sound = p.getByRole('switch', { name: 'Sound' });
    await sound.click();
    const on = await p.waitForFunction(() => (window.__macklSound?.decoded ?? 0) > 50, null, { timeout: 8000 }).then(() => true, () => false);
    const a = await p.evaluate(() => ({ ...window.__macklSound })); await p.waitForTimeout(4000);
    const z = await p.evaluate(() => ({ ...window.__macklSound }));
    check('sound packets decode at 45..55 per second', on && (z.packets - a.packets) / 4 >= 45 && (z.packets - a.packets) / 4 <= 55, `rate=${(z.packets - a.packets) / 4} gaps=${z.gaps - a.gaps} errors=${z.errors}`);
    await sound.click(); await p.waitForTimeout(1000);
    const q = await p.evaluate(() => window.__macklSound.packets); await p.waitForTimeout(1500);
    check('sound stops when switched off', (await p.evaluate(() => window.__macklSound.packets)) === q);
  }
  const sent = await p.evaluate(() => [[...new Set(window.__sent)], [...new Set(window.__dropped)]]);
  check('only sound and cursor messages were sent', sent[0].every((t) => ['audio', 'move', 'moveBy'].includes(t)), `sent=${sent[0]} dropped=${sent[1]}`);
  check('no page errors', errs.length === 0, errs.join(' | '));
} finally { await b.close(); }
await new Promise((r) => setTimeout(r, 12000));
check('agent is idle again', status().state === 'idle', status().state);
process.exit(failed ? 1 : 0);
