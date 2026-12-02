// Record one scenario at a given viewport and save the video plus its log marks (for syncing with a reference clip).
// node rec.mjs <m> '<cfg json>' <scenario> <WxH> <out-basename>   -> <out>.webm + <out>.json ({ startMs, marks })
import { chromium } from 'playwright'
import { pathToFileURL } from 'node:url'
import { writeFileSync, renameSync } from 'node:fs'
import { dirname } from 'node:path'
const here = new URL('.', import.meta.url).pathname
const [m, cfgS, scen, size, out] = process.argv.slice(2), [W, H] = size.split('x').map(Number), cfg = JSON.parse(cfgS)
const browser = await chromium.launch()
const ctx = await browser.newContext({ viewport: { width: W, height: H }, deviceScaleFactor: 1, recordVideo: { dir: dirname(out), size: { width: W, height: H } } })
const page = await ctx.newPage(), t0 = Date.now()
await page.goto(pathToFileURL(here + 'index.html').href + '?' + new URLSearchParams({ m, ...cfg }))
await page.waitForTimeout(500 * (+cfg.ts || 1))
const startMs = Date.now() - t0
await page.evaluate(n => window.__run(n), scen)
const log = await page.evaluate(() => window.__log.filter(e => e.mark))
const vid = page.video(); await ctx.close(); renameSync(await vid.path(), out + '.webm')
writeFileSync(out + '.json', JSON.stringify({ startMs, ts: +cfg.ts || 1, marks: log }))
await browser.close()
