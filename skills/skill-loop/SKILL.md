---
name: skill-loop
description: "Make an existing skill faster and cheaper without losing quality: measure a real run, find the waste in its action stream, fix a COPY, run the same job again, and let blind judges compare old and new. Use on your own, without being asked, when a skill run was visibly slow or wasteful (long waits, sleeps, the same files read again and again, far more actions than the job needs), when the user says a skill is slow, expensive or wasteful (or /skill-loop <skill>), and on the first real runs after a skill has been created or substantially edited. Measuring is automatic within a small stated budget; spending more, or replacing the live skill, needs the user's yes. Not for asking whether a skill helps at all (that is reflect). May target itself. 'No waste worth fixing' is a normal result."
---

# /skill-loop: same job, less time and cost, no quality lost

`reflect` asks **does this skill help at all** (with it vs without it). `skill-loop` asks **can this skill do the same job with less** (old vs new). If it is not yet known that the skill helps, or the doubt is about quality, use `reflect`.

Scripts are in `~/.claude/skills/skill-loop/scripts/`. They need the `reflect` skill installed beside them (its `run_arm.py` and `blind.py` do the running and blinding).

## What runs without asking

1. **Free:** `python3 -I <scripts>/history.py [--skill NAME]` for what all past runs share, and `python3 -I <scripts>/waste.py <transcript-or-stream.jsonl>` on the slow run you just saw. Session transcripts are in `~/.claude/projects/<project>/`. No model runs.
2. **Small:** if waste shows, state the budget first ("measuring, up to $1") and go. This covers steps 1-3, old skill only.

**Ask first** before the comparison (steps 5-6), with one total for both jobs, runs and judges together. Also ask to spend beyond a stated budget, to use a model dearer than the one stated, or to replace the live skill. Never edit the live skill during the loop.

## Hard rules

- **Never buy speed by removing a check, test, safety gate or approval step.** A candidate that drops one loses, whatever the judges say.
- **Rubric before any run.** One written after seeing outputs is not a rubric.
- **At least 3 pairs** before claiming a win, with two judges per pair seeing A and B in opposite order.
- **A held-out job** that played no part in finding the waste must also pass, so the skill is not fitted to one task.
- **Stop** after 3 rounds, or when a round gains under 10%. "No waste worth fixing" is a result, not a failure.
- **Only jobs that are safe to repeat:** no production, real accounts, messages or deploys. Skills that wait for a person or steer other sessions cannot be re-run: report the `waste.py` reading only.

## The loop

**0. Is the waste real?** Before paying for anything, look twice: `history.py --skill NAME` across all runs, then `waste.py` on 3 or more real past runs. Name the waste with its seconds or tokens. Only runs of the current version count: for a new or just-edited skill with fewer than 3, read what there is, report it and stop. Judge the most it could save: under 10% of a typical run, stop here. The job must then **reproduce that waste**; a small made-up job usually does not, and tuning on it proves nothing.

Clean flags on single runs are not enough to say "no waste": the largest costs look normal in every run and only show across them. Answer each row with a number first:

| Look for | Shown by | Usual fix |
|---|---|---|
| **Old conversation read again every turn** (the skill starts late in a long session) | `history.py`: loaded at start, share of tokens | Hand the skill to a fresh worker with a short brief (the ask in the user's words, branch or diff, paths) when it does not need the conversation; else suggest clearing first |
| **The same steps improvised in most runs** | `history.py`: scripts written on the spot, commands in most runs | Read 3 of them. If they do the same thing, ship one script with the skill |
| **Its own files opened by most runs, or twice in one** | `history.py`: skill files opened | Move the part always needed into `SKILL.md`, split off the rest, name the exact section |
| **Time inside tools, not the skill** (builds, tests, queues) | `history.py`: in tools; `waste.py`: long `run` | Not this skill's text: hand it to `time-doctor` with the command and seconds |
| **Pauses with nothing to do meanwhile** | `waste.py`: sleep/poll | Condition wait, or start the slow part first and work beside it |

`bench.py` starts every run in a fresh session, so it cannot measure the first row. Prove that one by doing the same job both ways from the same long session (paid: ask first), and check that the fresh worker lost no fact it needed.

**1. Set up.** A job folder holds `prompt.md` (a real task the skill was used for), `rubric.md` (3 to 5 yes/no checks and a 1-5 score), optional `fixture/` (the files it starts from) and `check.sh` (machine check; `$FINAL` is the answer file; exit 0 passes). Make a second job folder now and keep it closed: the held-out one. State the budget and the run count (3 pairs, two jobs = 12 runs, plus 12 judge calls).

Then **list the target's gates** in a `gates` file, before editing, one `what it protects :: regex that finds it in the skill` per line: every check, test, approval, "never", and confirmation. `bench.py` fails a copy that lost one, or lost a file in `scripts/`. A regex only proves the words survived, so also read the diff and put each gate the job can exercise into the rubric or `check.sh`.

**2. Measure.** Old skill only:

    python3 -I <scripts>/bench.py run --job JOB --old ~/.claude/skills/NAME --out <scratch>/R0 --pairs 1 --budget-usd 0.5

**3. Read the stream.** `waste.py <scratch>/R0/runs/*/stream.jsonl`, then read every action yourself. The flags (repeat reads, failed or repeated commands, independent reads done one by one, sleeps and polls, oversized outputs, files never used) are candidates, not verdicts. Look also for what no flag catches: work nobody asked for, a model step a script could do, parts that could run side by side, a long `gap` column (too much text to think through). No real waste: say so and stop.

**4. Fix a copy.** `cp -rL ~/.claude/skills/NAME <scratch>/NAME-r1` (`-L`: an installed skill is often a symlink, and a plain copy would be a link to the live one). Smallest change that removes the biggest waste. Check the gates again.

**5. Run the same job, both arms.** Re-run the old arm too: an earlier timing is not comparable.

    python3 -I <scripts>/bench.py run --job JOB --old ~/.claude/skills/NAME --new <scratch>/NAME-r1 --out <scratch>/R1 --pairs 3 --budget-usd 2

**6. Judge blind, then report.** Then the same `run` and `judge` on the held-out job (`--out <scratch>/H1`); `report` refuses a held-out run of other versions or of the same job.

    python3 -I <scripts>/bench.py judge <scratch>/R1
    python3 -I <scripts>/bench.py report <scratch>/R1 --holdout <scratch>/H1 --gates gates

**7. Decide.**

| Verdict | Meaning and next step |
|---|---|
| `WIN` | Quality wins or ties and time or cost drops 10% or more. With the held-out job also fine: show the diff and table, ask to install |
| `LOSS` | A gate, check or quality lost. The judges' reasons (`R1/judge.json`) are the input to the next round |
| `NO GAIN` | Under 10%. Stop |
| `WORSE` | Over 10% slower or dearer on one measure. Never install, also when only the held-out job says so |
| `NOT PROVEN` | Too few valid pairs, or the new version errored in more runs than the old (those runs are not in the table). Fix the runs or the copy, do not round up |

Report the table with its spread (median, min to max), total spend, rounds used and what was not covered. Timings on a busy machine are noisy: if the ranges overlap, rely on actions and cost and say so.

## How the copy is run instead of the live skill

`bench.py` installs each version as `.claude/skills/job-skill` in its own fresh folder, rewrites the skill's paths to itself, removes `disable-model-invocation`, and starts `claude` with `--setting-sources project,local --strict-mcp-config`. So both arms are installed the same way and differ only in content, and the live skills are not there. Your user-level deny rules and PreToolUse hooks are carried over, and `ask` rules become deny because nobody is there to answer; hooks that come from plugins are not. A run counts only if the stream shows `Base directory for this skill:` pointing at its own folder, and no tool call reached the live or source copy.

What the arms do **not** have: your global CLAUDE.md, other installed skills, plugins and MCP servers. Add a skill the target calls with `--also <dir>`. If the target starts named agents, put copies of them in the job's `fixture/.claude/agents/`, or both arms silently measure the fallback path. A target that depends on the rest cannot be measured this way; say so.

## Cost and safety

- Runs default to `haiku`, judges to `sonnet`. Test on the model the skill is really used with when the waste depends on judgement.
- `--budget-usd` is required and stops new runs. Every finished run is saved, and the same command with the same `--out` adds pairs while old, new and the job folder are unchanged (an edit means a new `--out`); `--max-usd` caps each one. At most 3 runs at a time, niced. Judge calls are on top: up to `--max-usd` each.
- Arms can run Bash unattended. Use throwaway fixtures, never a real checkout: `bench.py` refuses an `--out` inside a git repo and fixture links that lead outside.
- Installing means changing the skill in its source repository through its normal review, never writing over the installed copy.
