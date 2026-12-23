---
name: persona-walkthrough
description: Test a web or Android app through blind first-time-user personas using Codex subagents and real screen drivers. Use when asked whether new users can understand or complete a flow, or to compare old and new designs. Reports observed friction and verified causes; does not fix.
---

# Persona walkthrough in Codex

Read `../../skills/persona-walkthrough/SKILL.md` relative to this file's real path, then read only the referenced files needed for the chosen mode. Follow that shared workflow, with these Codex-specific substitutions:

- Spawn each persona with `collaboration.spawn_agent` and `fork_turns: "none"`. Give it only the generated brief's absolute path, the screen driver wrapper path, and the instruction below. Do not pass the current conversation or any code-derived facts. Use a distinct task name for each persona. The shared skill explicitly calls for blind subagents, so this delegation is part of the workflow.
- The generated brief says to read PNG screenshots with a “Read tool.” In Codex, inspect each screenshot with `functions.exec` calling `tools.view_image({path: ...})`, and forward the image result with `image(...)`. Tell the persona this tool substitution in its launch message. The persona still must not inspect source, docs, logs, APIs, or the database.
- Keep persona judgement on the current strong model; do not override the model just to reduce cost. Wait for each persona's report before code-based triage.
- Give each persona an isolated app/backend instance and URL when the app has mutable shared state, then run personas in parallel up to the available agent slots. For web apps, use separate backend/mock servers, app ports, and browser `OUT` directories. Run sequentially only when per-persona isolation is not practical, resetting shared state between runs.
- Use the shared skill's scripts and references through their real paths in `../../skills/persona-walkthrough/`. The existing project `.claude/persona-walkthrough/` folder is shared run history, not a Claude-only tool dependency; keep using it when present so comparisons remain possible across agents.

A launch message should contain no product explanation: “Read `<brief-absolute-path>` and follow it exactly. Use `<wrapper-absolute-path>` for all screen actions. For PNGs, call `tools.view_image` through `functions.exec` and inspect the returned image. Do not read the repository, docs, logs, APIs, or database. Report only what you observed on screen.”

If `collaboration.spawn_agent` is unavailable or capped, do not skip: start each persona as a fresh `claude -p` / `codex exec` process per the shared skill's **No subagent tool** section. If the screen driver is unavailable, report that coverage limit rather than simulating a persona yourself. Persona walkthrough is required for UI changes.

## Post the result on the MR

**Post the result on the MR.** When the walkthrough is for an open MR/PR and you may comment on it, whoever ran the personas posts one comment: per persona the errand, `easy` / `struggle` / `gave up`, and where it stalled; then this line, so a lead that restarted (or a merge script) finds it:
`Persona-gate: <sha8 tested> EN=<easy|struggle|gave-up> AR=<easy|struggle|gave-up> report=<absolute path>`
Each language gets its worst persona's outcome on the MR's own errand. `easy` = reached without a long stall, wrong turn or hint. The report names the same sha. Never write pass/fail, and never upgrade a struggle because the builder fixed something afterwards: run new personas on the final UI and post a new comment. If you may not comment, return the text to the lead to post.

## Live-session soak: apps with background sync, sessions or auth

Mandatory in **every** walkthrough on an app that runs background sync, holds a signed-in session or has auth/PIN/permission gates (a till, a shop app, anything with shifts), whatever the MR is about. One clean pass of screenshots does not cover it. *Calibrated 2026-12-08 on the Xeroz POS: every unchanged background sync bumped an auth "epoch", so a signed-in cashier got "Sign in first" or a PIN prompt at Add item, Kitchen send and Complete payment, and opening a shift mid-payment wiped the typed amount. Unit tests and walkthroughs all passed because nobody completed a flow while a sync landed; the owner found it on a real device.*

With real background sync running against a real server (never a fake; look up the sync interval in code), and waiting past at least one sync interval mid-flow (e.g. sitting on a screen past one sync before the final tap):
1. Complete the **changed flow of this MR** end to end, whatever it is (kitchen board, printing, settings, QR, staff, reports, ...), at least twice. If the flow crosses a state change mid-way (e.g. opening a shift from inside payment), confirm nothing typed is lost.
2. Run a short **core smoke adapted to the app's primary lifecycle**: sign in, complete the role's main create/use/finish path, then one action from the MR's area. For an appointment app this means booking or opening an appointment and completing its next legitimate lifecycle action; do not reuse the POS add-item/payment example outside a till.

- **Gate:** any surprise sign-in, PIN, permission or "session expired" prompt, lost input, reset screen, stale data after a sync, or refused action while legitimately signed in is a **P1 blocker**. It is never "test environment noise" without proof from a baseline run.
- **Report** the sync interval used, how many syncs landed during the flows, and the result.
- `ship-check` requires this on every UI or behaviour MR. Pure backend or docs diffs with no runnable flow are exempt, and the report must say so. No soak report (or reason in the MR why it couldn't run) means no "ship it", and the MR stays draft.
