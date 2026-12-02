// Fluid gesture lab runner: drives index.html headless with real-time pointer events, reads every frame back
// from the DOM, and scores each scenario. Prints one JSON row per scenario and a PASS/FAIL line per assertion.
//   node run.mjs [--only c_flickFast,o_interrupt] [--throttle 4] [--shots <dir>]
// Needs playwright + its chromium. If `playwright` does not resolve from here, set PW_DIR=<dir with node_modules/playwright>.
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
let chromium
try { ({ chromium } = await import('playwright')) } catch {
  ({ chromium } = createRequire(pathToFileURL(join(process.env.PW_DIR || process.cwd(), 'package.json')).href)('playwright'))
}
const here = new URL('.', import.meta.url).pathname, args = process.argv.slice(2)
const opt = k => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : null }
const only = opt('--only')?.split(','), throttle = +(opt('--throttle') || 0), shots = opt('--shots')
const wait = ms => new Promise(r => setTimeout(r, ms)), r2 = n => Math.round(n * 100) / 100
const browser = await chromium.launch()

async function open(q = {}, { reduced = false, w = 390, h = 600 } = {}) {
  const ctx = await browser.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: 1, reducedMotion: reduced ? 'reduce' : 'no-preference' })
  const page = await ctx.newPage()
  if (throttle) await (await ctx.newCDPSession(page)).send('Emulation.setCPUThrottlingRate', { rate: throttle })
  await page.goto(pathToFileURL(here + 'index.html').href + '?' + new URLSearchParams(q))
  await wait(300)
  return { ctx, page }
}
// Real-time pointer events dispatched in-page (exact timing). path: [[dx, ms, steps], ...]; hold = still ms before lifting.
// ids: one or more carousel ids — all get the same gesture at the same time (for side-by-side screenshots).
const swipe = (page, ids, path, hold = 0, pid = 1) => page.evaluate(async ({ ids, path, hold, pid }) => {
  const w = ms => new Promise(r => setTimeout(r, ms))
  const vps = ids.map(id => document.querySelector(`#${id} .viewport`)); let x = 180
  const ev = (type, x) => vps.forEach(el => el.dispatchEvent(new PointerEvent(type, { bubbles: true, clientX: x + el.getBoundingClientRect().left, clientY: 300, pointerId: pid, isPrimary: true })))
  window.__mark('down'); ev('pointerdown', x)
  for (const [dx, ms, steps] of path) { const x0 = x; for (let i = 1; i <= steps; i++) { await w(ms / steps); ev('pointermove', x0 + dx * i / steps) } x = x0 + dx }
  if (hold) await w(hold)
  ev('pointerup', x)
}, { ids: [ids].flat(), path, hold, pid })

// LTR: a swipe to the LEFT (negative dx) advances. Item pitch is 240 px.
const C = {
  c_slow:      { path: [[-60, 600, 36]], expect: { after: 0 } },              // slow drag: stays on the near item
  c_slowFar:   { path: [[-150, 900, 54]], expect: { after: 1 } },             // slow drag past half: next item, no extra
  c_flickShort:{ path: [[-80, 60, 6]], expect: { after: 1, before: 0 } },    // fast short flick: the naive snap goes BACK
  c_flickFast: { path: [[-160, 80, 8]], expect: { after: 2, before: 1 } },   // fast flick: lands farther than the finger
  c_holdLift:  { path: [[-150, 600, 36]], hold: 120, expect: { after: 1 } },  // rested before lifting: no ghost flick
  c_flickBack: { path: [[-150, 500, 30], [50, 50, 5]], expect: { after: 0 } },// dragged forward then flicked back: cancels
}
function scoreCarousel(log, id, dirSign = 1) {
  const t0 = log.find(e => e.mark)?.t ?? 0, F = log.filter(e => e.id === id), x0 = F[0].x, pos = e => (x0 - e.x) * dirSign
  const rel = log.filter(e => e.mark?.startsWith(id + ':release'))
  const R = rel.at(-1), tR = R.t, vF = parseFloat(R.mark.split('v=')[1])      // finger velocity, px/ms (content units)
  const A = F.filter(e => e.t > tR), B = F.filter(e => e.t <= tR)
  const sp = (a, b) => (pos(b) - pos(a)) / (b.t - a.t)                          // px/ms
  const post = [B.at(-1), ...A], speeds = []
  for (let i = 1; i < post.length; i++) speeds.push({ t: post[i].t - tR, v: sp(post[i - 1], post[i]), dt: post[i].t - post[i - 1].t })
  const end = pos(F.at(-1)), endIdx = F.at(-1).idx
  let settle = 0; for (const e of A) if (Math.abs(pos(e) - end) > .5) settle = e.t - tR
  const dirT = Math.sign(end - pos(B.at(-1))) || 1
  const over = Math.max(0, ...A.map(e => (pos(e) - end) * dirT))
  // jerk: biggest frame-to-frame speed change after release, in px/frame (60 Hz), and the worst relative drop vs finger speed
  let jerk = 0, drop = 0, reversal = 0
  // speeds[0] straddles the release (it mixes the input's own cadence into the frame), so drops are judged from speeds[1] on
  for (let i = 1; i < speeds.length; i++) {
    if (i >= 2) jerk = Math.max(jerk, Math.abs(speeds[i].v - speeds[i - 1].v) * 16.67)
    if (i >= 2 && speeds[i].t < 150 && Math.abs(vF) > .3) drop = Math.max(drop, (speeds[i - 1].v - speeds[i].v) * Math.sign(vF) / Math.abs(vF))
  }
  if (Math.abs(vF) > .3) reversal = speeds.filter(s => s.t < 60 && s.v * Math.sign(vF) < -.05).length
  let long = 0; for (let i = 1; i < F.length; i++) if (F[i - 1].t >= t0 && F[i].t - F[i - 1].t > 25) long++   // after the first input only: page load is not the motion
  const midFrames = A.filter(e => Math.abs(pos(e) - end) > .5 && Math.abs(pos(e) - pos(B.at(-1))) > .5).length
  return { endIdx, fingerV: vF, firstV: r2(speeds[1]?.v ?? 0), firstRatio: Math.abs(vF) > .05 ? r2((speeds[1]?.v ?? 0) / vF) : null,
    maxDropPct: Math.round(drop * 100), reversalFrames: reversal, jerkPxF: r2(jerk), overshootPx: r2(over), settleMs: Math.round(settle), midFrames, longFrames: long, frames: A.length }
}
function scoreOverlay(log, id) {
  const t0 = log.find(e => e.mark)?.t ?? 0, F = log.filter(e => e.id === id), o = log.filter(e => e.mark === id + ':open').at(-1), c = log.filter(e => e.mark === id + ':close').at(-1)
  const A = F.filter(e => e.t > o.t), pre = F.filter(e => e.t <= o.t).at(-1)
  const step = (fr, k) => { let m = 0; for (let i = 1; i < fr.length; i++) m = Math.max(m, Math.abs(fr[i][k] - fr[i - 1][k])); return m }
  const out = { minScale: Math.min(...A.map(e => e.scale)), maxScrim: r2(Math.max(...A.map(e => e.scrim))), sheetTravelPx: r2(Math.max(...A.map(e => e.sheetY)) - Math.min(...A.map(e => e.sheetY))),
    maxStepScale: +step([pre, ...A], 'scale').toFixed(4), maxStepSheetPx: r2(step([pre, ...A], 'sheetY')), maxStepOp: r2(step([pre, ...A], 'op')), end: A.at(-1) }
  let long = 0; for (let i = 1; i < F.length; i++) if (F[i - 1].t >= t0 && F[i].t - F[i - 1].t > 25) long++   // after the first input only: page load is not the motion
  out.longFrames = long
  if (c) {   // interrupted: the frames either side of the close, vs the steps just before it
    const before = F.filter(e => e.t <= c.t), after = F.filter(e => e.t > c.t)
    const win = [...before.slice(-3), ...after.slice(0, 3)], lead = before.slice(-4)
    out.closeAtP = before.at(-1).p; out.closeAtOp = before.at(-1).op
    out.jumpSheetPx = r2(step(win, 'sheetY')); out.leadStepSheetPx = r2(step(lead, 'sheetY'))
    out.jumpScale = +step(win, 'scale').toFixed(4); out.leadStepScale = +step(lead, 'scale').toFixed(4)
    out.jumpOp = r2(step(win, 'op')); out.leadStepOp = r2(step(lead, 'op'))
    let settle = 0; for (const e of after) if ((e.op > .001 && e.sheetY < 559) || e.scrim > .001 || e.scale < .9999) settle = e.t - c.t   // the closed AFTER sheet sits offscreen at opacity 1
    out.closeSettleMs = Math.round(settle)
  } else { let settle = 0; for (const e of A) if (Math.abs(e.scale - out.end.scale) > 1e-4 || Math.abs(e.sheetY - out.end.sheetY) > .3 || Math.abs(e.op - out.end.op) > .003) settle = e.t - o.t; out.settleMs = Math.round(settle) }
  return out
}

const rows = [], checks = []
const check = (name, pass, detail) => checks.push({ name, pass, detail })
const want = s => !only || only.includes(s)

for (const [name, sc] of Object.entries(C)) for (const v of ['before', 'after']) {
  if (!want(name)) continue
  const { ctx, page } = await open({ demo: 'carousel' }, { w: 800 })
  await swipe(page, `c-${v}`, sc.path, sc.hold); await wait(1100)
  const s = scoreCarousel(await page.evaluate(() => window.__log), `c-${v}`)
  rows.push({ scen: name, v, ...s }); await ctx.close()
  if (sc.expect[v] != null) check(`${name} ${v} lands on item ${sc.expect[v]}`, s.endIdx === sc.expect[v], `got ${s.endIdx}`)
  if (v === 'after' && Math.abs(s.fingerV) > .5) {
    check(`${name} after: speed carries through release`, s.firstRatio > .75 && s.firstRatio < 1.25 && s.reversalFrames === 0, `first frame ${s.firstV} px/ms vs finger ${s.fingerV} (×${s.firstRatio}), reversals ${s.reversalFrames}`)
    check(`${name} after: no speed drop >35%/frame in first 150 ms`, s.maxDropPct <= 35, `worst drop ${s.maxDropPct}%`)
  }
}
if (want('c_interrupt')) {   // flick, then catch it mid-flight, hold still, then drag gently and let go
  const { ctx, page } = await open({ demo: 'carousel' }, { w: 800 })
  const pending = page.evaluate(async () => {   // flick and catch in ONE in-page script: exact timing even under throttle
    const el = document.querySelector('#c-after .viewport'), L = el.getBoundingClientRect().left, w = ms => new Promise(r => setTimeout(r, ms))
    const ev = (t, x, id = 2) => el.dispatchEvent(new PointerEvent(t, { bubbles: true, clientX: L + x, clientY: 300, pointerId: id, isPrimary: true }))
    window.__mark('down'); ev('pointerdown', 180, 1); for (let i = 1; i <= 8; i++) { await w(10); ev('pointermove', 180 - 160 * i / 8, 1) } ev('pointerup', 20, 1)
    await w(120); window.__mark('catch'); ev('pointerdown', 180); await w(200)
    for (let i = 1; i <= 30; i++) { await w(20); ev('pointermove', 180 + 40 * i / 30) } await w(100); ev('pointerup', 220)
  })
  await pending; await wait(1100)
  const log = await page.evaluate(() => window.__log), F = log.filter(e => e.id === 'c-after'), tc = log.find(e => e.mark === 'catch').t
  const bef = F.filter(e => e.t <= tc), aft = F.filter(e => e.t > tc && e.t < tc + 190)
  const flying = Math.abs(bef.at(-1).x - bef.at(-2).x), drift = Math.max(...aft.map(e => Math.abs(e.x - bef.at(-1).x)))
  const s = scoreCarousel(log, 'c-after')
  rows.push({ scen: 'c_interrupt', v: 'after', speedAtCatchPxF: r2(flying), driftWhileHeldPx: r2(drift), ...s }); await ctx.close()
  check('c_interrupt: caught mid-flight (moving when caught)', flying > 2, `${r2(flying)} px/frame at catch`)
  check('c_interrupt: stops under the finger, no jump', drift < 1, `drift while held ${r2(drift)} px`)
  check('c_interrupt: lands on an item after the gentle drag', s.endIdx === 1 && Math.abs(s.overshootPx) < 3, `idx ${s.endIdx}, overshoot ${s.overshootPx}`)
}
if (want('c_rtl')) {
  const { ctx, page } = await open({ demo: 'carousel', rtl: 1 }, { w: 800 })
  await swipe(page, 'c-after', [[160, 80, 8]]); await wait(1100)
  const s = scoreCarousel(await page.evaluate(() => window.__log), 'c-after', -1)
  rows.push({ scen: 'c_rtl', v: 'after', ...s }); await ctx.close()
  check('c_rtl after: a rightward flick advances 2 items in RTL', s.endIdx === 2, `got ${s.endIdx}`)
}
if (want('c_reduced')) {
  const { ctx, page } = await open({ demo: 'carousel' }, { w: 800, reduced: true })
  await swipe(page, 'c-after', [[-160, 80, 8]]); await wait(600)
  const s = scoreCarousel(await page.evaluate(() => window.__log), 'c-after')
  rows.push({ scen: 'c_reduced', v: 'after', ...s }); await ctx.close()
  check('c_reduced: lands on the projected item with no travel frames', s.endIdx === 2 && s.midFrames === 0, `idx ${s.endIdx}, in-flight frames ${s.midFrames}`)
}

for (const v of ['before', 'after']) for (const [name, reduced, closeAt] of [['o_open', false, null], ['o_interrupt', false, 120], ['o_reduced', true, null]]) {
  if (!want(name)) continue
  const { ctx, page } = await open({ demo: 'overlay' }, { w: 800, reduced })
  await page.click(`#o-${v} .open`)
  if (closeAt) { await wait(closeAt); await page.keyboard.press('Escape') }
  await wait(900)
  const s = scoreOverlay(await page.evaluate(() => window.__log), `o-${v}`), { end, ...rest } = s
  rows.push({ scen: name, v, ...rest, endScale: end.scale, endSheetY: end.sheetY, endOp: end.op }); await ctx.close()
  if (v !== 'after') continue
  if (name === 'o_open') {
    check('o_open after: page recedes to .94 and the scrim comes up', Math.abs(s.minScale - .94) < .005 && s.maxScrim > .35, `min scale ${s.minScale}, scrim ${s.maxScrim}`)
    check('o_open after: no overshoot past the resting scale', s.minScale >= .9395, `min ${s.minScale}`)
  }
  if (name === 'o_interrupt') {
    check('o_interrupt after: closed mid-open (0.1<p<0.9)', s.closeAtP > .1 && s.closeAtP < .9, `p ${s.closeAtP}`)
    check('o_interrupt after: reverses from its current value (no jump)', s.jumpSheetPx <= s.leadStepSheetPx * 1.2 + 1 && s.jumpScale <= s.leadStepScale * 1.2 + 1e-3, `sheet step ${s.jumpSheetPx} vs ${s.leadStepSheetPx} before; scale step ${s.jumpScale} vs ${s.leadStepScale}`)
    check('o_interrupt after: ends fully closed', s.end.scale > .9999 && s.end.scrim < .001 && (s.end.sheetY >= 559 || s.end.op < .001), `scale ${s.end.scale}, scrim ${s.end.scrim}, sheet top ${s.end.sheetY}`)
  }
  if (name === 'o_reduced') check('o_reduced after: no travel, no recede, fade kept', s.sheetTravelPx < .5 && s.minScale > .9999 && s.end.op > .99 && s.settleMs < 300, `travel ${s.sheetTravelPx}, min scale ${s.minScale}, op ${s.end.op}, fade ${s.settleMs} ms`)
}

const shot = (page, demo, file) => page.locator(`[data-demo=${demo}]`).screenshot({ path: join(shots, file) })
if (shots) {   // side by side, slow-motion clock so a still lands mid-flight
  const { ctx, page } = await open({ slow: 6 }, { w: 800, h: 1260 })
  await swipe(page, ['c-before', 'c-after'], [[-160, 80, 8]]); await wait(6 * 90)
  await shot(page, 'carousel', 'carousel-mid-release.png')
  await wait(1800); await shot(page, 'carousel', 'carousel-settled.png')
  await page.evaluate(() => { document.getElementById('o-before').__set(true); document.getElementById('o-after').__set(true) }); await wait(6 * 110)
  await shot(page, 'overlay', 'overlay-mid-open.png')
  await wait(6 * 400); await shot(page, 'overlay', 'overlay-open.png')
  await ctx.close()
  const r = await open({ slow: 6 }, { w: 800, h: 1260 });
  await r.page.evaluate(() => { document.getElementById('o-before').__set(true); document.getElementById('o-after').__set(true) }); await wait(6 * 120)
  await r.page.evaluate(() => { document.getElementById('o-before').__set(false); document.getElementById('o-after').__set(false) }); await wait(6 * 25)
  await shot(r.page, 'overlay', 'overlay-interrupted.png')
  await r.ctx.close()
}
await browser.close()
for (const r of rows) console.log(JSON.stringify(r))
for (const c of checks) console.log(`${c.pass ? 'PASS' : 'FAIL'}  ${c.name} — ${c.detail}`)
process.exitCode = checks.every(c => c.pass) ? 0 : 1
