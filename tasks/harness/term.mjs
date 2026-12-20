// Usage: node term.mjs <port> <MACKL_HOME>
// Terminal mode e2e against a dry agent started with MACKL_TERM_SHELL=/bin/sh.
// Checks: switch to Terminal, echo round trip, on-screen ctrl+c, reconnect after reload still works.
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(process.cwd() + '/package.json')('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const O = process.env.SHOTS ?? '/tmp';
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
const errs = [];
p.on('pageerror', (e) => errs.push('pageerror: ' + e.message));
p.on('console', (m) => { if (m.type() === 'error') errs.push(m.text().slice(0, 160)); });
let failed = 0;
const check = (name, ok, extra = '') => { console.log(`${ok ? 'PASS' : 'FAIL'} ${name} ${extra}`); if (!ok) failed++; };
const screenText = () => p.evaluate(() => document.querySelector('.xterm-rows')?.textContent ?? '');
const waitText = (s, ms = 5000) => p.waitForFunction((x) => (document.querySelector('.xterm-rows')?.textContent ?? '').includes(x), s, { timeout: ms }).then(() => true, () => false);

async function openTerminal() {
  await p.waitForFunction(() => { const v = document.querySelector('video'); return v && v.videoWidth > 0; }, null, { timeout: 15000 });
  await p.getByRole('button', { name: 'Open controls' }).click();
  await p.getByRole('radio', { name: 'Terminal' }).or(p.getByRole('button', { name: 'Terminal' })).first().click();
  await p.waitForSelector('.xterm', { timeout: 5000 });
  await p.locator('.term-host').click();
}

await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator(".mac-picker-item button").first().click();
await openTerminal();
await p.keyboard.type('echo mackl-$((40+2))');
await p.keyboard.press('Enter');
check('echo round trip', await waitText('mackl-42'));

await p.keyboard.type('sleep 30');
await p.keyboard.press('Enter');
await p.waitForTimeout(300);
await p.getByRole('button', { name: 'ctrl' }).click();
await p.keyboard.type('c');
await p.keyboard.type('echo after-$((2+3))');
await p.keyboard.press('Enter');
check('on-screen ctrl+c interrupts', await waitText('after-5', 3000));

const log = readFileSync(`${home}/input.log`, 'utf8');
check('open logged', log.includes('"open"'));
check('typed text not logged', !log.includes('mackl-$'));
await p.screenshot({ path: `${O}/term-live.png` });

await p.reload();
await p.locator(".mac-picker-item button").first().click();
await openTerminal();
await p.keyboard.type('echo again-$((1+1))');
await p.keyboard.press('Enter');
check('works after reconnect', await waitText('again-2'));

check('no page errors', errs.length === 0, errs.slice(0, 3).join(' | '));
if (failed) console.log('last screen:', (await screenText()).slice(-300));
await b.close();
// The test agent's tmux server (own socket in MACKL_HOME) outlives the agent: stop it.
spawnSync('tmux', ['-S', `${home}/tmux.sock`, 'kill-server']);
process.exit(failed ? 1 : 0);
