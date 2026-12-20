// Usage: node dictation.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
const errs = [];
p.on('pageerror', (e) => errs.push(e.message));
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`); if (!ok) failed++; };
const output = () => p.locator('.xterm-rows').textContent();
const waitOutput = async (text) => p.waitForFunction((value) => (document.querySelector('.xterm-rows')?.textContent ?? '').includes(value), text, { timeout: 5000 }).then(() => true, () => false);

await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.getByRole('button', { name: 'Open controls' }).click();
await p.getByRole('radio', { name: 'Terminal' }).or(p.getByRole('button', { name: 'Terminal' })).first().click();
await p.waitForSelector('.xterm');
const textarea = p.locator('.xterm-helper-textarea');
await p.locator('.term-host').click();
await p.keyboard.type('echo ');
// Real dictation inserts at the caret: keep whatever the keyboard already left in the textarea.
const dictate = async (words) => {
  const base = await textarea.evaluate((el) => el.value);
  for (const value of words) {
    await textarea.evaluate((el, next) => { el.value = next; el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: next })); }, base + value);
  }
};
await dictate(['tes', 'testing', 'testing, testing']);
await p.keyboard.press('Enter');
const rows = () => p.$$eval('.xterm-rows > div', (els) => els.map((e) => e.textContent.trim()));
await p.waitForTimeout(800);
check('dictation output row is exactly "testing, testing"', (await rows()).includes('testing, testing'), JSON.stringify((await rows()).filter(Boolean).slice(-4)));
check('dictation output has no duplicated prefix', !(await output()).includes('testesting'));

await p.keyboard.type('echo ok-$((1+1))');
await p.keyboard.press('Enter');
check('normal typing still works', await waitOutput('ok-2'));

// Dictation after a hardware Backspace/Enter must still diff (keydown flag must clear on keyup).
await p.keyboard.type('echo ');
await p.keyboard.press('Backspace');
await p.keyboard.type(' ');
await dictate(['tes', 'testing', 'testing two']);
await p.keyboard.press('Enter');
await p.waitForTimeout(800);
check('terminal dictation after Backspace', (await rows()).includes('testing two'), JSON.stringify((await rows()).filter(Boolean).slice(-3)));

// Screen view: hidden input in the key bar, same dictation sequence, after one keyed Backspace.
await p.getByRole('button', { name: 'Open controls' }).click();
await p.getByRole('radio', { name: 'Screen' }).or(p.getByRole('button', { name: 'Screen' })).first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 10000 });
await p.getByRole('button', { name: 'Open controls' }).click();
await p.getByRole('button', { name: 'Keyboard', exact: true }).click();
const hidden = p.locator('.keyboard-hidden-input');
await hidden.focus();
await p.keyboard.press('Backspace');
const logBefore = readFileSync(`${home}/input.log`, 'utf8').length;
for (const value of ['tes', 'testing', 'testing, testing']) {
  await hidden.evaluate((el, next) => {
    el.value = ' ' + next; // KeyboardBar SENTINEL is one space
    el.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: next }));
  }, value);
}
await p.waitForTimeout(500);
let net = '';
for (const line of readFileSync(`${home}/input.log`, 'utf8').slice(logBefore).split('\n').filter(Boolean)) {
  const m = JSON.parse(line);
  if (m.t === 'text') net += m.s;
  if (m.t === 'key' && m.code === 'Backspace' && m.down) net = net.slice(0, -1);
}
check('screen dictation nets to "testing, testing"', net === 'testing, testing', JSON.stringify(net));
check('no page errors', errs.length === 0, errs.join(' | '));
if (failed) console.log('last screen:', (await p.locator('.xterm-rows').textContent({ timeout: 1000 }).catch(() => '(screen view)')).slice(-300));
await b.close();
process.exit(failed ? 1 : 0);
