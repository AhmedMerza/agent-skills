---
name: speed-up
description: "Make a page, screen, endpoint, query, job, command or whole app as fast as it can be, even when nobody calls it slow. Works on any stack: Laravel/PHP, JavaScript/TypeScript, Vue/React/Inertia, Node, Flutter/Dart, SQL, Python and others. Splits the full wait into slices, measures the lowest time each slice could take, then tries one change at a time and keeps every proven gain until nothing measurable is left. Use on /speed-up, or when the user says make it faster, speed up, optimize, fine-tune, fastest possible, performance pass, or check whether this can be faster. Slow builds, test runs and waits go to time-doctor; slow CI goes to ci-doctor."
---

# /speed-up: take it to its floor

The question is never "is this slow?". It is "**what is the lowest time this could take, and what is in the way?**" A 200 ms page whose floor is 40 ms has 160 ms to win.

**"Already fast enough" is not a result.** The only ways to finish are in step 6.

Tools (Debugbar, EXPLAIN, Xdebug, DevTools, Lighthouse) only show where time goes. The speed comes from the loop in step 4.

## 1. Set the target

- **One thing** (page, screen, endpoint, job, function): go to step 2.
- **"Everything", or an app:** list every page, screen, endpoint, job and command from the code (route list, router, scheduler). Fix the **shared cost** first: boot, middleware, layout data, main bundle, compression, app startup, since it speeds up every row. Then work down the list by *time × how often it is used*. Keep the list in a ledger file outside tracked files, with a state for each row, so another session can continue. Rows not reached are reported as **not checked**, never as fine.

**Ask the live system before reading code** (read-only, where the project allows it): Pulse, APM, the slow-query log and access logs name the real targets in minutes. Then compare the slow **share**, not the count, by user, tenant and endpoint. If one account is slow on every page, the cause is that account's data in shared code (sessions, logins, permissions, notifications), not the pages.

Read the playbook for each layer involved, before measuring:

| Layer | Read |
|---|---|
| Laravel, PHP, Blade, Inertia server side | [reference/laravel.md](reference/laravel.md) |
| SQL, in any app | [reference/database.md](reference/database.md) |
| Browser, JavaScript, TypeScript, Vue, React, Node | [reference/web-js.md](reference/web-js.md) |
| Flutter, Dart | [reference/flutter.md](reference/flutter.md) |
| Anything else, or a pure algorithm | [reference/other.md](reference/other.md) |

A page normally crosses three of them. Follow the wait across all of them, not only the one you were shown.

## 2. Build an honest test bench

- **Own branch or worktree, disposable database.** Benchmarks repeat the work: fake mail, queues, payments and outside calls. A copy of the code does not protect a shared database. Never load-test production.
- **Real size.** Fill the tables to production row counts and pick a heavy real case (the biggest customer, the longest list). A 20-row database hides nearly every problem. Use production only for reads the project allows: row counts, `EXPLAIN`, slow-query and request logs.
- **Production mode.** Release build, caches on, debug bar and Xdebug **off**. Profile in one run and time in another: profilers distort time.
- **Real device conditions.** For screens, a mid-range phone and mobile network as well as this PC.
- **Lock the behaviour first.** Save the output (HTML, JSON, rows, screenshot, totals) and run the existing tests, so that "faster but different" is caught. If nothing covers the result, write that check now.

## 3. Split the wait, then find each floor

Measure from the user's tap to the finished, usable result, cold and warm, and split it until no unexplained slice is above about 5% of the total:

`network → server boot → middleware → queries → own code → outside calls → building the response → transfer → parse/JS → render → images/fonts → settle`

Then measure the **floor** of each large slice on this same machine. Do not guess it:

| Slice | Floor to measure |
|---|---|
| Server | An empty route in the same app, same middleware |
| Query | The same rows fetched by primary key or a covering index |
| Own code | One pass over the same data doing only the necessary work |
| Transfer | Only the bytes the screen really shows, compressed |
| Client | The same shell with static data |

Write the table: slice, now, floor, gap. **Work on the biggest gap,** not the biggest slice and not the easiest fix.

## 4. The loop

For the biggest gap, go through **all eight questions, in this order**. The early ones win far more than the late ones, and the first idea is rarely the best:

1. **Remove:** does anyone need this work, field, query, package or request?
2. **Less:** fewer rows, columns, bytes, widgets, or items on screen?
3. **Once:** is the same thing computed, fetched or rendered twice?
4. **Ahead:** can it be done at write time, build time, or prefetched on hover/idle?
5. **Later:** can it follow the response or the first paint (deferred, queued, lazy)?
6. **Together:** can round trips be batched, or independent waits overlap?
7. **Closer:** index, memory, cache, CDN, on the device?
8. **Cheaper:** better algorithm, data structure, native function, leaner library?

Then:

- Write a one-line prediction ("removes 60 queries, saves about 90 ms"). A wrong prediction means the picture is wrong: go back to step 3.
- Make **one** change and measure old against new, interleaved, with the bundled script:
  ```
  python3 <this folder>/scripts/ab.py --a '<old command>' --b '<new command>'
  python3 <this folder>/scripts/ab.py --url-a http://127.0.0.1:8001/orders --url-b http://127.0.0.1:8002/orders --header-file h.txt
  ```
  It mixes the runs, measures the noise by running the old version twice, checks that the output is the same, and gives a verdict. **Keep startup out of the number:** when the command boots an app, let it repeat the work after a warm-up and print `ab_ms: <median>`; the script then uses that time. For browser and device numbers it cannot time, use the same rule: alternate old and new, at least 7 runs each, compare medians.
- **Keep** it when the gain is clear of the noise, the output is the same and nothing else got slower (memory, first load, writes, other pages using the same code). Otherwise **revert it**. Never leave in a change that "should help".
- Log it: change, before, after, kept or reverted, why.
- Split the wait again, since the biggest gap has moved.

Small gains count: ten proven 3% gains are 26%. When a gain is under the noise of the whole page, time that slice alone with more runs before deciding. After many tries one will look good by luck, so repeat the comparison before keeping a gain under about 5%.

**Before trusting a cache**, make the uncached path fast first; the first visitor still pays for it. State what clears it, who may see whose data (user, tenant, locale and permission belong in the key), and how old it may get.

## 5. Make the remaining wait feel shorter

Only after the real work: show the shell and known data at once, reserve space so nothing jumps, load what is visible first, update the screen before the server confirms where undo is safe, prefetch the likely next page. Report this separately from real time saved. Never add a delay or animation that holds back ready content.

## 6. When you may stop

Stop only when one of these is true, and say which:

- **At the floor:** every large slice is within about 10% of its measured floor.
- **Nothing left:** two full passes of the eight questions on the biggest gaps gave no gain clear of the noise. List what was tried.
- **Needs a yes:** the remaining gains are all in the list below. Give each one its measured or prototyped gain.
- **Budget reached:** the user set a limit. Give the remaining gaps in order.

**Challenge the floor once before stopping.** It assumes today's design. Ask what the page would look like if it had to take a tenth of the time: a summary table, a different screen flow, no server trip at all. Prototype the best answer if it is cheap, and offer it with a number.

## Authority

- **Do, then report** (inside the task's branch): query and code changes, eager loading, smaller payloads, lazy loading, bundle splits, removing duplicate work.
- **Ask first:** anything on production, server or PHP/database settings, new services or packages, a long-lived server mode, big rewrites, removing something users see, data that may now be stale, indexes on large live tables (give size, lock behaviour and write cost).
- **Never buy speed with** wrong or stale money, stock or permission data, dropped validation, authorization, history or logging, lower accessibility, or a weakened test.
- A gain too small for its added complexity is listed with its number, not built. The user can still choose it.

## 7. Prove it and keep it

- Final old against new for the whole wait, cold and warm, at real data size, and once with several users at the same time for server work.
- Run the tests and compare the saved output from step 2.
- Leave one cheap guard for each main win that fails if it comes back: a maximum query count, a payload or bundle size limit, a rebuild count. Avoid time limits in tests; they are flaky.
- After release, compare the real numbers from production logs. Until then say "proven locally".

## Output

```
<target>: <before> → <after> median, <before> → <after> p95 (n=<runs>, <data size>, <machine or device>)
Floor: <time>. Stopped because: <reason from step 6>

| Slice | Before | After | Floor | What changed |
Kept: <change: gain>            Tried and reverted: <change: result>
Needs your yes: <change: expected gain, risk>
Not checked: <pages, devices, load>
```
Lead with the times. Never report an estimate as a result.
