# House motion system — the default for every built surface

Measured, not invented: four reference sites the user picked as "the design I like" (list and
evidence in `reference-sites.local.md`, gitignored) turned out to share one motion system — same
eases, same durations, same three-level cascade. These values are the default for any app with no
motion system of its own; an app that already has a consistent one keeps it.

A surface without this is **unfinished**, the same way a surface without spacing is. The user's
words: "if animation is missing then it is dull".

## The rule — meaningful units in a coordinated sequence

1. **Regions with explicit beats:** shell and first content begin together; later supporting regions may start 100–150 ms apart. Write these offsets down rather than letting independent observers accidentally start every region at zero.
2. **Siblings staggered:** `stagger = clamp(35, 500 / n, 80)` ms — so 3 stats get 80 ms and 20
   cards get 35 ms, and no cascade runs past ~700 ms. Optional title characters 22 ms (line/word reveals are also valid); table/list rows
   30–40 ms (cap ~24 rows, the rest arrive together). **Grids stagger by row** — cards in one row
   start together, rows 80 ms apart; never by column (it inverted the reading order 3 times) and not
   by flat index (the last visible card was ready 218 ms later) (measured in the shop motion lab, `assets/shop-motion-lab/`).
3. **Inside complex cards, when useful:** the surface arrives first, selected contents ≤80 ms later (image at +80 scaling .92→1, text at +130; at 135–150 ms a card sat empty for 100 ms) — media, then
   the text block, then data marks (each bar, row, meter, number staggered on its own beat).

**Chrome never gates content.** The shell (sidebar/nav items, top bar) and the page regions start
together, at ≤150 ms after mount — the title and first cards must not wait for the nav cascade to
finish. Chrome that was already on screen (Inertia/SPA navigation) doesn't re-enter at all.
**Exception — a branded first-load header** (a home screen whose header carries the title, search
and chips, as in a shopping app): the header settles first and the content grid starts at **+320 ms**.
The user compared it by eye against the faster +120 ms grid and chose this: it reads as deliberate.
The cost is ~200 ms to the first card; the row stagger and "contents ≤80 ms behind the card" still
apply, so no card is ever empty. Admin shells, dashboards and repeat navigation keep the rule above.
**No empty-box phase:** a card surface may be visible without its contents for ≤150 ms — start
contents ≤140 ms after the card, and let the surface's opacity reach 1 in ~250 ms (the long ease
is on its travel/scale, not its opacity). Both mistakes were made by agents in the first two
trials and read as a slow loader, not as choreography.

**Detail screens and lists whose data arrives after mount** (an admin record detail, a search
list). Measured on a real Flutter web build with a per-frame probe on every entrance, 250 ms mock
latency, two runs each, against a "16 px rise, 500 ms ease-out-expo, opacity on the same curve,
55 ms stagger, delays counted from each widget's mount" baseline that users reported as invisible:
- **Opacity leads, travel trails.** Fade 180 ms ease-out; cards rise 28 px over 450 ms
  ease-out-cubic from scale .98; text blocks 12 px over 380 ms. With opacity on the travel's expo
  curve, an element was already 50 % visible with only 6.8 px of its 16 px left to travel, so it read
  as a plain fade. The split fade left 10–14 px of travel visible on phone cards and 10–12 px on list
  rows. A 40 px rise also reached ~10 px but settled 400 ms later.
- **Beats count from the screen opening, not from mount, and a late response shifts the rest of
  the sequence instead of collapsing onto it.** Mount-relative delays dropped four regions (figures,
  people, timeline, issues) onto the ~100 ms after the response arrived. Rows likewise start at
  arrival, 40 ms apart, as one unit per row (nesting row contents measured no better on a list).
- **Draw-ins start once their card is readable** (stepper fill +110 ms, route +150 ms after the
  card; on rows +120/+140): stepper 140 + 200 ms per step ease-in-out with each dot swelling 1.25 as
  the fill reaches it; route line 600 ms (450 ms compact) with the vehicle riding the line's tip,
  mirrored in RTL; the cash tile scales from .96 and its figure never counts. Started at mount, 69 %
  of the draw had played before the card reached 90 % opacity; with the delay it was 1–3 %.
- **A row of key-figure cards staggers, and each card's own visual draws after its card** (start
  values, not yet measured: cards 60–80 ms apart, the visual 120 ms after its card): a sparkline
  strokes along its path, progress and threshold bars fill from the inline start, a segmented bar
  grows segment by segment, waterfall bars rise in order and the net bar last, and the delta chip
  fades in after the visual. When a filter or period changes, only the visuals redraw; the card
  shells stay put. Reduced motion: final state at once.
- **A header that is on screen in both views does not re-enter on drill-in.** Fading it from 0 left
  one blank frame on every open.
- **Admin screens start content at +0, not +320.** The branded-header +320 exception cost
  330–360 ms to first content on a detail (530–556 ms vs 150–200 ms) and made the order and
  visibility no better.
- Result: on desktop, everything was readable by 695–720 ms (baseline 896–944 ms) and settled by
  780–821 ms (baseline ~1000 ms); ≤ 700 ms with zero latency (693/706 ms). First content came at
  147–157 ms (baseline ~195 ms). Cost: the list was readable about 250 ms later (930–1077 ms vs 727–786 ms),
  because the row steppers and routes now draw where they can be seen. A soft spring
  (`cubic-bezier(.22,1.2,.36,1)`) on the cards measured within noise of the ease, so that choice is
  taste. Reduced motion: an opacity-only fade, and draw-ins snap to their final value.

Whole page settled by ~2 s; first content readable by ~0.6 s. **Never fade or rise a page, view,
or grid container as one block** — the only whole-block motion is the fast *exit* of an old view.
What keeps this calm is small travel and long decelerating eases, not stillness.

## Tokens

| Token | Web (CSS / WAAPI / GSAP) | Flutter | Use |
| --- | --- | --- | --- |
| `enter-surface` | 800–900 ms, `cubic-bezier(.16,1,.3,1)` (expo.out); from `y 22–30, scale .97–.985, opacity 0`; optional `clip-path: inset(…) round r` unmask | 850 ms `Curves.easeOutExpo` | cards, tiles, panels |
| `enter-content` | 550 ms, `cubic-bezier(.22,.61,.36,1)` (power3.out); from `y 8–14, opacity 0` | 550 ms `Curves.easeOutCubic` | text blocks, rows, toolbar items, nav items |
| `enter-title` | 850 ms, `cubic-bezier(.165,.84,.44,1)` (power4.out); each char from `yPercent 115, rotate 6°` inside an overflow clip, 22 ms apart | 850 ms `Curves.easeOutQuart` | page title only (one per page) |
| `pop` | 320–500 ms, back-out overshoot 1.5–2.2; from `scale .86–.94` at the trigger's origin | `Curves.easeOutBack` | popovers, menus, modals, toasts, icon press |
| `exit` | 150–220 ms, `cubic-bezier(.55,.085,.68,.53)` (power2.in); all together, **no stagger** | `Curves.easeInQuad` | an old view being replaced; 2–3× faster than its entrance. An element going back the way it came (a sheet closing, a menu folding) reverses its entrance at ≈0.75× instead: decision-map law 3 |
| `move` (FLIP) | 550 ms, `cubic-bezier(.645,.045,.355,1)` (power3.inOut) | `Curves.easeInOutCubic` | re-layout after filter/sort/reorder |

**Data** (starts 150–500 ms after its card):
- numbers count up 1.2–1.4 s `enter-content` ease, tabular numerals, width locked so layout doesn't jump. **Money never counts up**: balances, cash, revenue and totals owed appear at their final value (a value the user is TYPING is neither — it enters glyph by glyph, see "Inputs reflect back" below; a count-up there showed 42–97 frames of values never typed) (a fade or rise is fine). Measured: two blind personas on a finance dashboard both read a counting cash figure as the balance changing by itself. Counts of things (orders, tasks) may count up;
- lines and sparklines draw their stroke 1.0–1.2 s ease-in-out;
- bars, columns and meters scale from their baseline 0.7–1.0 s `enter-surface` ease, 35–40 ms apart
  (from the start edge — mirrored in RTL);
- a data *change* tweens the existing marks to new values (0.75–0.9 s) — never remount the chart.
- **A live number tied to the clock** (countdown, "42 min", "Late by 6") **never tweens and never
  counts** — not on change, not on entrance (enter at its final value with a 260 ms fade + rise).
  Only the digits that changed roll, 200 ms `cubic-bezier(.2,.8,.2,1)` in a per-digit
  `overflow:hidden` slot — new digit from above when counting down, from below when counting up; the
  slot width tweens with it when the digit count changes. Measured in `assets/time-until-lab/`: a tween showed 4
  values that were never true when returning from background, a crossfade superimposed digits for
  6 frames, rolling the whole number moved digits that didn't change.
- **A tick meter** (a bar of discrete ticks up to "now") reveals with a clip-path that ends AT the
  current value, and its marker rides the same easing; scaleX squashed the ticks, and a marker placed
  early disagreed with the fill for 17–36 frames. Live, a tick lights at once when its span passes
  with a scaleY pulse 1.45→1 (320 ms) — fading the new tick in made the fill lag the marker.

**Interaction:**
- hover: lift `y −4` over 450 ms (`enter-content` ease), on `(hover: hover) and (pointer: fine)`
  only, enabled after the intro finishes; colour changes are instant; no image zoom on cards;
- press: `scale .92–.97` ~180 ms, or `filter: brightness(.94)` on touch;
- primary button may be magnetic (follows 0.2–0.3 × cursor offset, 500 ms) — fine pointer only;
- the selected tab / nav / segment pill **travels** to the new item (360 ms leading edge,
  550 ms trailing) — it never just re-renders in place.
- a drag or flick released over discrete items (carousel, pager, detents) lands on the item nearest the
  **projected** resting point and springs there seeded with the finger's velocity (`momentumSnap`).
  Snapping to the item nearest the finger sent a short flick back, and a fixed ease stalled to ×0.35
  of the finger's speed at release (`assets/fluid-gesture-lab/`).

**Navigation:** an element present in both views (a search field, a product image) **travels** instead —
exit-and-replay made the search field vanish for 10 frames and reappear 99.5 px away. Otherwise the
old view exits (`exit`, fade + `y −6…−10`), new view replays the full cascade with
travel reduced to ~18 px, starting ≤250 ms after the click. Filtering in place = leaving items
`exit` together → survivors `move` → newcomers `enter-surface` at 40 ms stagger.

**Inputs reflect back** — what the user enters shows up in the UI immediately, in place, with
motion that never shows a state that isn't true. Measured in `assets/form-reaction-lab/` (any amount input, any
picker result, any content-derived icon), always on, not a per-screen choice:
- **Typed amount/number:** key each glyph by position; a new digit enters scale .6→1, blur 6→0,
  rise .16em, 240 ms ease-out; surviving glyphs slide to re-centre 270 ms `cubic-bezier(.22,.61,.36,1)`,
  and new glyphs start from their left neighbour's offset (else the new digit lands on the sliding
  one, up to 79 px overlap). Key a separator to the digit before it; a new one grows its width
  0→1 with the gap, a moving one vanishes at once (else "$9,9,999" for ~80 ms). Auto-shrink to fit,
  keeping room for one more digit — never wrap, never clip. The number stays LTR inside RTL
  (Arabic-Indic digits fine). Resting "0" needs no entrance. Optional sparkle (8 dots + ring
  ≈520 ms) on added digits only, never under reduced motion. Test: no frame ever shows a value
  the user didn't type. Instant re-render jumped 34 px per key; fade-through blanked the amount.
- **Picker result → its form row:** show the selection 150 ms (check pops 220 ms), dismiss the
  sheet (255 ms ease-in), and start the row change **120 ms into the dismissal** — not on tap
  (it plays under the scrim, unseen) and not after (730 ms to settle). Old and new content stacked
  in one grid cell: old out 120 ms ease-in; new from +90 ms — icon/avatar scale .6→1 with overshoot
  260 ms, line 1 fade + rise 3 px 200 ms, line 2 +50 ms. The placeholder row reserves the filled
  height. Out-in left the row blank ~130 ms and jumped 9 px; an avatar flight added nothing.
- **Icon derived from content (note → 🍕):** classify only after a **300 ms typing pause**, whole
  words only (prefix matching put 🏠 on "Rental"; per-keystroke gave ✏️🍕✏️🎁 while typing); 200 ms
  still flickered for a slow typist. Swap as a pop: old scale→.3 + fade 110 ms ease-in, new 50 ms
  later scale .4→1.15→1 with rotate −14°→+4°→0 over 300 ms — never out-in (an empty slot for 9–14
  frames). Clearing the field returns the default icon at once. The keyword map is app logic;
  include the app's languages (Arabic: عشاء → 🍕).

**Collection view changes** — same records, different arrangement:
- **Density toggle (compact ↔ comfortable):** row padding/height tweens ~300 ms
  `cubic-bezier(.645,.045,.355,1)`; content never fades or remounts. Keep the row under the pointer
  (or the first visible row) anchored: measure its `top` before, correct `scrollTop` after. Flutter:
  `AnimatedPadding`/`AnimatedContainer` on the row, `Curves.easeInOutCubic`.
- **Table ↔ Cards:** `move` (FLIP) — each row's identity block (avatar + name) travels to its spot in
  its card while the row's other cells `exit` and the card body `enter-content` at 30 ms stagger;
  cards past the first screenful just fade in. Web: give the row's and the card's identity block the
  same `data-flip-id`, then `Flip.getState('[data-flip-id]')` → swap view →
  `Flip.from(state, { duration: .55, ease: 'power3.inOut', absolute: true })`. Flutter has no
  cross-layout FLIP: old view `exit`s together, then cards `enter-surface` at 40 ms stagger. The
  segmented switch's pill travels like any other.

**Theme, look and language changes** — the page stays, only its paint changes:
- **Light/dark toggle, look/theme picker, accent change (user-triggered): circular reveal from the
  control.** Web, measured from a reference site:
  ```js
  function switchTheme(apply, trigger) {          // apply() flips data-theme / Vuetify theme
    if (!document.startViewTransition || reducedMotion()) return apply()
    const r = trigger?.getBoundingClientRect()
    const x = r ? r.left + r.width / 2 : innerWidth - 40
    const y = r ? r.top + r.height / 2 : 40
    const end = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y))
    document.startViewTransition(apply).ready.then(() => {
      document.documentElement.animate(
        { clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${end}px at ${x}px ${y}px)`] },
        { duration: 450, easing: 'cubic-bezier(.65,0,.35,1)', pseudoElement: '::view-transition-new(root)' })
    }).catch(() => {})
  }
  ```
  plus CSS `::view-transition-old(root), ::view-transition-new(root) { animation: none; mix-blend-mode: normal }`
  so only the circle moves. The origin is the control the user touched (a picker swatch, the moon
  icon); with no trigger, the top-end corner (mirrored in RTL). No View Transitions support or
  reduced motion → apply instantly. Focus stays where it was.
- **Flutter:** no View Transitions — wrap the app in a `RepaintBoundary`, capture the old frame
  (`toImage`), switch the theme, overlay the old image and animate a `ClipPath` that *removes* a
  growing circle from it (origin = the tapped widget's centre, radius to the farthest corner,
  450 ms, `Cubic(.65, 0, .35, 1)`), then drop the overlay. One controller, disposed; skip under
  `MediaQuery.disableAnimations`. No package needed. Measured: an uncapped `toImage` taken as the
  animation starts caused one 23–28 ms frame. So capture the old frame *before* switching, at a
  capped `pixelRatio`, and start the clip animation on the next frame once the image is ready;
  no frame then goes over budget.
- **SPA routers (web):** when the language switch is a client navigation, use the router's own
  view-transition option: Inertia `router.visit(url, { viewTransition: true })`. For a router
  without one, wrap it: `document.startViewTransition(() => new Promise(r => router.visit(url, { onFinish: r })))`.
- **Language / direction switch (en ↔ ar):** not a circle — the layout mirrors, so a sweep reads as
  breakage. Plain View Transition crossfade (default root fade, ≤250 ms) on web; on Flutter a
  200 ms fade between the two frames. The page then does NOT replay its entrance.
- **System-driven change** (OS switches dark mode while the app is open, theme restored on load):
  no animation — apply before first paint (no flash of the default look).

**Overlays:** drawer slides from its edge (450–600 ms, expo.out or slight back-out), its sections
cascade 40–50 ms apart after 80–120 ms; modal and menu `pop` from the button that opened them;
close is `exit`. A sheet or dialog also **pushes the page back** (`depthOverlay`): page scale .94 + rounded
clip + scrim .38, with all of it driven by one critically damped spring so a close mid-open reverses with no jump. Toast in `pop` (back-out 1.8), out 250–300 ms, auto-dismiss ~3 s — **except a toast that carries
an action (Undo)**: no overshoot after a destructive act, 6 s, paused while hovered or focused, announced via
`role="status"`; a 3 s Undo toast was gone before a 4.5 s reach (`assets/micro-interaction-lab/`).

**Micro-interactions** (measured frame by frame against a reference reel in `assets/micro-interaction-lab/`;
real time = the reel's footage × its on-screen speed label; details in the decision map):
- **Hold-to-delete:** one button; 830 ms linear fill sweep on one per-frame clock, the label turns red where the fill
  has passed, the lid lifts at 80%; on completion the letters fly into the bin in reading order (160 ms each,
  launched 120–650 ms; Arabic per word), the far edge follows them in (583–870 ms), Undo fades in from a blur at
  960–1080 ms in place (live from the delete frame, 6 s, paused on hover/focus, swallow the lift's `click`).
- **Upload:** a bare stage after the drop: a huge % (.214H digits) over an outlined track; one displayed value drives
  bar and %; bytes done → the % blurs out and the thick bar waits ("Processing…", small); done → the bar's end
  swells, a tall oval detaches (315 ms), shrinks to a dot (567 ms) that stretches into the ✓ (647–797 ms), fade.
- **Value bubble:** thumb and box 1:1; outlined box with digits that roll full height in 60 ms (starting 22% in,
  snapping when busy: 0 readable wrong digits); the fill's thick end trails the thumb as a comet (follower τ 160 ms).

**State-change feedback** (save, toggle, add, pay): the acted-on thing lands with an overshoot
(`pop`, 420–550 ms), whatever it hit squashes ~3.5 % for 80 ms, and the related summary number
bumps (`scale 1.06, y −4`) and flashes the accent for ~900 ms. Error: shake `x 0,−8,7,−5,3,0` in
420 ms.

## Hard constraints

- Animate `transform`, `opacity`, `clip-path` only; clear inline styles when done.
- Set from-states in JS at mount, never in CSS — if the script fails, content is still visible.
- **Reduced motion:** every duration goes through one helper that returns 0, plus a CSS kill-switch
  (`*{transition-duration:0s!important;animation-duration:0s!important}` under
  `prefers-reduced-motion: reduce`); count-ups, hover lift, magnetic, ambient drift are skipped.
  Flutter: `MediaQuery.disableAnimations`.
- Below the fold: the same presets on first viewport entry (IntersectionObserver /
  `ScrollTrigger.batch`), once. No parallax or scrub on working UI.
- Page is interactive from frame one. A short transparent stagger per element is allowed; never hold the whole view blank. Keyboard focus cancels entrance motion on the focused element and its animated ancestors.
- **Real `backdrop-filter` blur is expensive** — one reference with 22 blurred surfaces rendered at
  ~6 fps headless (16 ms/frame without). Real blur only on the top bar, tab bar and overlays;
  cards fake the glass with an alpha gradient + 1 px rim. Profile on a mid-range Android.
- **A cached, pre-blurred backdrop image is rendered at screen resolution.** A downscaled cache
  (1/8) magnifies its dither into a visible weave on a real phone. Painting the gradients live
  every frame cost about 17 ms of raster on a mid-range phone; the screen-resolution cached image
  cost about 0.5 ms.
- **Headless or desktop CPU-raster numbers are not evidence for phone performance.** A headless
  run showed 4x raster where the real phone showed +0.5 ms. Only profile-build numbers from a real
  mid-range phone decide.
- At most one ambient loop per view (background drift, live dot), and it stops under reduced motion.

## Implementation shape

- **Vue:** one shared entrance — a composable or directive mounted in the layout with role presets
  (`v-enter="'title' | 'card' | 'content' | 'row' | 'data'"`), driving **GSAP** timelines inside a
  `gsap.context()` reverted on unmount (required on web; install it if missing). Not per-page hand
  code. GSAP `Flip` for reorders, the nav pill and card → drawer.
- **Flutter:** one entrance widget with the same roles; per region one `AnimationController` with
  `Interval`s for the stagger (or keyed `TweenAnimationBuilder`s so a rebuild doesn't replay);
  `AnimatedPositioned` / implicit animations for FLIP. Dispose controllers.
- RTL: horizontal travel mirrors; meters grow from the start edge.

## Reference-led calibration

**A reference interaction the user asked for is a spec, not inspiration: its look is the spec, measurements fix its
flaws, they never replace its moves.** Reproduce every visible move, frame it like the reference, compare side by
side, then fix only what a test fails (wrong value on screen, accidental trigger, unreachable undo, missing keyboard
or reduced-motion path, a state the animation delays). Measured the hard way in `assets/micro-interaction-lab/`.

Use [sequence-and-personality.md](sequence-and-personality.md) when matching a reference’s entrance feel. It separates observed behavior, a proposed motion score, runtime checks and user preference. The optional native driver there implements directional roles and explicit region beats; it does not replace an app’s existing motion system.
