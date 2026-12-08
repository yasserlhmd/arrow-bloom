// Web build smoke test: opens the exported game in headless Chromium, the
// way a phone browser does, and checks it really works.
//
//   node tools/web_smoke/smoke.cjs build/web [out_dir] [test_build]
//
// test_build: the same export with res://tests kept in (the shipped build
// leaves them out); step 3 runs there. Without it, step 3 is skipped.
//
// 1. Boot: the page loads, the engine starts, no page errors, the canvas
//    draws something (not one flat colour).
// 2. Sound: after the first tap the page's AudioContext is "running" (the
//    silent-audio bug left it suspended).
// 3. Play: the in-game end-to-end test runs inside the browser through the
//    real wasm puzzle core (page link #e2e:...) and must report failures=0.
// 4. Offline: the service worker installs.
// Screenshots go to out_dir (default /tmp/web-smoke).
'use strict';
const { chromium } = require('playwright');
const http = require('http');
const fs = require('fs');
const path = require('path');

const root = path.resolve(process.argv[2] || 'build/web');
const out = path.resolve(process.argv[3] || '/tmp/web-smoke');
const testRoot = process.argv[4] ? path.resolve(process.argv[4]) : null;
fs.mkdirSync(out, { recursive: true });

const TYPES = {
  '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.pck': 'application/octet-stream',
  '.png': 'image/png', '.json': 'application/json', '.svg': 'image/svg+xml', '.css': 'text/css',
};

function serve(root) {
  return new Promise((resolve) => {
    const srv = http.createServer((req, res) => {
      const u = decodeURIComponent(req.url.split('?')[0]);
      let f = path.join(root, u.endsWith('/') ? u + 'index.html' : u);
      if (!f.startsWith(root) || !fs.existsSync(f)) {
        res.writeHead(404);
        res.end('not found');
        return;
      }
      res.writeHead(200, {
        'Content-Type': TYPES[path.extname(f)] || 'application/octet-stream',
        'Cross-Origin-Opener-Policy': 'same-origin',
        'Cross-Origin-Embedder-Policy': 'require-corp',
      });
      fs.createReadStream(f).pipe(res);
    });
    srv.listen(0, '127.0.0.1', () => resolve(srv));
  });
}

let failures = 0;
function check(ok, what) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}`);
  if (!ok) failures++;
}

async function newPage(browser, url, logs) {
  const ctx = await browser.newContext({ viewport: { width: 412, height: 860 }, deviceScaleFactor: 1, hasTouch: true, isMobile: true });
  const page = await ctx.newPage();
  page.on('console', (m) => logs.push(`[${m.type()}] ${m.text()}`));
  page.on('pageerror', (e) => logs.push(`[pageerror] ${e.message}`));
  await page.goto(url, { waitUntil: 'load' });
  return { ctx, page };
}

async function waitFor(fn, ms, step = 250) {
  const t0 = Date.now();
  while (Date.now() - t0 < ms) {
    if (await fn()) return true;
    await new Promise((r) => setTimeout(r, step));
  }
  return false;
}

/** How many distinct colours a screenshot has (a blank canvas has 1-2). */
async function colourCount(page) {
  return page.evaluate(() => {
    const c = document.querySelector('canvas');
    if (!c) return 0;
    const t = document.createElement('canvas');
    t.width = 64; t.height = 64;
    const g = t.getContext('2d');
    g.drawImage(c, 0, 0, 64, 64);
    const d = g.getImageData(0, 0, 64, 64).data;
    const seen = new Set();
    for (let i = 0; i < d.length; i += 4) seen.add((d[i] >> 4) << 8 | (d[i + 1] >> 4) << 4 | (d[i + 2] >> 4));
    return seen.size;
  });
}

(async () => {
  const srv = await serve(root);
  const base = `http://127.0.0.1:${srv.address().port}/index.html`;
  const tsrv = testRoot ? await serve(testRoot) : null;
  const tbase = tsrv ? `http://127.0.0.1:${tsrv.address().port}/index.html` : null;
  const browser = await chromium.launch({
    args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--autoplay-policy=user-gesture-required', '--ignore-gpu-blocklist'],
  });

  // ---- 1 + 2 + 4: boot, first tap, sound, offline
  {
    const logs = [];
    const { ctx, page } = await newPage(browser, base, logs);
    const booted = await waitFor(() => logs.some((l) => l.includes('Godot Engine v')), 90000);
    check(booted, 'engine starts');
    await page.waitForTimeout(4000);
    await page.screenshot({ path: path.join(out, '1-boot.png') });
    check((await colourCount(page)) > 3, 'splash draws (canvas is not blank)');
    // "Tap to start": the first tap unlocks sound and starts the splash.
    const box = await page.locator('canvas').boundingBox();
    await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
    await page.waitForTimeout(500);
    const audio = await page.evaluate(() => (window.__abAudioCtx ? window.__abAudioCtx.state : 'missing'));
    check(audio === 'running', `sound is on after the first tap (AudioContext: ${audio})`);
    await page.waitForTimeout(5000);
    await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
    await page.waitForTimeout(2500);
    await page.screenshot({ path: path.join(out, '2-home.png') });
    check((await colourCount(page)) > 6, 'home screen draws');
    const sw = await waitFor(() => page.evaluate(() => navigator.serviceWorker && navigator.serviceWorker.controller !== null || !!(navigator.serviceWorker && navigator.serviceWorker.getRegistration)), 15000);
    const reg = await page.evaluate(async () => !!(navigator.serviceWorker && await navigator.serviceWorker.getRegistration()));
    check(sw && reg, 'service worker installed (works offline)');
    const errs = logs.filter((l) => l.startsWith('[pageerror]') || /SCRIPT ERROR|USER SCRIPT ERROR/.test(l));
    check(errs.length === 0, `no page or script errors while booting${errs.length ? ':\n   ' + errs.slice(0, 8).join('\n   ') : ''}`);
    fs.writeFileSync(path.join(out, 'boot-console.txt'), logs.join('\n'));
    await ctx.close();
  }

  // ---- 3: the in-game end-to-end test, in the browser, through the wasm core
  if (!tbase) console.log('skip in-browser end-to-end (no test build given)');
  else {
    const logs = [];
    const parts = process.env.WEB_E2E_PARTS || 'explore,modes';
    const depth = process.env.WEB_E2E_DEPTH || '1';
    const { ctx, page } = await newPage(browser, `${tbase}#e2e:${parts}:${depth}`, logs);
    const done = await waitFor(() => logs.some((l) => /E2E failures=\d+/.test(l)), 15 * 60 * 1000, 1000);
    await page.screenshot({ path: path.join(out, '3-e2e-end.png') });
    fs.writeFileSync(path.join(out, 'e2e-console.txt'), logs.join('\n'));
    check(done, 'in-browser end-to-end test finished');
    const line = logs.find((l) => /E2E failures=\d+/.test(l)) || '';
    for (const l of logs) if (/E2E (FAIL|KNOWN)|E2E screens/.test(l)) console.log('   ' + l.replace(/^\[\w+\] /, ''));
    check(/E2E failures=0/.test(line), `in-browser end-to-end: ${line.replace(/^\[\w+\] /, '') || 'no result'}`);
    const pe = logs.filter((l) => l.startsWith('[pageerror]'));
    check(pe.length === 0, `no page errors during play${pe.length ? ':\n   ' + pe.slice(0, 5).join('\n   ') : ''}`);
    await ctx.close();
  }

  await browser.close();
  srv.close();
  if (tsrv) tsrv.close();
  console.log(`WEB SMOKE failures=${failures}  (screenshots in ${out})`);
  process.exit(failures ? 1 : 0);
})().catch((e) => {
  console.error(e);
  process.exit(2);
});
