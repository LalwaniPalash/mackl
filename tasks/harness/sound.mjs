// Usage: node sound.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(home + '/token', 'utf8').trim();
const b = await chromium.launch({
  executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  args: ['--autoplay-policy=no-user-gesture-required'],
});
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
const errs = [];
p.on('pageerror', (error) => errs.push(error.message));
p.on('console', (message) => { if (message.type() === 'error') errs.push(message.text()); });
let failed = 0;
const check = (name, ok, extra = '') => { console.log((ok ? 'PASS ' : 'FAIL ') + name + (extra ? ' ' + extra : '')); if (!ok) failed++; };
const metric = () => p.evaluate(() => ({ ...window.__macklSound }));
const rising = async (field, ms = 3000) => {
  const before = (await metric())[field];
  await p.waitForFunction(({ key, value }) => (window.__macklSound?.[key] ?? 0) > value, { key: field, value: before }, { timeout: ms });
  return (await metric())[field];
};

await p.goto('http://127.0.0.1:' + port + '/#t=' + token);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.waitForTimeout(1000);
check('packets stay zero while sound is off', (await metric()).packets === 0);
await p.getByRole('button', { name: 'Open controls' }).click();
const soundSwitch = p.getByRole('switch', { name: 'Sound' });
const on = soundSwitch;
check('sound is supported', await on.isEnabled());
await on.click();
check('decoded audio rises', await p.waitForFunction(() => (window.__macklSound?.decoded ?? 0) > 50, null, { timeout: 3000 }).then(() => true, () => false));

const rateStart = await metric();
const videoStart = await p.locator('video').evaluate((video) => video.currentTime);
await p.waitForTimeout(3000);
const rateEnd = await metric();
const videoEnd = await p.locator('video').evaluate((video) => video.currentTime);
check('packet rate is 45..55 per second', (rateEnd.packets - rateStart.packets) / 3 >= 45 && (rateEnd.packets - rateStart.packets) / 3 <= 55, `rate=${((rateEnd.packets - rateStart.packets) / 3).toFixed(1)}`);
check('video advances while sound is on', videoEnd > videoStart, `delta=${(videoEnd - videoStart).toFixed(2)}`);
check('sequence numbers are at least 95% consecutive', (rateEnd.packets - rateStart.packets) > 0 && (rateEnd.gaps - rateStart.gaps) / (rateEnd.packets - rateStart.packets) <= 0.05, `gaps=${rateEnd.gaps - rateStart.gaps}`);
check('decoder has no errors', rateEnd.errors === 0, `errors=${rateEnd.errors}`);

const peak = await p.evaluate(async () => {
  const analyser = window.__macklSound.analyser;
  if (!analyser) return null;
  const values = new Float32Array(analyser.frequencyBinCount);
  await new Promise((resolve) => setTimeout(resolve, 100));
  analyser.getFloatFrequencyData(values);
  let index = 0;
  for (let i = 1; i < values.length; i++) if (values[i] > values[index]) index = i;
  return index * 48000 / analyser.fftSize;
});
check('audio is a 440 Hz sine', peak !== null && Math.abs(peak - 440) <= 30, 'peak=' + peak);

const beforeOff = (await metric()).packets;
await soundSwitch.click();
await p.waitForTimeout(1000);
const stoppedAt = (await metric()).packets;
await p.waitForTimeout(500);
check('packets stop after sound off', (await metric()).packets === stoppedAt, `inFlight=${stoppedAt - beforeOff}`);

await soundSwitch.click();
const beforeReconnect = (await metric()).decoded;
await ctx.setOffline(true);
await p.waitForTimeout(500);
await ctx.setOffline(false);
check('decoded audio rises after reconnect', await rising('decoded', 6000) > beforeReconnect);
check('no page errors', errs.length === 0, errs.slice(0, 3).join(' | '));
await b.close();
process.exit(failed ? 1 : 0);
