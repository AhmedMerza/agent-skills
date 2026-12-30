// Measures one interaction in a running page. Load once per page (agent-browser eval), then:
//   __ia.start('<css of the list>', '<optional part of the request URL>')   do the real action   await __ia.stop()
//   __ia.form('<optional css of the form>')   right after clicking submit on an empty or wrong form
// interaction-selftest.sh proves it catches the bad cases and passes the good ones.
(() => {
  const LIMIT = { freezeMs: 200, rowsMs: 300 }
  let run = null

  const start = (region = 'body', match = '') => {
    if (run) run.off()
    const root = document.querySelector(region)
    if (!root) throw new Error(`no element for ${region}`)
    const r = run = { match, t0: performance.now(), pending: 0, tasks: [], responses: [], inputs: [], paints: [] }
    const po = new PerformanceObserver(l => l.getEntries().forEach(e => {
      if (e.entryType === 'longtask') r.tasks.push(e)
      else if (['fetch', 'xmlhttprequest'].includes(e.initiatorType) && e.name.includes(match)) r.responses.push(e.responseEnd)
    }))
    po.observe({ type: 'longtask' })
    po.observe({ type: 'resource' })
    // Rows count when they are painted, not when they enter the DOM
    const mo = new MutationObserver(list => {
      if (list.some(m => m.type === 'characterData' || m.addedNodes.length))
        requestAnimationFrame(() => setTimeout(() => r.paints.push(performance.now())))
    })
    mo.observe(root, { childList: true, characterData: true, subtree: true })
    const onInput = e => r.inputs.push(e.timeStamp)
    const kinds = ['keydown', 'pointerdown', 'input']
    kinds.forEach(k => addEventListener(k, onInput, true))
    // Requests still on their way, so a skeleton is never taken for the rows
    const { fetch: send } = window
    const xhrSend = XMLHttpRequest.prototype.send
    window.fetch = (...a) => {
      const answer = send.apply(window, a)
      if (!String(a[0]?.url ?? a[0]).includes(match)) return answer
      r.pending++
      const done = () => { r.pending-- }
      answer.then(done, done)
      return answer
    }
    XMLHttpRequest.prototype.send = function (...a) {
      r.pending++
      this.addEventListener('loadend', () => { r.pending-- }, { once: true })
      return xhrSend.apply(this, a)
    }
    r.off = () => { window.fetch = send; XMLHttpRequest.prototype.send = xhrSend; po.disconnect(); mo.disconnect(); kinds.forEach(k => removeEventListener(k, onInput, true)) }
    return 'recording'
  }

  // Waits for the answer, then for the rows, then until the list is still for `quiet` ms; at most `max` ms.
  // A quiet page alone is not the end: rows can come seconds after a quick answer, which is the bug to catch.
  const stop = async (quiet = 1000, max = 10000) => {
    const r = run
    if (!r) throw new Error('call __ia.start first')
    const began = performance.now()
    const arrived = () => r.pending ? false : r.responses.length
      ? r.paints.some(t => t >= Math.max(...r.responses))
      : !r.match && r.paints.length > 0
    const last = () => Math.max(began, ...r.paints, ...r.responses, ...r.tasks.map(t => t.startTime + t.duration))
    while ((!arrived() || performance.now() - last() < quiet) && performance.now() - began < max)
      await new Promise(done => setTimeout(done, 50))
    r.off()
    run = null
    // From the last answer; a list filtered in the browser has no request, so from the last input
    const from = r.responses.length ? Math.max(...r.responses) : Math.max(...r.inputs, r.t0)
    const after = r.paints.filter(t => t >= from)
    const worstFreezeMs = Math.round(Math.max(0, ...r.tasks.map(t => t.duration)))
    const firstRowsMs = after.length ? Math.round(after[0] - from) : null
    return {
      pass: worstFreezeMs <= LIMIT.freezeMs && firstRowsMs !== null && firstRowsMs <= LIMIT.rowsMs,
      worstFreezeMs,
      firstRowsMs, // null: the list never changed, so nothing was measured
      allRowsMs: after.length ? Math.round(after.at(-1) - from) : null,
      from: r.responses.length ? 'last response' : 'last input',
      requests: r.responses.length,
    }
  }

  const form = (region = 'body') => {
    const root = document.querySelector(region)
    const visible = el => el.getClientRects().length > 0
    const label = el => el && (el.name || el.id || el.getAttribute('aria-label') || el.tagName.toLowerCase())
    const bad = [...root.querySelectorAll('[aria-invalid="true"], .v-input--error')].filter(visible)
    const first = bad[0]
    if (!first) return { pass: false, why: 'no field is marked as wrong' }
    const active = document.activeElement
    const focused = first === active || first.contains(active)
    const b = first.getBoundingClientRect()
    const hit = document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2)
    const onScreen = !!hit && (first === hit || first.contains(hit))
    const field = first.matches('input, select, textarea') ? first : first.querySelector('input, select, textarea') || first
    return { pass: focused && onScreen, focused, onScreen, firstWrong: label(field), activeElement: label(active) }
  }

  window.__ia = { start, stop, form, LIMIT }
})()
