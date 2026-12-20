import { createRequire } from 'node:module';
import { readFileSync, existsSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 844, height: 390 }, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
const fail = (message) => { console.log(`FAIL ${message}`); process.exitCode = 1; };
try {
  await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
  await p.locator('.mac-picker-item button').first().click();
  await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
  await p.getByRole('button', { name: 'Open controls' }).click();
  // Touch mode: a tap sends an absolute `move` (trackpad mode clicks at the current cursor).
  await p.getByRole('radio', { name: 'Touch' }).click();
  await p.getByRole('button', { name: 'Whole screen' }).click();
  await p.getByRole('button', { name: 'FakeApp — Left' }).waitFor();
  await p.getByRole('button', { name: 'FakeApp — Right' }).waitFor();
  console.log('PASS picker lists Left + Right');
  await p.getByRole('button', { name: 'FakeApp — Right' }).click();
  await p.waitForFunction(() => document.querySelector('.mackl-app')?.dataset.sourceWindow === '2');
  const raised = existsSync(`${home}/input.log`) && readFileSync(`${home}/input.log`, 'utf8').split('\n').some((line) => line.includes('"raised":2'));
  if (!raised) fail('Right source did not raise window 2'); else console.log('PASS Right source raised window 2');
  // The status can arrive before the first frame at the new size.
  await p.waitForFunction(() => document.querySelector('video')?.videoWidth === 400, null, { timeout: 5000 }).catch(() => {});
  const rightSize = await p.evaluate(() => { const v = document.querySelector('video'); return [v.videoWidth, v.videoHeight]; });
  if (rightSize[0] !== 400 || Math.abs(rightSize[0] / rightSize[1] - 4 / 3) > 0.01) fail(`right video size ${rightSize.join('x')}`);
  else console.log(`PASS Right source status and video ${rightSize.join('x')}`);
  await p.waitForTimeout(800); // sheet closes
  await p.touchscreen.tap(422, 195);
  await p.waitForTimeout(600);
  const lines = existsSync(`${home}/input.log`) ? readFileSync(`${home}/input.log`, 'utf8').trim().split('\n') : [];
  const mapped = lines.map((line) => JSON.parse(line).mapped).filter(Boolean);
  if (!mapped.some((m) => m.x === 900 && m.y === 450)) fail(`center tap mapping missing ${JSON.stringify(mapped)}`);
  else console.log('PASS center tap mapped to 900,450');
  await p.getByRole('button', { name: 'Open controls' }).click();
  await p.getByRole('radio', { name: 'Trackpad' }).click();
  await p.keyboard.press('Escape');
  for (let i = 0; i < 4; i++) { await p.mouse.move(100, 195); await p.mouse.down(); await p.mouse.move(843, 195, { steps: 10 }); await p.mouse.up(); await p.waitForTimeout(100); }
  await p.waitForTimeout(300);
  const mappedAfterDrag = readFileSync(`${home}/input.log`, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line).mapped).filter(Boolean);
  const lastMapped = mappedAfterDrag.at(-1);
  if (!lastMapped || lastMapped.x !== 1100) fail(`trackpad escaped Right frame: ${JSON.stringify(lastMapped)}`);
  else console.log(`PASS trackpad stays in Right frame at ${lastMapped.x}`);
  await p.getByRole('button', { name: 'Open controls' }).click();
  await p.getByRole('button', { name: 'Right' }).click();
  await p.locator('.window-picker').getByRole('button', { name: 'Whole screen' }).click();
  await p.waitForFunction(() => document.querySelector('.mackl-app')?.dataset.sourceWindow === '');
  await p.waitForFunction(() => document.querySelector('video')?.videoWidth === 1440);
  const wholeSize = await p.evaluate(() => { const v = document.querySelector('video'); return [v.videoWidth, v.videoHeight]; });
  if (wholeSize[0] !== 1440 || Math.abs(wholeSize[0] / wholeSize[1] - 1440 / 900) > 0.01) fail(`whole video size ${wholeSize.join('x')}`);
  else console.log(`PASS Whole screen source and video ${wholeSize.join('x')}`);
} catch (error) { fail(error instanceof Error ? error.message : String(error)); }
await b.close();
if (process.exitCode) process.exit(1);
