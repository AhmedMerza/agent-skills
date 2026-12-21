---
name: ready-check
description: "Decide whether a whole app is ready for real people to do their real jobs in it, before the owner or a customer becomes the first tester. Lists every job each role does (from the old system, real records and past complaints, not from what was built), finds what is missing, then works full shifts on realistic data with ordinary human behaviour and checks the money, status and reports afterwards. Use before handing an app or module to its first users, before a release or go-live, when replacing an older system, or when the user says 'is it ready', 'test everything', 'I keep finding bugs myself' or 'why didn't you find these'. Not for one MR (`ship-check`), one changed screen (`persona-walkthrough`) or one page (`qa-sweep`): those judge a change, this judges the app. Reports, does not fix."
---

# /ready-check — could they do their job in this tomorrow?

Every other gate starts from a **diff**, so none can see two things: work the app **doesn't support at all**, and features that each pass alone but **break one another**. Owners find both within minutes, because they start from their work, not from the feature list. So does this.

**Rule one: the job list comes before the app.** Write what people need to do from sources outside the new app. A list taken from the app's own menu can only confirm what was built.

**Restraint.** Report what stops, misleads or slows a real job. A capability nobody can be shown to need is not a gap. "Ready, with these limits" is a valid result.

## 1. Job list

Write `.claude/ready-check/jobs.md` in the project (keep it between runs). Per role, use every source that exists, and name any you could not reach:

1. **The system it replaces**: its menus, screens, reports, printouts, and the columns and filters on them. With no old system, use the leading competitor or the paper/spreadsheet process.
2. **Real records**, read-only: which record types are created, edited, reversed and how often. That sets the frequency.
3. **Complaints and requests**: issues, notes, messages from users.
4. **The new app's states and routes**, last, to add jobs the others missed.

**Then expand each record the role touches into verbs.** This is where missing features hide, because "payroll works" or "invoices work" sounds complete:

> find (by every field the old one could filter) · read (every column they rely on) · create · edit while still open · correct or reverse once posted · print / export / send · take the next step

Also list each job's **prerequisites**: settings, numbers, permissions or opening data without which it refuses. A new company meets these on day one.

One row per job:

```
| id | role | job, in their words | freq | need from | result | evidence |
|---|---|---|---|---|---|---|
| J01 | clerk | Fix the account on an entry I saved this morning | daily | old: Edit entry | untested | |
```

`freq`: `daily` `weekly` `monthly` `rare` · `need from`: the source that proves the need · `result`: `works` `partial` `missing` `broken` `untested`.

If the actual worker can be reached through the user, offer them this list to correct. Do not wait for it.

## 2. Set up conditions like real life

Isolated copy of app and data, never production (`../persona-walkthrough/scripts/isolate.sh`, `preflight.sh`; screen driver `web.mjs` / `droid.sh`). Then remove what makes tests easy:

- **The role's own login**, not an admin. Repeat its daily jobs once with a brand-new account or company where that is a real case.
- **Volume and shape of real data**: long names, both languages, hundreds of rows, already-paid, already-closed, partly-used records.
- **Normal slowness**: one full pass on a slow connection. Clicks must still land while something is loading.
- **Their screen**: the device, size and language that role uses.

**Prove the copy works before anyone tests in it.** The current period is open for today's date, each role can sign in with the rights the real one has, and every record type on the job list has at least one example in each state (open, closed, paid, reversed). Then complete one ordinary job per area yourself. A copy that refuses normal work wastes every tester after this, and hides the screens behind the refusal. Fix the copy, and note what you had to set up: a new customer meets the same steps.

Give each tester its own out folder and its own driver wrapper inside it (`../persona-walkthrough/scripts/brief.py` writes one). Testers that share a wrapper or scratch file drive each other's browsers.

State any condition you could not create. It limits the verdict.

## 3. Find what's missing

**Split it: one fresh agent per area, about eight jobs each** (ledger, sales, purchasing, bank, payroll...). One agent given a whole system lists every job and compares none of them. Give each agent its rows, the old and new screens and the login. Send a report back if a daily or weekly job has no comparison row.

Work **as that role**, daily and weekly jobs first. **A page that opens proves nothing**: most gaps are one column, filter or button inside a page that exists. So compare screens, not menus. For each job, open the old screen (or read its source) and the new one side by side and write one row in `compare.md`:

```
| job | filters: old → not in new | columns/fields: old → not in new | actions on a record: old → not in new | works with every filter left empty? | paper/export: old → not in new |
```

- Compare **a list, an open record and its edit form** separately. An edit that opens but locks fields the old one let them change is a gap; name the fields.
- Check a filter or column in the state the person starts from. One that appears only after another choice counts as missing for whoever starts without it.
- **Each record's own page and paper, field by field.** Open one real record (an employee, a payslip, an invoice) in both systems and list every field the old view and its printout show that the new view and printout lack. If the old printout won't render, read its report source for the fields. "The data exists on another page" is still a gap when the person reading this page or paper needs it (leave left on a payslip, an employee's whole profile on one page).
- **Answer the questions people bring the role, from the screen, in one place:** "how much leave do I have left", "what's my salary and IBAN on file", "what does this customer owe". If the answer needs a second page, the old system, or isn't there, that row is `partial` or `missing`, with where the old system answered it.
- No data for a job (no payslip, no open invoice)? Create it in the copy first. An empty list hides every gap in the record behind it.

Then set the result. `missing`: not reachable on screen, and code shows no path or the flag/permission that hides it. `partial`: name the exact lack. Leave `untested` only for "nothing lacking, not yet worked". A daily or weekly job with no comparison row means this step is not finished; with a tight budget, cover fewer jobs fully and say which were skipped.

## 4. Work the shifts

**This is the step that finds most problems; never skip it for a longer list.** On two real apps, one worker shift found ten times what screen-by-screen comparison found, including gaps the list had marked fine.

One continuous session per role, on the same records, without resetting. Two passes, by different agents:

**A. The worker.** A fresh agent that has not seen the code gets the role, its daily and weekly jobs in the worker's words, a login and a screen driver. It works the list as a shift. Give it the **old system too** (live or screenshots) and tell it to do each job there first when unsure: the difference is the finding. One worker per area for a big role. On every list or inquiry the worker uses, it also tries **each filter and search the old screen offered, one at a time with the others left empty** (by dimension, user, reference, amount): people look things up the way the old screen let them, and a filter that needs another choice first, or is gone, is a finding.

**B. The meddler.** Build a grid for each stateful record: its states down, every visible action across. Do each legitimate action **after each other action**, on a record that is already mid-life, including:
- change every earlier choice after later work exists; pick a second and third option, not the first
- repeat a normal action several times at human speed; double-click; undo, then do it again
- Back, refresh, leave and return, wait past any timeout, a second tab holding an old view
- trigger one message straight after another
- open every control on the screens used, including the custom path behind a preset

At **each step** check four things, and write each answer in the step log (`step · action · message seen · refused? · claim true? · layout`). A blank cell is a step not done:
1. **Every message, read twice:** shot the moment it appears and again just before it goes, and trigger one message straight after another. Text that fades, overlaps, is cut off or is replaced by the next is a finding, even if it says the right thing.
2. **Every refusal is a finding until proven right.** "Invalid", "not allowed" or "first do X" on something a real person would do (a foreign phone number, a name with an apostrophe, undoing a step) is reported, not doubted. Say what the person would have to do instead. Never leave it as "maybe expected".
3. **Every "unavailable", "taken" or "no results" is checked against the truth:** open the same thing in a second fresh browser and, where you can, the stored data. Report false claims and say which check proved it.
4. **Every screenshot is scanned top to bottom before moving on:** controls touching or overlapping (0 px gap), cut-off text, something hidden under a header or keyboard. Use the `LOOK:`/layout output of the screen driver, and say "layout clean" when it is.

The orchestrator checks the logs: a step with a blank cell is sent back, and before triage it scans every screenshot itself for item 4.

## 5. Check the result, not the toast

After each job compare the screen, the stored record and **every other place that shows it**: list, balance, report, printout, the other role's view. For money, debits equal credits and totals match by hand. "Saved" with a wrong balance is `broken`.

## 6. Triage

Reproduce every finding yourself before reporting it, and sort every refusal and every "unavailable" in the step logs as true or false; none stays unclassified. Screen drivers lose focus and mistype; a finding you cannot repeat goes under "Unconfirmed", never silently dropped. Merge duplicates and give the cause as `file:line` where known. Severity is by job: **Blocker** = a daily or weekly job can't be done, or money/data is wrong · **Major** = done only with help or a workaround · **Minor** = noticed, not slowed.

## 7. Verdict

Fill in the results, then run `scripts/verdict.py .claude/ready-check/jobs.md`. It refuses "ready" while any daily or weekly job is `untested`, `missing`, `broken` or `partial`, or a `works` has no evidence. Do not argue with it; test the row or report the gap.

```
## ready-check: <app> — <version>
**Verdict: READY / READY WITH LIMITS / NOT READY** — <one-line reason>
**Jobs** — <works / partial / missing / broken / untested, per role>
**Can't do their job because** — blockers, by job: what they try, what happens, cause, smallest fix
**Major / Minor / Unconfirmed**
**Old system does it, this doesn't** — with who needs it and how often
**Conditions not tested** — roles, data, devices, sources not reached
```

Every confirmed finding becomes a row in `jobs.md`, so the next run retests it. Anything a human finds later is added too, with **which step should have caught it**. If no step would have, fix this skill.

## Limits

- Habits nobody wrote down won't be on the list. One look from a real worker is still worth asking for.
- Expensive: whole-app runs are for first use and releases. Between them, `ship-check` covers each change; rerun only the rows a change touches.
- Without a subagent tool, start each worker as a fresh process (see `persona-walkthrough`). An agent that has read the code cannot be pass A.
