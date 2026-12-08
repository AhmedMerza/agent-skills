---
name: ci-doctor
description: "Detect and fix a slow, queued or flaky CI pipeline (GitLab or GitHub) at the root, with measured before/after numbers. Use on your own initiative whenever a pipeline waits more than 10 minutes to start, an MR/PR pipeline takes more than 5 minutes end to end, fewer than 4 of the last 10 pipelines pass, or the same non-code failure (stale snapshots/goldens, timeout, flaky DB test, runner error) appears a second time; also on /ci-doctor or when the user says CI/the pipeline is slow, always failing, or wasting time. Measures queue/run/failure per job from the API, finds the top time sinks and failure causes, applies the playbook (test selection, light MR pipelines, full suites post-merge, fast DBs, reserved runner slots, a local check script, a trial-merge check), then proves the target on real pipelines. Restraint-gated: a healthy pipeline gets a one-line 'healthy, here are the numbers' and nothing else."
---

# /ci-doctor — Find why CI is slow or red, fix the cause, prove it

A team that waits an hour for CI stops trusting it, then routes around it. The usual failure is treating each red or slow pipeline as an instance: retry it, refresh the snapshots, bump the runner's concurrency, and call it fixed **without measuring**. The next day it repeats. This skill measures first, fixes the cause, and is not done until real pipelines show the target.

**Restraint gate.** Measure first (step 1). If the numbers meet the targets and failures are real code bugs, say "CI is healthy" with the numbers and stop.

## Targets (write them down before changing anything)

- **MR/PR pipeline, push to result including queue: average ~3 min, never over 5 min.** Over 5 is a defect to keep fixing, not a number to report.
- Bands: text/docs/l10n ≈1 min · normal change 2–3 min · money/auth/sync change 4–5 min.
- Queue under 1 min at normal load.
- A pipeline fails only for real bugs: no stale snapshot, timeout or order-dependent failure blocks a merge.
- Full suites still run on the main branch after merge, plus nightly, and their failures are reported loudly (an issue or MR comment).

## 1. Measure, from the API, not from memory

Run `scripts/ci_measure.py` (next to this file) or do the same by hand. For the last ~30 pipelines per project:
- **queued_duration** and **duration** per pipeline: median, p90, max
- the same **per job**, to find the time sinks (setup: dependency install, image pull, DB start; tests; artifacts)
- status counts (success / failed / canceled / skipped), and **failure reason per failed job** (`script_failure`, `job_execution_timeout`, `runner_system_failure`), with the job name tally
- for a self-hosted runner: host load, cores, top CPU processes and running containers (`uptime`, `ps -eo pcpu,comm --sort=-pcpu | head`, `podman ps`/`docker ps`), plus the runner's `concurrent`/`limit`

Write the **before table**. Name the top 5 time sinks and the top failure causes, with numbers.

## 2. Diagnose: which of these is it?

| Symptom | Usual root cause | Fix |
|---|---|---|
| Long **queue**, short run | Too many pipelines or jobs for the slots; the host CPU is saturated (often by DB service containers, or by agents' local tests on the same host); one project starving another | Fewer, fatter jobs; light MR pipelines; `interruptible: true` plus auto-cancel of redundant pipelines; no pipelines on drafts or docs-only changes (`rules`); reserved slots per project (separate runners/tags); cap agents' local DB containers |
| Long **run**, every job pays setup | Dependency install, image pulls, DB boot on every job | Cache (pub/composer/npm/pip) in a local volume; prebuilt images with dependencies baked in; DB datadir on **tmpfs** with durability off (MySQL: `--innodb-flush-log-at-trx-commit=0 --skip-log-bin --innodb-doublewrite=0`) |
| Long run, the suite itself | Running everything for every change | **Test selection**: changed paths → tests via an explicit map, plus a 1–2 min smoke set; money/auth/sync paths always pull their suites; full suites on main post-merge and nightly; shard to the cores |
| Red on **snapshot/golden** tests after any UI merge | Renderer/fonts differ between local and CI, and goldens go stale when one MR changes a shared screen | Pin fonts and renderer so local == CI; goldens non-blocking on MRs with a report; a refresh job or command that updates goldens in the same MR |
| Red on **timeouts** (browser/E2E) | Hanging waits, sleeps, a too-short job limit hiding slow setup | Find the hanging tests (per-test timing), replace sleeps with condition waits, split the browser suite; never just raise the limit |
| Red on **DB order/isolation** | Tests that truncate shared tables, rely on insertion order, or leak state | Per-test transactions or DBs; run 3× with random order to find all the flakes; fix each |
| `runner_system_failure` | Runner/host resources, rootless limits, disk | Fix the runner config or host; report anything needing sudo with the exact command |

Pick the causes your numbers show. Don't apply the whole table by default.

## 3. Fix, smallest change that removes the cause

- Edit the CI config, runner config and scripts on a branch. CI config edits need the owner's yes unless already granted; ask once, with the before table.
- Back up runner config before changing it (`config.toml.bak-<date>`).
- Add **`scripts/check-local.sh`**: the same selection as the MR gate, parallel, PASS/FAIL, under 5 min. Agents run it before every push.
- When merges may land without waiting for CI, add a **trial-merge check**: a warm worktree (dependencies and codegen ready) where `trial.sh <branch>` merges the branch into fresh main and runs the compiler/analyzer in seconds. Run it before every CI-less merge. Two MRs that each pass alone can still break main when combined (a duplicate method from an auto-merge, for example).

## 4. Prove it

- Measure **at least 3 real pipelines per project per band** after the change. Write the after table next to the before table.
- Replay check for test selection: for the last ~20 merged MRs, would the selector have picked every test that later failed on main? Report the hit rate. A miss means the map needs that path.
- Not done until the average is ≈3 min and the max ≤5 min. If a floor can't be beaten (e.g. one dependency install), show its measured time and what it would take.

## 5. Keep it fixed

- **The second occurrence of the same non-code failure is a root-cause task**, never another retry or manual refresh.
- Report CI numbers (queue and run vs target) to the user at each status update until the target holds for a day.

## Guardrails

- Never cancel other people's pipelines, never `[skip ci]`, never delete or weaken a test. Moving a suite to main/nightly is fine only if it still runs and reports visibly.
- Cleanup is PID-scoped: never `pkill`/`killall` emulators, builds, DBs or runners on a shared host.
- Don't raise runner concurrency on a saturated host; that made it worse (load 120 on 80 cores). Remove load first.
- Numbers come from the API. "Should be faster" is not a result.

## Output

```
## CI doctor: <project(s)>
Before: queue p50/max, run p50/max, pass rate, top 5 sinks, top failure causes
Causes: <cause → evidence>
Changes: <what, where (MR/commit)>
After (≥3 pipelines/band): table vs target ✅/❌
Left: <anything over target, with its floor and next step>
```
