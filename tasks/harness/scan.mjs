// Add a Mac by scanning: a real pairing code, tilted, is played to the app as its camera picture.
// usage (from web/): node ../tasks/harness/scan.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const origin = `http://127.0.0.1:${port}`;
const link = `${origin}/#t=${readFileSync(`${home}/token`, 'utf8').trim()}`;
const dir = mkdtempSync(`${tmpdir()}/mackl-scan-`);
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name} ${extra}`); if (!ok) failed++; };

/** A 1280x720 camera picture: the code on a white card, turned 8 degrees, on a grey desk. */
const picture = (text, file) => {
  const rows = execFileSync('swift', [new URL('qr.swift', import.meta.url).pathname, text], { encoding: 'utf8' }).trim().split('\n');
  const [w, h, n, size, a] = [1280, 720, rows.length, 400, (8 * Math.PI) / 180];
  const y = Buffer.alloc(w * h, 90);
  for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) {
    const [dx, dy] = [i - w / 2, j - h / 2];
    const u = Math.floor(((dx * Math.cos(a) + dy * Math.sin(a)) / size + 0.5) * n);
    const v = Math.floor(((dy * Math.cos(a) - dx * Math.sin(a)) / size + 0.5) * n);
    if (u >= -4 && v >= -4 && u < n + 4 && v < n + 4) y[j * w + i] = rows[v]?.[u] === '1' ? 30 : 225;
  }
  const frame = Buffer.concat([Buffer.from('FRAME\n'), y, Buffer.alloc((w * h) / 2, 128)]);
  writeFileSync(`${dir}/${file}`, Buffer.concat([Buffer.from(`YUV4MPEG2 W${w} H${h} F10:1 Ip A1:1 C420jpeg\n`), frame, frame]));
  return `${dir}/${file}`;
};
const open = async (camera, allow = true) => {
  const b = await chromium.launch({
    executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    args: ['--use-fake-device-for-media-stream', `--use-file-for-fake-video-capture=${camera}`],
  });
  const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, permissions: allow ? ['camera'] : [] });
  await ctx.addInitScript(() => {
    window.__tracks = [];
    const ask = navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);
    navigator.mediaDevices.getUserMedia = async (c) => { const s = await ask(c); window.__tracks.push(...s.getTracks()); return s; };
  });
  const p = await ctx.newPage(); const errs = []; p.on('pageerror', (e) => errs.push(e.message));
  return { b, p, errs };
};
const off = (p) => p.evaluate(() => window.__tracks.length > 0 && window.__tracks.every((t) => t.readyState === 'ended'));
const shot = (p, name) => process.env.SHOTS && p.screenshot({ path: `${process.env.SHOTS}/scan-${name}.png` });

const good = picture(`https://mackl.palashlalwani.com/#add=${encodeURIComponent(link)}`, 'good.y4m');
let { b, p, errs } = await open(good);
await p.goto(`${origin}/`);
await shot(p, 'intro');
await p.getByRole('button', { name: 'Scan the code' }).click();
const t0 = Date.now();
const ask = p.getByRole('dialog', { name: 'Add Mac' });
const found = await ask.waitFor({ timeout: 15000 }).then(() => true, () => false);
check('the code is read and the app asks before adding', found, `${Date.now() - t0} ms`);
if (found) {
  check('camera is off after the scan', await off(p));
  check('nothing is stored before the answer', await p.locator('.mac-picker-item').count() === 0);
  await ask.getByRole('button', { name: 'Add Mac' }).click();
  check('the Mac is added', await p.locator('.mac-picker-item').count() === 1);
  check('the link is in the URL for Add to Home Screen', new URLSearchParams(new URL(p.url()).hash.slice(1)).get('add') === link);
  await shot(p, 'macs');
  await p.locator('.mac-picker-item button').first().click();
  check('the scanned Mac streams', await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 }).then(() => true, () => false));
}
check('no page errors', errs.length === 0, errs.join(' | '));
await b.close();

({ b, p, errs } = await open(picture('https://example.com/menu', 'other.y4m')));
await p.goto(link);
await p.getByRole('button', { name: 'Add a Mac' }).click();
check('another QR code says so and adds nothing', await p.getByText('That is not a Mackl code').waitFor({ timeout: 15000 }).then(() => true, () => false));
await shot(p, 'wrong-code');
await p.getByRole('button', { name: 'Cancel' }).click();
check('Cancel closes the scanner and turns the camera off', await off(p) && await p.locator('.scan-screen').count() === 0);
await b.close();

({ b, p, errs } = await open(good, false));
await p.goto(link);
await p.getByRole('button', { name: 'Add a Mac' }).click();
check('camera not allowed: says what to do', await p.getByText('may not use the camera').waitFor({ timeout: 10000 }).then(() => true, () => false));
await shot(p, 'denied');
await b.close();
process.exit(failed ? 1 : 0);
