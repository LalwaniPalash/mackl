// node screens.mjs <portA> <homeA> <portB> <homeB> <outdir>  (run from web/): every phone screen, light + dark + landscape;
// also reports text under 12px, tap targets under 44px and page errors.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [pa, ha, pb, hb, out] = process.argv.slice(2);
const tok = (h) => readFileSync(`${h}/token`, 'utf8').trim();
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const errs = [];
for (const [tag, scheme, vp] of [['light','light',{width:390,height:844}],['dark','dark',{width:390,height:844}],['land','light',{width:844,height:390}]]) {
  let last; const mk = async () => { await last?.close(); const c = await b.newContext({ viewport: vp, deviceScaleFactor: 2, isMobile: true, hasTouch: true, colorScheme: scheme }); last = c; const p = await c.newPage(); p.setDefaultTimeout(8000); p.on('pageerror', e => errs.push(e.message)); p.on('console', m => { if (m.type()==='error') errs.push(m.text()); }); return p; };
  const shot = async (p, n) => { await p.waitForTimeout(900);
    const small = await p.evaluate(() => [...document.querySelectorAll('body *')].filter(e => e.getClientRects().length && [...e.childNodes].some(n => n.nodeType===3 && n.textContent.trim()) && parseFloat(getComputedStyle(e).fontSize) < 12 && !e.closest('.xterm')).map(e => e.textContent.slice(0,20)));
    const tap = await p.evaluate(() => [...document.querySelectorAll('button,a,[role=button]')].filter(e => { const r=e.getBoundingClientRect(); return r.width && r.height<44 && !e.closest('.segmented-control') && !e.matches('.ios-switch'); }).map(e => e.textContent.slice(0,20)+':'+Math.round(e.getBoundingClientRect().height)));
    await p.screenshot({ path: `${out}/${tag}-${n}.png` }); console.log(tag, n, small.length?'SMALL '+small:'', tap.length?'TAP '+tap:''); };
  let p = await mk(); await p.goto(`http://127.0.0.1:${pa}/`); await shot(p,'intro');
  p = await mk(); await p.goto(`http://127.0.0.1:${pa}/#add=${encodeURIComponent(`http://127.0.0.1:${pb}/#t=${tok(hb)}`)}`); await shot(p,'confirm');
  p = await mk(); await p.goto(`http://127.0.0.1:${pa}/#t=${tok(ha)}`); await p.locator('.mac-picker-item').first().waitFor();
  await p.getByRole('button',{name:'Paste a pairing link'}).click(); await p.getByLabel('Pairing link for another Mac').fill(`http://127.0.0.1:${pb}/#t=${tok(hb)}`); await p.getByRole('button',{name:'Add Mac'}).click(); await shot(p,'macs');
  await p.getByRole('button',{name:'Edit'}).click(); await shot(p,'macs-edit'); await p.getByRole('button',{name:'Done'}).click();
  await p.locator('.mac-picker-item button').first().click(); await p.waitForFunction(() => document.querySelector('video')?.videoWidth>0); await shot(p,'stream');
  const open = async () => { await p.getByRole('button',{name:'Open controls'}).click(); await p.waitForTimeout(700); };
  await open(); await shot(p,'sheet');
  await p.locator('.sheet-scroll').evaluate(e => e.scrollTo(0, e.scrollHeight)); await shot(p,'sheet-end');
  await p.getByRole('button',{name:'Files',exact:true}).click(); await shot(p,'files');
  await p.getByRole('button',{name:/^Show/}).filter({hasText:'Whole'}).click(); await shot(p,'picker'); await p.locator('.window-picker-close').click();
  await p.getByRole('button',{name:'Keyboard',exact:true}).click(); await shot(p,'keyboard');
  await open(); await p.getByRole('radio',{name:'Terminal'}).click(); await shot(p,'terminal');
  await open(); await shot(p,'terminal-sheet');
  await p.getByRole('radio',{name:'Screen'}).click(); await p.waitForFunction(() => document.querySelector('video')?.videoWidth>0); console.log(tag,'terminal -> screen works'); await last.close();
}
console.log('errors:', errs.length ? [...new Set(errs)].join(' | ') : 'none');
await b.close();
