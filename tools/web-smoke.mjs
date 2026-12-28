// SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
// SPDX-License-Identifier: GPL-3.0-or-later

// Start the browser game in headless Chrome, and enter the first mission.
//
//   node tools/web-smoke.mjs CHROME SITE
//
// Needs puppeteer-core. Fails unless the title and the mission draw, all of
// the music arrives and the page reports no error. The server sends no
// special headers, as on GitHub Pages.
import { createReadStream, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { extname, join, normalize } from 'node:path';
import puppeteer from 'puppeteer-core';

const [chrome, site] = process.argv.slice(2);
const types = { '.html': 'text/html', '.mjs': 'text/javascript', '.js': 'text/javascript' };
const server = createServer((request, response) => {
  const path = normalize(new URL(request.url, 'http://localhost').pathname);
  const file = join(site, path === '/' ? 'index.html' : path);
  try {
    response.writeHead(200, { 'content-type': types[extname(file)] ?? 'application/octet-stream', 'content-length': statSync(file).size });
    createReadStream(file).pipe(response);
  } catch {
    response.writeHead(404).end();
  }
});
await new Promise((done) => server.listen(0, 'localhost', done));

const browser = await puppeteer.launch({
  executablePath: chrome,
  args: ['--no-sandbox', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'],
});
const page = await browser.newPage();
await page.setViewport({ width: 480, height: 270 });
const problems = [];
page.on('pageerror', (error) => problems.push(error.message));
page.on('console', (message) => {
  console.log(message.text());
  if (['error', 'warn'].includes(message.type()) && /Music|WebGL|refused|Error/.test(message.text())) problems.push(message.text());
});
await page.goto(`http://localhost:${server.address().port}/`);

async function until(what, seconds, test) {
  for (let i = 0; i < seconds; i++) {
    // The page reloads itself once, and then there is nothing to ask.
    const now = await page.evaluate(() => ({ ...globalThis.lowWaterStats, log: '', text: document.getElementById('state')?.textContent })).catch(() => ({}));
    if (test(now)) { console.log(`${what}: ${JSON.stringify(now)}`); return now; }
    if (problems.length) break;
    await new Promise((done) => setTimeout(done, 1000));
  }
  problems.push(`${what}: not after ${seconds} s`);
  return {};
}
await until('title', 90, (s) => s.frames > 20);
await until('music', 90, (s) => s.tracks === 17);
// The first key turns on the sound. Then the game asks for the mouse when
// the mission starts.
let frames = Infinity;
for (let i = 0; i < 12 && frames === Infinity; i++) {
  await page.keyboard.press('Enter');
  await new Promise((done) => setTimeout(done, 1500));
  const now = await page.evaluate(() => lowWaterStats);
  if (now.mouse) ({ frames } = now);
}
await until('mission', 60, (s) => s.mouse && s.frames > frames + 20);
if (process.env.SCREENSHOT) await page.screenshot({ path: process.env.SCREENSHOT });
await browser.close();
server.close();
for (const problem of problems) console.error(`FAILED: ${problem}`);
process.exit(problems.length ? 1 : 0);
