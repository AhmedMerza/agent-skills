// node run.mjs [outDir]: scores every variant and saves frames. Playwright: in node_modules, or PW=/path/to/a/package.json that has it
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
const { chromium } = createRequire(process.env.PW || import.meta.url)('playwright')
const here = new URL('.', import.meta.url).pathname, out = process.argv[2]; if (out) mkdirSync(out, { recursive: true })
const br = await chromium.launch(), res = {}
const open = async (s, v, o = {}) => { const c = await br.newContext({ viewport: { width: 390, height: 844 }, reducedMotion: o.reduced ? 'reduce' : 'no-preference', hasTouch: false }); const p = await c.newPage(); p.on('pageerror', e => { console.log('PAGE ERROR', e.message) }); await p.goto(pathToFileURL(here + 'index.html') + `?s=${s}&v=${v}`); if (o.cpu) (await c.newCDPSession(p)).send('Emulation.setCPUThrottlingRate', { rate: o.cpu }); return p }
// share of the screen that differs from the page ground, computed in the page from a screenshot
const ink = (p, buf) => p.evaluate(async b => { const i = new Image(); i.src = 'data:image/png;base64,' + b; await i.decode(); const c = new OffscreenCanvas(195, 422), x = c.getContext('2d'); x.drawImage(i, 0, 0, 195, 422); const d = x.getImageData(0, 0, 195, 422).data; let n = 0; for (let k = 0; k < d.length; k += 4) if (Math.abs(d[k] - 247) + Math.abs(d[k + 1] - 246) + Math.abs(d[k + 2] - 242) > 30) n++; return n / (d.length / 4) }, buf.toString('base64'))
for (const [s, v] of [['portal', 'base'], ['portal', 'zoom'], ['morph', 'base'], ['morph', 'carry']]) {
  const p = await open(s, v), r = res[`${s}/${v}`] = {}
  await p.evaluate(() => window.go()); const inks = []
  for (let t = 0; t <= 1300; t += 50) { await p.evaluate(t => window.seek(t), t); const b = await p.screenshot(out ? { path: `${out}/${s}-${v}-${String(t).padStart(4, 0)}.png` } : {}); inks.push(+(await ink(p, b)).toFixed(3)) }
  const end = inks.at(-1); r.inkStart = inks[0]; r.inkMin = Math.min(...inks); r.inkEnd = end; r.emptiestMs = inks.indexOf(r.inkMin) * 50
  r.msBelow60pctOfEnd = inks.filter(i => i < .6 * end).length * 50
  const t = await open(s, v, { cpu: 6 })                       // real time, 6x slower CPU
  r.frames6x = await t.evaluate(() => new Promise(ok => { const g = []; let l; window.go(); const s = performance.now(); (function f(n) { if (l) g.push(n - l); l = n; n - s < 1300 ? requestAnimationFrame(f) : ok({ n: g.length, over33: g.filter(x => x > 34).length, worst: Math.round(Math.max(...g)) }) })(s) }))
  const b = await open(s, v)                                   // back at 200 ms: must land exactly on the first screen
  const first = await b.screenshot(); await b.evaluate(async () => { window.go(); await new Promise(r => setTimeout(r, 200)); window.back(); await new Promise(r => setTimeout(r, 900)) }); r.backLandsOnStart = Math.abs((await ink(b, await b.screenshot())) - (await ink(b, first))) < .004
  const m = await open(s, v, { reduced: true }); r.reducedMoves = await m.evaluate(() => { window.go(); return document.getAnimations().some(a => a.effect.getKeyframes().some(k => k.transform || k.clipPath)) })
}
{ // scrub: every readout during drag and release must be a logged fact; ends live
  const p = await open('scrub', 'x'), r = res.scrub = {}
  const bb = await p.locator('#r').boundingBox(), y = bb.y + bb.height / 2
  await p.evaluate(() => { window.seen = []; (function f() { seen.push([document.querySelector('#tag').textContent, document.querySelector('#when').textContent, document.querySelector('#where').textContent, document.querySelector('#eta').textContent]); requestAnimationFrame(f) })() })
  await p.mouse.move(bb.x + bb.width - 9, y); await p.mouse.down(); await p.mouse.move(bb.x + 60, y, { steps: 30 }); const mid = await p.evaluate(() => seen.at(-1)); if (out) await p.screenshot({ path: `${out}/scrub.png` }); await p.mouse.up(); await p.waitForTimeout(700)
  Object.assign(r, await p.evaluate(() => { const mins = s => { const [h, m] = s.split(':'); return +h * 60 + +m }; const bad = seen.filter(([tag, w, where]) => { const m = mins(w), truth = log.filter(e => e[0] <= m).at(-1)[1]; return where !== truth || (tag === 'Live') !== (m >= 845) }); return { frames: seen.length, falseReadouts: bad.length, etaChanged: new Set(seen.map(x => x[3])).size > 1, end: seen.at(-1) } })); r.mid = mid
  await p.focus('#r'); await p.keyboard.press('ArrowLeft'); r.keyboard = await p.evaluate(() => document.querySelector('#r').getAttribute('aria-valuetext')); await p.keyboard.press('Escape'); await p.waitForTimeout(600); r.escape = await p.evaluate(() => document.querySelector('#tag').textContent)
}
console.log(JSON.stringify(res, null, 1)); await br.close()
