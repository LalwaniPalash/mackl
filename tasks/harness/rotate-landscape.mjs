// Usage: node rotate-landscape.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { existsSync, readFileSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const context = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const page = await context.newPage();
const errors = [];
page.on('pageerror', (error) => errors.push(error.message));

await page.goto(`http://127.0.0.1:${port}/#t=${token}`);
await page.locator('.mac-picker-item button').first().click();
await page.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await page.waitForTimeout(1500);
await page.getByRole('button', { name: 'Open controls' }).click();
await page.getByRole('switch', { name: 'Rotate' }).click();
await page.reload();
await page.locator(".mac-picker-item button").first().click();
await page.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await page.waitForTimeout(1000);

// Taps place the cursor only in Touch mode (trackpad taps click where the cursor already is).
await page.getByRole('button', { name: 'Open controls' }).click();
await page.getByRole('radiogroup', { name: 'Input mode' }).getByRole('radio', { name: 'Touch' }).click();
await page.keyboard.press('Escape');
await page.locator('.sheet-overlay').waitFor({ state: 'detached' }); // a closing sheet swallows touches
await page.waitForTimeout(500);

const touch = await context.newCDPSession(page);
const dispatch = (type, x, y) => touch.send('Input.dispatchTouchEvent', {
  type,
  touchPoints: type === 'touchEnd' ? [] : [{ x, y }],
});
const log = () => existsSync(`${home}/input.log`)
  ? readFileSync(`${home}/input.log`, 'utf8').trim().split('\n').filter(Boolean).map((line) => JSON.parse(line))
  : [];
const check = (name, ok, detail = '') => console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${detail ? ` ${detail}` : ''}`);
let failed = 0;

await page.touchscreen.tap(380, 10);
await page.waitForTimeout(500);
const messages = log();
const moveTo = messages.find((message) => message.t === 'move');
const click = messages.find((message) => message.t === 'click');
const clickOk = moveTo && click && moveTo.x < 0.2 && moveTo.y < 0.2;
check('rotated top-left tap maps to Mac top-left', clickOk, moveTo ? JSON.stringify(moveTo) : 'no move');
if (!clickOk) failed++;

await dispatch('touchStart', 200, 300);
for (let i = 1; i <= 8; i++) await dispatch('touchMove', 200, 300 + i * 12);
await dispatch('touchEnd');
await page.waitForTimeout(500);
const moves = log().filter((m) => m.t === 'move').slice(-8);
const first = moves[0], last = moves[moves.length - 1];
const moveOk = first && last && last.x - first.x > 0.05 && Math.abs(last.y - first.y) < 0.02;
check('drag down the phone moves the Mac cursor right', moveOk, JSON.stringify({ first, last }));
if (!moveOk) failed++;

// Trackpad mode: a drag down the phone moves the Mac cursor right (moveBy dx > 0).
await page.getByRole('button', { name: 'Open controls' }).click();
await page.getByRole('radiogroup', { name: 'Input mode' }).getByRole('radio', { name: 'Trackpad' }).click();
await page.keyboard.press('Escape');
await page.locator('.sheet-overlay').waitFor({ state: 'detached' }); // a closing sheet swallows touches
await page.waitForTimeout(500);
await dispatch('touchStart', 200, 300);
for (let i = 1; i <= 8; i++) await dispatch('touchMove', 200, 300 + i * 12);
await dispatch('touchEnd');
await page.waitForTimeout(500);
const by = log().filter((m) => m.t === 'moveBy');
const sum = by.reduce((a, m) => ({ dx: a.dx + m.dx, dy: a.dy + m.dy }), { dx: 0, dy: 0 });
const byOk = sum.dx > 20 && Math.abs(sum.dy) < 5;
check('trackpad drag down moves the Mac cursor right', byOk, JSON.stringify(sum));
if (!byOk) failed++;

// Haptics (Key.tsx): a key tap toggles the hidden switch (that is what buzzes on iOS) and still sends the key.
const hapticOn = () => page.evaluate(() => document.getElementById('mackl-haptic')?.checked);
await page.getByRole('button', { name: 'Open controls' }).click();
await page.getByRole('button', { name: 'Keyboard', exact: true }).click(); // sheet row Keyboard: opens the key bar
await page.waitForTimeout(500);
const before = await hapticOn();
await page.locator('.keyboard-bar .key', { hasText: 'esc' }).tap();
await page.waitForTimeout(300);
const after = await hapticOn();
const escSent = log().some((m) => m.t === 'key' && m.code === 'Escape' && m.down);
const hapOk = before !== after && escSent;
check('key tap toggles the haptic switch and sends Escape', hapOk, JSON.stringify({ before, after, escSent }));
if (!hapOk) failed++;

check('no page errors', errors.length === 0, errors.join(' | '));
if (errors.length) failed++;
await browser.close();
process.exit(failed ? 1 : 0);
