#!/usr/bin/env node
// PW_DIR=/path/to/playwright/project node check.mjs <pre-fix-git-ref>
import assert from 'node:assert/strict'
import { execFile as execFileCallback, execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'

const execFile = promisify(execFileCallback)
const [baseline] = process.argv.slice(2)
assert(baseline, 'Pass the pre-fix git ref as the first argument')
const fixed = fileURLToPath(new URL('../../scripts/web.mjs', import.meta.url))
const root = fileURLToPath(new URL('../../../..', import.meta.url))
const original = execFileSync('git', ['show', baseline + ':skills/persona-walkthrough/scripts/web.mjs'], { cwd: root })
const html = readFileSync(new URL('./page.html', import.meta.url))
const scratch = mkdtempSync(join(tmpdir(), 'persona-scroll-'))
const old = join(scratch, 'old.mjs')
writeFileSync(old, original)
const server = createServer((_req, res) => {
  res.writeHead(200, { 'content-type': 'text/html' })
  res.end(html)
})

try {
  await new Promise(ok => server.listen(0, '127.0.0.1', ok))
  const url = `http://127.0.0.1:${server.address().port}/`
  for (const [version, driver] of [['old', old], ['fixed', fixed]]) {
    const results = await Promise.allSettled(['mobile', 'desktop'].map(async profile => {
      const width = profile === 'mobile' ? 390 : 1920
      const env = { ...process.env, OUT: join(scratch, version + '-' + profile), WEB_SHOT_MAX: '1920' }
      const run = async (...args) => (await execFile(process.execPath, [driver, ...args.map(String)], { env })).stdout
      const positions = async () => {
        const output = await run('texts')
        const positions = ['page', 'menu'].map(target => output.match(new RegExp(target + ' scroll (\\d+)')))
        assert(positions.every(Boolean), output)
        return positions.map(match => Number(match[1]))
      }

      try {
        await run('start', url, profile)
        for (const verb of ['scroll', 'swipe']) {
          for (const [index, target] of ['page', 'menu'].entries()) {
            const points = [80, width - 80]
            let hits = 0
            for (let trial = 0; trial < 10; trial++) {
              await run('reset', url)
              const x = points[index], otherX = points[1 - index]
              // Park the mouse on the other scroll container before the tap.
              await run('drag', otherX, 400, otherX, 400)
              await run('tap', x, 400)
              assert.deepEqual(await positions(), [0, 0])
              if (verb === 'swipe') await run('swipe', x, 650, x, 300)
              else if (trial === 0 && ((index === 1) === (profile === 'mobile'))) await run('scroll', 'down')
              else await run('scroll', 'down', x, 400)

              // Both drivers wait 400 ms after the wheel. The fixture uses immediate scrolling.
              const after = await positions()
              const misses = version === 'old' && profile === 'mobile' && verb === 'scroll'
              assert(after[misses ? 1 - index : index] > 0 && after[misses ? index : 1 - index] === 0,
                `${version} ${profile} ${verb} ${target} trial ${trial + 1}: page/menu = ${after}`)
              if (after[index] > 0) hits++
            }
            console.log(`${version} ${profile} ${verb} ${target}: ${hits}/10`)
          }
        }
      } finally {
        await run('stop')
      }
    }))
    for (const result of results) {
      if (result.status === 'rejected') throw result.reason
    }
  }
} finally {
  server.close()
  rmSync(scratch, { recursive: true, force: true })
}
