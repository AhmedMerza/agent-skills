// Micro-interaction lab runner. Every variant is a query param of index.html; every scenario runs in-page
// (real timing: Playwright mouse steps cost ~30 ms each, too slow for a 90 ms tap or a 160 ms flick).
// node run.mjs <m> '<json array of configs>' [--only s1,s2] [--throttle 6] [--reduced] [--video dir]
//   m: hold | upload | slider      config: {"v":"A"} | {"v":"W","rtl":"1"} | {"v":"W","hold":"600"} | {"v":"W","ts":"4"}
// --size WxH sets the viewport; --rec WxH the video size (record a small viewport scaled up to match a zoomed reference).
// Prints one JSON row per config × scenario. Long-frame counts are only meaningful with probe:"0".
import { chromium } from 'playwright'
import { pathToFileURL } from 'node:url'
const here = new URL('.', import.meta.url).pathname
const args = process.argv.slice(2), M = args[0], configs = JSON.parse(args[1])
const opt = k => { const i = args.indexOf(k); return i > 0 ? args[i + 1] : null }
const videoDir = opt('--video'), throttle = +(opt('--throttle') || 0), only = opt('--only')?.split(','), reduced = args.includes('--reduced')
const SOLO = !configs.some(c => c.layout === 'list') && !['upload-list'].includes(M)
const SCN = { hold: SOLO ? ['tap', 'release', 'complete', 'early', 'lateUndo', 'scroll', 'drift', 'keys'] : ['tap', 'release', 'complete', 'lateUndo', 'scroll', 'drift', 'tremor', 'repress', 'keys'], upload: ['hover', 'stream', 'fail', 'keys'], slider: ['reel', 'drag', 'flick', 'tap', 'edge', 'keys'] }[M]
const R = Math.round, r1 = n => Math.round(n * 10) / 10
const mk = (log, pre) => log.filter(e => e.mark?.startsWith(pre))
const mT = (log, pre) => mk(log, pre)[0]?.t
const pct = (a, q) => { if (!a.length) return null; const s = [...a].sort((x, y) => x - y); return s[Math.min(s.length - 1, Math.floor(q * s.length))] }

function generic(log) {
  const F = log.filter(e => !e.mark); let long = 0, maxF = 0
  for (let i = 1; i < F.length; i++) { const d = F[i].rt - F[i - 1].rt; if (d > 25) long++; maxF = Math.max(maxF, d) }
  return { F, out: { longFrames: long, maxFrameMs: R(maxF) } }
}

function scoreHold(log, scen, V) {
  const { F, out } = generic(log); if (!F[0]?.x) return out
  const FW = V.fill === 'ring' ? 107 : 132, down = mT(log, 'down'), del = mT(log, 'deleted'), up = mT(log, 'up:'), ud = mT(log, 'undo')
  const after = t => F.filter(f => f.t > t)
  const first = after(down).find(f => f.x.p * FW >= 3 || f.x.sc < .985)   // perceptible: 3 px of fill or a 1.5% press
  out.deleted = !!del
  out.firstResponseMs = first ? R(first.t - down) : null
  if (del) { const pre = F.filter(f => f.t <= del && f.t > down).at(-1); out.fillAtDelete = pre ? pre.x.p : null;   /* the frame BEFORE the delete; the delete frame removes the row */ out.holdToDeleteMs = R(del - down) }
  // "looks done but isn't": the readout is full while nothing has happened yet
  const full = F.filter(f => f.t > down && f.x.p >= .99 && (!del || f.t < del)); out.fullNotDoneMs = full.length ? R((del ?? full.at(-1).t) - full[0].t) : 0
  if (up && (!del || up < del)) {
    const A = F.filter(f => f.t >= up && f.t < (mk(log, 'down')[1]?.t ?? 9e15)); let rise = 0, step = 0
    for (let i = 1; i < A.length; i++) { const d = A[i].x.p - A[i - 1].x.p; if (d > .002) rise++; step = Math.max(step, Math.abs(d) * FW) }
    const e = A.find(f => f.x.p < .01); Object.assign(out, { pAtRelease: A[0]?.x.p, riseAfterReleaseFrames: rise, emptyMs: e ? R(e.t - up) : null, cancelMaxStepPx: r1(step) })
  }
  if (del) {
    const G = F.filter(f => f.t >= del && (!ud || f.t < ud)); let step = 0, settled = 0, overlap = 0, squash = 0, prev = null
    for (const f of G) {
      const real = f.x.rows.filter(r => r[0] !== 'ghost' && r[2] > 60), ghosts = f.x.rows.filter(r => (r[0] === 'ghost' || r[2] <= 60) && r[3] > .3)
      for (const g of ghosts) if (real.some(r => r[0] !== g[0] && r[1] < g[1] + g[2] - 4 && r[1] + r[2] > g[1] + 4)) { overlap++; break }
      if (f.x.rows.some(r => r[0] !== 'ghost' && r[2] > 4 && r[2] < 60 && r[3] > .3)) squash++
      if (prev) { let moved = false; for (const r of real) { const q = prev.find(p => p[0] === r[0]); if (q) { const d = Math.abs(r[1] - q[1]); step = Math.max(step, d); if (d > .3) moved = true } } if (moved) settled = f.t - del }
      prev = real
    }
    const foc = F.find(f => f.t > del + 120)
    Object.assign(out, { gapSettleMs: R(settled), gapMaxStepPx: r1(step), ghostOverlapFrames: overlap, squashedRowFrames: squash, focusAfterDelete: foc?.x.ae, toastShown: !!mT(log, 'toastIn') })
  }
  if (ud) {
    const G = F.filter(f => f.t >= ud); let settled = 0, step = 0
    for (let i = 1; i < G.length; i++) for (const r of G[i].x.rows) { const q = G[i - 1].x.rows.find(p => p[0] === r[0]); if (q && r[0] !== 'ghost') { const d = Math.abs(r[1] - q[1]); step = Math.max(step, d); if (d > .3) settled = G[i].t - ud } }
    Object.assign(out, { undoSettleMs: R(settled), undoMaxStepPx: r1(step), focusAfterUndo: G.find(f => f.t > ud + 120)?.x.ae })
  }
  const end = F.at(-1).x.rows.filter(r => r[0] !== 'ghost').map(r => r[0]).join('')
  out.endOrder = end.replace(/f/g, ''); out.restoredInPlace = end === 'f1f2f3f4f5f6'
  out.announced = mk(log, 'say:').map(m => m.mark.slice(4).slice(0, 40))
  if (del && (scen === 'complete' || scen === 'lateUndo')) out.undoWorked = !!ud && end === 'f1f2f3f4f5f6' && !!mk(log, 'toastIn').length && (() => { const o = mk(log, 'toastOut').find(m => m.t > del); return !o || o.t >= ud })()
  if (scen === 'keys') out.undoWorked = !!ud && end === 'f1f2f3f4f5f6'
  return out
}


function scoreSolo(log, scen, V) {
  const { F, out } = generic(log); if (!F[0]?.x) return out
  const down = mT(log, 'down'), del = mT(log, 'deleted'), up = mT(log, 'up:'), ud = mT(log, 'undo:')
  const first = F.find(f => f.t > down && (f.x.p * f.x.w >= 3 || f.x.sc < .985))
  Object.assign(out, { deleted: !!del, firstResponseMs: first ? R(first.t - down) : null })
  const full = F.filter(f => f.t > down && f.x.p >= .99 && (!del || f.t < del)); out.fullNotDoneMs = full.length ? R((del ?? full.at(-1).t) - full[0].t) : 0
  if (up && (!del || up < del)) { const A = F.filter(f => f.t >= up); let rise = 0, step = 0
    for (let i = 1; i < A.length; i++) { const d = A[i].x.p - A[i - 1].x.p; if (d > .002) rise++; step = Math.max(step, Math.abs(d) * A[i].x.w) }
    const e = A.find(f => f.x.p < .01); Object.assign(out, { riseAfterReleaseFrames: rise, emptyMs: e ? R(e.t - up) : null, cancelMaxStepPx: r1(step) }) }
  if (del) {
    const after = F.filter(f => f.t >= del && (!ud || f.t < ud)), ready = after.find(f => f.x.un >= .9 || f.x.toast >= .9)
    let blank = 0; for (const f of after) { if (ready && f.t >= ready.t) break; if (f.x.fallen === 0 && f.x.un < .5 && f.x.toast < .5) continue; blank++ }
    const allFallen = after.find(f => f.x.fallen > 0 && after.every(g => g.t < f.t || g.x.fallen >= f.x.fallen))
    Object.assign(out, { undoReadableMs: ready ? R(ready.t - del) : null, focusAfterDelete: after.find(f => f.t > del + 100)?.x.ae, swallowedLiftClick: !!mT(log, 'clickSwallowed') }) }
  const end = F.at(-1).x
  out.endState = end.st; out.labelBack = end.lab === 1
  if (ud) { const back = F.find(f => f.t > ud && f.x.lab === 1 && F.filter(g => g.t > f.t).every(g => Math.abs(g.x.w - end.w) < .5)); out.undoSettleMs = back ? R(back.t - ud) : null }
  if (['complete', 'early', 'lateUndo', 'keys'].includes(scen)) out.undoWorked = !!ud && end.st === 'idle' && end.lab === 1
  out.announced = mk(log, 'say:').map(m => m.mark.slice(4).slice(0, 40))
  return out
}

function scoreUpload(log, scen, V) {
  const { F, out } = generic(log); if (!F[0]?.x) return out
  if (scen === 'hover') {
    const [zl, zt, zrr, zb] = F[0].x.zr, inZ = f => f.x.px && f.x.px[0] > zl + 2 && f.x.px[0] < zrr - 2 && f.x.px[1] > zt + 2 && f.x.px[1] < zb - 2
    const on = f => f.x.lbl === 1 || f.x.over > 0, offF = f => f.x.lbl === 0
    const enter = F.find(inZ), resp = F.find(f => f.t >= enter.t && on(f))
    let off = 0, flips = 0; for (let i = 1; i < F.length; i++) { const f = F[i]; if (inZ(f) && f.t > resp.t && offF(f)) off++; if (on(F[i - 1]) !== on(f)) flips++ }
    const leftF = F.filter(f => f.t > enter.t && !inZ(f) && f.x.px && f.x.px[1] > zb)[0], gone = leftF && F.find(f => f.t >= leftF.t && offF(f))
    Object.assign(out, { dragResponseMs: R(resp.t - enter.t), offWhileInsideFrames: off, highlightToggles: flips, leaveToOffMs: gone ? R(gone.t - leftF.t) : null })
    return out
  }
  if (scen === 'keys') { out.picker = !!mT(log, 'picker'); return out }
  const names = [...new Set(F.flatMap(f => f.x.f.map(r => r[0])))]
  out.files = names.map(n => {
    const G = F.map(f => ({ t: f.t, r: f.x.f.find(r => r[0] === n) })).filter(g => g.r)
    const realAt = mk(log, `real:${n}:`).map(m => [m.t, +m.mark.split(':')[2]]), retry = mT(log, 'retry:' + n) ?? 9e15
    let back = 0, slide = 0, ahead = 0, jump = 0, disagree = 0, lags = [], tlags = [], silent = 0, silentRun = 0, prev = null
    for (const g of G) { const [, real, d, txt, state, att, ck, spin] = g.r, num = /^\d+%$/.test(txt) ? parseInt(txt) : null
      if (prev && prev.r[5] === att && d < prev.r[2] - .002) back++
      if (prev && g.t > retry && d < prev.r[2] - .002 && d > .01) slide++
      if (d > real + .005 && state !== 'morph' && state !== 'done') ahead++
      if (state === 'up') { lags.push((real - d) * 100); const reached = realAt.filter(([t]) => t < g.t).find(([, v]) => v >= d - .001); if (reached && real > d + .001) tlags.push(g.t - reached[0]) }
      if (prev && num != null && prev.num != null) jump = Math.max(jump, num - prev.num)
      if (num != null && d > .001 && Math.abs(num - d * 100) > 3 && state !== 'failed') disagree++   // once the bar shows (the solo track stays empty until ~83%)
      if ((state === 'proc' || state === 'doneWait') && num != null && spin < .5) { silentRun += prev ? g.t - prev.t : 0; silent = Math.max(silent, silentRun) } else silentRun = 0
      prev = { ...g, num } }
    const doneT = mT(log, 'done:' + n), ckT = G.find(g => g.r[6] >= .99)?.t, drop = mT(log, 'drop'), bytes = mT(log, 'bytes:' + n)
    return { n, backFrames: back, backSlideAfterRetryFrames: slide, aheadOfRealFrames: ahead, lagP50pts: r1(pct(lags, .5) ?? 0), lagP90pts: r1(pct(lags, .9) ?? 0), timeLagP50ms: R(pct(tlags, .5) ?? 0),
      maxTextJumpPts: jump, barTextDisagreeFrames: disagree, silentAt100Ms: R(silent), bytesToCheckMs: bytes && ckT ? R(ckT - bytes) : null, doneToCheckMs: doneT && ckT ? R(ckT - doneT) : null,
      failToErrorMs: mT(log, 'fail:' + n) ? R((G.find(g => g.r[3] === 'Failed' || g.r[3] === 'فشل')?.t ?? 9e15) - mT(log, 'fail:' + n)) : undefined, ariaUpdates: G.at(-1).r[9], ok: G.at(-1).r[4] === 'done' }
  })
  out.announced = mk(log, 'say:').map(m => m.mark.slice(4))
  return out
}

function scoreSlider(log, scen) {
  const { F, out } = generic(log); if (!F[0]?.x) return out
  const down = mT(log, 'down'), up = mT(log, 'up'), card = F[0]?.x.vw > 400 ? [0, F[0].x.vw] : [16, 374]
  if (down) {
    const H = F.filter(f => f.t > down && f.t <= up && f.x.px != null), lag = H.map(f => Math.abs(f.x.th - f.x.px))
    const fr = F.find(f => f.t > down && f.x.px != null && Math.abs(f.x.th - f.x.px) < 2.5), b = F.find(f => f.t > down && f.x.bub[1] >= .5)
    const g = up && F.find(f => f.t > up && f.x.bub[1] < .05), V = F.filter(f => f.x.bub[1] >= .5), off = V.map(f => Math.abs(f.x.bub[0] - f.x.th))
    Object.assign(out, { pressToThumbMs: fr ? R(fr.t - down) : null, thumbLagP50px: r1(pct(lag, .5) ?? 0), thumbLagMaxPx: r1(Math.max(0, ...lag)), pressToBubbleMs: b ? R(b.t - down) : null,
      bubbleOffP50px: r1(pct(off, .5) ?? 0), bubbleOffMaxPx: r1(Math.max(0, ...off)), releaseToGoneMs: g ? R(g.t - up) : null })
  }
  const V = F.filter(f => f.x.bub[1] >= .5)
  out.wrongValueFrames = V.filter(f => !f.x.bub[3].includes('?') && f.x.bub[3] !== String(f.x.v)).length   // readable and wrong
  out.midRollFrames = V.filter(f => f.x.bub[3].includes('?')).length                                          // a column between digits
  out.wrongTextFrames = out.wrongValueFrames + out.midRollFrames
  out.shownFrames = V.length
  out.clipFrames = F.filter(f => f.x.bub[1] > .05 && (f.x.bub[4] < card[0] || f.x.bub[5] > card[1])).length
  out.endValue = F.at(-1).x.v; out.valuetext = F.at(-1).x.vt
  if (scen === 'keys') { const K = F.filter(f => f.t >= mT(log, 'key:') && f.t <= mk(log, 'key:').at(-1).t + 100); out.bubbleOnKeys = K.some(f => f.x.bub[1] >= .5); out.bubbleGoneAfterBlur = F.at(-1).x.bub[1] < .05 }
  return out
}

const browser = await chromium.launch()
const out = []
for (const cfg of configs) for (const scen of SCN) {
  if (only && !only.includes(scen)) continue
  const t0 = Date.now()
  const [VW, VH] = (opt('--size') || '390x844').split('x').map(Number)
  const ctx = await browser.newContext({ viewport: { width: VW, height: VH }, deviceScaleFactor: 1, reducedMotion: reduced ? 'reduce' : 'no-preference', hasTouch: true,
    ...(videoDir ? { recordVideo: { dir: videoDir, size: (([w, h]) => ({ width: w, height: h }))((opt('--rec') || `${VW}x${VH}`).split('x').map(Number)) } } : {}) })
  const page = await ctx.newPage()
  page.on('pageerror', e => console.error('PAGEERR', scen, e.message))
  page.on('filechooser', () => {})
  if (throttle) { const c = await ctx.newCDPSession(page); await c.send('Emulation.setCPUThrottlingRate', { rate: throttle }) }
  await page.goto(pathToFileURL(here + 'index.html').href + '?' + new URLSearchParams({ m: M, ...cfg }))
  await page.waitForTimeout(400)
  const startMs = Date.now() - t0
  const { V } = await page.evaluate(n => window.__run(n), scen)
  const log = await page.evaluate(() => window.__log)
  const vid = videoDir ? page.video() : null
  await ctx.close()
  const row = { cfg: Object.entries(cfg).map(([k, v]) => k === 'v' ? v : `${k}=${v}`).join(' '), scen,
    ...(M === 'hold' ? (V.layout === 'list' ? scoreHold(log, scen, V) : scoreSolo(log, scen, V)) : M === 'upload' ? scoreUpload(log, scen, V) : scoreSlider(log, scen)) }
  if (vid) { row.video = await vid.path(); row.videoStartMs = startMs }
  out.push(row)
}
await browser.close()
console.log(JSON.stringify(out))
