// Usage: node paused.mjs <port> <MACKL_HOME>
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

const [port, home] = process.argv.slice(2);
const bin = process.env.MACKL_BIN ?? `${process.cwd()}/../agent/build/Build/Products/Debug/Mackl.app/Contents/MacOS/Mackl`;
const token = readFileSync(`${home}/token`, 'utf8').trim();
const origin = `ws://127.0.0.1:${port}/ws`;
let failed = 0;
const check = (name, ok, extra = '') => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${extra ? ` ${extra}` : ''}`);
  if (!ok) failed++;
};

const hello = (value = token) => new Promise((resolve, reject) => {
  const socket = new WebSocket(origin);
  socket.addEventListener('open', () => socket.send(JSON.stringify({
    type: 'hello', token: value, client: { w: 390, h: 844, dpr: 2, ua: 'paused-harness' },
  })));
  socket.addEventListener('message', (event) => {
    const message = JSON.parse(event.data);
    if (message.type === 'error' || message.type === 'welcome') {
      socket.close();
      resolve(message);
    }
  });
  socket.addEventListener('error', reject);
});

const run = (command) => execFileSync(bin, [command], { env: { ...process.env, MACKL_HOME: home }, encoding: 'utf8' });
const statusUntil = async (predicate) => {
  for (let attempt = 0; attempt < 20; attempt++) {
    const value = JSON.parse(readFileSync(`${home}/status.json`, 'utf8'));
    if (predicate(value)) return value;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  return JSON.parse(readFileSync(`${home}/status.json`, 'utf8'));
};
// A live session must be dropped when remote access goes off.
const live = new WebSocket(origin);
const liveEnded = new Promise((resolve) => live.addEventListener('message', (event) => {
  const message = JSON.parse(event.data);
  if (message.type === 'error') resolve(message.code === 'paused');
}));
await new Promise((resolve) => {
  live.addEventListener('open', () => live.send(JSON.stringify({
    type: 'hello', token, client: { w: 390, h: 844, dpr: 2, ua: 'paused-live' },
  })));
  live.addEventListener('message', (event) => { if (JSON.parse(event.data).type === 'welcome') resolve(); });
});
run('off');
const dropped = await Promise.race([liveEnded, new Promise((r) => setTimeout(() => r(false), 3000))]);
check('live phone told paused on off', dropped === true);
const paused = await hello();
check('paused error text', paused.code === 'paused' && paused.message === 'Mackl is off on this Mac');
const offStatus = await statusUntil((value) => value.paused === true && value.state === 'off');
check('status reports paused/off', offStatus.paused === true && offStatus.state === 'off');
const bad = await hello('bad-token');
check('bad token remains auth while paused', bad.code === 'auth');
run('on');
const onStatus = await statusUntil((value) => value.paused === false && value.state !== 'off');
check('status reports resumed', onStatus.paused === false && onStatus.state !== 'off');
const resumed = await hello();
check('retry connects after on', resumed.type === 'welcome');
process.exit(failed ? 1 : 0);
