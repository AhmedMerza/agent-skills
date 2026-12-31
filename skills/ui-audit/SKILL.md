---
name: ui-audit
description: Run technical UI quality checks across accessibility, performance, theming, responsive design, interaction states, and anti-patterns. Generates a scored report with severity ratings and actionable fixes. Covers Vue 3 + Vuetify + Inertia.js and Flutter. Invoke only when the user types /ui-audit or asks for a UI/design audit, or when /ship-check's UI step calls it on a UI diff — never on your own initiative mid-task.
---

# UI Audit

Run systematic **technical** quality checks on frontend code and generate a comprehensive report. Don't fix issues — document them for the developer to address.

This is a code-level audit, not a design critique. Check what's measurable and verifiable in the implementation.

## How to Use

Invoke with an optional target: `/ui-audit [page, component, or feature]`

Without a target, audit the most recently changed frontend files.

**Reviewing a whole app or screen (not a diff)?** This audit alone misses density, action
hierarchy, thumb reach, copy and flow problems — a blind side-by-side on an ops admin app (2026-11-12)
showed it. Run it together with `ux-audit` (flow, friction, hierarchy), `break-ui` (truncation
priority, worst-case data) and ui-polish's [screen patterns](../ui-polish/reference/screen-patterns.md)
sections *Ops home*, *Working lists on a phone*, *Action hierarchy and ergonomics* and
*Localisation of data*. Render from the branch that's actually shipped (`origin/<default>`), not a
stale local default branch.

**Detect the stack first.** Each dimension below lists checks for Vue 3 / Vuetify and for
Flutter. Run only the set that matches — reporting a missing `:focus-visible` on a Dart file
wastes the reader's attention and discredits the findings next to it. The *dimensions* and
scoring are identical either way; only the mechanics differ.

## Scope — one page, not the repo

This audits a **target**: a page, component, or feature. If the question is whether the design
*system* is adopted across the whole codebase — token ratios, a type scale that was never
built, two competing button kits — that's `design-drift`, which reads the whole tree. A
per-page audit is structurally blind to duplication and absence.

## Diagnostic Scan

Run checks across 8 dimensions (8 applies to data screens; score it n/a elsewhere). Score each **0-4** (0=critical failures, 4=excellent).

### 1. Accessibility (A11y)

Vuetify handles baseline a11y (ARIA roles on components, keyboard nav on `v-tabs`/`v-menu`/`v-dialog`). Focus on what Vuetify does NOT handle:

**Check for:**
- **Contrast on custom elements**: Text/icons outside Vuetify components — do they meet 4.5:1 (body) / 3:1 (large text, UI components)?
- **Missing labels**: Custom inputs without `<label>`, icon-only `v-btn` without `aria-label`
- **Images without alt**: `<img>` tags or `v-img` without meaningful `alt` (decorative images should have `alt=""`)
- **Heading hierarchy**: Skipped heading levels (`h1` → `h3`), or no `h1` on the page
- **Color-only indicators**: Status shown only by color (needs icon or text too)
- **Focus management**: After route change or dialog close, is focus returned properly? Custom interactive elements without `:focus-visible` styles?
- **Touch targets**: Custom clickable elements < 44x44px (Vuetify buttons handle this; check custom elements)
- **Feedback never announced**: Toasts, snackbars, "added to cart", inline save/error messages rendered without `role="status"` / `aria-live="polite"` (errors: `role="alert"`). Check the shared toaster component once — if it lacks a live region, every action on every page is silent to screen readers. `v-snackbar` sets this; custom toasters usually don't.
- **Toggle state hidden**: Favourite/heart, bookmark, follow, filter chips that flip state with a constant `aria-label` and no `aria-pressed` (or `aria-checked`) — the user can't tell saved from unsaved.
- **Repeated controls with identical names**: Icon buttons inside list items or cards ("Add to cart" × 20) whose accessible name omits the item — include it (`` :aria-label="`${t('add')} ${name}`" ``). Compare sibling components; one card often does it and another doesn't.

> Live-region, toggle-state and repeated-name checks grafted from [impeccable](https://github.com/pbakaus/impeccable) `harden.md` (Apache-2.0); worst-case **data** checks (long names, missing prices, counts) belong to `break-ui`.

**Flutter — check for:**
- **Feedback never announced**: async results shown only as a widget change — use `SemanticsService.announce` or `Semantics(liveRegion: true)` (`SnackBar` announces itself).
- **Toggle state hidden**: custom toggles without `Semantics(toggled:)` / `checked:`.
- **Missing `Semantics`**: Custom tappable widgets (`GestureDetector`, bare `InkWell`) with no
  `Semantics(label:, button: true)`. Unlike HTML there is no implicit role — a tappable
  `Container` is invisible to TalkBack/VoiceOver unless you say otherwise.
- **Icon-only buttons without `tooltip:`** — on `IconButton` the tooltip doubles as the
  semantic label, so omitting it costs both affordance and accessibility.
- **Decorative widgets not excluded**: images/icons that repeat adjacent text should be wrapped
  in `ExcludeSemantics`, and compound rows merged with `MergeSemantics` so they read as one node.
- **Contrast on custom surfaces** — same WCAG thresholds, no devtools; compute from the token
  values rather than eyeballing a screenshot.
- **Text scaling ignored**: hardcoded `height`/`width` on text containers that clip under
  `MediaQuery.textScalerOf(context)`. OS font scaling on mobile is far more aggressive than
  browser zoom, and this is the most common real a11y break in a Flutter app.
- **Colour-only status** — same rule; a coloured dot needs an icon, label, or shape too.
- **Touch targets** < 48dp: check `minimumSize` / `MaterialTapTargetSize` on custom buttons.

**Score**: 0=Inaccessible (fails WCAG A), 1=Major gaps, 2=Partial (some effort, significant gaps), 3=Good (WCAG AA mostly met), 4=Excellent (WCAG AA fully met)

### 2. Animation & Motion

Consult the **`animate`** skill for principles — its [decision map](../animate/reference/decision-map.md) holds the laws (frequency budget, tone rule, enter-slow-exit-fast, reduced-motion) and its [web recipes](../animate/reference/web.md) hold the fixes. `ui-polish` no longer carries motion guidance.

To check the items below **mechanically** rather than by reading code, run the animate skill's harness against the page — it reports layout-triggering properties, missing reduced-motion cues, and non-interruptible motion directly:

```bash
node ~/agent-skills/skills/animate/scripts/verify-motion.mjs --url <page> --selector <css> --trigger <css> --pw <playwright dir>
```

**Check for:**
- **`transition: all`**: Must specify exact properties (`transition: transform 200ms ease-out`)
- **Animating layout properties**: `width`, `height`, `padding`, `margin`, `top`, `left` instead of `transform`/`opacity`
- **Durations > 300ms** on UI feedback (buttons, menus, tooltips)
- **Missing `prefers-reduced-motion`**: Any animation without a reduced-motion alternative
- **`ease-in` on entering elements**: Should be `ease-out` (ease-in feels sluggish)
- **`scale(0)` entry animations**: Should start from `scale(0.95)` with `opacity: 0`
- **Hover animations without `@media (hover: hover)`**: Touch devices trigger hover on tap
- **Keyframes on rapidly-triggered elements**: Should use CSS transitions for interruptibility
- **Vuetify default transitions left unmodified** where polish matters

**Flutter — check for:** (recipes live in the animate skill's [flutter reference](../animate/reference/flutter.md).
The `verify-motion.mjs` harness above is Playwright-based and does **not** apply here — check by reading.)
- **`AnimationController` not disposed** in `dispose()` — a leak, and the most common Flutter motion bug.
- **`Curves.easeIn` on entering elements** — should be `easeOut`/`easeOutCubic`; same law as web.
- **Reduced motion ignored**: no check of `MediaQuery.disableAnimationsOf(context)`.
- **Implicit where explicit is needed** (or the reverse): `AnimatedContainer` for a one-shot
  entrance is fine; for interruptible, gesture-driven motion you need a controller.
- **Animating layout**: rebuilding a subtree every frame instead of using `AnimatedBuilder`'s
  `child` parameter to hoist the static part out of the animation.
- **Durations > 300ms** on UI feedback — identical budget.
- **`Opacity` in an animation** — prefer `FadeTransition`/`AnimatedOpacity`; the plain widget
  forces a `saveLayer` every frame.

**Score**: 0=Broken/janky animations, 1=Major issues (layout property animations, no reduced motion), 2=Partial, 3=Good (mostly correct, minor issues), 4=Excellent (polished, accessible, performant)

### 3. Theming & Design Tokens

**Check for:**
- **Hard-coded colors**: Hex/RGB/HSL values in templates or `<style>` instead of Vuetify theme variables or CSS custom properties
- **Hard-coded spacing**: Pixel values instead of Vuetify spacing utilities (`pa-4`, `ma-2`, `ga-3`)
- **Inconsistent elevation**: Mix of custom `box-shadow` and Vuetify `elevation-*`
- **Dark mode issues**: Elements that don't update on theme switch, poor contrast in dark mode
- **VTooltip contrast**: Missing `bg-surface text-on-surface` classes
- **Typography bypass**: Raw CSS font sizes instead of Vuetify's `text-h6`, `text-body-1`, etc.

**Flutter — check for:**
- **Hard-coded colours**: `Color(0xFF…)` / `Colors.blue` instead of the app's `ThemeExtension`
  or `Tokens` class. Discount `Colors.white`/`black`/`transparent` on overlays — those are
  usually legitimate, and flagging them buries the real findings.
- **Static const colour constants** that bypass the runtime theme entirely. Worse than a stray
  literal: they hardcode *one mode*, so the screen silently ignores light/dark and accent
  switching. Always state that consequence, not just the count.
- **Hard-coded spacing**: bare numbers in `EdgeInsets`/`SizedBox` instead of the spacing scale.
- **Typography bypass**: `TextStyle(fontSize: N)` instead of the app's type scale. If no scale
  exists at all, that's a `design-drift` finding, not a per-page one — say so and move on.
- **Ad-hoc `BoxShadow`** instead of token shadows; inconsistent light direction across cards.
- **Theme switch**: does every surface on this page actually change? Screens built on static
  constants look correct in the default mode and wrong in the other one.

**Score**: 0=No theming (hard-coded everything), 1=Minimal tokens, 2=Partial (tokens exist but inconsistent), 3=Good (tokens used, minor hard-coded values), 4=Excellent (full token system, dark mode works)

### 4. Responsive Design

Consult [responsive-design reference](../ui-polish/reference/responsive-design.md).

**Check for:**
- **Fixed widths**: Hard-coded `width` values that break on mobile
- **Missing responsive cols**: `v-col` without responsive breakpoint props (`cols="12" md="6"`)
- **Touch targets**: Interactive elements < 44×44 CSS px on mobile (Flutter: 48 dp, see the Flutter list)
- **Horizontal overflow**: Content that causes horizontal scroll on narrow viewports
- **Navigation**: Does the layout adapt? Is `v-navigation-drawer` set to `temporary` on mobile?
- **Tables**: `v-data-table` without mobile consideration
- **Hover-dependent functionality**: Features that only work with hover (breaks on touch)

**Flutter — check for:**
- **Keyboard overflow**: the classic `RenderFlex overflowed` when the soft keyboard opens.
  Look for a form column with no `SingleChildScrollView` / `resizeToAvoidBottomInset` handling.
  This is the single most common responsive defect in a Flutter form.
- **Missing `SafeArea`**: content under the notch, status bar, or home indicator.
- **Text scaling**: fixed-height containers around text that clip at large `textScaler` values.
- **Fixed pixel widths** that assume a phone; no `LayoutBuilder` / `MediaQuery.sizeOf` switch
  for tablet, when the app ships tablet layouts.
- **`MediaQuery.of(context).size`** where `MediaQuery.sizeOf(context)` would do — the former
  rebuilds on every metric change, including keyboard open.
- **Orientation**: no `OrientationBuilder` on screens that clearly need one.
- **Hover-only affordances** — on a touch build hover never fires, so anything hidden behind
  it is unreachable.

**Measure sibling sizes (required for web screens; Flutter when a device or emulator is connected).**
Eyes skim past a card 20px taller than its row; on app !3895 (2026-11-09) five stat tiles rendered
106/106/126px and this audit missed it from screenshots. Run
`node ~/agent-skills/scripts/sibling-sizes.mjs <url> --widths 2560,1440,1000,700,390 [--storage-state <file>] [--wait-text <heading>]`
(Flutter: `--android --serial <device>` on each audited screen). It reports rows of repeated siblings
(cards, tiles, buttons, tabs) whose heights differ by more than 2px, siblings out of line, and a grid's
last row left with a lone part-width item. Every finding is at least **P2** under Responsive, with the
measured numbers in the report; a row that breaks at the default desktop width (1440) is **P1**. Exit 2
means it could not run: say so, don't count it as clean. On Flutter it only sees widgets that have a
semantics node, so clean there is weaker evidence.

**Score**: 0=Desktop-only, 1=Major breakage on mobile, 2=Partial (mostly works, gaps), 3=Good (responsive, minor issues), 4=Excellent (mobile-first, adapts to input method)

### 5. Interaction States

Consult [interaction-design reference](../ui-polish/reference/interaction-design.md).

**Check for:**
- **Missing loading states**: API calls without skeleton/spinner feedback
- **Missing error states**: Forms or data fetching without error handling UI
- **Missing empty states**: Lists/tables that show nothing when empty
- **Disabled without visual cue**: Interactive elements disabled via JS but not visually
- **No optimistic updates** where appropriate (low-stakes actions like toggles)
- **Confirmation dialogs where undo would work better**
- **Missing hover/active feedback** on custom clickable elements

**Flutter — check for:**
- **Disabled faked with an empty closure**: `onPressed: () {}` looks enabled and does nothing.
  `onPressed: null` *is* the disabled state and styles itself correctly.
- **`FutureBuilder`/`StreamBuilder` with no `hasError` branch** — the snapshot's error case
  silently renders an empty or stuck-loading UI.
- **Missing empty states** on `ListView.builder` when `itemCount` is 0.
- **`GestureDetector` with no visual feedback** — use `InkWell` for ripple, or supply your own
  pressed state; a tap that looks identical to no-tap reads as broken.
- **Splash/highlight suppressed** (`splashColor: Colors.transparent`) with nothing replacing it.
- **No focus affordance** on custom widgets — Flutter draws none by default, so keyboard and
  D-pad users get nothing unless you build it.

**Score**: 0=No state handling, 1=Major gaps (no loading or error states), 2=Partial, 3=Good (most states covered), 4=Excellent (all 8 states designed for all interactive elements)

### 6. Performance

**Check for:**
- **Reactive overhead in animations**: `ref()` updated on every pixel during drag/scroll (should use template refs + direct DOM)
- **Missing lazy loading**: Images without `loading="lazy"`, heavy components not wrapped in `defineAsyncComponent`
- **Unnecessary watchers**: `watch` with `deep: true` on large objects
- **v-for without v-memo**: Large lists that re-render entirely on unrelated state changes
- **Expensive computed in templates**: Complex calculations inline instead of cached `computed`
- **Missing `will-change` on animating elements** (or worse, `will-change` on everything)
- **Layout thrashing**: Reading + writing layout properties in loops
- **Runtime health (measured, when the app runs):** `../app-teardown/motion-pass.sh <s> open <url>` (twice per page; flags vary with startup timing) and, in a never-used session, `… perf <url>`. Any `flash-before-entrance`, `stuck-hidden` or replay flag, a long frame ≥100 ms during load or an interaction, or CLS > 0.1 on a changed page is **P1**; cite the flag and its clip. Code reading cannot find these. Flutter: `../app-teardown/flutter/motion_pass.dart` in a widget test (motionless, flash, stuck, replay, press response, 48 dp targets) and `flutter/perf_test.dart` for frames.

**Flutter — check for:**
- **Missing `const` constructors** on static subtrees. This is the highest-leverage perf lever
  in Flutter — a `const` widget is skipped entirely on rebuild. Look for `const`-able widgets
  that aren't marked.
- **`setState` at the wrong altitude**: calling it on a screen-level `State` to update one
  chip rebuilds the whole tree. Push state down to the leaf, or use a scoped listenable.
- **Work inside `build()`**: sorting, filtering, date formatting, or `RegExp` construction that
  runs on every frame. `build()` can be called many times per second.
- **`ListView(children: [...])` for long lists** — builds every child eagerly;
  `ListView.builder` is lazy. Same for `Column` inside `SingleChildScrollView` on long content.
- **Controllers/listeners not disposed** (`TextEditingController`, `ScrollController`,
  `AnimationController`, stream subscriptions) — leaks that compound across navigation.
- **Images without `cacheWidth`/`cacheHeight`** — decoding a 4000px asset into a 100px avatar
  costs memory proportional to the source, not the display size.
- **`MediaQuery.of(context)` for one property** — rebuilds on every metric change; the scoped
  `sizeOf`/`paddingOf`/`textScalerOf` accessors don't.
- **`Opacity`/`ClipRRect` in hot paths** — both can force a `saveLayer`.

**Score**: 0=Severe issues, 1=Major problems, 2=Partial, 3=Good, 4=Excellent

## Report Format

Output a summary table, then detail each finding:

```markdown
## UI Audit Report: [Target]

| Dimension | Score | Issues |
|-----------|-------|--------|
| Accessibility | 3/4 | 2 issues |
| Animation & Motion | 2/4 | 4 issues |
| Theming & Tokens | 3/4 | 1 issue |
| Responsive | 4/4 | 0 issues |
| Interaction States | 2/4 | 3 issues |
| Performance | 3/4 | 1 issue |
| AI Slop & Design | 3/4 | 1 issue |
| At-a-Glance (data screens) | 2/4 | 2 issues |
| **Overall** | **22/32** | **14 issues** |

### Findings

#### [P0] Critical — [Category]
**File**: `path/to/file.vue:42` (or `.dart:42`)
**Issue**: [Description]
**Fix**: [Actionable fix]

#### [P1] Major — [Category]
...
```

### Severity Levels

| Level | Meaning | Examples |
|-------|---------|---------|
| **P0** | Broken/inaccessible | No keyboard nav, broken on mobile, fails WCAG A |
| **P1** | Major UX problem | No loading state, layout property animations, no error handling; on a screen the diff built or changed: missing hover/press, block-fade or no entrance, a dead-end count/KPI, untouched framework defaults |
| **P2** | Quality gap | Hard-coded colors; the same P1 gaps on screens the diff only touched in passing |
| **P3** | Polish opportunity | Could add stagger animation, tooltip delay grouping, reduced motion |

### 7. AI Slop & Design Quality

Consult [anti-patterns reference](../ui-polish/reference/anti-patterns.md).

Does this look like generic AI-generated UI? Check for the telltale signs:

**Check for:**
- **Generic color choices**: Purple/blue AI gradients, pure black `#000`, oversaturated accents, mixing warm/cool grays
- **Default fonts**: Inter, Roboto, Open Sans used without intentional reason
- **Lazy layout**: Three equal card columns, everything centered, no max-width container, uniform border-radius everywhere
- **Card overuse**: Cards wrapping everything, nested cards, cards where spacing alone would work
- **Content tells**: Generic placeholder names ("John Doe"), round numbers (`99.99%`), AI copywriting cliches ("Elevate", "Seamless"), Lorem Ipsum
- **Missing polish**: No favicon, no meta tags, no 404 page, no skip-to-content link, no form validation
- **Component cliches**: Pill badges everywhere, accordion FAQ, modals for everything, footer link farm with 4 columns
- **Flat surfaces**: No texture, no depth, generic `box-shadow` with pure black, inconsistent light direction

**Declared glass systems are not slop.** If the app defines glass/backdrop/pill/radius tokens once
and applies them consistently (e.g. the reference app's `_design-tokens.scss`, see
[house style](../ui-polish/reference/house-style.md)), don't flag the look itself — flag only
one-off `backdrop-filter`/gradients outside the tokens. Audit the system instead:
- text contrast measured on the lightest **and** darkest backdrop area behind a glass card;
- small accent-coloured text using the raw accent instead of a contrast-fixed `--accent-text`;
- `backdrop-filter` on table rows, list items, or inside long scroll lists (performance);
- glass nested in glass;
- literal hex/`rgba()` in pages where a glass token exists (count them — adoption ratio).

**Flutter tells specifically:**
- **Untouched Material defaults**: stock `ThemeData()` indigo/purple, a default `AppBar` with
  default elevation, `Card` with default radius and shadow — the "I ran `flutter create` and
  kept going" look.
- **`Card` wrapping everything**, including things that only needed spacing.
- **Default `FloatingActionButton`** placed because the template had one, not because the
  screen has a primary action.
- **Material 3 defaults unchanged** — stock `ColorScheme.fromSeed()` output, which has a
  recognisable pastel cast.
- **Stock `Icons.`** everywhere when the design language calls for a specific icon set.

**The test**: If someone said "AI made this," would they believe it immediately? If yes, that's a P2.

**Score**: 0=Obvious AI output, 1=Many generic patterns, 2=Some tells remain, 3=Distinctive with minor tells, 4=Indistinguishable from human-designed

### 8. At-a-Glance Comprehension (data screens)

Can a user tell whether things are good or bad, and what to do next, **without reading**? Run the
field → device lookup in [screen patterns](../ui-polish/reference/screen-patterns.md) over every
fact the page shows.

**Check for:**
- **Text where a device fits**: a quantity with a target shown as a bare number (no meter), an
  ordered status shown as a word (no stepper), paid/owed as two numbers (no split well), a deadline
  as a raw timestamp (no words-for-time), a share-of-whole as a totals table
- **Numbers without the comparison their reader needs**: a lead figure, or an unusual one, with no
  target, usual level, par or total beside it. A normal secondary figure with no note is correct, not a
  finding (ui-polish [screen-patterns](../ui-polish/reference/screen-patterns.md#key-figures--the-format-follows-the-question)).
  Also flag an unfinished day compared with a finished one, and the same total shown twice
- **Severity computed in the client**: hard-coded thresholds (`qty < 5 ? 'red'`) instead of a
  server `severity` enum — flag file:line
- **Text-wall tables**: more than 7 columns, an ID as the first column, cells that are all plain
  text, problem pages not sorted worst-first, no mobile card layout
- **Generic primary action**: "Save"/"Submit"/"Update" where the action could name its effect and
  number ("Record balance $4,611")
- **Hand-rolled devices**: a stepper/meter/pill built inline in the page when the kit has (or
  should have) one
- **Dead-end numbers**: a count, KPI, chip count or ranked-bar value that opens nothing ("20
  merchants" with no way to see which). Each is a **P1** on a page the diff built or changed.
  Exempt only a record's own value or a context-only running total.
- **Drill-down that disagrees**: open each drill-down and compare its total to the headline under
  the same filters; any mismatch is **P0** (the page states a number it can't back). In code, flag
  a members list built from a different query than the aggregate, or a client refilter of a
  paged list — file:line.
- **Overview with no attention band**: an overview/ops page whose first screenful has no ranked
  "needs attention" rows, rows that name a count instead of the consequence, or rows with no
  inline fix

Each finding cites the field, the device it should be, and the data it needs (and whether the API
sends it) — same columns as ui-polish's Suggest mode, so the fix list is directly actionable.

**Score**: 0=Wall of text and tables, 1=A few pills on a text page, 2=Main question answered
visually but details are text, 3=Most facts are devices with comparisons, 4=The first screenful
answers the page's question at a glance, every number that needs a comparison has a fair
one, and every number opens its members.
A page with any dead-end number scores at most 2.

## What NOT to Audit

- Backend code, API design, database queries
- Business logic correctness
- Code style or formatting (that's what Pint/ESLint/`dart format` and `flutter analyze` are for)
- Test coverage (that's what `/review` covers)
- Whole-repo design-system health — token ratios, missing scales, duplicate component kits
  (that's `/design-drift`)

This audit is purely about the **user-facing quality** of the frontend implementation.
