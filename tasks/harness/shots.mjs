import { chromium } from 'playwright';
const O = '/private/tmp/claude-501/s/484401097096/scratchpad/shots';
const B = 'http://127.0.0.1:5190/';
const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
async function shot(name, q, size, act) {
  const ctx = await browser.newContext({ viewport: size, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
  const p = await ctx.newPage(); const errs = [];
  p.on('pageerror', e => errs.push('pageerror: ' + e.message));
  p.on('console', m => { if (m.type() === 'error') errs.push('console: ' + m.text()); });
  await p.goto(B + q); await p.waitForTimeout(1200);
  if (act) await act(p);
  await p.waitForTimeout(700);
  await p.screenshot({ path: `${O}/${name}.png` });
  console.log(name, errs.length ? errs.join(' | ') : 'no errors');
  await ctx.close();
}
const P = { width: 390, height: 844 }, L = { width: 844, height: 390 };
const open = p => p.getByLabel('Open controls').tap();
await shot('connect', '?comp=connect', P);
await shot('offline', '?comp=connect&state=offline', P);
await shot('a-closed', '?comp=a', P);
await shot('a-open', '?comp=a', P, open);
await shot('a-kbd', '?comp=a&kbd=1', P);
await shot('b-open', '?comp=b', P, open);
await shot('b-power', '?comp=b', P, async p => { await open(p); await p.getByLabel('Power options').first().click(); });
await shot('a-land', '?comp=a', L, open);
await shot('b-land', '?comp=b', L, open);
await browser.close();
