# Browser, JavaScript, TypeScript, Node

## Measure
- Production build, never the dev server. Clean profile, no extensions. Cold cache and warm cache, and also in-app navigation: in a single-page app, users do that far more than a first load.
- Run on this PC and with a mid-range phone profile (CPU slowed 4×, mobile network).
- Record: server response, first and largest paint, layout shift, main-thread blocking, **response to a tap or keystroke**, bytes and request count, JS used against JS sent (Coverage).
- Performance panel for long tasks; Vue/React DevTools profiler for which components render and why; a bundle visualizer for what is in the main chunk.
- Node: `node --cpu-prof`, `--heap-prof`, and event-loop delay under several simultaneous requests.

## Try
| Gap | Try |
|---|---|
| Waterfall: HTML → JS → data → image | Data in the first response, preload the one main image/font, start independent requests together |
| Large JS | Remove or replace the package, import only the used part, split by route, load charts/editors/maps/PDF on use, drop old-browser output and duplicate versions |
| Large JSON | Only fields shown, page on the server, brotli/gzip |
| Images | Right size for the slot, AVIF/WebP, `width`/`height`, lazy below the fold, **never lazy for the main image**. Keep a full-size original where people must zoom |
| Fonts | Fewer weights, subsets (keep Arabic and other used scripts), `woff2`, `font-display`, preload one |
| Long lists and tables | Virtualize or paginate; `content-visibility` |
| Too many renders | State close to where it is used, stable keys and props, `computed`, `shallowRef`/`markRaw` for big data, `v-memo`/`memo` only where the profiler shows it |
| Typing or scrolling lags | Debounce the request, not the typing; cancel old requests; passive listeners; split long tasks; a worker for heavy work |
| Layout thrash | Read all, then write all; animate only `transform` and `opacity` |
| Repeat visits | Hashed files with long `immutable` caching, stale-while-revalidate data, back/forward cache |
| Next page | Prefetch on hover or when visible, for safe GET pages only |
| Third-party scripts | Remove, delay until idle, or load on interaction |

## JS/TS code
- `Map`/`Set` in place of `find`/`includes` inside loops; one pass in place of chained `filter().map()` on large arrays; no spread copy inside `reduce`; no `await` in a loop for independent work (`Promise.all` with a limit).
- Node: stream large bodies, reuse connections, no `*Sync` calls in a request, heavy CPU in a worker thread.
- TypeScript types cost nothing at runtime. Compile target, enums/decorators and polyfills can.
- Micro-benchmarks lie: use the result, vary the input, warm up, then confirm in the real page.

## Traps
- Lighthouse scores move by several points between runs. Compare the timings over many runs, not one score.
- Many tiny chunks can be slower than a few medium ones. Measure navigation after each split.
- `memo` and `computed` around cheap work add cost.
