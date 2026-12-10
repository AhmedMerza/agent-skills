#!/usr/bin/env node
// match-check: how closely does our build match a reference page, per width, with measured differences.
//   node match-check.mjs <refUrl> <oursUrl> [--out dir] [--widths 1440,768,390] [--target 90]
//                        [--own-theme] [--own-content] [--profile dir]
// --own-theme    colours and fonts are ours on purpose: report them as info, not mismatches.
// --own-content  our text/data differ on purpose: skip missing words/headings, pair sections by order.
// --profile      a signed-in Chrome profile (from teardown-pw.mjs login) for the reference.
// Writes <out>/report.md, result.json, shots/{ref,ours,diff}-<w>.png. Exit 0 when every width >= target.
// Score per width = (layout + detail) / 2 over tiles not masked as noise:
//   layout = share of 16px tiles whose mean colour matches within 24; detail = share of matching pixels.
//   Noise mask = tiles that change between two reference shots 1.5 s apart (carousels, video).
// Playwright resolves from PLAYWRIGHT_DIR or the cwd; Chrome from CHROME_PATH. No other dependencies.
import { createRequire } from 'node:module';
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const args = process.argv.slice(2);
const flag = (n) => args.includes(n);
const opt = (n, d) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : d; };
const [ref, ours] = args.filter((a, i) => !a.startsWith('--') && !(i > 0 && ['--out', '--widths', '--target', '--profile'].includes(args[i - 1])));
if (!ref || !ours) { console.error('usage: match-check.mjs <refUrl> <oursUrl> [--out dir] [--widths 1440,768,390] [--target 90] [--own-theme] [--own-content] [--profile dir]'); process.exit(2); }
const OUT = opt('--out', 'match-check'), WIDTHS = opt('--widths', '1440,768,390').split(',').map(Number);
const TARGET = Number(opt('--target', 90)), OWN_THEME = flag('--own-theme'), OWN_CONTENT = flag('--own-content');
mkdirSync(join(OUT, 'shots'), { recursive: true });

const req = createRequire(join(process.env.PLAYWRIGHT_DIR || process.cwd(), 'package.json'));
const { chromium } = req('playwright');
const CHROME = process.env.CHROME_PATH || '/opt/google/chrome/google-chrome';
const launch = { executablePath: CHROME, headless: true };
const browser = await chromium.launch(launch);
const refCtx = opt('--profile') ? await chromium.launchPersistentContext(opt('--profile'), { ...launch, args: ['--password-store=basic'] }) : browser;

// Load the page at width w with lazy content loaded and motion frozen.
async function open(ctxOrBrowser, url, w) {
  const p = await ctxOrBrowser.newPage({ viewport: { width: w, height: 900 }, colorScheme: 'light', reducedMotion: 'reduce' });
  await p.goto(url, { waitUntil: 'networkidle' });
  for (let y = 0; y < 20000; y += 600) { await p.evaluate((v) => window.scrollTo(0, v), y); await p.waitForTimeout(120); }
  await p.evaluate(() => window.scrollTo(0, 0)); await p.waitForLoadState('networkidle');
  await p.addStyleTag({ content: '*,*::before,*::after{animation:none!important;transition:none!important;caret-color:transparent!important}' });
  await p.waitForTimeout(600);
  return p;
}

// Runs in the page: the measurements both sides are compared on.
function measure() {
  const vis = (el) => { const r = el.getBoundingClientRect(), s = getComputedStyle(el); return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.display !== 'none' && +s.opacity > 0
    && !/rect\(0/.test(s.clip) && !/inset\((50|100)%/.test(s.clipPath) && !el.closest('.sr-only,.visually-hidden'); };
  const norm = (t) => (t || '').replace(/\s+/g, ' ').trim().toLowerCase();
  const px = (v) => v.split(' ').map((x) => Math.round(parseFloat(x) || 0)).join(' ');
  const sections = [...document.querySelectorAll('h1,h2,h3')].filter(vis).map((h) => {
    const sec = h.closest('section,article,header,footer,aside,nav,[class*="section" i]') || h.parentElement;
    // The biggest group of same-parent visible siblings in the section is its grid.
    let grid = null, best = 1;
    for (const el of [sec, ...sec.querySelectorAll('*')]) { const kids = [...el.children].filter(vis); if (kids.length > best && kids.length < 60) { best = kids.length; grid = el; } }
    let perRow = 1, gridGap = '';
    if (grid) { const kids = [...grid.children].filter(vis); const top = kids[0].getBoundingClientRect().top; perRow = kids.filter((k) => Math.abs(k.getBoundingClientRect().top - top) < 4).length; const g = getComputedStyle(grid); gridGap = px(g.columnGap === 'normal' ? '0' : g.columnGap) + '/' + px(g.rowGap === 'normal' ? '0' : g.rowGap); }
    const s = getComputedStyle(sec), hs = getComputedStyle(h), r = sec.getBoundingClientRect();
    return { heading: norm(h.innerText).slice(0, 60), top: Math.round(h.getBoundingClientRect().top + scrollY), tag: h.tagName.toLowerCase(), headingSize: Math.round(parseFloat(hs.fontSize)), headingWeight: hs.fontWeight,
      padding: px(s.padding), width: Math.round(r.width), height: Math.round(r.height), perRow, items: grid ? [...grid.children].filter(vis).length : 0, gap: gridGap };
  });
  const textEls = [...document.querySelectorAll('body *')].filter((el) => [...el.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim()) && vis(el));
  const tally = (f) => { const m = {}; for (const el of textEls) { const k = f(getComputedStyle(el)); m[k] = (m[k] || 0) + el.textContent.trim().length; } return m; };
  const fonts = tally((s) => s.fontFamily.split(',')[0].replace(/["']/g, '').trim());
  return {
    height: document.documentElement.scrollHeight, overflowX: document.documentElement.scrollWidth > innerWidth,
    sections, words: [...new Set(textEls.flatMap((el) => norm(el.innerText).match(/[\p{L}\p{N}]{3,}/gu) || []))],
    mainFont: Object.entries(fonts).sort((a, b) => b[1] - a[1])[0]?.[0] || '',
    sizes: Object.keys(tally((s) => Math.round(parseFloat(s.fontSize)) + 'px')), colors: Object.keys(tally((s) => s.color)),
  };
}

// Runs in a blank page: compare two PNGs (base64) on canvas; returns scores and a diff PNG.
async function compare(page, a, b, n) {
  return page.evaluate(async ([a, b, n]) => {
    const load = (s) => new Promise((r) => { const i = new Image(); i.onload = () => r(i); i.src = 'data:image/png;base64,' + s; });
    const [A, B, N] = await Promise.all([load(a), load(b), load(n)]);
    const w = Math.min(A.width, B.width), h = Math.min(A.height, B.height, N.height);
    const px = (img) => { const c = new OffscreenCanvas(w, h), x = c.getContext('2d'); x.drawImage(img, 0, 0); return x.getImageData(0, 0, w, h).data; };
    const da = px(A), db = px(B), dn = px(N), T = 16, TOL = 24;
    const out = new OffscreenCanvas(w, h), ox = out.getContext('2d'), od = ox.createImageData(w, h);
    let tiles = 0, tileOk = 0, pix = 0, pixOk = 0, masked = 0;
    for (let ty = 0; ty < h; ty += T) for (let tx = 0; tx < w; tx += T) {
      const sa = [0, 0, 0], sb = [0, 0, 0]; let cnt = 0, noisy = false;
      for (let y = ty; y < Math.min(ty + T, h); y++) for (let x = tx; x < Math.min(tx + T, w); x++) {
        const i = (y * w + x) * 4; cnt++;
        if (Math.abs(da[i] - dn[i]) + Math.abs(da[i + 1] - dn[i + 1]) + Math.abs(da[i + 2] - dn[i + 2]) > 3 * TOL) noisy = true;
        for (let k = 0; k < 3; k++) { sa[k] += da[i + k]; sb[k] += db[i + k]; }
      }
      if (noisy) { masked++; continue; }
      tiles++; if (sa.every((v, k) => Math.abs(v - sb[k]) / cnt <= TOL)) tileOk++;
      for (let y = ty; y < Math.min(ty + T, h); y++) for (let x = tx; x < Math.min(tx + T, w); x++) {
        const i = (y * w + x) * 4, ok = Math.max(Math.abs(da[i] - db[i]), Math.abs(da[i + 1] - db[i + 1]), Math.abs(da[i + 2] - db[i + 2])) <= TOL;
        pix++; if (ok) pixOk++;
        const g = (da[i] + da[i + 1] + da[i + 2]) / 3 * 0.3 + 178;
        od.data.set(ok ? [g, g, g, 255] : [230, 30, 60, 255], i);
      }
    }
    ox.putImageData(od, 0, 0);
    const blob = await out.convertToBlob({ type: 'image/png' }), buf = new Uint8Array(await blob.arrayBuffer());
    let bin = ''; for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
    return { layout: 100 * tileOk / Math.max(tiles, 1), detail: 100 * pixOk / Math.max(pix, 1), maskedTiles: masked, comparedHeight: h, diff: btoa(bin) };
  }, [a, b, n]);
}

const scratch = await browser.newPage();
const result = { ref, ours, target: TARGET, widths: [] };
for (const w of WIDTHS) {
  const rp = await open(refCtx, ref, w);
  const refShot = await rp.screenshot({ fullPage: true }); await rp.waitForTimeout(1500);
  const noiseShot = await rp.screenshot({ fullPage: true }); const rm = await rp.evaluate(measure); await rp.close();
  const op = await open(browser, ours, w);
  const ourShot = await op.screenshot({ fullPage: true }); const om = await op.evaluate(measure); await op.close();
  writeFileSync(join(OUT, 'shots', `ref-${w}.png`), refShot); writeFileSync(join(OUT, 'shots', `ours-${w}.png`), ourShot);
  const c = await compare(scratch, refShot.toString('base64'), ourShot.toString('base64'), noiseShot.toString('base64'));
  writeFileSync(join(OUT, 'shots', `diff-${w}.png`), Buffer.from(c.diff, 'base64'));

  const notes = [], info = [];
  if (rm.height !== om.height) notes.push(`page height ${om.height} vs the reference's ${rm.height} px`);
  if (om.overflowX && !rm.overflowX) notes.push('horizontal overflow (the reference has none)');
  (OWN_THEME ? info : notes).push(...[
    rm.mainFont !== om.mainFont && `main font ${om.mainFont} vs the reference's ${rm.mainFont}`,
    ...rm.sizes.filter((s) => !om.sizes.includes(s)).map((s) => `text size ${s} used by the reference, not by ours`),
    ...rm.colors.filter((s) => !om.colors.includes(s)).map((s) => `text colour ${s} used by the reference, not by ours`),
  ].filter(Boolean));
  if (!OWN_CONTENT) { const miss = rm.words.filter((x) => !om.words.includes(x)); if (miss.length) notes.push(`missing words (${miss.length}): ${miss.slice(0, 15).join(', ')}`); }
  // Pair sections: by heading text, then (or with --own-content, only) by order.
  const left = [...om.sections], pairs = [];
  for (const r of rm.sections) { const i = OWN_CONTENT ? -1 : left.findIndex((o) => o.heading === r.heading); pairs.push([r, i >= 0 ? left.splice(i, 1)[0] : null, i >= 0]); }
  for (const p of pairs) if (!p[1] && left.length) p[1] = left.shift();
  let prevShift = 0; // report a vertical shift only where it changes, so one shift doesn't cascade
  for (const [r, o, byText] of pairs) {
    const name = `"${r.heading}"${byText ? '' : ' (paired by order)'}`;
    if (!o) { notes.push(`section ${name}: missing`); continue; }
    const shift = o.top - r.top;
    if (Math.abs(shift - prevShift) > 3) notes.push(`section ${name}: heading ${Math.abs(shift - prevShift)} px ${shift > prevShift ? 'lower' : 'higher'} than in the reference, relative to the heading above`);
    prevShift = shift;
    if (r.perRow !== o.perRow) notes.push(`section ${name}: ${o.perRow} per row vs ${r.perRow}`);
    if (r.items !== o.items && !OWN_CONTENT) notes.push(`section ${name}: ${o.items} items vs ${r.items}`);
    if (r.padding !== o.padding) notes.push(`section ${name}: padding ${o.padding} vs ${r.padding}`);
    if (r.gap !== o.gap && r.items > 1) notes.push(`section ${name}: grid gap ${o.gap} vs ${r.gap}`);
    if (r.headingSize !== o.headingSize) notes.push(`section ${name}: ${r.tag} ${o.headingSize}px vs ${r.headingSize}px`);
    if (Math.abs(r.height - o.height) > 8) notes.push(`section ${name}: height ${o.height} vs ${r.height} px`);
  }
  const match = (c.layout + c.detail) / 2;
  result.widths.push({ width: w, match: +match.toFixed(1), layout: +c.layout.toFixed(1), detail: +c.detail.toFixed(1), maskedTiles: c.maskedTiles, notes, info, ref: rm, ours: om });
}
await browser.close(); if (refCtx !== browser) await refCtx.close();

const pass = result.widths.every((x) => x.match >= TARGET);
result.pass = pass;
writeFileSync(join(OUT, 'result.json'), JSON.stringify(result, null, 2));
const md = [`# match-check: ${pass ? 'PASS' : 'BELOW TARGET'} (target ${TARGET}%)`, '', `reference: ${ref}  `, `ours: ${ours}`, '',
  '| width | match | layout | detail | noise tiles masked | differences |', '|---|---|---|---|---|---|',
  ...result.widths.map((x) => `| ${x.width} | ${x.match}% | ${x.layout}% | ${x.detail}% | ${x.maskedTiles} | ${x.notes.length} |`), '',
  ...result.widths.flatMap((x) => [`## ${x.width} px: ${x.match}%`, '', ...(x.notes.length ? x.notes.map((n) => `- ${n}`) : ['- no measured differences']),
    ...(x.info.length ? ['', 'Info (own theme, expected):', ...x.info.map((n) => `- ${n}`)] : []),
    '', `Shots: shots/ref-${x.width}.png, shots/ours-${x.width}.png, shots/diff-${x.width}.png (red = differs)`, ''])].join('\n');
writeFileSync(join(OUT, 'report.md'), md);
console.log(md.split('\n').slice(0, 7 + WIDTHS.length).join('\n'));
process.exit(pass ? 0 : 1);
