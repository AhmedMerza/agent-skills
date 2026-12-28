---
name: time-doctor
description: "Find and fix wasted time without being told. Use on your own initiative when a local build, test run, packaging, deploy, check or wait takes or will take over about 5 minutes, when the same slow command is seen twice, when a plan contains a soak, wait-for-tonight, maintenance-window or overnight step, or when the user complains about time (slow, too long, too careful, why are we waiting); also on /time-doctor, including to rank waste from session history. Measures by phase, fixes the longest chain (caches, incremental builds, test sharding and selection, condition waits, overlap, idle soaks), then proves it with before/after numbers without weakening any check. CI pipelines (queued, slow or flaky on GitLab/GitHub) go to ci-doctor instead. A step within its budget gets one line."
---

# /time-doctor — Measure the slow step, fix its cause, prove it

Nobody should have to tell you that 20 minutes for a small change is wrong. The usual failures are waiting it out again, or "speeding up" by guesswork.

**Restraint gate.** If the step is within its budget (the project's recorded one, else about 5 minutes), say so in one line with the number and go on.
**Scope.** CI pipelines: hand to `ci-doctor`; don't repeat its work here. Ordering of workers and tasks: `lead`, "Start conditions". Code changes: `ponytail`.
**Don't stall the task.** A fix that is quicker than the time it saves goes in now. A bigger one is noted with its measured cost and done at the next boundary, not dropped.

## 1. Measure before changing anything

- **Past runs:** `python3 <this folder>/scripts/time_waste.py [--days 14] [--project <text>]` ranks classes, blind waits, repeated commands and time complaints in about a minute, over Claude Code and Codex sessions. Read its coverage line first: a source it did not read is a blind spot, not a zero. It reads transcripts, so it picks the target; it proves nothing. `--self-test` checks it.
- **This step:** split it by phase (queue, setup, dependencies, codegen, compile, tests, packaging, transfer, waiting). Use the tool's own report (test runner timings, `gradlew --profile`, `flutter build -v`, `--durations`, `--profile`), else `time` per phase or `ts -s` on the log.
- **Load:** note `uptime` and `nproc`. Load above the core count slows everything; record it beside each number.
- **CPU against wall time, first.** Compare them for one run (`/usr/bin/time -v`, or `user`+`sys` against `real`). CPU far below wall means the run is waiting, not working: sample open sockets and database lock waits before touching code. Both are invisible to a test profiler.
- **Queue apart from run.** Behind a queueing wrapper, report the two separately (its "slot acquired" line). `time_waste.py` counts both together.
- **Three runs per input before you trust a phase table.** One run hides stalls. Your own overlapping runs can block each other too; check that before blaming the code.
- **Look past the first answer.** One slow command is rarely the whole loss. Before saying "nothing to fix", put a number on each: the same command's total across all sessions; blind waits; queue and pause time; the tool's own duration against wall time (startup); the same command run again with nothing changed. Drop the ones that turn out small, and say so.
- **Name the longest chain,** not the sum. Only shortening that chain saves time; fix its biggest phase first.
- Write down: command, commit, per-phase seconds, test count, load.

## 2. Fix by cause

| What the phases show | Fix |
|---|---|
| **Cold rebuild** for a small change (fresh checkout, `clean`, new temp dir) | Keep one persistent build directory per target; dependency and compiler caches; incremental compile; drop the habitual `clean`. Separate packaging from compile, so an installer is re-packed only from a finished build and compile is skipped when its inputs didn't change |
| **Test run** | Shard by independent files to the free cores (separate DB/port per shard); select by a dependency map that **fails closed** to the full suite (shared or unmapped code, migrations, config, dependencies, test infrastructure, money/auth/sync, stale map, empty selection); list the 10 slowest tests; do setup once (shared fixture, in-memory or tmpfs DB); fake timers or a condition wait in place of real sleeps |
| **Waiting** (`sleep N`, polling, watching a log) | First name what it waited for: that job may be the thing to fix. Then wait on the condition (`until <check>; do sleep 2; done` with a deadline, or the tool's `wait`/`--wait`); run it in the background with a notification and do other work meanwhile |
| **Serial steps** that don't consume each other's output | Start them in the same turn. A check (test, review, screenshot) holds only the step that can't be undone |
| **Hidden outbound call** (CPU low, a socket to an outside host) | Turn the feature off in the test config, or fake it at the layer that really makes the call. Then check whether live pages make the same call: that is a finding for the owner |
| **Runs blocking each other** (lock waits on a shared table, failures that come and go) | Stop writing the shared row in tests, or give each run its own database. More parallel runs make it worse |
| **Repeated setup** (install, emulator boot, login, seed, codegen) | Keep it warm and reuse it; skip when a hash of its inputs is unchanged |
| **Contention** (load above cores, lock or heavy-run queue) | Fewer parallel jobs, targeted runs, the host's queueing wrapper. More workers on a saturated host makes it slower |
| **Not running** (approval prompts) | Run long work in the background; propose an allowlist entry for safe repeated commands (needs a yes) |
| **Over-caution** (soak, "wait for tonight", long manual checks) | Step 3 |

## 3. Over-caution: check whether anyone is using it

Before any soak, delay or maintenance window, run a **read-only activity check** on the target: sales, logins or requests in the last hour, open shifts or sessions, recent device activity, running jobs or queues. State the query and what it returned.

- **Nobody is using it:** skip the wait. Still run smoke, health and the scripted checks, all at once.
- **In use:** a short soak, with the length and what you watch written down.
- **Cannot be determined** (no access, error, no signal you trust): treat as in use. Say what access is missing.

This is about watching and waiting around a release. A test that has to run across a timer or sync interval (such as a live-session soak) is a check, not a wait: never skip or shorten it.

This changes how long to wait, never **whether** to deploy. A deploy, its timing and production access stay with whoever owns them: offer "idle now, ready to deploy?" instead of "tonight". Turn manual checks into scripts.

## Authority

- **Do at once, then report:** reversible changes inside the current task's repo and branch: caching, parallel flags, splitting a suite, replacing sleeps, a persistent build dir the task owns.
- **Ask first,** one yes/no question with the numbers: CI or runner config, production, shared host settings and services, global tool or agent config, new paid anything, deleting caches or data others use.
- **Never buy time by weakening:** no deleted, skipped or loosened tests; no dropped checks; no shorter timeout that hides a failure; no narrowing selection by guess.
- **Never go around the host's queue** (a wrapper for heavy runs, a lock, a pause file). Put the faster command through it as one job. If it refuses the command or keeps it waiting, say so and report queue time and run time separately; a time won by skipping the queue is not a speed-up. If measuring would hold up other people in a long queue, stop, and report how many runs you got.
- **Never overload a shared host:** look at load and cores before adding parallelism, and lower your own priority (`nice`). Stop only processes you started.

## 4. Prove it

- Same input (commit, change, flags), similar load, **at least 3 runs before and after** when a run is short enough (under about 10 minutes); if fewer, say how many.
- **Same tests executed:** compare the passed/failed/skipped counts. Fewer tests is not a speed-up. Selection is reported as selection, with how often it falls back to the full run.
- Builds: give a **cold** and a **warm** number, and check the warm artifact really contains the change.
- Sharding: run it repeatedly; a new flake means shared state, so fix or revert.
- Report achieved numbers, never estimates. No gain: revert and say so.

## 5. Keep it fixed

Record the time budget (command, seconds, date, host load) where the project keeps such things: its agent instructions file, Makefile or check script. Where a script already runs the step, have it print the duration and warn past the budget. Next time over budget, start at step 1.

## Output

```
Time: <step> <before> → <after> (n=<runs>, load <x>/<cores>, tests <count> → <count>; cold/warm)
Cause: <phase with seconds>   Fix: <what, where>
Needs a yes: <item, expected gain>   Not proven: <what>
```
Within budget: `Time: <step> <n> s, within budget.`
