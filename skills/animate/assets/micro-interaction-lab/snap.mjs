// Snapshot the lab at named moments, for a measured comparison with the reference's frames.
// node snap.mjs <m> '<cfg json>' <scenario> <WxH> <outdir> '<moments json>'
//   moments: [{"name":"M1","mark":"down","at":415}]  -> PNG <outdir>/<name>.png taken `at` lab-ms after the first
//   log mark starting with `mark` ("A" = the scenario start). The page runs slowed (ts=8) so a screenshot's own
//   latency (~50 ms) costs ~6 ms of lab time.
import { chromium } from 'playwright'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
const here = new URL('.', import.meta.url).pathname
const [m, cfgS, scen, size, out, momS] = process.argv.slice(2), [W, H] = size.split('x').map(Number), TS = +(process.env.SNAP_TS || 8)
const cfg = JSON.parse(cfgS), moments = JSON.parse(momS); mkdirSync(out, { recursive: true })
const browser = await chromium.launch(), page = await browser.newPage({ viewport: { width: W, height: H }, deviceScaleFactor: 1 })
page.on('pageerror', e => console.error('PAGEERR', e.message))
await page.goto(pathToFileURL(here + 'index.html').href + '?' + new URLSearchParams({ m, ...cfg, ts: TS }))
await page.waitForTimeout(600 * TS / 2)
page.evaluate(n => window.__run(n), scen).catch(() => {})
const lab = () => page.evaluate(() => performance.now())
const done = new Set()
for (const mo of [...moments].sort((a, b) => 0)) {
  let t0 = null
  for (let i = 0; i < 4000 && t0 == null; i++) {
    t0 = await page.evaluate(k => (window.__log.find(e => e.mark?.startsWith(k)) || {}).t ?? null, mo.mark)
    if (t0 == null) await page.waitForTimeout(20)
  }
  if (t0 == null) { console.error('no mark', mo.mark); continue }
  const target = t0 * TS + mo.at * TS   // __log times are lab ms (performance.now()/TS)
  const wait = target - await lab(); if (wait > 0) await page.waitForTimeout(wait)
  await page.screenshot({ path: `${out}/${mo.name}.png` }); done.add(mo.name)
}
console.log(JSON.stringify([...done]))
await browser.close()
