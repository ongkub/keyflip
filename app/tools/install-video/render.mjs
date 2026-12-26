// node render.mjs <page.html> <folder> [fps]   every frame of the page as folder/0001.png ... (or --at 3.2,9.5 for single moments)
import { spawn } from 'node:child_process'; import { mkdirSync, writeFileSync, mkdtempSync } from 'node:fs'; import { resolve, join } from 'node:path'; import { tmpdir } from 'node:os';
const [page, folder, ...rest] = process.argv.slice(2), at = rest[0] === '--at' ? rest[1].split(',').map(Number) : null, fps = at ? 0 : +(rest[0] || 30);
mkdirSync(folder, { recursive: true });
const chrome = spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', ['--headless=new', '--remote-debugging-port=0', '--hide-scrollbars', '--allow-file-access-from-files', '--force-device-scale-factor=1', '--window-size=1280,720', `--user-data-dir=${mkdtempSync(join(tmpdir(), 'kf-'))}`, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
const base = await new Promise(ok => { let s = ''; chrome.stderr.on('data', d => { s += d; const m = s.match(/ws:\/\/([^/]+)\//); if (m) ok(m[1]); }); });
const tab = (await (await fetch(`http://${base}/json`)).json()).find(t => t.type === 'page'), ws = new WebSocket(tab.webSocketDebuggerUrl); await new Promise(r => ws.onopen = r);
let id = 0; const wait = new Map(); ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id) { wait.get(d.id)(d); wait.delete(d.id); } };
const send = (method, params = {}) => new Promise(r => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params })); });
const run = async e => (await send('Runtime.evaluate', { expression: e, awaitPromise: true, returnByValue: true })).result.result.value;
await send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 720, deviceScaleFactor: 1, mobile: false });
await send('Page.navigate', { url: 'file://' + resolve(page) }); while (!(await run('window.READY===true'))) await new Promise(r => setTimeout(r, 100));
const times = at || Array.from({ length: Math.round(await run('LENGTH') * fps) }, (_, i) => i / fps);
for (const [i, t] of times.entries()) { await run(`render(${t})`); const shot = await send('Page.captureScreenshot', { format: 'png' }); writeFileSync(join(folder, at ? `t${t}.png` : String(i + 1).padStart(4, '0') + '.png'), Buffer.from(shot.result.data, 'base64')); }
console.log(times.length, 'frames'); ws.close(); chrome.kill();
