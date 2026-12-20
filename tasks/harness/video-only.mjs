// Usage (from web/): node ../tasks/harness/video-only.mjs <port> <MACKL_HOME>
// Connects, waits for video, prints its size and whether frames advance. Sends no input: safe on the live agent.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const { chromium } = createRequire(`${process.cwd()}/package.json`)('playwright-core');
const [port, home] = process.argv.slice(2);
const b = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
const p = await (await b.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })).newPage();
await p.goto(`http://127.0.0.1:${port}/#t=${readFileSync(`${home}/token`, 'utf8').trim()}`);
await p.locator('.mac-picker-item button').first().click();
const ok = await p.waitForFunction(() => document.querySelector('video')?.videoWidth > 0, null, { timeout: 15000 }).then(() => true).catch(() => false);
const stats = await p.evaluate(async () => { const v = document.querySelector('video'); const a = v?.getVideoPlaybackQuality?.().totalVideoFrames ?? 0; await new Promise((r) => setTimeout(r, 3000)); return { w: v?.videoWidth, h: v?.videoHeight, frames3s: (v?.getVideoPlaybackQuality?.().totalVideoFrames ?? 0) - a }; });
console.log(`${ok ? 'PASS' : 'FAIL'} video ${JSON.stringify(stats)}`);
await b.close(); process.exit(ok ? 0 : 1);
