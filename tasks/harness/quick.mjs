// Usage: node quick.mjs <port> <MACKL_HOME>
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const token = readFileSync(`${home}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
const p = await ctx.newPage();
const errors = [];
p.on('pageerror', (error) => errors.push(error.message));
let failed = 0;
const check = (name, ok, extra = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`);
  if (!ok) failed++;
};

await p.goto(`http://127.0.0.1:${port}/#t=${token}`);
await p.locator('.mac-picker-item button').first().click();
await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 });
await p.getByRole('button', { name: 'Open controls' }).click();
for (const name of ['Spotlight', 'Mission Control', 'Last app', 'Show desktop']) {
  await p.getByRole('button', { name }).click();
}
await p.waitForTimeout(300);

const actual = readFileSync(`${home}/input.log`, 'utf8').trim().split('\n').filter(Boolean).map((line) => JSON.parse(line));
const keys = [
  ['Space', ['meta']], ['ArrowUp', ['ctrl']], ['Tab', ['meta']], ['F11', []],
].flatMap(([code, mods]) => [
  { t: 'key', code, down: true, mods },
  { t: 'key', code, down: false, mods },
]);
check('quick actions emit exactly four down/up pairs', JSON.stringify(actual) === JSON.stringify(keys), `actual=${JSON.stringify(actual)}`);
check('no page errors', errors.length === 0, errors.join(' | '));
await b.close();
process.exit(failed ? 1 : 0);
