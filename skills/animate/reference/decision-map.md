# Motion decision map — *which* pattern, and *why*

The combo library in `SKILL.md` is the **vocabulary** (the effects you can build). This file is the **grammar** — how to pick the right one for a given situation and defend the choice. Read it after the restraint gate (SKILL step 3) and before proposing ideas (step 4).

> **The one reframe that fixes everything.** Motion is not decoration applied to an element. It is the **visual explanation of a state change**. Before you pick anything, write the change as one sentence — *"X went from A to B"* — out loud. The right pattern falls out of the **relationship between A and B**, not out of what looks cool. A splash that gets *pushed up* and a toast that *dissolves* aren't different tastes; they're different relationships. Get the relationship right and the motion is 80% chosen.

> **These patterns are starting points, not templates — remix them.** Every reference design (Walmart's push-up, Moonly's staggered reveal, anything the user pastes) is *inspiration to disassemble*, never a thing to reproduce frame-for-frame. Take the **idea** (the parent-spawns-children lineage, the eye-locking morph, the object-permanence push) and re-choreograph it for **this** brand, section, and usage. Every brand has a different personality (playful vs. austere vs. premium), every page a different job, every action a different frequency and tone. The executor's value is *synthesis*: pull the seed-spawn from one reference, the settle from another, the timing from the frequency budget, and compose something that fits — not paste a spec. When you propose, say what you borrowed and why it suits *here*.

---

## Step A — Name the state change, then collect 7 facts

Infer what you can from the code; **ask the user only what you genuinely can't tell.** These 7 facts are the entire input to the decision.

| # | Fact | Options | Why it changes the motion |
|---|---|---|---|
| 1 | **Change class** | page/route · overlay/layer · in-place element · list/collection · feedback message · value/number · **continuous/scrubbed** · **ambient/persisting** | Picks the row in the map below. **Continuous is the odd one out** — there is no A and no B, just a value being tracked, so most of Step B doesn't bind. It has its own laws (Step B2) and its own restraint gate. |
| 2 | **Relationship** | replace (siblings, same level) · drill-in (parent→child) · overlay (layer *above*, base persists) · dismiss/remove · reveal-beneath (a cover is removed) | The single most decisive fact. Determines direction and whether anything travels. |
| 3 | **Origin** | has an on-screen anchor (a tapped card/button) · no anchor (comes from an edge) | An anchored change should **emanate from the anchor** (keeps the eye locked). No anchor → enter from the nearest logical edge. |
| 4 | **Tone** | neutral · success/positive · error/critical · destructive | **Gates overshoot.** Bounce reads as *light/positive/transient*; errors must feel *firm*. See the tone rule. |
| 5 | **Frequency** | once-per-launch · occasional · high-repeat (many×/session) | Sets the **duration & expressiveness budget**. The most-violated law. |
| 6 | **Initiator** | user-action (expected, eye already there) · system-interrupt (must earn attention) · **continuous driver** (scroll / pointer / drag — no discrete trigger at all) | User action → fast & direct. System interrupt → enter from periphery + a settle that draws the eye. Continuous driver → the user *is* the clock; see Step B2. |
| 7 | **Constraints** | reduced-motion (always) · is the user *reading / mid-task* here? · RTL? | Hard gates. Reading surface → don't move what they're reading. Reduced-motion → keep the cue, drop the transform (see SKILL). |

---

## Step B — The governing laws

Laws 1–8 govern **discrete** state changes (*"X went from A to B"*) — that's every change class except `continuous/scrubbed`, which has its own four in **Step B2**. Four of these the SKILL already enforces at execution time (marked ⚙️). The other four are the **judgment** laws — they decide *what to even propose*, and are the reason this file exists.

1. **Motion is causality.** Everything must answer *"what caused this and where did it come from."* Origin-less fade-ins (things appearing from nowhere) read as cheap. Default to a spatial origin (fact 3).
2. **Frequency ∝ 1/expressiveness.** The governor. Enforce a hard duration budget by frequency:

   | Frequency | Budget | Overshoot? | Stagger? |
   |---|---|---|---|
   | high-repeat (many×/session) | **≤ 200ms** | no | no |
   | occasional | **≤ 350ms** | light only | ≤ 5 items |
   | once-per-launch / rare | **≤ 500ms** | yes, expressive | yes |

3. **Enter slow, exit fast.** Nobody needs to track what's leaving. Two cases, two speeds:
   - **The same element going back** (a sheet closing, a menu folding, a card collapsing): it plays its
     entrance in reverse along the same path, at **≈0.75×** the entrance duration, so the eye can follow it
     home. If it's spring-driven, use a stiffer close spring (e.g. response .32 s vs .45 s open), and a
     close mid-open reverses from the current value and velocity.
   - **An old view being replaced** (tab switch, filtered list, route change): it just clears the stage. It
     uses the `exit` token in [motion-system.md](motion-system.md), **2–3× faster** than an entrance, all together.
4. **Overshoot encodes tone** (the tone rule, below).
5. ⚙️ **Doherty / responsiveness.** The animation must *start* within ~100ms of the trigger, regardless of total length. Delay content *inside* the motion, never the start.

   **Perceived latency is a separate lever from the start time, and usually a bigger one.** Below ~80ms a response reads as instantaneous; past that the user is waiting, and the fix is rarely "make the animation shorter":
   - **Optimistic UI** — render the success state immediately and reconcile on failure. Removes the wait rather than decorating it.
   - **Start the skeleton before the request.** Fire it on the *intent* (the click), not on the response, so the loading state doesn't itself arrive late.
   - **Progressive / early completion** — show a progress indicator finishing slightly ahead of the real work, and reveal content as it streams rather than all at once at the end.

   A 400ms operation that *feels* instant beats a 200ms one that feels laggy. Reach for these before you start shaving durations.
6. **Opacity leads position.** Fade should be ~70% complete *before* travel stops — otherwise the thing "arrives blurry-late" and feels laggy. Never end opacity and transform on the same frame.
7. ⚙️ **Interruptible where retargetable** (SKILL principle 6): value-tied motion uses springs/WAAPI that retarget from current position; one-shot bursts may use remounted keyframes.
8. ⚙️ **Reduced-motion always keeps the cue** and ⚙️ **RTL flips horizontal travel only** (SKILL principles 7–8).

### The tone rule (law 4, expanded)

> **Overshoot / bounce is allowed only when tone ∈ {neutral, success}.** For **error / destructive**, use critical damping — a plain strong ease-out (`--ease-out`), never a back-bezier. A bouncy error toast reads as "I'm not serious." If an error needs *more* emphasis, add a small horizontal **shake** (±2–3px, 2 cycles), not a bounce. Match the physics to the emotional register.

---

## Step B2 — The scrubbed-motion laws (laws 9–12)

**These apply only when the driver is continuous** — scroll position, pointer coordinates, a drag delta. Continuous motion is not a state change with a beginning and an end; it's a value being *tracked*. Most of Step B assumes a discrete A→B and simply doesn't bind here (there is no "exit", no "tone", no duration to budget). These four replace it.

9. **Never bind a continuous input 1:1.** Route scroll/pointer/drag through a **damped follower** — each frame, move the rendered value a fraction of the way toward the raw input, or drive it with a spring. Raw binding reads as mechanical and faithfully reproduces every jitter in the input device. A catch-up factor of ~0.08–0.15 per frame is the usual starting point. *This is the single most-repeated idea in the reference material and the one that most separates "scroll effect" from "physical".* **Carve-out — the value under the finger binds 1:1.** On a value control (slider thumb, its fill, the readout over it) the follower is a defect: a 0.15 follower left the thumb 19 px (p50) and up to 78 px behind the finger and took 176–193 ms to land under it; a bubble following a 1:1 thumb sat 9–15 px off (max 60). Only *decoration* derived from the input (a velocity stretch, a glow) goes through the follower (`assets/micro-interaction-lab/`).
10. **Scrubbed motion is reversible and stateless.** The rendered value must be a pure function of the driver's *current* position, so scrolling back up retraces exactly. Never fire a one-shot keyframe off a scroll threshold that can't un-fire — that is precisely why most scroll effects break when the user scrolls backwards.
11. **Easing curves don't mean what they mean elsewhere.** A `cubic-bezier` maps **time** → progress. When position is the driver, *the user controls time*, so a bezier on the scrub itself is meaningless. All the shaping you want lives in the **damping** (how fast the follower catches up), not in an easing function. Ease the follower; never ease the scrub.
12. ⚙️ **Reduced-motion means UNBIND the driver, not shorten it.** Law 8's "keep the cue, drop the transform" has no meaning here — there's no state change to communicate, so there's no cue to preserve. Snap the property to its resting/settled value and **stop tracking entirely**. A faster parallax is still parallax.

### The continuous restraint gate (run this *before* Step C)

The restraint gate in SKILL step 3 is written for discrete motion and under-filters here, because scrubbed effects don't announce themselves as "an animation" — they read as "the page". Scroll- and pointer-driven motion is overwhelmingly **hero/marketing vocabulary**, and this skill is subtle-by-default. Recommend **none** unless *all* of these hold:

- **The surface is presentational, not operational.** A landing page, a report cover, an onboarding beat. Never a data table, a form, a dashboard the user works in daily, or anything they *read while it moves*.
- **The motion carries meaning, not just texture.** A stack that shows depth-order, a mask that reveals what you scrolled to. "It looks nice" is not a reason — it's the definition of the noise this skill exists to avoid.
- **It survives being scrubbed backwards and at speed.** If it only looks right at one scroll velocity in one direction, it isn't finished.
- **It costs nothing on the hot path.** Pointer-tracking on a page a power user lives in is a permanent compositor tax for a permanent distraction.

For a B2B/ops surface the honest answer is almost always "no" — say so in one line and move on. That is a *result*, not a failure to deliver.

---

## Step C — The decision map

Find your **change class** (fact 1) + **relationship** (fact 2). The pattern is the recommendation; always present it *with its rationale and its "when NOT"* so the user can judge. `→ new` marks patterns not yet in the SKILL combo library (choreography sketched in Step D; full recipe is a follow-up in `web.md`).

| Change class | Relationship | → Pattern | Why | Physics / budget |
|---|---|---|---|---|
| **Page / route** | replace (siblings) | `sharedAxis` — small slide ±X (~24px) + fade → new | lateral nav = lateral motion; the small offset says "same level, different thing" | `--ease-inOut`, occasional |
| **Page / route** | drill-in (parent→child) | `containerTransform` → new — the new page **grows from the tapped element** | the child literally came *from* the thing you touched | `--ease-out`, occasional |
| **Page / route** | the main object of A **becomes** a different object in B (ticket → trip status, cart → order) | `objectCarry` → new — the old card turns into the new one while the rest swaps around it | the eye keeps one thing to hold, and the screen is never empty | 560 ms `move`, occasional |
| **Page / route** | reveal-beneath (splash / cover removed) | `revealBeneath` → new — cover pushes up & out, base was always there | object permanence: the cover *moved out of the way*, it didn't dissolve | `--ease-emphasized`, **once → 450–500ms OK** |
| **Overlay / layer** | appear above base | `overlayRise` / `depthOverlay` — layer rises from edge + scrim; **the base recedes**: a sheet or dialog scales the page to .92–.96 with a rounded clip and a dim scrim, all from **one** spring value (a small menu: scrim only, or .98) | the base recedes in z so the layer reads as *on top*, not *replacing*; one value means a close mid-open reverses from where it is | critically damped spring (response .45 s open, .32 s close); no overshoot on the receding page |
| **Overlay / layer** | dismiss | reverse of enter, **0.75× faster** | exits fast (law 3) | `--ease-in` |
| **In-place** | swap *unrelated* content | `fadeThrough` → new — old fades out, **then** new fades in (no travel) | no spatial relationship between A and B → don't fake one with travel | `--ease-out`, occasional — **not** for a value returning from a picker into its field: use the in-place stacked crossfade (motion-system "Inputs reflect back"; out-in blanked the row ~130 ms) |
| **In-place** | expand / collapse *same* content | `v-expand-transition` (Vuetify built-in) | reuse the platform; you inherit reduced-motion | built-in |
| **List / collection** | enter / reorder / delete | `list-stagger + FLIP` (SKILL) | survivors physically slide; entrants cascade to show order | `--ease-out`, stagger 30–80ms |
| **Feedback** | transient msg, **has** an origin | `originExpand` → new — pill/dot at the origin **morphs** to full panel (FLIP), content staggered behind | keeps the eye locked to the entry point | overshoot **iff** tone ∈ {neutral, success} |
| **Feedback** | transient msg, **no** origin | `toast-snackbar` (SKILL) — same-edge spring in/out | spatial consistency: leaves the way it came | tone-gated overshoot |
| **Value / number** | count / total changes | `count-up + badge-pop` (SKILL) | the number rolls; the badge punches to mark the change | `--ease-out` roll, overshoot pop |
| **Value / number** | the user is typing it (amount, quantity) | `amountInput` — per-glyph enter + re-centre slide, separators keyed to the digit before them, auto-shrink (motion-system "Inputs reflect back") | it is the user's own input appearing, not a value changing by itself — never count it | 240 ms enter, 270 ms slide |
| **Brand / loading moment** | splash / launch screen | `brandReveal` → new — **mode depends on intent** (show-off vs. cover-a-wait); see Step D | it's not a state transition, it's a brand+loading beat — different rules | non-blocking; time-boxed to data-load |
| **Continuous / scrubbed** | scroll drives a reveal, stack, or mask | `scrollScrub` → new — damped scroll progress drives clip/transform/blur | position is the clock, and the user scrubs it *both* ways | damping 0.08–0.15; **no bezier on the scrub** (law 11) |
| **Continuous / scrubbed** | pointer drives depth / tilt | `pointerParallax` → new — pointer offset from centre × a per-layer depth multiplier, **clamped** | fakes depth-of-field from one signal; the clamp is what stops it breaking at screen edges | spring follow + hard `maxTravel` cap |
| **Page / skin** | whole-page theme switch (light↔dark) | `themeReveal` → new — new theme expands as a circle from the toggle (View Transitions API) | a page-wide change still has an origin: the control you pressed | `--ease-in-out`, ~400ms, **occasional**; plain swap under reduced motion |
| **Value / number** | a ratio/percentage changes (capacity, SLA, completion) | `gaugeSweep` — arc and number driven by **one** tween (variant of `count-up`) | two tweens drift apart mid-flight; one source keeps the arc and the digits agreeing | `--ease-out`, ≤ 600ms, start when in view |
| **Ambient / persisting** | a state is *live right now* | `livePulse` → new — dot + looping fading ring, only while live | the loop *is* the information: "this is happening now" | ~1.6–2s period, `--ease-out`, one per view |
| **Ambient / persisting** | one element needs a first look | `attentionSheen` → new — 2–3 sweeps, then still | draws the eye once without becoming wallpaper | ~1.2s per sweep, bounded |
| **List / collection** | a drag or flick is released over discrete items (carousel, pager, sheet detents) | `momentumSnap` — project the resting point from the finger's release velocity, snap to the item nearest the *projection*, spring there seeded with that velocity | a flick means "further": snapping to the item nearest the finger sends a short fast flick *back* and drops its speed at release | projection `pos + v·τ`, τ ≈ 140 ms; critically damped spring with response π·τ |
| **Continuous / scrubbed** | drag drives position | `dragInertia` → new — pointer delta drives position; velocity decays after release; resistance near bounds | matches the physical expectation of *throwing* something | decay ~0.92/frame; nonlinear damping at bounds |
| **Destructive, recoverable** | remove an item without a modal | `holdToDelete` → new — press-and-hold sweeps a fill across the button and turns its label red, the lid lifts, the letters fall away and the button becomes its own Undo | holding is the confirmation, so no dialog; the Undo appears where the eye already is | 900 ms linear fill; 1 s fall; no overshoot anywhere (tone) |
| **Long-running transfer** | bytes stream in, then the server finishes | `uploadProgress` → new — one displayed value drives a big % and the bar; at the end the bar thickens, a blob lifts off, shrinks to a dot (the server phase) and stretches into the ✓ | progress, the phase change and the outcome each read once, in one object | follower .2/frame; the reference's beats ×0.6, shrink ×3 when done arrives |
| **Value / number** | the user drags a value (slider) | `valueBubble` → new — thumb and bubble 1:1 with the value; bubble pops in on press, digits roll per changed column, the thumb trails a teardrop with speed | the readout must sit over the thumb and never show a number that is not the value | in 140 ms from .6, out 100 ms; roll 120 ms from 45%, snap when busy |
| **Live surface** | one persistent surface the user reshapes (pill → banner → panel → player) by tap and drag | `liveSurface` → new — one object, 3–4 usable states; the finger drives the shape, a spring settles it, content arrives after the shape | it never closes and reopens, so the eye never loses it; every state is something you can act on | snappy spring (response .35s, damping .72) growing, critically damped shrinking |

> The **Continuous / scrubbed** rows (`scrollScrub`, `pointerParallax`, `dragInertia`) are all gated by **Step B2's continuous restraint gate** first, and the **Ambient** rows by the ambient rules in Step D. On an operational surface the correct output is "none" — don't route into these rows just because the target happens to scroll.

**If two rows both fit, `Frequency` breaks the tie** — the higher-frequency reading picks the cheaper pattern (drop overshoot, drop stagger, shorten). When in doubt, propose the expressive one *and* the calm one and let the user feel both.

---

## Step D — The new patterns (choreography sketches)

Decision-level detail so the executor knows what to build and, crucially, **when not to**. Full copy-adaptable recipes are a follow-up in `web.md`; these reference the existing tokens (`--ease-*`, `--dur-*`) plus two new ones the executor should add:

```css
--ease-emphasized: cubic-bezier(0.32, 0.94, 0.60, 1.0);  /* burst-then-settle; hero/once moments */
--dur-page: 450ms;                                        /* once-per-launch transitions */
```

### `revealBeneath` — the push-up page transition
- **When:** a full-screen cover (splash, onboarding, interstitial) is dismissed to reveal a persistent screen beneath. **Once-per-launch only** — never per-nav (law 2).
- **Choreography:** cover scales to `0.97` and slides `translateY(-100%)` on `--ease-emphasized`; **simultaneously** the base scales `0.95 → 1.0` and fades in. **Opacity leads (law 6):** base opacity hits 1 at ~70% of the slide, not at the end.
- **When NOT:** any transition the user sees more than a few times a session; anything on a hot path (the 450ms becomes a tax).

### `brandReveal` — the splash / launch screen
A splash is **not** a UI state transition — it's a brand+loading beat, so it plays by its own rules. The first decision is **intent**, and the executor must actually read it (ask if unclear), because it flips everything:

- **Show-off mode** (brand flex): a logo reveal you *want* people to watch — the Moonly seed→division→letter cascade lives here. Justified **only when rare**: first launch, post-update, a marketing/onboarding beat. Expressive budget (up to ~1.8s) is on the table *because the user sees it seldom*.
- **Functional mode** (cover a wait): the splash exists to bridge a cold start while data loads. This is the **default for a routine every-launch splash** (e.g. an internal ops app whose splash is totally static today — the low-risk win is the dull, calm ~450ms version). Keep it short, subtle, and *working*.

**Guardrails that apply to both (and that stop `/animate` green-lighting an 1800ms every-launch tax):**
1. **Never block entry.** The animation runs *while* data loads and **truncates the instant data is ready** — it never adds wait beyond the load. If data is already there, play the compressed path, don't stall.
2. **Frequency gates expressiveness** (law 2). Full show-off reveal → first-launch / post-update only. Routine launches → compressed ~450–500ms (seed → settle, drop typewriters/long cascades), then hand off to the app via `revealBeneath`.
3. **Do useful work under the cover.** The splash is dead time — prefetch/hydrate/route during it so the motion *earns* the milliseconds it spends (as the user noted: things can move around while the splash is up).
4. **Causality still wins** (law 1). If elements spawn, give them lineage (parent → children, as Moonly does) rather than independent fade-ins — that's the reusable idea, not the exact timing.
5. **No typewriters / char-by-char on the routine path** — decorative reading time the user can't act on, on the hottest path there is.

Compose the actual sequence from the frequency + brand personality; don't reproduce any one reference. A calm B2B admin wants functional-mode restraint; a consumer brand's first-run can afford show-off.

### `originExpand` — the pill→panel morph toast
- **When:** transient feedback that has a spatial origin (a tapped button, a badge). Grabs and holds attention.
- **Choreography (FLIP):** starts as a compact pill/dot at the origin → **translateY/scale** to resting position on a steep ease-out (0–100ms) → width/border-radius morph pill→rectangle (100–250ms) → content fades+slides `translateY(5px)→0`, **staggered ~50ms behind** the width so it isn't crushed (200–350ms) → settle.
- **Two craft rules learned the hard way:**
  1. **Overshoot on `translateY`/`scale`, keep `width` monotonic.** Overshooting the width past its final size and back causes the laid-out text to reflow-jitter.
  2. **Tone-gate the settle** (law 4): success → slight overshoot bounce; **error → critical-damped, no bounce** (optional 2px shake).
- **When NOT:** frequent/utility feedback (a plain `toast-snackbar` is cheaper and calmer); anything without a real origin (use `toast-snackbar` from an edge instead).

### `overlayRise`, `sharedAxis`, `containerTransform`, `fadeThrough`
- `overlayRise` — layer rises from the edge with a scrim; **the base dims and recedes** so it reads as receding, not replaced. For a sheet or dialog that is `depthOverlay` (below). A small menu or popover keeps the base still or at ~.98; it is too small to push the page back.
- `sharedAxis` — sibling replace: outgoing slides `-24px`+fades, incoming slides `+24px`→0+fades, on `--ease-inOut`. Direction mirrors under RTL (SKILL principle 8).
- `containerTransform` — drill-in: the destination grows from the tapped element's rect (RTL-safe, don't flip real-coordinate travel). **Never by scaling the page non-uniformly** — FLIP-scaling the page distorted the title 86% (measured in the shop motion lab, `assets/shop-motion-lab/`). Grow it with a clip-path unmask; for a media-led card use a **shared-element flight**: clone the image, fly it with translate + uniform scale (500 ms `cubic-bezier(.3,0,.1,1)`) to the hero while the rest fades to the page colour (200 ms), hide BOTH source and destination during the hand-off (0 frames with two images, 0 with none), then cascade the content from +225 ms (title/price, rating +60, options 35 ms apart, primary action +220, top-bar icons last at +300). Back mid-flight: retarget with a critically damped spring seeded with the clone's measured velocity.
- `fadeThrough` — unrelated in-place swap: `out-in` cross-fade with a tiny `scale(0.99)`/blur bridge (see `skeleton-to-content` in `web.md` for the mechanics), no positional travel.

### `objectCarry` — one object turns into the next
- **When:** the screen changes and A's main object is the *cause* of B's (the ticket you added → the trip it created). The same object in both views is the plain shared-element flight above.
- **Choreography:** the new card starts at the old card's exact rectangle, **above it in z-order**. Old text out 0–90 ms; new card's colour in 0–140 ms; new text in 90–250 ms; both travel as one for 560 ms (`move`), height by `clip-path`, never by scale. Everything else exits at 180 ms, and B's other content enters from 200 ms.
- **Measured** (`assets/object-carry-lab/`): exit-then-enter left the screen almost empty at 200 ms (0.5% of pixels drawn); the carry never dropped below its starting 10%. A back tap at 200 ms returns to the first screen cleanly. Two traps: the old card above the new one shows a blank white card, and overlapping the two texts is unreadable.
- **When NOT:** the two objects are unrelated (`fadeThrough`). Reduced motion: a 150 ms crossfade in place.
- **Tested and rejected for working screens: zooming through an object** (a lens or window grows until B is inside it). It was as smooth as growing from the tapped button, but B's text came ~150 ms later and a blind judge called it disorienting. Offer it only for a once-per-install brand or onboarding moment.

### `themeReveal` — the theme switch that comes from the toggle
- **Choreography:** snapshot the old page, apply the new theme, then grow a `circle()` clip on the *new* snapshot from the toggle's centre to the farthest viewport corner. The browser does the snapshotting (`document.startViewTransition`); you only animate one `clip-path`. Recipe in `web.md`.
- **When NOT:** reduced motion, or a browser without `startViewTransition` — swap instantly, no fake fallback. Don't reuse this for routine navigation; it's a once-in-a-while skin change, and a circle wiping across a data screen on every route change is exactly the noise this skill avoids.
- **Bonus:** the same API turns `containerTransform` and `sharedAxis` into a few lines (`view-transition-name` on the source and destination), with the browser handling the FLIP. Reach for it before hand-rolling those, where the browser support you need allows — **but not for a surface the user re-taps mid-morph**: View Transitions swallowed taps for ~110 frames, blanked on interrupt (195 missing frames) and width-fit text past both end sizes on 52 frames `assets/time-until-lab/`.

### The ambient patterns — loops that explain a state that *persists*

Everything else in this map explains a change, then goes still. Ambient motion never goes still on its own, which is why it is the easiest class to abuse — the shimmering-button / pulsing-CTA look of marketing component libraries is this class used as decoration. Four rules bind it:

1. **The loop must mean "this is happening now".** Live tracking, a driver online, a recording, a sync in progress. When the state ends, the loop ends — in the same frame. A loop on a static thing ("click me!") is noise; use `attentionSheen`, which stops.
2. **Bounded, or tied to a live state — nothing else.** `attentionSheen` runs 2–3 times (`animation-iteration-count: 3`) and is never re-armed on that view. `livePulse` runs exactly as long as the state.
3. **One per view.** Two pulsing things split attention; ten are wallpaper. In a list of live items, give each row a **static** dot and pulse only the one summary indicator ("12 drivers online ●").
4. **Reduced motion → the static state.** The dot stays, coloured; the ring and sheen go. The information was never in the movement.

**When NOT:** continuous loops on anything the user reads, on a hot path, or on a page that already has one. Infinite CTA shimmer, pulsing buy buttons, border beams running round cards — all fail rule 1.

### The three continuous patterns

All three share **one primitive** — a damped follower (law 9). Build that once (`useDampedValue` in `web.md`) and these are three different things plugged into it, not three separate implementations.

#### `scrollScrub` — scroll position drives a reveal
- **When:** a presentational surface where the *act of scrolling* is what reveals or reorders something — a stacking deck of cards, a masked hero, a pinned section. Passed the Step B2 gate.
- **Choreography:** map the element's scroll range to `0→1`, push that through the damped follower, then drive the visual off the *damped* value — clip/mask geometry, `translateY`, `scale`, and (for depth-ordered stacks) `blur` + dim proportional to how many layers cover it. Covered items keep a few px of `peek` so the stack reads as a stack.
- **Craft rule:** the damping is the entire feel. `0` (exact tracking) is the mechanical default everyone ships; `0.1` is where it starts feeling physical. Offer this as *the* knob.
- **When NOT:** any surface the user reads or works in; anything where the content must be reachable without scrolling; when `prefers-reduced-motion` is set — then bind nothing and render the settled state (law 12).

#### `pointerParallax` — pointer position fakes depth
- **When:** a small group of deliberately-floating elements (badges, layered cards, a mockup) on a presentational surface, where a sense of depth is the point.
- **Choreography:** normalize pointer offset from the element's centre to `-1..1`, multiply by a **per-element depth multiplier** (background layers move *less*), **clamp to a hard `maxTravel`**, and spring toward it. Optionally add a capped `rotateX/Y` on the same signal for tilt.
- **Two craft rules:** (1) the clamp is not optional — unclamped, the effect inverts and detaches at screen edges; (2) use **two separately-tuned spring configs** — one stiff one for the element's initial settle-into-place, a looser one for the ongoing follow. One config for both always makes one of the two feel wrong.
- **When NOT:** touch-primary surfaces (there is no pointer — either drop it or substitute a slow time-based drift); anything with more than ~8 tracked elements (a compositor layer each); any surface the user operates rather than looks at.

#### `dragInertia` — drag with momentum and edges
- **When:** a pannable/spinnable surface the user is meant to *throw* — a gallery, a canvas, a circular carousel.
- **Choreography:** accumulate pointer delta into position while dragging; on release, carry the velocity of the finger's last ~100 ms of pointer events (not the last frame's delta, which is 0 on the release frame) and decay it (~0.92/frame) until it falls below a threshold; near bounds apply **nonlinear** resistance (displacement past the edge scales down sharply) and spring back on release.
- **When NOT:** anything with a small fixed item count where plain buttons are clearer and reachable; **always** keep a non-drag path (buttons/keyboard) — drag-only is an accessibility dead end.


#### `momentumSnap` — a released drag lands where the throw was going
*Inspired by Emil Kowalski's apple-design skill and Apple's WWDC 2018 talk "Designing Fluid Interfaces"; measured in `assets/fluid-gesture-lab/`.*
- **When:** a drag or flick ends over discrete resting points: a card carousel, a pager, a photo strip, sheet detents. Not a free canvas (that is `dragInertia`, no snap).
- **Choreography:** while dragging, the content binds 1:1 to the finger (rubber band past the ends). On release: finger velocity over the last 100 ms of pointer events, zeroed if the finger rested > 60 ms before lifting; **project** where it would come to rest, `projected = pos + v·rate/(1−rate)` with `rate` ≈ .993 per ms (τ ≈ 140 ms); snap to the item nearest the **projection**, clamped to the ends; **spring** there with the spring's velocity set to the finger's. Use a critically damped spring with response = π·τ: it then coasts the way the projection assumed, so the only extra force at release is the rounding to the item.
- **The wrong version:** snap to the item nearest the finger with a fixed-duration ease. Measured against the recipe (item pitch 240 px):
  - **80 px flick in 60 ms (1.29 px/ms):** the naive snap went **back** to the start item and reversed for 3 frames; the first frame after release ran at −0.67 px/ms. The recipe advanced one item at ×0.91 of the finger's speed.
  - **160 px flick in 80 ms (1.93 px/ms):** naive landed one item on, its first frame at ×0.35 of the finger's speed (a visible stall). The recipe landed two items on at ×1.04, worst frame-to-frame speed drop 9%, 0 overshoot, settled in 575 ms.
  - **Slow drags stay on the near item;** stop-then-lift gets no ghost flick; a forward drag flicked back cancels.
- **Start the spring's clock at the release, not at the last frame.** Integrating the whole frame that contained the release moved the content 2.3× the finger's speed on that one frame.
- **Catch:** a touch during the spring stops it under the finger (drift 0 px while held, caught at 22 px/frame), and the next release projects again. Buttons and arrow keys retarget the same spring and keep its velocity.
- **Reduced motion:** the same projection decides the item, and the content jumps there (0 in-flight frames). The position indicator still moves.
- **RTL:** a rightward flick advances; mirror the finger delta, not the projection.
- **When NOT:** a list the user scrolls to read (native scroll and snap), or a pager whose items must be read one at a time in order, where skipping two items on a flick is wrong (cap the jump at ±1).

#### `depthOverlay` — the page recedes behind a sheet or dialog
*Same inspiration and lab as `momentumSnap`.*
- **Choreography:** one spring value `p` (0 closed … 1 open) drives everything as a pure function: page `translateY(12p) scale(1 − .06p)` from its top centre, its clip corner radius growing with `p`, scrim opacity `.38p`, sheet `translateY((1 − p)·(h + 40))`, a static shadow on the sheet. A dark backdrop behind the page shows as a rim when it shrinks. Critically damped: open response .45 s, close .32 s (exit faster); the page must not bounce past .94.
- **Interrupt:** closing mid-open retargets the same spring and keeps its position and velocity. Measured closing at p = .49: the sheet's step at the reversal was 28.1 px against 29.0 px on the frames before (no jump), the page scale step .0049 against .0051, fully closed 385 ms later. The plain-fade version with fresh keyframes jumped .43 opacity in one frame (normal step .09).
- **Reduced motion:** no travel and no recede; `p` drives only the scrim and the sheet's opacity, on a short spring (fade 227 ms).
- **When NOT:** small menus and popovers (they `pop` from their trigger); several stacked sheets (recede the page once, not per level); a desktop side drawer that leaves most of the page usable.

#### `liveSurface` — a persistent surface that reshapes between usable states
Measured, not guessed: a lab prototype ran 9 engine × content-timing combinations and 6 drag/release
rules through 15 scripted scenarios (tap, slow drag, flick, overdrag, flick-back-to-cancel, interrupt
mid-morph, 6× CPU throttle, reduced motion, RTL + long Arabic), logging every frame. The winners:
- **When:** something ongoing the user checks and controls without leaving the screen: an active order
  or delivery, a timer, an upload, a call, playback. Not for one-off feedback (`originExpand`) or
  for content that belongs on its own page.
- **Shape = one spring per dimension (w, h, radius), retargeted, never restarted.** Grow on
  response .35 s / damping .72 (≈4% overshoot, settles ≈380 ms — a reference reel measured 3–9% and
  ≈450 ms). **Shrink critically damped:** an undershoot dips the box under its content (clipped frames
  10 → 1). A fixed-duration ease restarts from zero speed on every interruption: its worst frame-to-frame
  velocity jump was 10–23 px (46 at 6× CPU throttle) vs ≈5 for the spring.
- **Content: an element present in both states FLIES; only state-specific content fades.** Shared
  elements (title, the key number, icon, list rows) FLIP their rect on the shape's own spring, text
  resized by uniform `scale` only (render at the destination size, start at old/new), retargeted with
  position and velocity. Fading everything lost the card, title or number on 38–51 frames per
  sequence and they jumped 83–111 px when they reappeared `assets/time-until-lab/`. State-specific content: outgoing
  fades 110 ms at once; incoming fades + rises 6 px over 260 ms once its spot is inside the shape and
  clear of anything still flying (≈55% of travel when content shares the box; ≈90% when it needs
  the full box — before that it showed in a too-small box for 27–35 frames). Keep elements in the
  same order in every size (crossing paths overlapped 8–16 frames); a supporting element whose path
  would cross another fades instead of flying; identity elements always fly.
- **State-specific content has a fixed width** (that state's width) and its titles stay on one line with
  an ellipsis: on collapse it is clipped by the shrinking box instead of reflowing into a squeezed
  two-line mess. Resizing the box is fine; a clip-path/transform engine measured no better, even
  throttled.
- **Drag drives the shape** through a damped follower (≈.35 catch-up per frame, 4–6 px behind the
  finger): binding it 1:1 passes hand jitter straight through (jump 12–15 vs 4–5). Past the last state,
  rubber-band: `max + ex·40/(40+ex)`.
- **Release decides by projection with the FINGER's velocity** — `(y_last − y_first)/(t_last − t_first)`
  over the last 100 ms of pointer events, zeroed if the finger rested > 60 ms before lifting — and the
  spring starts with that velocity. Projected end = `h + v·0.18 s`; open if it passes the midpoint.
  Measured: "past halfway" alone ignores a flick and *opens on a flick back up to cancel*; the last
  frame's delta is 0 on the release frame, so a tiny flick snaps back. Only finger velocity got all
  four cases right (tiny flick opens · flick back cancels · stop past half opens · short slow drag
  closes).
- **Inside a state:** a carousel uses native scroll-snap with scale/opacity falling off by distance
  from the centre (gaussian); tapping a side item centres it, tapping the centre item moves the surface
  to its next state. A media/artwork state glows with the artwork's dominant colour as a blurred radial
  wash, faded with the state.
- **Reduced motion:** dims jump, persistent elements snap, outgoing content vanishes, incoming fades in 150 ms (a whole-content crossfade doubled content on 61–97 frames); every gesture still lands in the right state.
  Every gesture has a tap path. RTL: counts via i18n with the number isolated (raw "7 songs" renders
  "songs 7"); media transport controls are not mirrored.
- **When NOT:** more than one at a time on a screen; anything whose content needs scrolling text.
- **Reference + harness:** `assets/live-surface-lab/` — `index.html` (defaults = these winners, every variant a query param) and `run.mjs` (the scenarios and per-frame scoring). Rerun it when tuning a new surface.

#### Micro-interactions from a reference — hold-to-delete, upload progress, value bubble

> **When the user hands you a reference for an interaction, its look and its timing are the spec. Measurements fix
> its flaws; they never replace its moves.** Judging by eye failed three rounds ("not the same", "better but still not
> the same"). The method that converged:
> 1. **Spec from the reference's frames.** Pick 6–10 key moments; normalise every frame to the reference's visible
>    screen; measure each element's size and position as fractions of that screen (button, label cap height, bar
>    thickness, disc, box and its border, digits, blob, dot, ✓ size and stroke, the comet's length and taper) and its
>    time from the trigger. Write it to a `spec-<name>.json`.
> 2. **Read the speed labels.** Demo reels re-time their footage (this one printed 0.22×, 0.30×, 0.40×, 3.0× on screen).
>    Real time = footage time × the label. Timed raw, the hold's Undo would arrive at 1.8 s instead of ≈ 1.0 s, the
>    upload's ending would take 2.9 s instead of ≈ 0.85 s, and the slider's drag would be 4.5× too slow.
> 3. **Render ours at the reference's aspect and on-screen scale**, snapshot the same moments (real-time offsets from
>    the same trigger), measure with the same code, and iterate until every size, position and time is within ~10%.
>    Keep an overlay per moment (reference | ours | 50% blend) and a synced overlay video, where ours is
>    time-remapped through the same speed labels.
> 4. Only then fix what a test fails (wrong value on screen, accidental trigger, unreachable Undo, missing keyboard
>    or reduced-motion path), invisibly in the reference's own scenario.
> A zoomed or panning camera in the reference is not the UI: compare sizes and relative positions, not where the
> camera put the element; correct a speed-derived length (the comet) by the camera's zoom.

Measured in `assets/micro-interaction-lab/` (`snap.mjs` snapshots moments, `rec.mjs` records with marks; index.html
defaults are the winners). Numbers are fractions of the reference's screen (W, H) and REAL milliseconds.

**`holdToDelete`** — one prominent button *(recipe in `web.md`)*
- **Spec:** button .59W × .25H at x .21W (left edge fixed; the far edge moves), label cap height .067H, icon .096H, lid
  open −50° and lifted. Fill sweeps in **830 ms** (1×); the label turns red where the fill has passed; the lid lifts at
  80%. On completion the letters **fly into the bin** in reading order — each hops .1H and dives, shrinking to .3, in
  160 ms, launched 120…650 ms; the far edge follows them in 583…870 ms; the lid closes at 900; "Undo" fades in from a
  3 px blur 960…1080 ms and the pill keeps a tint. Measured against the reference: button size/position within 1–7%
  at all 8 moments, icon and label width within 10% (lid-open frame: icon +30% because the open lid is counted),
  Undo readable at 1016 ms (reference ≈ 1.1 s).
- **Fixes (invisible in the reference's scenario):** one clock (the old CSS + timer recipe showed a full bar for 2 s
  under reduced motion); release drains from the current fill 240 ms; cancel on scroll start, leave, > 10 px drift;
  Space/Enter hold, Ctrl/Cmd+Z; Undo live from the delete frame, 6 s, paused on hover/focus; the lift's `click` is
  swallowed (or the button undoes its own delete). Arabic flies per word, never per letter.

**`uploadProgress`** — the drop zone, then a bare stage *(recipe in `web.md`)*
- **Spec:** dot grid on drag-over only; on drop, no card: a % with digits .214H tall at .25H, an outlined track .11H
  thick at .92H, the dark bar .13H at 100%. **Reel-faithful: the % is the readout; the bar fills from ~83%** — the track
  stays an empty outline while the % climbs (71% over an empty track), then the bar races in (~150 ms) and follows. Bytes done → the % blurs out (≈ 480 ms) and the thick bar waits (with a
  small "Processing…" line — the reference shows nothing). Done → the bar's end swells to .28H (216 ms), a
  .154H × .24H oval detaches at 315 ms, rises and shrinks to a dot at (bar end − .057W, .24H) by 567 ms, the dot
  stretches into the ✓ (.13W × .19H, stroke .024H, "/" first) 647…797 ms, hold 50, fade 120 — ≈ 0.85 s in all.
  Measured: blob, dot and ✓ within 1–11% at every moment; the bar's peak swell 15–22% thinner at two moments.
- **Fixes:** one displayed value drives bar and number (0 frames apart); never backwards; retry resets in one frame;
  the drop zone counts enter/leave.

**`valueBubble`** — slider with a rolling readout *(recipe in `web.md`)*
- **Spec:** disc .235H, filled bar ≈ .06H inside an outlined track of the same height, a white rim where the disc meets
  the bar; value box .265W × .39H, border .009H, .16H above the disc, digits ≈ .13H; the track fades in (130 ms),
  then a grey disc appears and darkens. The **comet** is the fill's thick end trailing the thumb through a damped
  follower (τ 160 ms, from how it decays after the drag stops), a linear wedge from the bar's thickness to the disc's,
  drawn as ONE black drop with the disc (no rim); it starts .6R past the disc's edge, so a decaying comet leaves the
  reference's short point at rest, tapering to a point over the empty track.
  Digits roll full height in 60 ms real (the footage plays at 0.22×). Measured: disc, box, gap and border within 0–7%;
  comet −20…−31% at its longest moments and the box/disc x positions differ because the reference's camera pans.
- **Fixes:** thumb and value 1:1; the roll starts 22% in and snaps when a column changes again mid-roll — 0 readable
  wrong digits in every scenario, RTL and 6× throttle (starting at 0% left 4–8 stale frames per drag).

---

## Step E — Worked examples (the reasoning, end to end)

**1. "Animate the splash → home transition."**
Facts: change=page · relationship=**reveal-beneath** · origin=none (full-screen) · tone=neutral · frequency=**once-per-launch** · initiator=system (data loaded) · reading=no.
→ Map gives **`revealBeneath`**. Frequency budget allows the expressive 450ms. Rationale to the user: *"Push-up, not fade — object permanence makes home feel like it was there all along. Costs 450ms, but you only see it once per launch so it earns it. I'll make the home fade finish before the slide stops so it doesn't arrive blurry."* One knob to offer: how much the base scales up (0.95 is noticeable; 0.98 is subtle).

**2. "Animate the add-to-cart success toast."**
Facts: change=feedback · relationship=transient-with-origin (the cart button) · origin=**yes** · tone=**success** · frequency=occasional · initiator=user.
→ Map gives **`originExpand`**, and tone=success **unlocks** the overshoot settle. Budget (occasional) caps it ≤350ms. Rationale: *"Morph from the cart button so the eye stays on where you tapped; slight jelly settle because it's a positive event. Width stays monotonic to avoid text jitter."* **Counter-example to show the judgment:** if this were an **error** toast, same choreography but the settle switches to critical-damped + a 2px shake — *never* the bounce. That swap is the whole point of the map.

**3. "Add that scroll-stacking card effect to the orders dashboard."** *(the continuous class, correctly refused)*
Facts: change=**continuous/scrubbed** · initiator=continuous driver (scroll) · frequency=**high-repeat** (an ops user lives here) · reading=**yes** (it's a data surface).
→ Step B2's continuous gate fails on two counts before Step C is ever consulted: the surface is **operational, not presentational**, and the user **reads while it moves**. Answer: *"No — `scrollScrub` is landing-page vocabulary, and on a board someone works in eight hours a day the stacking would fight every scan for a row. The one thing I'd consider instead is a plain `list-stagger` on first load, which costs nothing after the first paint."* **This refusal is the point of the class existing** — adding a continuous axis to this skill without its gate would turn `/animate` into a hero-effect dispenser. Contrast: the same request on a *marketing* page or a report cover passes the gate and routes to `scrollScrub` with damping as the offered knob.

---

## How the executor uses this (wire into the workflow)

Between SKILL **step 3 (restraint gate)** and **step 4 (propose 2–4)**:

1. **Name the state change** in one sentence. If you can't — because nothing goes from A to B, there's just a value being tracked — the class is **continuous/scrubbed**; go straight to Step B2's gate before anything else.
2. **Collect the 7 facts** — infer from code, ask only the unknowns (usually just tone + frequency).
3. **Look up the ranked pattern(s)** in Step C; apply the duration budget and tone rule (or, for continuous, laws 9–12).
4. **Propose with rationale.** Every proposed idea must cite the facts that drove it — *"because this is high-frequency I'm keeping it ≤200ms and dropping the overshoot"* — so the user is choosing between *reasoned* options, not vibes. Still present 2–4 (an expressive one and a calm one) and let them feel both.
