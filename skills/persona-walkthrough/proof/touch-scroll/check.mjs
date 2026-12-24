#!/usr/bin/env node
// Run from this checkout with PW_DIR set to a directory containing playwright.
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { join, dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url)), root = resolve(here, '../../../..')
const source = readFileSync(join(root, 'skills/persona-walkthrough/scripts/web.mjs'), 'utf8')
if (!source.includes("Input.synthesizeScrollGesture")) throw new Error('fixed web.mjs is missing touch gestures')
const { chromium } = createRequire(join(process.env.PW_DIR || '', 'package.json'))('playwright')
const html = readFileSync(join(here, 'page.html'))
const server = createServer((req, res) => { res.writeHead(200, { 'content-type': 'text/html' }); res.end(html) })
await new Promise(ok => server.listen(0, '127.0.0.1', ok))
const url = `http://127.0.0.1:${server.address().port}/`

async function trial(label, profile, target, touch) {
  const browser = await chromium.launch({ headless: true })
  let passed = 0
  for (let i = 0; i < 10; i++) {
    const context = await browser.newContext({ viewport: profile, isMobile: touch, hasTouch: touch })
    const page = await context.newPage(), cdp = await context.newCDPSession(page)
    await page.goto(url)
    const x = target === 'page' ? 100 : 200, y = 400, distance = page.viewportSize().height * 0.8
    if (label === 'old') { await page.mouse.move(target === 'page' ? 200 : 100, 400); await page.mouse.wheel(0, distance) }
    else if (touch) await cdp.send('Input.synthesizeScrollGesture', { x, y, yDistance: -distance, gestureSourceType: 'touch' })
    else { await page.mouse.move(x, y); await page.mouse.wheel(0, distance) }
    await page.waitForTimeout(100)
    const value = await page.evaluate(which => which === 'page' ? scrollY : document.querySelector('.overlay').scrollTop, target)
    if (value > 0) passed++
    await context.close()
  }
  await browser.close()
  return `${label} ${touch ? 'touch' : 'desktop'} ${target}: ${passed}/10`
}

console.log([
  await trial('old', { width: 390, height: 844 }, 'page', true),
  await trial('old', { width: 390, height: 844 }, 'overlay', true),
  await trial('fixed', { width: 390, height: 844 }, 'page', true),
  await trial('fixed', { width: 390, height: 844 }, 'overlay', true),
  await trial('fixed', { width: 1920, height: 1080 }, 'page', false),
].join('\n'))
server.close()
