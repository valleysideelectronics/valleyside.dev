// Print an HTML file to PDF (Letter, the page's own @page/print CSS) with headless Chrome over
// --remote-debugging-pipe, so no debugging port is opened.  node print-pdf.mjs <in.html> <out.pdf>
import { spawn } from 'node:child_process';
import { writeFileSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [input, output] = process.argv.slice(2);
const CHROME = process.env.CHROME || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const proc = spawn(CHROME, ['--headless=new', '--remote-debugging-pipe', `--user-data-dir=${mkdtempSync(join(tmpdir(), 'pdf-'))}`,
  '--no-first-run', '--no-default-browser-check', 'about:blank'], { stdio: ['ignore', 'ignore', 'ignore', 'pipe', 'pipe'] });
const [w, r] = [proc.stdio[3], proc.stdio[4]];
let id = 0, buf = '';
const pending = new Map(), events = [];
r.on('data', (d) => {
  buf += d; let i;
  while ((i = buf.indexOf('\0')) >= 0) {
    const m = JSON.parse(buf.slice(0, i)); buf = buf.slice(i + 1);
    if (m.id && pending.has(m.id)) { const p = pending.get(m.id); pending.delete(m.id); m.error ? p.rej(new Error(JSON.stringify(m.error))) : p.res(m.result); }
    else events.forEach((f) => f(m));
  }
});
const send = (method, params = {}, sessionId) => new Promise((res, rej) => {
  const m = { id: ++id, method, params }; if (sessionId) m.sessionId = sessionId;
  pending.set(m.id, { res, rej }); w.write(JSON.stringify(m) + '\0');
});
try {
  const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  await send('Page.enable', {}, sessionId);
  const loaded = new Promise((res) => events.push((m) => m.method === 'Page.loadEventFired' && m.sessionId === sessionId && res()));
  await send('Page.navigate', { url: pathToFileURL(resolve(input)).href }, sessionId);
  await loaded;
  await send('Runtime.evaluate', { expression: 'document.fonts.ready.then(() => 1)', awaitPromise: true }, sessionId);
  const { data } = await send('Page.printToPDF', { preferCSSPageSize: true, printBackground: true }, sessionId);
  writeFileSync(output, Buffer.from(data, 'base64'));
} finally {
  proc.kill();
}
