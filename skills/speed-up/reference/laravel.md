# Laravel / PHP

## Measure
- Timing setup: `APP_DEBUG=false`, `XDEBUG_MODE=off`, Debugbar and Telescope disabled, OPcache on, `php artisan optimize`, optimized autoloader. Clear those caches again when you go back to editing. `artisan serve` is fine for comparing two versions, but not for load: use the real PHP-FPM or Octane setup.
- Queries: count, total ms and duplicates per request (`DB::listen`, Debugbar, Telescope). Group by SQL with the values removed; the same shape N times is an N+1. `Model::preventLazyLoading()` outside production finds the hidden ones.
- PHP: `XDEBUG_MODE=profile` with `xdebug.start_with_request=trigger` for **call counts and the call tree**. It makes small functions look far too slow, so take times from a sampling profiler (Excimer, SPX) or `hrtime(true)` around the slice.
- Slices: empty route (boot), then the same with middleware, then with shared data, then the controller, then rendering/serializing.
- One pure function: a small `bench.php` that boots the app, runs it on fixed data and prints a result. Feed it to `ab.py`.

## Where the time usually is
| Look for | Try |
|---|---|
| N+1, also inside accessors, resources, policies, Blade components and `$appends` | `with`, `withCount`, `withSum`, `withExists`, or one keyed query |
| Whole models loaded for a few fields | `select`, `toBase()`, `pluck`; hydration and casts often cost more than the SQL |
| Collections doing the database's work (`get()->where()`, `->sum()`, `->count()`) | Do it in SQL |
| `paginate()` on a big table | `simplePaginate` or `cursorPaginate` when the total is not needed |
| Shared Inertia/view data on every request | Closures, only what the layout shows, cached per user |
| Everything sent on first load | `Inertia::defer`, `Inertia::optional`, partial reloads, prefetch (check the installed version) |
| Mail, webhooks, PDFs, exports, logging inside the request | Queue, or `defer()` after the response |
| Several outside calls in a row | `Http::pool`, short timeouts, cached results |
| The same lookup many times in one request | `once()`, a keyed array, memoized cache |
| Page query is fast but its `count(*)` is not (an `OR` or a common status defeats the index) | Count the rare opposite and subtract it from the total, only where the two cover every row; else `simplePaginate` |
| Rows rendered in Blade: `route()`, `diffForHumans()`, date and enum casts per row | Build one URL and fill in the id; read each cast attribute once into a variable; format on the client |
| Permission checks in a loop | Load roles and permissions once; check the set |
| Expensive value read often | Compute on write, a summary table, or `Cache::flexible` so nobody waits for the refresh |
| Session, cache or queue stored in the main database | Redis (ask first) |
| Heavy providers and middleware on every route | Deferred providers, only the route groups that need them |
| Imports and jobs, row by row | `upsert`/`insert` in chunks, `lazyById`, one transaction per chunk, no per-row events **unless history or listeners depend on them** |

- Package queries on every request (login tracking, blockers, settings, audit): check their indexes against the account with the **most** rows, and whether a "not found" result is looked up again.

## Traps
- `insert`, `upsert`, `toBase()` and bulk `update` skip model events: audit history, observers, casts and tenant scopes. Keep them working.
- `Concurrency::run` starts processes that boot the app. It pays off only for waits much longer than a boot.
- Eager loading a huge relation to show its count is slower than the N+1. Use `withCount`.
- Octane removes boot time but keeps state between requests. Ask first, and check singletons and statics.
- JIT rarely helps web requests. Measure before suggesting it.
