# Any other stack, and pure algorithms

## Measure
1. **CPU time against wall time** (`/usr/bin/time -v`). CPU near wall: it is working, so profile the code. CPU far below wall: it is waiting, so look at network, disk, locks, sleeps and pools.
2. Then a sampling profiler for that runtime: Python `py-spy`/`cProfile`, Go `pprof`, Rust/C/C++ `perf`, Java/Kotlin JFR, .NET `dotnet-trace`, Ruby `stackprof`, shell `strace -c -f`.
3. Memory: allocation rate and peak. Heavy garbage collection appears as CPU spread everywhere.
4. Run at 1×, 2× and 4× the input. Time growing faster than the input means the algorithm is the problem; no tuning fixes that.

## Try, in this order
1. Skip work whose inputs did not change (hash, timestamp, incremental update).
2. Fix the growth: index by key in place of nested scans, sort once, stream in place of loading all, keep running totals.
3. Batch I/O: fewer round trips, buffers, bulk calls, connection reuse.
4. Overlap independent waits, with a limit. Use more cores only for real CPU work.
5. Reduce allocation and copying; keep data in flat arrays; use the native or vectorized function.
6. Startup for short commands: lazy imports, fewer child processes, a compiled build.
7. Compiler and runtime settings last.

## Tools
- `ab.py` for any command that ends and prints a repeatable result.
- `fast-anything` (optional, third party) can profile and trial edits on a self-contained script. It does not see a PHP app's queries and does not isolate a database. Read its docs for the language first, and ask before installing.

## Traps
- A constant input can be optimized away or be unusually kind. Use real and awkward data.
- Parallel is slower when the shared part (lock, disk, database) is already the limit.
- Faster on average but worse at p95 is usually a loss for people.
