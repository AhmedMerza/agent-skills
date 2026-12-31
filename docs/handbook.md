# Skill handbook

The detailed companion to the repo [README](../README.md) — per-flow notes, trap list,
provenance tables, and authoring conventions. **The README's "When to reach for which" map is
the single source of truth for the chain**; the flows below are the same chains with their
reasoning, not a second map. When the two disagree, the README wins.

My local skill collection for Claude Code and Kimi Code CLI (and other agents). Every skill here is a
plain owned directory — `Source: local` in `npx skills list` — so nothing is tracked
or overwritten by `npx skills update`. Some were adapted from public skills and then
customized; provenance is noted where it applies.

Invoke any skill with `/<name>` in Claude Code or `/skill:<name>` in Kimi Code CLI, or by describing the task so its trigger fires.

## Flows — which one do I reach for?

Chains that actually get used, start to finish. `→` is "then". Items in `backticks-with-slash`
(`/mr-create`) are skills in `skills/`, symlinked as Claude commands. Steps in (parentheses) are
optional.

**Something's broken**
`/root-cause` → plan → `/validate-plan` → build → `/qa-sweep` → `/ship-check` → (`/spinoff`) → `/mr-create` → `/mr-review` or `/nitpick` → `/fix-review`

**New work, and you know the shape of it**
`/grill-me` → plan → `/validate-plan` → build → `/ship-check` → (`/spinoff`) → `/mr-create`
UI in the mix: `/design` before building → `/ui-polish` · `/animate` while → `/ui-audit` · `/ux-audit` after.

**The design system itself has rotted**
`/design-drift` — whole-repo, Flutter or Vue: is the system adopted, or decorative? Measures token adoption as ratios, finds scales that were never built and kits that exist twice, then scaffolds the missing layer and guards it. Standalone; feeds `/issue` or a branch.

**New work, and you *don't* know the shape of it**
`/scout` (→ `/expand` for product work) → destination named, route clear → rejoins the flow above (at `/grill-me`, or straight at plan if scout already settled it)

**Code you didn't write**
`/explain` → then whichever flow above fits

**You're handed options and don't know which to pick**
`/best-option` — explains each option, checks for a better unlisted one, picks ONE. Standalone; no chain.

**You already made the call and want it challenged**
`/second-opinion` — one decision, head-to-head. Standalone; no chain.

**I've lost the thread of what you just said**
`/wait-what` — re-pitch from a running start, controlled English, domain terms kept. Standalone; no chain.

**Lost the thread in a long session — where are we, what's still open?**
`/where-were-we` — position on the flow, what landed, what's unresolved. Read-only; no chain.

**Stopping mid-work / session getting long**
`/handover-save` → `/clear` → `/handover-resume` (re-syncs drift before continuing)

**Make it faster, even if it isn't slow**
`/speed-up` — slices the wait, measures the floor of each slice, one proven change at a time. `/time-doctor` is for *our* waiting (builds, tests), `/ci-doctor` for pipelines; this one is for the product's speed.

**Release** — `/changelog-generate` → tag
**Shipped an API endpoint** — annotate the happy path → `/api-docs-complete` (the 401/429/403/422/500 you didn't write) → regenerate
**Translations** — `/i18n-sync`
**Unattended page sweep** — `/qa-crawl` + `/loop`
**Someone published a skill** — `/skill-compare`
**Someone found a tool, library or package — will it make a difference here?** — `/tool-compare` (verdict + evaluation doc; upstream issues and a competitor comparison only if you ask)
**After a merge — did the skills themselves behave?** — `/skill-audit` (logs; proposes a skill edit only at n≥2)

### Traps in the chains

- **`/root-cause` diagnoses; it does not fix.** Its output is a diagnosis on purpose — plan *after* it, don't let it slide into patching.
- **`/validate-plan` and `/ship-check` are bookends, not substitutes.** Plan before code, diff before merge. Running one is not running the other.
- **`/mr-review` / `/nitpick` are line-level; `/ship-check` is holistic.** Clean, well-tested code that fixes the *wrong problem* passes review and fails ship-check. Run both before a risky merge.
- **`/scout` produces decisions, not code.** If it starts building, it overran — hand off to plan mode.
- **`/ponytail` is not a step.** It applies by default to any write/refactor/fix; you don't invoke it.
- **`/skill-audit` stage 1 never edits a skill, and n=1 is never enough.** It logs observable evidence and stops. One bad run is an anecdote; a bad prompt edit fails no test and degrades every future run silently.
- **`/spinoff` never touches the branch.** It lists follow-ups; it does not implement them. The instant it commits, it's scope creep and `ponytail` wins the argument. Its normal output is *nothing*.
- **`/ship-check` findings are not `/spinoff` findings.** Missing = blocks the merge, fix it in the branch. Cheap = blocks nothing, file it for later. If a "spinoff" would break production by not being done, it was a ship-check leak.
- **`/design` picks a system; `/design-drift` checks it held.** Same subject, opposite direction — one is greenfield and web-only, the other reads an existing repo and is stack-agnostic. Don't reach for `/design` on a codebase that already has tokens.
- **`/skill-compare` is for prompts; `/tool-compare` is for everything else.** A skill is judged against your other skills. A tool or library is judged against whether this project has the problem at all, so "no demonstrated need" is its most common honest verdict.
- **`/ui-audit` is per-page; `/design-drift` is per-repo.** A page audit can never see that you own two button kits or that no type scale exists — it only inspects what's on the page. Duplication and *absence* need the whole tree.

## The chain, in detail

**The MR is opened first, then the gates run against it.** `ship-check` vets the diff on an
open MR, `mr-review` reviews it, `fix-review` fixes and resolves what review found, and
`spinoff` banks whatever the branch made cheap — as follow-up issues, or folded into the same
MR if they're small. Opening the MR early is deliberate: it gives the gates a stable target
with real diff refs to anchor comments against.

**The tail of the chain can loop, and sometimes must.** When `fix-review`'s fixes are
*structural* — a deleted branch, a decision moved across a lock, a change to who owns one —
go back to `mr-review` before merging. Fixes written against a reviewer's framing land in
code the tests were written against, and they are where self-introduced defects come from.
Additive fixes (a test, a validation, a null guard) merge on the tests. If a third round
still finds something, the MR is too large to converge and splitting beats iterating.

**How far up front you start depends on how much fog there is.** `scout` is the furthest
upstream — reach for it when you can't yet say what *done* looks like, so there's no plan to
sharpen; it ends by naming that destination. `grill-me` picks up from a plan you can already
state and stress-tests it into shared understanding. `second-opinion` spot-checks any single
decision along the way. `skill-compare` and `skill-audit` sit outside the chain entirely —
they judge the *toolkit* rather than the work: one prices a stranger's skill before you adopt
it, the other watches the ones you already run and, after the same complaint turns up twice,
proposes a fix to the skill itself.

**Commonly confused — same spirit, different moment:**

- `validate-plan` vs `ship-check` vs `mr-review` — adversarial review at three points: the **plan** (pre-code) → the **finished diff** (pre-merge) → the **code lines** (review).
- `scout` vs `grill-me` — **no destination yet** (fan out breadth-first to find it) vs **a plan you can already state** (walk its decision tree depth-first). Running `grill-me` on fog interrogates the first branch you happened to notice; running `scout` on a clear plan is pure ceremony.
- `best-option` vs `second-opinion` — **before** the choice (a menu is on the table, nothing picked) vs **after** it (a decision already made, often built).
- `second-opinion` vs `validate-plan` — one **decision** judged head-to-head vs a whole **plan** stress-tested.
- `ship-check` vs `spinoff` — both read the finished diff, opposite questions: what's **missing** (required, blocks the merge, fix it in this branch) vs what's now **cheap** (optional, blocks nothing, file it for later). Anything that would break production by not being done is a ship-check finding, never a spinoff.
- `prove-the-test` vs `ship-check` — both run on finished work, different objects: one asks whether the **test** is real (break the code, the test must go red), the other whether the **change** is complete. A vacuous test makes ship-check's "tests pass" evidence worthless, so prove it first.
- `skill-compare` vs `skill-audit` — **intake** vs **maintenance**: pricing someone else's skill before adopting it vs watching your own for drift once they're running.
- `qa-sweep` vs `ui-audit` vs `ux-audit` — three questions about the same screen: does it **work at all** (drive it in a browser, find what's broken) vs is it **built correctly** (a11y/perf/theming, read statically) vs does it **work for the human** (friction/cognitive load).
- `persona-walkthrough` vs `ux-audit` vs `qa-sweep` — `ux-audit` *reasons* about friction from the design; `qa-sweep` checks things *work*; `persona-walkthrough` *becomes the user*: blind subagents with different knowledge, language and patience drive the real app and report comprehension, feelings (with reasons) and where they quit. Cheap, repeatable first pass; it does not replace watching real people.
- `design` / `animate` / `ui-polish` — the app's identity (is the look any good, what should replace it) vs *while* building (motion, interaction details).

## Planning & Judgment

| Skill | What it does |
|-------|--------------|
| `validate-plan` | Adversarially stress-tests an existing plan before you execute it. Verdict: proceed / proceed-with-changes / reconsider. Restraint-gated — a clean "proceed" is valid. Reviews from a fresh subagent given only plan + ask when the plan was written in-session. *(fresh-context reviewer adapted from addyosmani/agent-skills `doubt-driven-development`, MIT)* |
| `second-opinion` | Independently judges a decision you already made purely on technical merit (your instruction carries zero weight). "Ship it" is a real verdict. |
| `court` | Puts an idea on trial: prosecutor and defense argue, 3–12 persona jurors vote blind, a judge names the conditions that would flip the verdict. Jurors read only the case file, so it judges arguments, not facts: tested 2026-10-27 on Agent Worlds #46 it reached the right "don't build as described" verdict but missed that OpenCode's `permission.ask` hook is dead code, which `/second-opinion` found with one agent instead of eleven. Use it for product, business and life ideas; use `second-opinion` when the call turns on a checkable fact. Explicit request only. *(adopted from alexyc9381/court-skill, MIT; trigger narrowed, subagents pinned to sonnet, a checkable-fact gate added)* |
| `tool-compare` | Should this project adopt an external tool, library, package or service? Checks `.claude/project-docs/` for a standing verdict first, pins the version, reads **source not README**, and builds a claim-vs-measured table, including what the tool's own tests fake (a green suite that fakes HTTP proves nothing about URLs). Establishes whether the project *has* the problem, and whether the evidence source could even see it. Prices the cost, names the project-specific risk the authors couldn't see, and writes `<tool>-evaluation.md` whether adopted or rejected. **Optional, only on request:** file upstream issues (pinned permalinks, dependency-ordered cross-refs) and a competitor comparison and roadmap with every cited fact re-verified. Verdict: adopt / adopt part / not now / skip. Restraint-gated: "no demonstrated need" is complete. *(custom, local)* |
| `scout` | For when you don't know how to handle it *yet* — names what "done" looks like, fans out **breadth-first** over every open question, sorts them sharp / foggy / out-of-scope, then settles them one at a time until the route is clear. Produces decisions, not code; hands off to plan mode. One session by default, `/handover-save` only if it outgrows one. *(destination-first, the fan-out, the fog test and the scope split grafted from Matt Pocock's `wayfinder`; its tracker map and one-ticket-per-session rule dropped)* |
| `expand` | Widens a product or feature past parity before scout narrows it. **Full mode** (kickoff, milestone, `/expand`): researches 3–6 competitors itself — help centres, changelogs, pricing, reviews and complaints — into a parity matrix, then a fresh-context subagent ideates through six lenses (pain from reviews, friction killers, didn't-know-they-could, control they're denied, little touches, level-changers). Output: a ranked, evidenced idea list approved in bulk, saved to `docs/product/expand-<product>.md`. **Light mode** runs unprompted when a user-facing feature is planned: at most three ideas at a boundary, or nothing. Restraint-gated: no end user, no expand. *(custom, local)* |
| `grill-me` | Interviews you relentlessly about a plan until shared understanding. Works the design tree in **rounds**: each round asks the whole **frontier** — every decision whose prerequisites are already settled — via one `AskUserQuestion` call with recommended answers, then recomputes as your answers push the frontier outward. Facts are the agent's job (subagent dispatch, non-blocking); decisions are yours. Done when the frontier is empty. **Explicit request only** — fires on `/grill-me` or on you asking in words ("grill me", "poke holes in this"), never inferred from a plan that just looks thin. *(adapted from Matt Pocock's `grill-me`/`grilling`; kept as one skill rather than his two-file split, and the round expressed through `AskUserQuestion` rather than a plain-text question format)* |
| `wait-what` | Repairs a message that didn't land — **re-pitches** from a running start instead of clarifying the confusing sentence (clarifying just adds jargon), assuming the gap was missing setup. Writes in ASD-STE100 Simplified Technical English — one idea per sentence, active voice, one word one meaning — **except** the project's own domain terms, which stay verbatim. Escalates to `grill-me`-style questioning if the re-pitch also misses. **Explicit request only** — fires on `/wait-what` or on you saying you didn't follow, but not when "wait, what" means alarm at an action rather than confusion at an explanation. *(adapted from Matt Pocock; `CONTEXT.md` generalized to whatever glossary the repo has, hedge-preservation caution and the escalation added)* |
| `where-were-we` | Catches you up **mid-session**, when the conversation ran long and the thread is gone. Reports *state, not history* — the goal in one sentence, what actually landed (cross-checked against `git`/`glab`, because the transcript claiming something shipped isn't evidence it did), where the work sits on the flow map, and what's still open. Distinguishes *not yet run* from *not on the board* so it doesn't invent pending steps. Open loops need evidence — a dropped promise, an unanswered question, an unaccepted finding — never "we could also…". Under 20 lines, read-only. Restraint-gated: "nothing open" is a real answer. *(custom, local)* |
| `ship-check` | The final gate before merging — checks a finished diff against the problem it claims to solve. Verdict: merge / fix-first / reconsider. Bookend to `validate-plan`. Opens with `scripts/floor-guard.mjs`, a deterministic check for weakened tests and silenced checkers. *(floor guard adapted from addyosmani/agent-skills, MIT)* |
| `spinoff` | Harvests what the finished branch made **cheap** — the helper other sites now hand-roll, the deferred thing that just got small, the convention that forked. Gated on a real *before → now* cost delta: anything equally valid on `master` yesterday is discarded. Caps at 3, feeds `/issue`, and **never commits on the branch**. Restraint-gated — "nothing spun off" is the normal answer. |

## Coordination

| Skill | What it does |
|-------|--------------|
| `lead` | Turns the session into a coordinator over subagent teammates (`/lead Task: … Roles: …`). The lead **never writes project code** — it delegates, verifies read-only, batches teammate questions into one round with recommended defaults, and relays answers with `SendMessage` so teammates keep context. Startup: a **worktree per writer** (no shared-tree writers), contracts published first, shared-resource slots, a ledger kept outside tracked paths, role-and-focus teammate names. Teammates commit on their branch; the lead **integrates one branch at a time** and runs the suite plus a cross-teammate end-to-end check on merged `HEAD`. Also: mid-run request triage, stall checks, reports only on change. Brief/ledger/integration templates in `skills/lead/reference/templates.md`. Restraint-gated: small or file-sharing work → "skip the team". *(custom, local)* |

## Investigation

| Skill | What it does |
|-------|--------------|
| `explain` | Reverse-engineers an unfamiliar feature/flow end-to-end into a navigable map with `file:line` anchors. Surfaces the surprising, load-bearing coupling. |
| `root-cause` | Investigates a bug against ground truth BEFORE any fix — reproduce, quantify, trace to true root cause, map blast radius. Output is a diagnosis, not a fix. *(symptom-triage table, upstream-bug search and the 3-strike stop grafted from garrytan/gstack@investigate; bisect and delay-injection from addyosmani/agent-skills `debugging-and-error-recovery`, MIT)* |
| `qa-crawl` | Unattended, resumable crawl across a few hundred routes — one page per iteration, durable ledger in `.claude/qa-crawl/`, own git worktree (with its own app + asset stack) so it never touches your checkout. Inventory is classified from each controller's *return type*, so only real Vue/Inertia pages get crawled — JSON endpoints, Blade and redirects are excluded. Auto-fixes and verifies objective errors, records UI findings as *proposals* rather than applying them, opens one before/after MR per page that needed changes. Pair with `/loop`. Composes `qa-sweep` + `root-cause` + `ponytail` + `ship-check` + `ui-audit`/`ux-audit`. |
| `qa-sweep` | Drives the running app in a real browser to find what's actually broken — dead controls, failing forms, console errors, missing states, regressions one route over. Diff-aware by default: maps the branch diff to routes via `artisan route:list` / Inertia render sites, then tests those. Findings with repro steps + screenshot evidence; no fixes. *(diff-aware routing, two evidence tiers and the smoke-fallback guard grafted from garrytan/gstack@qa)* |
| `persona-walkthrough` | Blind persona subagents (first-time customer, hesitant artist, new admin, low-tech/Arabic-only, dark mode, large font, old phone, tablet, foldable, goal-less explorer) drive the app on an Android emulator, think aloud, and judge comprehension, task success, **feeling (trigger + why)** and how the design lands with a lay person. The orchestrator verifies each finding in code (`file:line`) and attaches a fix. Runs the whole stack from a throwaway worktree with a copy of the dev DB (`isolate.sh`), proves it first (`preflight.sh`), reports unvisited screens (`coverage.py`) and what the run changed (`db-diff.py`), and tears down. Modes: `all`, role/goal, `diff`, `new-app`. Measured: personas must stay on the strong model. *(pilot-tested on a pilot app; web driver untested)* |

## Code Discipline

| Skill | What it does |
|-------|--------------|
| `ponytail` | Lazy-senior-dev restraint on any write/refactor/fix — YAGNI, reuse before writing, one line over fifty, no unrequested abstractions, design-for-reuse only when a second consumer is real. Auto-applies by default (not opt-in). *(adapted from DietrichGebert/ponytail, MIT)* |

## UI / UX

Which one you want depends on what "improve the design" means — they answer four different
questions. Vue and Flutter are both covered everywhere.

| Skill | What it does | Vue | Flutter |
|-------|--------------|:---:|:---:|
| `design` | Art direction: critiques an app's visual identity (palette, type, surfaces, imagery, density) with measured numbers, shows 2–3 directions on its real screens, applies the pick as theme tokens + `DESIGN.md`. Runs on its own when the look is called generic or the app has no identity. | ✅ | ✅ |
| `animate` | Adds physical, subtle motion to a UI target. Proposes ideas, implements the chosen one as a choreographed combo. Owns *all* motion — the others hand it over. | ✅ | ✅ |
| `ui-polish` | Craft on one screen — type, colour, spacing, hierarchy, interaction states, UX copy, the invisible details. "It looks generic/unfinished." *(adapted from Emil Kowalski)* | ✅ | ✅ |
| `ui-audit` | Technical quality checks on one target — a11y, performance, theming, responsive, interaction states, anti-patterns. Scored 0–4 per dimension with severities. | ✅ | ✅ |
| `ai-seo` | Checks whether search engines and AI assistants can read, trust and recommend a public site: a bundled read-only script compares crawler and browser output, then facts, unbranded searches and outside mentions. Fixes on-site causes; lists the rest. Restraint-gated. | ✅ | ✅ |
| `ux-audit` | Judges whether a page/flow actually works for its user via behavioral psychology tied to the page's one real goal. Advisory; ethics- and restraint-gated. | ✅ | ✅ |
| `design-drift` | Whole-repo design-system health — token adoption as ratios, scales never built, duplicate component kits, icon sprawl, RTL safety. Then scaffolds the missing layer and guards it. | ✅ | ✅ |

Rough order on an existing screen: `/ui-audit` (what's measurably broken) → `/ui-polish` (craft)
→ `/ux-audit` (does the flow work at all) → `/animate` (last). `/design-drift` is orthogonal —
it asks about the system, not the screen.

## Docs & Release

| Skill | What it does |
|-------|--------------|
| `api-docs-complete` | Finishes an API docblock that already has its happy path. Hunts the statuses that are real but **invisible in the handler** — `401` from auth middleware, `429` from a throttle inherited by a middleware *group*, `403` from a policy/guard object, `422` from validation, `500` from the catch-all, plus anything a same-class helper returns. Bodies are **captured from a real run**, never invented; the **generated output is then read back per endpoint**, because a malformed annotation block usually yields wrong docs rather than an error. Pairs with a CI floor check, but that check can't see middleware — which is the whole point. Restraint-gated: 200-or-401 only means done at two. |
| `changelog-generate` | Changelogs & release notes from commits/MRs. Auto-detects forge (GitHub `#` vs GitLab `!`, incl. self-hosted) and whether the repo uses tags — skips tag/version noise for tag-less repos. *(adapted from patricio0312rev/skills@changelog-writer, then customized)* |

## Localization

| Skill | What it does |
|-------|--------------|
| `i18n-sync` | Keeps en/ar translations in parity. Bundled scanner deep-diffs nested keys to find strings missing/empty in `ar` (silent English fallback); mirrors new keys to both locales. Tuned to a Vue-i18n + Laravel-lang layout. *(custom, local)* |

## Meta

| Skill | What it does |
|-------|--------------|
| `skill-audit` | Maintenance loop for the skills you already own — `skill-compare`'s sibling (that one guards intake, this one guards incumbents). **Stage 1** (after a merge, cheap) logs only *observable* evidence — an override, a correction, a misfire, rejected padding, a blocked instruction — to `~/.claude/skill-audit/log.jsonl`, and never edits a skill. **Stage 2** (rare) fires at n≥2 across *different* sessions — or 1 log entry + a matching `type: feedback` memory — and proposes a minimal diff for approval. Introspection ("I could've applied it better") is banned as evidence; logging nothing is the normal outcome. |
| `skill-compare` | Judges an external skill or skills repo against this collection — measures real content vs. framework boilerplate, prices the infrastructure it assumes, diffs it against the incumbent by procedure step, and tests the runnable core on a real repo fixture. Verdict: adopt / graft these mechanisms / skip. Restraint-gated — "skip, yours is leaner" is the common answer. |

---

## Adding a skill

- **Build your own:** create `skills/<name>/SKILL.md` in this repo with `name:` + `description:`
  frontmatter. Keep frontmatter to those two fields and quote any description containing `: `
  — Kimi Code CLI parses it strictly and silently skips the skill otherwise. It's `local` and
  update-proof by default.
- **Adapt a public one:** install via `npx skills add <owner/repo@skill> -g`, then to make it
  yours (edit-safe from `npx skills update`): copy it into a real `~/.claude/skills/<name>/`
  dir, remove the npx symlink + `~/.agents/.skill-lock.json` entry, and note provenance in a
  header comment.
- **Don't put loose `.md` files at the top of `skills/`** — Kimi registers every top-level
  `.md` as a skill (that is why this handbook lives in `docs/`).

## Naming conventions

- Group related skills with a shared prefix so they cluster (e.g. `changelog-generate`,
  and future `changelog-fix` / `changelog-check` — only build siblings when there's real work
  for them, not speculatively).
