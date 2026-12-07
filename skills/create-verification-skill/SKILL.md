---
name: create-verification-skill
description: "Generate a project-local verification skill (.claude/skills/verify-<app>/) that launches the real app, drives it the way a user does, and captures evidence — plus a seeded feature map of the app's user-facing features, so any agent can see what a change touches and prove it. Any language, framework or platform. Use for /create-verification-skill, \"make a verify/control skill for this repo\", or when a repo has no scripted way to prove UI/CLI/service behavior. Upkeep is /maintain-verification-skill. Adapted from Lauren Tan's pstack (MIT)."
disable-model-invocation: true
---

# Create a verification skill

> Provenance: adapted from [cursor/plugins](https://github.com/cursor/plugins) `pstack/skills/create-verification-skill` (MIT, © 2026 Lauren Tan). Changes: `.claude/skills` paths, house drivers named (project harness → `agent-browser` → isolated tmux), evidence kept out of the repo, ties into `/ship-check`, `/qa-sweep` and `/run`.

An agent cannot check its own work if it doesn't know what the thing is supposed to do. Every serious project needs a scripted way to drive the real app and prove behavior: launch it, exercise a feature the way a user would, and capture evidence. This skill generates that as a project-local skill (`.claude/skills/verify-<app>/`) tailored to the repo. Write the output for the next agent, not for a human: it will be read cold, mid-task, by an agent that has never seen the app.

## 1. Interview the repo, not the user

Answer these from the codebase and only ask the user what you cannot observe:

- **Surface:** what does a user actually touch? A web UI, a CLI/TUI, a desktop app, an API, a mobile app, a library? A repo can have several; pick the primary one and note the rest.
- **Run:** how does the app start locally? Prefer the repo's own documented dev command (package scripts, composer scripts, Makefile, README quickstart, CLAUDE.md). Note ports, env vars, seed data, auth (which seeded user, which role).
- **Drive:** how can an agent interact with it programmatically? Existing harnesses first — the project's Playwright/Cypress specs or auth helper, expect scripts, PTY helpers, curl-able endpoints, a debug port. Only then a generic recipe: `agent-browser` for web, a private tmux server for CLI/TUI (`TMUX= tmux -L verify-<app> …` — never the user's own tmux server), plain HTTP for services, `adb` for Android.
- **Observe:** what evidence can be captured? Screenshots, ARIA snapshots, terminal transcripts, response bodies, logs, exit codes, DB state.
- **Isolate:** can two instances run side by side (ports, data dirs, databases, profiles)? If not, say so in the generated skill: refusing to double-drive a shared instance beats corrupting the user's session.

If the checkout doesn't build or start as-is (no database reachable, missing secrets), fix that first or report it precisely, and stop: a skill written against a broken base teaches wrong steps. When an irrelevant missing asset blocks startup (a static dir the API never serves, a sample config), the generated skill may create it, clearly marked as verification scaffolding, and remove it in cleanup.

## 2. Generate the skill

Write `.claude/skills/verify-<app>/SKILL.md` with YAML frontmatter (`name: verify-<app>` and a `description` that names the app, the surface, and when to reach for it — without frontmatter the skill never registers) and these sections, each grounded in what the interview actually found (no placeholders left):

- **Launch:** the exact command that starts the app for verification, and how to tell it's ready (a log line, a prompt, a URL returning the logged-in page). Launch must reach a usable state from empty data, including migrations and seed data. Ready means usable, not just that a process answers: a database health check can pass while its init scripts are still running. Include teardown. For a short-lived CLI or TUI there is no server to keep alive: launch means build once, then start each drive in its own isolated PTY or tmux session.
- **Doctor:** one read-only check that answers "is this instance worth driving?" — process up, right branch/build, port owned by us, auth valid. An agent runs this first whenever anything looks off.
- **Drive:** the harness recipe with real selectors/commands from this repo, not examples. Prefer stable handles (ARIA roles and names, `data-*` attributes, prompt strings, route paths) over coordinates and tab order.
- **Evidence:** what to capture for a proof and where it goes — a path **outside the repo or gitignored**; evidence is never committed (PR/MR images are uploaded, not committed). State the proof standards: exercise the real user path, not internal setters or test-only endpoints; capture the action and the resulting state, not just the final screen; verify side effects (rows inserted, files written, messages sent) alongside what's visible; mocks only where a production boundary already isolates the external system. When the safe path is a dry-run or test mode, verify what it actually skips by observing (files, network, git refs) rather than trusting its name.
- **Cleanup:** how to tear down instances the run created. Never kill by process name; kill what you started. Cleanup removes instances and scratch state, never the evidence: proof artifacts survive the teardown, in the location the skill names.
- **Helpers:** any script the skill ships is executable and its invocation is shown in the skill body. A helper the reader has to reverse-engineer is not a helper.

## 3. Seed the feature map

Create `.claude/skills/verify-<app>/features/README.md` plus one file per user-facing feature you can identify (the top 3-5 to start, from routes, commands, menus, or docs). Follow the shape in [`references/feature-map-example/`](references/feature-map-example/): a README index (baseline preconditions, driving conventions, proof rules, the entry contract, the feature list) and one file per feature. Each file answers, from the user's point of view: what the feature is, how to reach it, how to drive it with the harness, and what observable end state proves it works. The four H2s are `Sub-features`, `How to get to it (user POV)`, `Driving it with <harness>`, and `Gotchas`. Bilingual apps: name the en and ar handles both, and note RTL-only behaviour in `Gotchas`.

If the seed data lacks a precondition that a journey needs, the journey reports a failure and the reason goes in that feature's `Gotchas`. Never weaken the journey to make it pass. The map is the repo's maintained verification source; a proof that drives one convenient entry point is incomplete when the map lists others.

## 4. Prove the generated skill before handing it over

Run its own instructions end to end once: launch, doctor, drive ONE mapped feature (one is enough; the map exists so later runs can cover the rest), capture evidence, clean up. After cleanup, confirm the evidence still exists at the named location — a cleanup that eats the proof fails this step. Fix what fails, and run the generated cleanup after every failed iteration too, so broken attempts don't strand processes and ports. A generated skill that was never executed is a draft, not a deliverable — say "draft, unproven" if it could not run, and why. If you proved it in a stand-in for the real target (a container in place of a fresh machine, sqlite in place of the real database), list every setup step the stand-in did that the target will not; those stay unverified until a run on the real target covers them.

## 5. Hand over

The generated skill is committed with the repo (it is code, not evidence). Tell the user:

- `/ship-check` and `/qa-sweep` use the map: which mapped features a diff touches, and drive those through `verify-<app>`.
- `/maintain-verification-skill` keeps the map honest as the app changes. Suggest a cadence only if they ask.
