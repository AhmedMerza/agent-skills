# Vue 3 / Vuetify motion recipes

GSAP 3 + Flip is the required motion library on web (see SKILL.md, step 1). Recipes below written in WAAPI or CSS show the *technique* (keyframes, timing, choreography): port travel, staggers and sequences to `gsap.to/from` + `Flip` inside a reverted `gsap.context()`; keep CSS for hover/press, and WAAPI only for `::view-transition-*` pseudo-elements. Adapt selectors/refs to the real component. All examples assume `<script setup lang="ts">`.

> **Reach for Vuetify's built-in transitions first.** Before hand-rolling any `<Transition>` below, check whether a Vuetify component already does it: `v-expand-transition` (height reveals), `v-fade-transition`, `v-scroll-x/y-transition`, and the `transition` prop on `v-dialog`/`v-menu`/`v-snackbar`/`v-expansion-panel`/etc. They keep motion consistent with the app and handle reduced-motion for you. Hand-roll only when the built-in can't express the choreography (overshoot, real travel, a secondary reaction) — then the recipes here apply.
>
> **Reduced motion keeps the state legible.** The `@media (prefers-reduced-motion: reduce)` blocks below drop *transforms*, not *meaning*. Where motion is the only signal of a state change (success-morph, count-up, a toggle), make sure a non-motion cue survives — the color swap, the new value, an icon change — applied instantly. Never reduce a combo down to "nothing happened."

Check `package.json` for what's installed before reaching for a lib: if `@vueuse/core` is present its helpers are free to use; `motion` / `@vueuse/motion` / `@formkit/auto-animate` should be **proposed** as an install before use if absent. In Laravel apps, `animate.css` (if present) is typically legacy-Blade — don't reach for it in `.vue`.

## Shared tokens — create these FIRST

Iteration stays cheap only when curves/durations live in one place. Most recipes below are pure `<style scoped>`, so the **canonical source is a CSS custom-property file** (importable everywhere, no JS); the TS object mirrors it for WAAPI/JS-authored motion. Create both once, then every recipe references `var(--ease-*)` / `EASE.*` — never a pasted literal.

```css
/* motion.scss (in your styles dir) — import it once from your app entry,
   or just append this :root block to your existing global stylesheet. */
:root {
  --ease-out:       cubic-bezier(0.23, 1, 0.32, 1);     /* strong ease-out — enters, feedback */
  --ease-in-out:    cubic-bezier(0.77, 0, 0.175, 1);    /* on-screen movement */
  --ease-overshoot: cubic-bezier(0.34, 1.56, 0.64, 1);  /* settle past then back */
  --ease-drawer:    cubic-bezier(0.32, 0.72, 0, 1);     /* iOS-like */
  --dur-press: 120ms;  --dur-release: 180ms;  --dur-micro: 200ms;
  --dur-travel: 320ms; --dur-fly: 600ms;
}
```

```ts
// composables/useMotionTokens.ts — mirror, for JS/WAAPI-authored motion
export const EASE = {
  out:      'cubic-bezier(0.23, 1, 0.32, 1)',     // strong ease-out — enters, feedback
  inOut:    'cubic-bezier(0.77, 0, 0.175, 1)',    // on-screen movement
  overshoot:'cubic-bezier(0.34, 1.56, 0.64, 1)',  // settle past then back
  drawer:   'cubic-bezier(0.32, 0.72, 0, 1)',     // iOS-like
}
export const DUR = { press: 120, release: 180, micro: 200, travel: 320, fly: 600 }
```

```ts
// respect reduced motion everywhere
import { useMediaQuery } from '@vueuse/core'
const reduce = useMediaQuery('(prefers-reduced-motion: reduce)')
// when reduce.value === true: keep opacity, drop transforms / travel
```

> The recipes below reference these tokens (`var(--ease-overshoot)`, `EASE.inOut`, `DUR.fly`). If you must show a literal while prototyping, replace it with a token before you hand off — the iteration loop depends on every knob being in one file.

### RTL (this app is bilingual ar/en — get the direction right)

The rule: **vertical travel and scale are direction-agnostic — leave them alone.** Only **horizontal (X-axis) travel** flips. A drawer that slides in from the inline-start, a toast that enters from a side edge, a list row that slides in sideways — all reverse under RTL. Getting this wrong sends motion the *wrong way*, which reads as broken, not unstyled.

Two correct approaches; pick by where the motion is authored:

```css
/* CSS-authored travel: flip the sign under RTL. Use logical-aware selectors. */
.panel-enter-from { transform: translateX(-100%); }          /* LTR: from the left */
:dir(rtl) .panel-enter-from { transform: translateX(100%); } /* RTL: from the right */
/* or, cleaner, use a CSS var the component sets once: transform: translateX(calc(var(--rtl, 1) * -100%)); */
```

```ts
// JS/WAAPI-authored travel: derive the sign from real direction, then multiply every X.
const dir = getComputedStyle(el).direction          // 'rtl' | 'ltr', honors inherited dir
const sx  = dir === 'rtl' ? -1 : 1
el.animate([{ transform: 'translateX(0)' }, { transform: `translateX(${sx * 24}px)` }], { duration: 240 })
// In Vuetify components, prefer the composable: import { useRtl } from 'vuetify'; const { isRtl } = useRtl()
```

**Do NOT manually flip travel that's computed from `getBoundingClientRect()`** (e.g. `fly-to-target` below) — those rects are already in true screen coordinates, so `dx` points the right way in RTL automatically. Adding a sign flip there *breaks* it. The flip is only for *hardcoded* X offsets/percentages.

Spring options when you want true physics (optional installs):
- `motion` (Motion One / Framer vanilla): `import { animate, spring } from 'motion'`
- `@vueuse/motion`: `useSpring`, `v-motion` directive
- `@formkit/auto-animate`: drop-in FLIP for lists (`v-auto-animate`)

---

## press-release  *(zero-dep, CSS only)*

```vue
<template>
  <button class="spring-btn"><slot /></button>
</template>

<style scoped>
.spring-btn {
  transition: transform var(--dur-release) var(--ease-overshoot); /* release overshoot */
}
.spring-btn:hover { will-change: transform; }   /* promote only while interacting — see note */
.spring-btn:active {
  transform: scale(0.96);
  transition: transform var(--dur-press) var(--ease-out);    /* press: fast, no overshoot */
}
@media (prefers-reduced-motion: reduce) {
  .spring-btn, .spring-btn:active { transition: none; transform: none; }
}
</style>
```
Works on any pressable (cards, list rows). Keep scale 0.95–0.98.

> **`will-change` is not free — never leave it set statically on many elements.** A permanent `will-change: transform` forces a compositor layer per element; on a table or long list (a target this combo explicitly invites) that's a real memory tax. Promote on `:hover`/`:active` as above so the layer exists only mid-interaction, or omit it entirely for low-count, rarely-pressed buttons.

---

## fly-to-target  *(the add-to-cart combo — WAAPI, zero-dep)*

A clone of the source element travels an arc to the target, then the target reacts. **RTL-safe as written** — `dx`/`dy` come from real `getBoundingClientRect()`, so the path already points the right way; don't add a manual sign flip.

```ts
// composables/useFlyToTarget.ts
import { EASE, DUR } from './useMotionTokens'

export function flyToTarget(sourceEl: HTMLElement, targetEl: HTMLElement, opts: { reduce?: boolean } = {}) {
  const s = sourceEl.getBoundingClientRect()
  const t = targetEl.getBoundingClientRect()
  if (opts.reduce) { pop(targetEl); return Promise.resolve() }

  const clone = sourceEl.cloneNode(true) as HTMLElement
  // strip ids — a deep clone duplicates every id into the DOM (invalid; breaks getElementById / [for])
  clone.removeAttribute('id')
  clone.querySelectorAll('[id]').forEach(n => n.removeAttribute('id'))
  Object.assign(clone.style, {
    position: 'fixed', left: `${s.left}px`, top: `${s.top}px`,
    width: `${s.width}px`, height: `${s.height}px`, margin: '0',
    pointerEvents: 'none', zIndex: '9999', borderRadius: getComputedStyle(sourceEl).borderRadius,
  })
  document.body.appendChild(clone)

  const dx = (t.left + t.width / 2) - (s.left + s.width / 2)
  const dy = (t.top + t.height / 2) - (s.top + s.height / 2)

  // Baked quadratic arc: control point at (target x, start y + 0.18·dy) swings it up the target's
  // side; computed from rects, so RTL needs no mirroring. Ends AT the icon's size, fully opaque.
  // Measured: the old 3-keyframe inOut moved 93 px/frame (strobes) and landed as a 40% ghost;
  // this moves ≤48 px/frame and lands on the icon (error 0.2 px).
  const end = t.width / s.width, frames = []
  for (let i = 0; i <= 24; i++) {
    const p = i / 24, cx = dx, cy = 0.18 * dy
    const x = 2 * (1 - p) * p * cx + p * p * dx, y = 2 * (1 - p) * p * cy + p * p * dy
    const sc = p < 0.14 ? 1 + 0.15 * (p / 0.14) : 1.15 + (end - 1.15) * ((p - 0.14) / 0.86) // pop out, then shrink
    frames.push({ transform: `translate(${x}px, ${y}px) scale(${sc})`, offset: p })
  }
  const anim = clone.animate(frames, { duration: 680, easing: 'cubic-bezier(.45,0,.2,1)', fill: 'forwards' })
  return anim.finished.then(() => { clone.remove(); pop(targetEl) })
}

// secondary reaction: badge / target punches
function pop(el: HTMLElement) {
  el.animate(
    [{ transform: 'scale(1)' }, { transform: 'scale(1.35)' }, { transform: 'scale(1)' }],
    { duration: DUR.travel, easing: EASE.overshoot },
  )
}
```
```ts
// usage in a component
const cartIcon = ref<HTMLElement>()
const productImg = ref<HTMLElement>() // fly the PRODUCT IMAGE (~72 px, born at the button), never the button:
function onAdd(e: MouseEvent) {        // a 358 px button clone lands 2.2× the icon and leaves the screen for 19 frames
  flyToTarget(productImg.value!, cartIcon.value!, { reduce: reduce.value })
    .then(() => cartCount.value++)     // count on LANDING — at click the badge shows 611 ms before anything arrives
  // meanwhile: button → green "✓ Added" (240 ms); badge pop re-starts from its current scale on a second add
}
```

---

## success-morph  *(button → spinner → self-drawing check)*

```vue
<script setup lang="ts">
import { ref } from 'vue'
type S = 'idle' | 'loading' | 'done' | 'error'
const state = ref<S>('idle')
// Spinner only if still pending at 300 ms, then held ≥600 ms from when it became visible.
// Measured: no delay flashes the spinner 67–100 ms on a fast (80 ms) response; a bare 600 ms
// minimum adds 528 ms of fake waiting. Error is a STATE (message + shake, critically damped,
// no celebration) — returning silently to idle left no error cue at all.
defineProps<{ errorText: string }>() // localized by the caller; never a raw exception message
const busy = ref(false) // disables the button from the FIRST tap — 'loading' only shows at 300 ms
async function submit() {
  if (busy.value) return; busy.value = true
  let shownAt = 0
  const t = setTimeout(() => { state.value = 'loading'; shownAt = performance.now() }, 300)
  const hold = () => shownAt ? new Promise(r => setTimeout(r, Math.max(0, 600 - (performance.now() - shownAt)))) : null
  try { await doThing(); clearTimeout(t); await hold(); state.value = 'done' }
  catch { clearTimeout(t); await hold(); state.value = 'error' }
  setTimeout(() => { state.value = 'idle'; busy.value = false }, state.value === 'done' ? 1600 : 2400)
}
</script>

<template>
  <button class="morph-btn" :data-state="state" :disabled="busy" @click="submit">
    <Transition name="swap" mode="out-in">
      <span v-if="state === 'idle'" key="i"><slot>Submit</slot></span>
      <span v-else-if="state === 'loading'" key="l" class="spinner" />
      <svg v-else-if="state === 'done'" key="d" class="check" viewBox="0 0 24 24"><path d="M4 12 l5 5 L20 7" /></svg>
      <span v-else key="e" role="alert">{{ errorText }}</span> <!-- never a check on failure -->
    </Transition>
  </button>
</template>

<style scoped>
.morph-btn { transition: background-color 240ms ease, transform var(--dur-release) var(--ease-overshoot); }
.morph-btn[data-state="done"] { background: rgb(var(--v-theme-success)); }
.morph-btn[data-state="error"] { background: rgb(var(--v-theme-error)); animation: shake 320ms cubic-bezier(.36,.07,.19,.97); } /* no overshoot, no confetti */
@keyframes shake { 20% { translate: -6px } 40% { translate: 5px } 60% { translate: -3px } 80% { translate: 2px } }
.swap-enter-active, .swap-leave-active { transition: opacity 160ms ease, transform 160ms var(--ease-out); }
.swap-enter-from { opacity: 0; transform: scale(0.8); }
.swap-leave-to   { opacity: 0; transform: scale(0.8); }
.spinner { width: 18px; height: 18px; border: 2px solid #fff6; border-top-color: #fff; border-radius: 50%; animation: spin 0.6s linear infinite; }
@keyframes spin { to { transform: rotate(360deg); } }
.check path { fill: none; stroke: #fff; stroke-width: 2.5; stroke-linecap: round; stroke-linejoin: round;
  stroke-dasharray: 24; stroke-dashoffset: 24; animation: draw var(--dur-travel) var(--ease-out) forwards; }
@keyframes draw { to { stroke-dashoffset: 0; } }
@media (prefers-reduced-motion: reduce) { .check path { animation: none; stroke-dashoffset: 0; } .swap-enter-from,.swap-leave-to { transform: none; } .morph-btn[data-state="error"] { animation: none; } }
</style>
```

---

## list-stagger + FLIP  *(enter staggered; reorder/delete slides physically)*

Vue's `<TransitionGroup>` gives FLIP **for free** via `*-move`.

```vue
<template>
  <TransitionGroup name="stg" tag="div" class="list">
    <!-- the --d stagger is for FIRST render only. A live-filtered list (search as you type) keys by
         item, removes leaving rows instantly, fades entering rows 90 ms with no stagger and FLIPs
         survivors 160 ms ease-out — measured: the stagger left 4 of 5 keystrokes never showing the
         right list at 90 ms/key; this is correct within 90 ms every keystroke, 0 ms stale rows. -->
    <div v-for="(item, i) in items" :key="item.id" class="row" :style="{ '--d': `${i * 45}ms` }">
      {{ item.text }}
    </div>
  </TransitionGroup>
</template>

<style scoped>
.row { transition: all var(--dur-travel) var(--ease-out); }
.stg-enter-active { transition-delay: var(--d); }      /* stagger only on enter */
.stg-enter-from, .stg-leave-to { opacity: 0; transform: translateY(10px); }
.stg-leave-active { position: absolute; width: 100%; }  /* let survivors flow */
.stg-move { transition: transform var(--dur-travel) var(--ease-out); } /* the physical slide */
@media (prefers-reduced-motion: reduce) { .row,.stg-move { transition: opacity 200ms ease; transform: none; } }
</style>
```
For non-`v-for` containers (e.g. third-party lists), `@formkit/auto-animate` (`v-auto-animate` on the parent) gives the same FLIP with no markup changes.

RTL: the `translateY` enter and Vue's computed `.stg-move` FLIP are both direction-agnostic. Only if you switch the enter to a horizontal `translateX` slide-in do you need the `:dir(rtl)` sign flip from the RTL section.

---

## skeleton-to-content  *(cross-dissolve, no pop-in)*

```vue
<template>
  <div class="slot">
    <Transition name="reveal" mode="out-in">
      <SkeletonCard v-if="loading" key="s" />
      <RealCard v-else key="c" :data="data" />
    </Transition>
  </div>
</template>
<style scoped>
.reveal-enter-active, .reveal-leave-active { transition: opacity 260ms ease, filter 260ms ease, transform 260ms var(--ease-out); }
.reveal-enter-from { opacity: 0; filter: blur(6px); transform: scale(0.99); }  /* blur bridges the swap */
.reveal-leave-to   { opacity: 0; filter: blur(6px); }
</style>
```
Keep a shimmer on the skeleton itself (animated gradient) for perceived progress.

---

## toast-snackbar  *(same-edge spring in/out)*

```vue
<style scoped>
/* enters and LEAVES from the same edge = spatial consistency */
.toast-enter-active { transition: transform 360ms var(--ease-overshoot), opacity 360ms ease; }
.toast-leave-active { transition: transform 220ms var(--ease-out), opacity 220ms ease; }
.toast-enter-from, .toast-leave-to { transform: translateY(120%); opacity: 0; }
/* stack shift handled by TransitionGroup .*-move if multiple */
/* RTL: translateY is direction-agnostic — fine as-is. If you instead enter from a
   side edge (translateX), flip the sign under :dir(rtl) per the RTL section above. */
</style>
```

**With Vuetify's `<v-snackbar>`, the `transition` prop is not a `<Transition name>` CSS class** — it takes the name of a *globally-registered transition component*. Two correct paths:

```ts
// main.ts — register a reusable transition component once
import { createVuetify } from 'vuetify'
import { createCssTransition } from 'vuetify/lib/components/transitions/createTransition'
const ToastTransition = createCssTransition('toast-transition', 'translateY(120%)', 'in-out')
const vuetify = createVuetify({ aliases: { ToastTransition } /* ...components, directives */ })
// then: <v-snackbar transition="toast-transition"> — Vuetify drives the toast-transition-* CSS hooks
```
```vue
<!-- Simpler: skip the prop, disable Vuetify's transition, and animate your own content wrapper -->
<v-snackbar :transition="false" v-model="show" location="bottom">
  <Transition name="toast" appear><div v-if="show" class="toast-body"><slot /></div></Transition>
</v-snackbar>
```
Reach for the second form unless you want the transition reused across many snackbars — passing a bare `"toast"` string to `transition` and expecting the `.toast-enter-*` classes to bind will silently not animate.

---

## count-up + badge-pop  *(numbers roll, badge punches)*

```vue
<script setup lang="ts">
import { ref, watch } from 'vue'
import { useTransition } from '@vueuse/core'   // tween source -> display
import { EASE } from '@/composables/useMotionTokens'
const target = ref(0)
const display = useTransition(target, { duration: 500, transition: [0.23, 1, 0.32, 1] })
const badge = ref<HTMLElement>()
watch(target, () => badge.value?.animate(
  [{ transform: 'scale(1)' }, { transform: 'scale(1.3)' }, { transform: 'scale(1)' }],
  { duration: 300, easing: EASE.overshoot }))
</script>
<template>
  <!-- the rolling display is animation, not content: announce the real target value once it settles.
       aria-live="polite" + the static target keeps screen readers from reading every interpolated frame. -->
  <span ref="badge" aria-hidden="true">{{ Math.round(display) }}</span>
  <span class="sr-only" aria-live="polite">{{ target }}</span>
</template>
```
**Two details that separate a ticker from a jittering number:**
- **`font-variant-numeric: tabular-nums`** on the animated span. Proportional digits have different widths, so a rolling `1→8` makes the whole line twitch sideways every frame. Tabular figures hold the width still.
- **Start when it's seen, not when it mounts.** A dashboard KPI below the fold rolls up unseen and is already at rest when the user scrolls to it. Gate the first roll with `useIntersectionObserver` (as in *One-shot scroll reveal* below): keep `target` at `0` until it intersects, then set it.

### `gaugeSweep` — the same tween drives an arc
For a ratio (capacity, SLA %, completion), drive the arc **and** the number off the single `display` ref above. Two separate tweens drift apart mid-flight and the arc disagrees with its own label.

```vue
<svg viewBox="0 0 36 36" class="gauge" aria-hidden="true">
  <circle cx="18" cy="18" r="16" pathLength="100" class="track" />
  <circle cx="18" cy="18" r="16" pathLength="100" class="arc"
          :style="{ strokeDashoffset: 100 - display }" />   <!-- display is 0–100 -->
</svg>
<span class="pct" aria-hidden="true">{{ Math.round(display) }}%</span>
<span class="sr-only" aria-live="polite">{{ target }}%</span>
```
```css
.gauge { transform: rotate(-90deg); }                 /* start at 12 o'clock */
.track, .arc { fill: none; stroke-width: 3; }
.track { stroke: rgba(var(--v-theme-on-surface), 0.12); }
.arc   { stroke: rgb(var(--v-theme-primary)); stroke-dasharray: 100; stroke-linecap: round; }
.pct   { font-variant-numeric: tabular-nums; }
```
> `pathLength="100"` makes the dash maths a plain percentage regardless of radius. `stroke-dashoffset` isn't a compositor property, but it's one small SVG repaint per frame for ≤600ms — acceptable; dozens of gauges rolling at once are not (stagger them, or roll only the one that changed). Reduced motion: `useTransition`'s `duration` → `0`, so the arc and number jump to the value.

> The rolling digits are decoration; a screen reader narrating "1, 4, 17, 31, 42…" is noise. Mark the animated span `aria-hidden` and expose the **settled** value via a visually-hidden `aria-live="polite"` node so assistive tech hears one clean update. Same idea for any count/total whose change matters.

---

## like-burst  *(overshoot fill + one-shot ring)*

```vue
<template>
  <button class="like" :class="{ on: liked }" @click="toggle">
    <svg viewBox="0 0 24 24" class="heart"><path d="M12 21s-8-5.3-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 10c0 5.7-8 11-8 11z"/></svg>
    <span class="ring" :key="burst" v-if="burst" />
  </button>
</template>
<script setup lang="ts">
import { ref } from 'vue'
const liked = ref(false), burst = ref(0)
function toggle() { liked.value = !liked.value; if (liked.value) burst.value++ }
</script>
<style scoped>
.heart { width: 26px; height: 26px; transition: transform 260ms var(--ease-overshoot); fill: rgba(var(--v-theme-on-surface),0.3); }
.like.on .heart { fill: rgb(var(--v-theme-error)); transform: scale(1.15); }
.ring { position: absolute; inset: 0; border: 2px solid rgb(var(--v-theme-error)); border-radius: 50%;
  animation: ring 420ms var(--ease-out) forwards; pointer-events: none; }
@keyframes ring { from { transform: scale(0.4); opacity: 0.7; } to { transform: scale(1.8); opacity: 0; } }
@media (prefers-reduced-motion: reduce) { .heart { transition: none; } .ring { display: none; } }
</style>
```

---

## Continuous drivers — the damped follower  *(build this FIRST)*

Everything scroll-, pointer- or drag-driven shares **one** primitive (decision-map law 9): never bind a continuous input straight to a rendered value — route it through a follower that chases it. Build this once; `scrollScrub`, `pointerParallax` and `dragInertia` are all just different things written into `target`.

```ts
// composables/useDampedValue.ts
import { ref, onScopeDispose } from 'vue'
import { useMediaQuery } from '@vueuse/core'

/**
 * catchUp: fraction of the remaining distance closed per 60fps frame. 0.08–0.15 is the working range.
 * epsilon: how close counts as arrived, IN THE CALLER'S UNITS. 0.01 is sub-pixel for px values;
 *          pass something smaller (1e-4) for a normalized 0..1 driver like scroll progress.
 */
export function useDampedValue(initial = 0, catchUp = 0.1, epsilon = 0.01) {
  const target   = ref(initial)  // the raw driver writes here
  const current  = ref(initial)  // read THIS in your template / style bindings
  const velocity = ref(0)        // free by-product — feeds velocity-derived distortion
  const reduce   = useMediaQuery('(prefers-reduced-motion: reduce)')

  let raf = 0, last = performance.now()
  const tick = (now: number) => {
    const dt = Math.min(now - last, 64); last = now   // clamp: a backgrounded tab must not teleport
    if (reduce.value) {
      current.value = target.value; velocity.value = 0   // law 12: UNBIND, don't shorten
    } else {
      const delta = target.value - current.value
      if (Math.abs(delta) < epsilon) {
        current.value = target.value; velocity.value = 0   // land exactly; stop producing velocity
      } else {
        // frame-rate independent: the naive `delta * catchUp` is ~2x faster on a 120Hz screen
        const step = delta * (1 - Math.pow(1 - catchUp, dt / 16.67))
        current.value += step
        // velocity is the DISPLACEMENT THIS FRAME (normalized to 60fps) — NOT the remaining
        // distance. See the note below; getting this wrong breaks every downstream consumer.
        velocity.value = step * (16.67 / dt)
      }
    }
    raf = requestAnimationFrame(tick)
  }
  raf = requestAnimationFrame(tick)
  onScopeDispose(() => cancelAnimationFrame(raf))

  return { target, current, velocity }
}
```

> **Four things this gets right that a naive lerp doesn't** — all four are bugs you can measure, and the last two were caught only by instrumenting the real thing:
> 1. **`dt` correction** — without it the feel changes with refresh rate; you tune on a 60Hz monitor and ship something twitchy to a 120Hz laptop.
> 2. **`dt` clamp** — a backgrounded tab accumulates a huge delta and the element teleports on return.
> 3. **`velocity` is the per-frame step, not the remaining distance.** These differ by a factor of ~`1/catchUp` (measured: on a 0→500 move, remaining-distance peaks at 450 while the actual step peaks at 50). Feed the remaining distance into the blur formula below and it sits pinned at the 12px clamp for most of the travel, then falls off a cliff — "blur on, blur off" instead of a velocity curve. With the step, the same formula measured `12.0 → 3.6 → 0.26px` across 45 frames, which is the curve you actually want.
> 4. **The epsilon is in the caller's units and must be passed accordingly.** An absolute `1e-4` looks harmless but takes **132 frames (2.2s)** to trip on a 100px move — the rAF loop keeps spinning and `velocity` stays non-zero long after the motion is visually finished. At `0.01` the same move lands exactly and stops at frame 88.

### `scrollScrub` — scroll drives a reveal

```ts
// progress of an element through its own scroll runway, 0..1
function scrollProgress(el: HTMLElement) {
  const r = el.getBoundingClientRect()
  const runway = r.height - window.innerHeight
  return runway <= 0 ? 0 : Math.min(1, Math.max(0, -r.top / runway))
}
```
```vue
<script setup lang="ts">
import { ref, computed, onMounted, onUnmounted } from 'vue'
import { useDampedValue } from '@/composables/useDampedValue'

const section = ref<HTMLElement>()
const { target, current } = useDampedValue(0, 0.1, 1e-4)    // 0.1 = the feel knob; 1e-4 eps for a 0..1 driver

// passive listener + rAF-coalesced write; never do layout work in the handler itself
let queued = false
const onScroll = () => {
  if (queued) return
  queued = true
  requestAnimationFrame(() => { if (section.value) target.value = scrollProgress(section.value); queued = false })
}
onMounted(() => { onScroll(); addEventListener('scroll', onScroll, { passive: true }) })
onUnmounted(() => removeEventListener('scroll', onScroll))

// law 10: pure function of current position — scrubs backwards correctly, no one-shot state
const style = computed(() => ({
  transform: `translateY(${(1 - current.value) * 40}px) scale(${0.96 + current.value * 0.04})`,
  opacity: String(0.4 + current.value * 0.6),
  clipPath: `inset(${(1 - current.value) * 30}% 0 0 0 round 12px)`,
}))
</script>

<template>
  <section ref="section" class="scrub-runway"><div class="scrub-target" :style="style"><slot /></div></section>
</template>

<style scoped>
.scrub-runway { min-height: 200vh; }          /* the runway IS the duration */
.scrub-target { position: sticky; top: 20vh; will-change: transform, opacity; }
@media (prefers-reduced-motion: reduce) {
  .scrub-runway { min-height: auto; }
  .scrub-target { position: static; transform: none !important; opacity: 1 !important; clip-path: none !important; }
}
</style>
```

> **No `transition` and no `cubic-bezier` anywhere on a scrubbed property** (law 11). A transition on top of a per-frame write fights it and produces mush. The shaping lives entirely in `catchUp`.
> **The reduced-motion block must also collapse the runway** — leaving a `200vh` spacer behind means the settled version has a screen and a half of blank scroll under it.

> **Reactive binding vs. direct DOM write — know when to drop out of Vue.** The `computed()` + `:style` binding above triggers Vue's reactivity and a component re-render **every frame**. For one element that is fine and keeps the code idiomatic. It stops being fine when you are driving **many** elements, or the component subtree is deep, or you're inside a drag handler at 120Hz — then the per-frame reactivity dominates the actual work. In that case skip reactivity entirely and write the style straight from the rAF loop:
>
> ```ts
> const el = ref<HTMLElement>()
> // inside the follower's tick, instead of a computed():
> if (el.value) el.value.style.transform = `translateY(${y}px)`
> ```
>
> Same for `pointerParallax` with more than a handful of layers. Rule of thumb: **reactive for one or two elements, direct writes past that** — and always direct inside an active drag.

### `pointerParallax` — pointer offset fakes depth

```vue
<script setup lang="ts">
import { ref, computed, onMounted, onUnmounted } from 'vue'
import { useDampedValue } from '@/composables/useDampedValue'

const props = defineProps<{ depth?: number; maxTravel?: number }>()  // depth: 0 = pinned, 1 = foreground
const depth = props.depth ?? 1, MAX = props.maxTravel ?? 12          // MAX px — the clamp is NOT optional

const x = useDampedValue(0, 0.08), y = useDampedValue(0, 0.08)       // looser spring: this is a FOLLOW regime

let queued = false
const onMove = (e: PointerEvent) => {
  if (queued) return
  queued = true
  requestAnimationFrame(() => {
    const nx = (e.clientX / innerWidth  - 0.5) * 2                   // -1..1
    const ny = (e.clientY / innerHeight - 0.5) * 2
    x.target.value = Math.max(-MAX, Math.min(MAX, nx * MAX * depth))
    y.target.value = Math.max(-MAX, Math.min(MAX, ny * MAX * depth))
    queued = false
  })
}
// pointer-driven only where a pointer exists; touch gets the settled state, not a broken effect
const hasPointer = matchMedia('(hover: hover) and (pointer: fine)').matches
onMounted(() => { if (hasPointer) addEventListener('pointermove', onMove, { passive: true }) })
onUnmounted(() => removeEventListener('pointermove', onMove))

const style = computed(() => ({ transform: `translate3d(${x.current.value}px, ${y.current.value}px, 0)` }))
</script>

<template><div :style="style" class="parallax-layer"><slot /></div></template>
```

> **RTL:** this travel is computed from **real pointer coordinates**, so it is already correct under RTL — do **not** apply the `sx` sign flip (same rule as `fly-to-target`).
> **Two-config springs** (see `techniques.md` §3): the `0.08` above is the *follow* regime. If the layer also animates into place on mount, give that entrance its own stiffer config — one setting cannot serve both.
> Background layers take a **smaller** `depth` than foreground ones. That relationship is the whole illusion; equal depths just slide the scene.

### Velocity-derived blur, free from the follower

```ts
// techniques.md §2 — blur reads as SPEED, so it must be 0 at rest and clamped at the top.
// `velocity` here is the PER-FRAME displacement (see note 3 above) — feeding it the remaining
// distance instead makes this pin at the clamp and stop reading as speed at all.
const blur = computed(() => {
  const v = Math.abs(velocity.value)
  return `blur(${Math.min(v * 0.6, 12).toFixed(2)}px)`   // clamp ~12px; past that it stops reading as motion
})
```
> `filter` is not a compositor-only property — this breaks SKILL principle 9 deliberately, so spend it on **one** element in a view, never a list. Verify with DevTools' paint-flashing before shipping it on anything that repeats.

---

## Text segmentation + stagger order  *(techniques.md §1)*

```ts
// composables/useSegments.ts
export type Order = 'forward' | 'reverse' | 'centre-out' | 'random'

/** Split for animation. NOTE: 'char' is LTR-only — see the RTL warning below. */
export function segment(text: string, by: 'line' | 'word' | 'char') {
  if (by === 'line') return text.split('\n')
  if (by === 'word') return text.split(/(\s+)/).filter(s => s.trim().length)
  return [...new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(text)].map(s => s.segment)
}

/** Stagger index → delay rank. Order encodes WHERE the change came from (law 1). */
export function rank(i: number, n: number, order: Order): number {
  switch (order) {
    case 'reverse':    return n - 1 - i
    case 'centre-out': return Math.abs(i - (n - 1) / 2)
    case 'random':     return ((i * 2654435761) % n)       // deterministic shuffle — stable across re-renders
    default:           return i
  }
}
```
```vue
<script setup lang="ts">
const props = withDefaults(defineProps<{ text: string; by?: 'line'|'word'|'char'; order?: Order; step?: number }>(),
  { by: 'word', order: 'forward', step: 45 })
const parts = computed(() => segment(props.text, props.by))
</script>

<template>
  <!-- techniques.md §1: the split string is unreadable to assistive tech — expose the intact one. -->
  <span :aria-label="text">
    <span v-for="(p, i) in parts" :key="i" aria-hidden="true" class="seg"
          :style="{ '--d': `${rank(i, parts.length, order) * step}ms` }">{{ p }}<template v-if="by === 'word'">&#32;</template></span>
  </span>
</template>

<style scoped>
.seg { display: inline-block; opacity: 0; transform: translateY(8px);
       animation: seg-in 380ms var(--ease-out) var(--d) forwards; }
@keyframes seg-in { to { opacity: 1; transform: none; } }
@media (prefers-reduced-motion: reduce) { .seg { animation: none; opacity: 1; transform: none; } }
</style>
```

> **`by: 'char'` is LTR-only — gate it on locale. This is measured, not theoretical.** Arabic is cursive and contextually shaped, and per-character `inline-block` spans break it twice over: each letter falls back to its **isolated form** (joins vanish) and each span becomes its own **bidi run** (right-to-left order scrambles). Measured in Chrome against this app: a four-word Arabic welcome line is **321.5px** intact vs **392.7px** split per character — +22%, visibly disconnected and mis-ordered. Split **per word** it measured 321.5px, a 0.0px delta. So `'word'`/`'line'` are safe in `ar`; `'char'` is a rendering bug there, not a style regression. `Intl.Segmenter` with `granularity: 'grapheme'` at least keeps combining marks and emoji intact — plain `[...str]` or `.split('')` does not.
> **Budget the total span, not the per-piece step.** 40 segments × 45ms is an 1800ms animation; the frequency budget (law 2) applies to the *last* piece landing, not the first.

---

## `dragInertia` — gesture mechanics *(the four things that make drag feel real)*

The decision map sketches this pattern; these are the mechanics. All four matter, and the first is the one people miss.

**1. Dismiss on velocity, not distance.** A fast short flick should dismiss; a slow long drag should not. Judge the throw, not the displacement:

```ts
let startY = 0, startT = 0
function onDown(e: PointerEvent) { startY = e.clientY; startT = performance.now() }
function onUp(e: PointerEvent) {
  const dist = e.clientY - startY
  const velocity = Math.abs(dist) / (performance.now() - startT)   // px per ms
  // >0.11 px/ms dismisses regardless of how far it actually travelled
  if (velocity > 0.11 || Math.abs(dist) > threshold) dismiss()
  else springBack()
}
```

**2. `setPointerCapture` on drag start** — otherwise the drag dies the moment the pointer leaves the element, which is exactly what happens on a fast throw:

```ts
function onDown(e: PointerEvent) { (e.target as HTMLElement).setPointerCapture(e.pointerId) }
```

**3. Guard against extra touches.** A second finger landing mid-drag otherwise jumps the element:

```ts
let activeId: number | null = null
function onDown(e: PointerEvent) { if (activeId !== null) return; activeId = e.pointerId /* … */ }
function onUp(e: PointerEvent)   { if (e.pointerId !== activeId) return; activeId = null /* … */ }
```

**4. Friction at the bounds, never a hard stop.** Past the edge, scale the displacement down instead of clamping it — a hard clamp reads as broken, resistance reads as a boundary:

```ts
const past = raw - limit
const resisted = past > 0 ? limit + past * 0.35 : raw      // rubber-band
```

> Keep a **non-drag path** for every drag affordance (a button, a keyboard handler). Drag-only is an accessibility dead end. And per the note above, write transforms directly inside an active drag rather than through reactive bindings.

---

## `momentumSnap` + `depthOverlay` — one retargetable spring *(inspired by Emil Kowalski's apple-design skill)*

Both are one value driven by a spring that keeps its velocity when retargeted. A fixed-duration tween (CSS, WAAPI or a GSAP `to`) restarts at the ease's own speed, which is what made the release stall and the close-mid-open jump in `assets/fluid-gesture-lab/`. This is the per-frame physics carve-out from the GSAP rule. Numbers and the when-NOT are in the decision map.

```ts
// composables/useSpringValue.ts: one value, retargetable, keeps its velocity
export const springConfig = (response: number, damping = 1) =>      // Apple's terms: period (s), damping ratio
  ({ k: (2 * Math.PI / response) ** 2, c: 4 * Math.PI * damping / response })

export function useSpringValue(render: (x: number) => void, initial = 0, eps = 0.3) {   // eps in the value's units
  const s = { x: initial, v: 0, to: initial }                // v in units per SECOND
  let cfg = springConfig(0.45), raf = 0, last = 0
  const frame = (now: number) => {
    const dt = Math.min(64, now - last); last = now
    const n = Math.ceil(dt), h = dt / n / 1000                // ≤1 ms substeps: stable at any frame rate
    for (let i = 0; i < n; i++) { s.v += (-cfg.k * (s.x - s.to) - cfg.c * s.v) * h; s.x += s.v * h }
    if (Math.abs(s.x - s.to) < eps && Math.abs(s.v) < eps * 20) { s.x = s.to; s.v = 0; raf = 0 }
    else raf = requestAnimationFrame(frame)
    render(s.x)
  }
  return {
    state: s,
    // retarget; velocity omitted = keep the current one. The clock starts NOW, so the first frame after a
    // release integrates only the time since the finger lifted (the whole frame made a 2.3× jump).
    to(target: number, c = cfg, velocity?: number) {
      s.to = target; cfg = c; if (velocity !== undefined) s.v = velocity
      if (!raf) { last = performance.now(); raf = requestAnimationFrame(frame) }
    },
    set(x: number) { cancelAnimationFrame(raf); raf = 0; s.x = s.to = x; s.v = 0; render(x) },  // drag 1:1, or a catch
    stop() { cancelAnimationFrame(raf); raf = 0 },            // call in onUnmounted
  }
}
```

**`momentumSnap`**: a carousel or pager. The track is `display:flex`, item `PITCH` apart, `touch-action: pan-y` on the viewport.

```ts
const DECAY = 0.993, TAU = DECAY / (1 - DECAY) / 1000           // projection time constant, s (≈ .142)
const SNAP = springConfig(Math.PI * TAU, 1)                      // coasts like the projection: only the rounding adds force
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
const dir = getComputedStyle(viewport).direction === 'rtl' ? -1 : 1
const max = (count - 1) * PITCH
const pos = useSpringValue(x => { track.style.transform = `translateX(${-dir * x}px)` })
const band = (p: number) => p < 0 ? -(-p * 120 / (120 - p)) : p > max ? max + (p - max) * 120 / (120 + p - max) : p

let drag: { id: number; x0: number; p0: number; samples: { t: number; x: number }[] } | null = null
viewport.addEventListener('pointerdown', e => {
  if (drag) return                                               // a second finger never takes over
  viewport.setPointerCapture(e.pointerId)
  pos.set(pos.state.x)                                           // catch mid-flight: it stops under the finger
  drag = { id: e.pointerId, x0: e.clientX, p0: pos.state.x, samples: [{ t: e.timeStamp, x: pos.state.x }] }
})
viewport.addEventListener('pointermove', e => {
  if (e.pointerId !== drag?.id) return
  const raw = drag.p0 - dir * (e.clientX - drag.x0)              // the content under the finger binds 1:1
  drag.samples = [...drag.samples.filter(q => e.timeStamp - q.t <= 150), { t: e.timeStamp, x: raw }]
  pos.set(band(raw))
})
const release = (e: PointerEvent) => {
  if (e.pointerId !== drag?.id) return
  const v = fingerVelocity(drag.samples, e.timeStamp); drag = null
  const i = Math.max(0, Math.min(count - 1, Math.round((pos.state.x + v * TAU) / PITCH)))   // nearest to the PROJECTION
  reduce ? pos.set(i * PITCH) : pos.to(i * PITCH, SNAP, v)       // seeded with the finger's velocity
}
viewport.addEventListener('pointerup', release); viewport.addEventListener('pointercancel', release)

// px/s over the last 100 ms of events; 0 if the finger rested > 60 ms before lifting (no ghost flick)
function fingerVelocity(samples: { t: number; x: number }[], tUp: number) {
  const last = samples.at(-1)!; if (tUp - last.t > 60) return 0
  const first = samples.find(q => last.t - q.t <= 100)!
  return last.t > first.t ? (last.x - first.x) / (last.t - first.t) * 1000 : 0
}
```
Prev/next buttons and arrow keys call `pos.to(target, SNAP)` (velocity kept). The active dot/label follows `Math.round(x / PITCH)` inside `render`. Write the transform directly; a reactive `:style` re-renders the component every frame of the drag.

> GSAP's `Draggable` + `InertiaPlugin` with `snap: v => Math.round(v / PITCH) * PITCH` also projects and snaps, and is fine where `Draggable` is already in use. It decelerates on an ease rather than a spring and was not measured in the lab.

**`depthOverlay`**: a sheet or dialog that pushes the page back. The page sits on a dark backdrop. Animate `clip-path`, not `border-radius`, which repaints.

```ts
const OPEN = springConfig(0.45, 1), CLOSE = springConfig(0.32, 1), FADE = springConfig(0.18, 1)
const p = useSpringValue(render, 0, 0.0005)                      // 0 closed … 1 open: the ONE value
function render(x: number) {                                     // every visual is a pure function of p
  const q = Math.max(0, x)
  if (!reduce) {
    page.style.transform = `translateY(${12 * q}px) scale(${1 - 0.06 * q})`   // transform-origin: 50% 0
    page.style.clipPath = `inset(0 round ${radius + 6 * q}px)`
    sheet.style.transform = `translateY(${(1 - x) * (sheet.offsetHeight + 40)}px)`
  }
  scrim.style.opacity = String(0.38 * q)
  sheet.style.opacity = String(reduce ? q : 1)                   // reduced motion: no travel, no recede, the fade is the cue
  sheet.inert = scrim.inert = p.state.to === 0
}
const setOpen = (open: boolean) => p.to(open ? 1 : 0, reduce ? FADE : open ? OPEN : CLOSE)   // velocity kept → reverses cleanly
```
Move focus into the sheet on open and back to the trigger on close; Escape and the scrim close it. With Vuetify's `v-bottom-sheet`/`v-dialog`, set `transition="none"` and drive the content from the same `p`. If Vuetify animates the sheet while `p` animates the page, the two drift apart and a close mid-open no longer reverses cleanly.

---

## One-shot scroll reveal *(distinct from `scrollScrub`)*

`scrollScrub` ties a value to scroll position continuously and reverses. This is the *other* thing — a reveal that fires **once** when the element enters view and then stays put. Different mechanism, different laws: this one is a discrete change (law 10 does not apply), so it can use normal easing.

```ts
import { useIntersectionObserver } from '@vueuse/core'
const el = ref<HTMLElement>(), shown = ref(false)
const { stop } = useIntersectionObserver(el, ([e]) => {
  if (e.isIntersecting) { shown.value = true; stop() }      // once — then stop observing
}, { threshold: 0.25 })
```
```css
.reveal { clip-path: inset(0 0 100% 0); opacity: 0;
          transition: clip-path 700ms var(--ease-out), opacity 400ms var(--ease-out); }
.reveal.shown { clip-path: inset(0 0 0 0); opacity: 1; }
@media (prefers-reduced-motion: reduce) { .reveal { clip-path: none; opacity: 1; transition: none; } }
```

> Pick deliberately: if scrolling back up should *un-reveal* it, you want `scrollScrub`. If it should stay revealed, you want this — and you must `stop()` the observer, or it re-fires on every re-entry.

---

## hold-to-delete *(the button becomes its own Undo — `holdToDelete`)*

Measured in `assets/micro-interaction-lab/` (`?m=hold`; numbers in the decision map). The reference's button: a fill
sweeps across, the label turns red where the fill has passed, the lid lifts at 80%, the letters fall away, and the
button shrinks into an Undo pill **in place**. Fill and delete share one per-frame clock.

```vue
<!-- components/HoldToDelete.vue -->
<script setup lang="ts">
import { ref, computed, nextTick, onBeforeUnmount } from 'vue'
import { useEventListener } from '@vueuse/core'
const props = withDefaults(defineProps<{ label: string; undoLabel: string; rtl?: boolean; holdMs?: number; undoMs?: number }>(),
  { holdMs: 830, undoMs: 6000 })   // 830: the reference's fill, measured at 1x
const emit = defineEmits<{ delete: []; undo: []; expire: [] }>()
const btn = ref<HTMLButtonElement>(), fill = ref<HTMLElement>(), lw = ref<HTMLElement>(), red = ref<HTMLElement>(), grey = ref<HTMLElement>(), unM = ref<HTMLElement>()
const state = ref<'idle' | 'gone' | 'expired'>('idle'), held = ref(false), lid = ref(false), showUndo = ref(false), status = ref('')
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
// Arabic is never split per letter (it loses its joins and its order) — per word
const parts = computed(() => (props.rtl ? props.label.split(/(\s+)/).filter(Boolean) : [...props.label]))
let p = 0, mode: 'fill' | 'drain' | null = null, last = 0, t0 = 0, p0 = 0, raf = 0, sx = 0, sy = 0, swallow = false
let timer = 0, left = 0, since = 0

function draw() {   // the fill, and a red copy of the label clipped to where the fill has reached
  const b = btn.value!, w = lw.value!.offsetWidth, lo = lw.value!.offsetLeft, fx = p * b.offsetWidth
  const rev = Math.max(0, Math.min(w, fx - (props.rtl ? b.offsetWidth - lo - w : lo)))
  fill.value!.style.transform = `scaleX(${p})`
  red.value!.style.clipPath = props.rtl ? `inset(0 0 0 ${w - rev}px)` : `inset(0 ${w - rev}px 0 0)`
  lid.value = p >= 0.8
}
function frame(now: number) {
  const dt = Math.min(64, now - last); last = now
  if (mode === 'fill') { p = Math.min(1, p + dt / props.holdMs); draw(); if (p >= 1) return complete() }
  else if (mode === 'drain') { const k = Math.min(1, (now - t0) / 240); p = p0 * (1 - k) ** 3; draw(); if (k >= 1) { mode = null; return } }
  raf = requestAnimationFrame(frame)
}
function start() { if (state.value !== 'idle') return; held.value = true; mode = 'fill'; last = performance.now(); cancelAnimationFrame(raf); raf = requestAnimationFrame(frame) }
function release() { if (!held.value) return; held.value = false; if (state.value === 'idle') { mode = 'drain'; t0 = performance.now(); p0 = p } }

function complete() {
  mode = null; swallow = held.value; held.value = false; state.value = 'gone'   // committed in the frame the fill is full
  emit('delete'); status.value = `${props.label}: done. ${props.undoLabel} available.`; arm()
  if (reduce) { showUndo.value = true; return }   // the label crossfades to Undo (150 ms, CSS)
  const b = btn.value!, full = b.offsetWidth, undoW = full - lw.value!.offsetWidth + unM.value!.offsetWidth
  grey.value!.style.opacity = '0'; red.value!.style.clipPath = 'none'; lid.value = true
  // the reference, in real time (its footage runs at 0.40x here — read the speed label, never time the footage raw):
  // letters fly into the open bin in reading order (launched 120..650 ms, 160 ms each), the far edge follows them in
  // (583..870 ms), the lid closes at 900, "Undo" fades in from a blur at 960..1080 ms
  const ic = btn.value!.querySelector('.ic')!.getBoundingClientRect(), tx = ic.left + ic.width / 2, ty = ic.top + ic.height * 0.3
  const letters = ([...red.value!.children] as HTMLElement[]).filter(c => c.textContent!.trim()), n = letters.length
  const hop = innerHeight * 0.1, step = (650 - 120) / Math.max(1, n - 1)
  letters.forEach((c, i) => {   // Arabic: these are words — never split it per letter
    const r = c.getBoundingClientRect(), dx = tx - (r.left + r.width / 2), dy = ty - (r.top + r.height / 2)
    c.animate([{ transform: 'none', opacity: 1 }, { transform: `translate(${dx * 0.2}px,${-hop}px) scale(.95)`, offset: 0.38 },
      { transform: `translate(${dx}px,${dy}px) scale(.3)`, opacity: 0 }],
      { duration: 160, delay: 120 + i * step, easing: 'cubic-bezier(.4,0,.7,.2)', fill: 'both' })
  })
  b.animate([{ width: `${full}px` }, { width: `${undoW}px` }], { duration: 287, delay: 583, easing: 'cubic-bezier(.645,.045,.355,1)', fill: 'forwards' })
  fill.value!.animate([{ opacity: 1 }, { opacity: 0.55 }], { duration: 200, delay: 870, fill: 'forwards' })   // the Undo pill keeps a tint
  setTimeout(() => { if (state.value === 'gone') lid.value = false }, 900)
  setTimeout(() => { if (state.value === 'gone') showUndo.value = true }, 960)
}
async function undo() {
  if (state.value !== 'gone') return
  clearTimeout(timer); state.value = 'idle'; emit('undo'); status.value = 'Restored.'   // localize
  btn.value!.getAnimations({ subtree: true }).forEach(a => a.cancel())
  const from = btn.value!.offsetWidth; showUndo.value = false; p = 0; grey.value!.style.opacity = '1'
  await nextTick(); draw()
  if (reduce) return
  btn.value!.animate([{ width: `${from}px` }, { width: `${btn.value!.offsetWidth}px` }], { duration: 260, easing: 'cubic-bezier(.23,1,.32,1)' })
  ;[...grey.value!.children].forEach((c, i) => (c as HTMLElement).animate([{ opacity: 0, transform: 'translateY(-8px)' }, { opacity: 1, transform: 'none' }],
    { duration: 260, delay: i * 18, easing: 'cubic-bezier(.23,1,.32,1)', fill: 'backwards' }))
}
const arm = () => { left = props.undoMs; since = performance.now(); clearTimeout(timer); timer = window.setTimeout(expire, left) }
function expire() { if (state.value !== 'gone') return; state.value = 'expired'; emit('expire') }   // the parent removes it (fade 200 ms)
const pause = () => { if (state.value !== 'gone') return; clearTimeout(timer); left -= performance.now() - since }
const resume = () => { if (state.value !== 'gone') return; since = performance.now(); timer = window.setTimeout(expire, left) }

function onDown(e: PointerEvent) { if (e.button || state.value !== 'idle') return; sx = e.clientX; sy = e.clientY; btn.value!.setPointerCapture(e.pointerId); start() }
function onMove(e: PointerEvent) { if (held.value && Math.hypot(e.clientX - sx, e.clientY - sy) > 10) release() }   // touch slop
// the lift that ends a completed hold fires `click` on this same button: swallow it, or it undoes its own delete
function onClick() { if (swallow) { swallow = false; return } if (state.value === 'gone') undo() }
function onKey(e: KeyboardEvent) {
  if (e.key !== ' ' && e.key !== 'Enter') return
  if (e.type === 'keyup' && swallow) { e.preventDefault(); swallow = false; return }
  if (state.value !== 'idle') return              // on the Undo pill, Enter/Space click as usual
  e.preventDefault(); if (e.type === 'keydown' && !e.repeat) start(); else if (e.type === 'keyup') release()
}
useEventListener(document, 'keydown', (e: KeyboardEvent) => { if (e.key === 'z' && (e.ctrlKey || e.metaKey) && state.value === 'gone') { e.preventDefault(); undo() } })
onBeforeUnmount(() => { cancelAnimationFrame(raf); clearTimeout(timer) })
</script>

<template>
  <button ref="btn" class="hd" :class="{ held, lid, undo: showUndo }" :aria-label="state === 'idle' ? label : undoLabel"
          @pointerdown="onDown" @pointermove="onMove" @pointerup="release" @pointercancel="release" @pointerleave="release(); resume()"
          @pointerenter="pause" @focus="pause" @blur="release(); resume()" @contextmenu.prevent @keydown="onKey" @keyup="onKey" @click="onClick">
    <span class="fw"><span ref="fill" class="fill" /></span>
    <svg class="ic" :class="{ red: held || state === 'gone' }" viewBox="0 0 24 24" aria-hidden="true">
      <g class="lid"><path d="M4 7h16M9 7V4h6v3" /></g><path d="M6 7l1 13h10l1-13" /></svg>
    <span v-show="!showUndo" ref="lw" class="lw" aria-hidden="true">
      <span ref="grey" class="lg"><span v-for="(c, i) in parts" :key="i" class="ch">{{ c }}</span></span>
      <span ref="red" class="lr"><span v-for="(c, i) in parts" :key="i" class="ch">{{ c }}</span></span>
    </span>
    <Transition name="un"><span v-if="showUndo" class="un" aria-hidden="true">{{ undoLabel }}</span></Transition>
    <span ref="unM" class="un measure" aria-hidden="true">{{ undoLabel }}</span>
  </button>
  <span class="sr-only" role="status">{{ status }}</span>
</template>

<style scoped>
/* proportions from the reference (fractions of its screen height H): button .25H tall, label cap .067H, icon .096H */
.hd { position: relative; overflow: hidden; height: 52px; padding: 0 20px; border-radius: 15px; display: inline-flex; align-items: center; gap: 9px;
      white-space: nowrap; border: 1.5px solid rgba(var(--v-theme-on-surface), .14); background: rgb(var(--v-theme-surface));
      touch-action: pan-y; user-select: none; -webkit-touch-callout: none; transition: scale 120ms var(--ease-out), background-color 200ms; }
.hd.held { scale: .96; }                                    /* first-frame response */
.hd.undo { background: rgba(var(--v-theme-on-surface), .05); }
.fw { position: absolute; inset: 0; overflow: hidden; border-radius: inherit; pointer-events: none; }
.fill { position: absolute; inset: 0; background: rgba(var(--v-theme-error), .14); transform: scaleX(0); transform-origin: left center; }
:dir(rtl) .fill { transform-origin: right center; }
.ic { position: relative; width: 20px; height: 20px; fill: none; stroke: currentColor; stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.ic.red { color: rgb(var(--v-theme-error)); }
.lid { transform-origin: 5px 7px; transition: transform 160ms var(--ease-out); }
.hd.lid .lid { transform: translate(-.5px, -2.5px) rotate(-50deg); }   /* the reference's lid: -50°, lifted */
:dir(rtl) .lid { transform-origin: 19px 7px; }   :dir(rtl) .hd.lid .lid { transform: translate(.5px, -2.5px) rotate(50deg); }
.lw { position: relative; display: inline-block; }
.lr { position: absolute; inset: 0; color: rgb(var(--v-theme-error)); }
.ch { display: inline-block; white-space: pre; }
.un { font-weight: 600; }
.un.measure { position: absolute; visibility: hidden; }
.un-enter-active { transition: opacity 120ms var(--ease-out), filter 120ms var(--ease-out); }
.un-enter-from { opacity: 0; filter: blur(3px); }
@media (prefers-reduced-motion: reduce) {
  .hd.held { scale: 1; } .lid { transition: none; }
  .un-enter-active { transition: opacity 150ms; } .un-enter-from { transform: none; }
}
</style>
```

> **Linear fill, no overshoot** — it is a readout of time left, and the tone is destructive. 900 ms is anchored to
> the reference (≈ 830 ms); safety comes from the cancel rules, not the duration. In a list, the parent removes the
> row on `expire` (FLIP the gap: ghost out 140 ms ease-in, survivors 300 ms ease-out from +100 ms — `?layout=list`).

---

## upload card *(dot grid → % → bar thickens → blob → dot → ✓ — `uploadProgress`)*

Measured in `assets/micro-interaction-lab/` (`?m=upload`). Staged like the reference: the drop zone (dot grid on
drag-over) gives way, on drop, to a **bare stage** — no card, border or grid — with a huge % over a thin outlined
track. The bar is thin and thickens over the last 20%, swells at 100%, and a large blob lifts off, settles
centre-top, shrinks to a dot (the server phase) and stretches into a large ✓. One displayed value drives the bar
and the number; the end sequence runs at ×0.6 of the reference; the ✓ waits for the real done.

```ts
// composables/useDisplayedProgress.ts — chases the real value, never above it, never backwards
import { ref, watch, onScopeDispose, type Ref } from 'vue'
import { useMediaQuery } from '@vueuse/core'
export function useDisplayedProgress(real: Ref<number>, attempt: Ref<number>, catchUp = 0.2) {
  const shown = ref(0), reduce = useMediaQuery('(prefers-reduced-motion: reduce)')
  let raf = 0, last = performance.now()
  const tick = (now: number) => {
    const dt = Math.min(64, now - last); last = now
    const k = reduce.value ? 1 : 1 - Math.pow(1 - catchUp, dt / 16.67)
    let d = shown.value + (real.value - shown.value) * k
    if (real.value - d < 0.002) d = real.value
    shown.value = Math.max(shown.value, Math.min(d, real.value))
    raf = requestAnimationFrame(tick)
  }
  raf = requestAnimationFrame(tick)
  watch(attempt, () => { shown.value = 0 })      // retry: reset in ONE frame, never slide back
  onScopeDispose(() => cancelAnimationFrame(raf))
  return shown
}
```

```vue
<!-- components/UploadCard.vue — phase: 'up' | 'proc' | 'done' | 'failed'; real: 0..1 of all bytes -->
<script setup lang="ts">
import { ref, computed, watch, toRef } from 'vue'
import { useTransition } from '@vueuse/core'
import { useDisplayedProgress } from '@/composables/useDisplayedProgress'
const props = defineProps<{ count: number; real: number; phase: 'up' | 'proc' | 'done' | 'failed'; attempt: number }>()
const emit = defineEmits<{ retry: []; finished: [] }>()
const shown = useDisplayedProgress(toRef(props, 'real'), toRef(props, 'attempt'))
const full = computed(() => shown.value >= 1)
const card = ref<HTMLElement>(), trk = ref<HTMLElement>(), blob = ref<HTMLElement>(), check = ref<SVGPathElement>()
const thick = (d: number) => 0.5 + 0.5 * Math.max(0, (d - 0.8) / 0.2)   // the bar: half height, full over the last 20%
// reel-faithful: the % is the readout; the bar fills from ~83% — the track stays an EMPTY outline while the % climbs,
// then the bar races in (~150 ms) to the % and follows it; once it shows it never contradicts the number
const LATE = 0.83
const barV = ref(0)
watch(shown, d => { barV.value = d < LATE ? 0 : d })
const barShown = useTransition(barV, { duration: 150, transition: [0.23, 1, 0.32, 1] })   // @vueuse/core
const stage = ref<'bar' | 'dot' | 'check'>('bar'), gone = ref(false)
// the reference's REAL beats after the server's done (its footage runs at 0.30x here; 3x during the % climb):
// bulge 216 ms, blob detached 315, dot 567, "/" from 647, ✓ 797, hold 50, fade 120 — about 0.85 s in all
const GB = { gather: 567, dot: 80, check: 150, hold: 50, fade: 120 }
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
let dot = { x: 0, y: 0 }, landed = false

async function land() {   // only when the server is DONE (the reference shows the thick bar alone while it waits)
  const c = card.value!.getBoundingClientRect(), t = trk.value!.getBoundingClientRect(), rtl = getComputedStyle(card.value!).direction === 'rtl'
  const ex = (rtl ? t.left + .045 * innerWidth : t.right - .045 * innerWidth) - c.left, ey = t.top + t.height / 2 - c.top
  dot = { x: ex + (rtl ? 1 : -1) * .012 * innerWidth, y: .24 * innerHeight - c.top }; stage.value = 'dot'   // spec: dot at (bar end − .057W, .24H)
  const bw = blob.value!.offsetWidth, bh = blob.value!.offsetHeight
  Object.assign(blob.value!.style, { left: `${dot.x - bw / 2}px`, top: `${dot.y - bh / 2}px` })
  const u = .122 * innerWidth / 54, s = rtl ? -1 : 1   // spec: the ✓ is .13W x .19H, its long stroke starts at the dot
  check.value!.setAttribute('d', `M${dot.x} ${dot.y} L${dot.x - 34 * u * s} ${dot.y + 44 * u} L${dot.x - 54 * u * s} ${dot.y + 24 * u}`)
  if (reduce) { stage.value = 'check'; check.value!.style.strokeDashoffset = '0'; emit('finished'); return }
  // the bar swells to .28H at its end, gives up the blob (dips to .72), recovers; one linear clock, eased per leg
  trk.value!.animate([{ transform: 'none', easing: 'ease-in' }, { transform: `rotate(${rtl ? 4 : -4}deg) scaleY(2.2)`, transformOrigin: rtl ? '100% 50%' : '0 50%', offset: .38, easing: 'ease-out' },
    { transform: 'scaleY(.72)', offset: .56, easing: 'ease-in-out' }, { transform: 'none', offset: .95 }], { duration: GB.gather })
  const dx = ex - dot.x, dy = ey - dot.y
  await blob.value!.animate([   // a .154H x .24H oval: out of the bar's end, detached at 315 ms, rising and shrinking, a dot at 567
    { transform: `translate(${dx}px, ${dy}px) scale(.35)`, opacity: 0, easing: 'ease-out' },
    { transform: `translate(${dx}px, ${dy - .12 * innerHeight}px) scale(.8)`, opacity: 1, offset: .38, easing: 'ease-in-out' },
    { transform: `translate(${dx - .03 * innerWidth}px, ${.54 * innerHeight - c.top - dot.y}px) scale(1)`, opacity: 1, offset: .56, easing: 'ease-out' },
    { transform: `translate(${dx - .04 * innerWidth}px, ${.35 * innerHeight - c.top - dot.y}px) scale(.63)`, opacity: 1, offset: .73, easing: 'ease-in' },
    { transform: 'scale(.16, .1)', opacity: 1 }], { duration: GB.gather, fill: 'forwards' }).finished   // linear overall: the offsets ARE the beats
  stage.value = 'check'
  blob.value!.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 40, delay: GB.dot, fill: 'forwards' })
  await check.value!.animate([{ strokeDashoffset: 24 }, { strokeDashoffset: 0 }], { duration: GB.check, delay: GB.dot, fill: 'both' }).finished   // "/" first, then the short leg
  setTimeout(() => card.value!.animate([{ opacity: 1 }, { opacity: 0 }], { duration: GB.fade, fill: 'forwards' }).finished.then(() => { gone.value = true; emit('finished') }), GB.hold)
}
watch([() => props.phase, full], ([ph, f]) => {
  if (ph === 'proc' && f && stage.value === 'bar') stage.value = 'dot'   // bytes done: the % blurs out (480 ms), "Processing…" (small)
  if (ph === 'done' && f && !landed) { landed = true; land() }
})
watch(() => props.attempt, () => { stage.value = 'bar'; landed = false; blob.value?.getAnimations().forEach(a => a.cancel()); gone.value = false })
const big = computed(() => props.phase === 'failed' ? 'Failed' : stage.value === 'bar' ? `${Math.floor(shown.value * 100)}%` : stage.value === 'dot' ? 'Processing…' : '')   // localize; the ✓ is the word
</script>

<template>
  <div v-if="!gone" ref="card" class="up" :class="{ failed: phase === 'failed' }">
    <Transition name="pc" mode="out-in"><div :key="stage" class="big" :class="{ small: stage !== 'bar' || phase === 'failed' }" role="progressbar"
      :aria-label="`Uploading ${count} files`" aria-valuemin="0" aria-valuemax="100" :aria-valuenow="Math.floor(shown * 10) * 10">{{ big }}</div></Transition>   <!-- the % is the readout -->
    <div ref="trk" class="trk" aria-hidden="true"><div class="bar" :style="{ transform: `scaleX(${barShown}) scaleY(${thick(barShown)})` }" /></div>
    <div ref="blob" class="blob" /><svg class="ov" aria-hidden="true"><path ref="check" pathLength="24" /></svg>
    <button v-if="phase === 'failed'" class="rt" @click="emit('retry')">Retry</button>
    <span class="sr-only" role="status">{{ phase === 'failed' ? 'Upload failed. Retry available.' : stage === 'check' ? `${count} files uploaded.` : '' }}</span>
  </div>
  <!-- the parent hides the drop zone's border, background and dot grid while this card is up (a bare stage), and after
       the fade shows the empty drop zone again with a small "✓ 2 files uploaded" line: the reference fades to nothing -->
</template>

<style scoped>
.up { position: relative; display: flex; flex-direction: column; align-items: center; gap: 10px; }
.big { font-size: 29.7vh; font-weight: 400;   /* digits .214H tall, as in the reference */ letter-spacing: -.02em; line-height: 1; font-variant-numeric: tabular-nums; }   /* the dominant element */
.big.small { font-size: 14px; height: 86px; display: grid; place-items: end center; padding-bottom: 4px; color: rgba(var(--v-theme-on-surface), .6); }
.pc-leave-active { transition: opacity 480ms, filter 480ms; } .pc-leave-to { opacity: 0; filter: blur(8px); }   /* the % blurs out over the reference's ~480 ms */
.trk { position: relative; width: 64vw; height: 11vh; margin-top: 30vh; border-radius: 5.5vh; box-shadow: inset 0 0 0 .8vh rgba(var(--v-theme-on-surface), .12); }   /* the reference's outlined track, .11H */
.bar { position: absolute; inset: -1vh 0; border-radius: 6.5vh;   /* .13H at 100% */ background: rgb(var(--v-theme-on-surface)); transform-origin: left center; }   /* no transition: the follower is the easing */
:dir(rtl) .bar { transform-origin: right center; }
.failed .bar { background: rgb(var(--v-theme-error)); }
.failed { animation: shake 320ms cubic-bezier(.36,.07,.19,.97); }
@keyframes shake { 25% { translate: -6px } 50% { translate: 5px } 75% { translate: -3px } }
.blob { position: absolute; width: 15.4vh; height: 24vh;   /* the oval */ border-radius: 50%; background: rgb(var(--v-theme-on-surface)); opacity: 0; }
.ov { position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; overflow: visible; }
.ov path { fill: none; stroke: rgb(var(--v-theme-on-surface)); stroke-width: 2.4vh; stroke-linecap: round; stroke-linejoin: round; stroke-dasharray: 24; stroke-dashoffset: 24; }
@media (prefers-reduced-motion: reduce) { .failed { animation: none; } }
</style>
```

The drop zone — count enter/leave, or the highlight goes dark whenever the file passes over the zone's own icon and
text (25–34 frames per pass measured). The reference's dot grid is part of the look: one `<canvas>`, each dot's size
and alpha a gaussian of its distance to a damped follower (catch-up ≈ .22/frame) of the `dragover` point, faded with
`depth > 0`, off under reduced motion. It measured no long frames.

```vue
<script setup lang="ts">
import { ref } from 'vue'
const emit = defineEmits<{ files: [File[]] }>()
const depth = ref(0), input = ref<HTMLInputElement>()
const isFiles = (e: DragEvent) => !!e.dataTransfer?.types.includes('Files')
const enter = (e: DragEvent) => { if (isFiles(e)) depth.value++ }
const leave = () => { depth.value = Math.max(0, depth.value - 1) }
const drop = (e: DragEvent) => { depth.value = 0; emit('files', [...(e.dataTransfer?.files ?? [])]) }
</script>
<template>
  <div class="zone" :class="{ over: depth > 0 }" @dragenter.prevent="enter" @dragover.prevent @dragleave="leave" @drop.prevent="drop">
    <span class="ic" aria-hidden="true">↑</span>
    <span>{{ depth > 0 ? 'Release to upload' : 'Drop files to upload' }}</span>     <!-- swaps in the first frame -->
    <span>or <button type="button" @click="input?.click()">browse</button></span>  <!-- the keyboard path -->
    <input ref="input" type="file" multiple hidden @change="emit('files', [...input!.files!])">
  </div>
</template>
<style scoped>
.zone { border: 1.5px dashed rgba(var(--v-theme-on-surface), .2); transition: border-color 140ms, background-color 140ms; }
.zone.over { border-style: solid; border-color: rgb(var(--v-theme-primary)); background: rgba(var(--v-theme-primary), .05); }
.ic { transition: translate 180ms var(--ease-out), scale 180ms var(--ease-out); }
.zone.over .ic { translate: 0 -4px; scale: 1.08; }
@media (prefers-reduced-motion: reduce) { .zone.over .ic { translate: none; scale: none; } }
</style>
```

---

## value bubble *(rolling readout + teardrop thumb — `valueBubble`)*

Measured in `assets/micro-interaction-lab/` (`?m=slider`). The reference's proportions: a thick filled bar (≈ 5% of the
element's height) over a faint thin track, a big disc ≈ 3.5× the bar's thickness, and the value in a large outlined box
(thin border, no fill, no shadow) with digits as tall as the disc. With speed the fill becomes a comet: a wedge that
swells from the bar's thickness to the disc's, over up to ¾ of the track. At rest: a plain bar and a disc; the track
fades in. The native range keeps the keyboard, RTL and the accessible value; the box, the fill and the comet are drawn
from the value, 1:1 (Chromium: in RTL the Right arrow
decreases a native range — keep that).

```vue
<!-- components/RollingDigits.vue — only a changed column rolls; 120 ms, starting 45% along; a column that changes
     again before its roll ends snaps. Measured: 0 frames with a readable wrong number, even at 6× CPU throttle. -->
<script setup lang="ts">
import { ref, watch, nextTick } from 'vue'
const props = defineProps<{ value: number }>()
const DUR = 60, START = 0.22   // the reference's full-height roll in real time (its footage runs at 0.22x); starting 22% in keeps 0 stale frames
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
const digits = ref([...String(props.value)]), cols = ref<HTMLElement[]>([]), last: number[] = []
watch(() => props.value, async (v, old) => {
  const s = [...String(v)], prev = digits.value, up = v > old
  digits.value = s; await nextTick()
  if (s.length !== prev.length || reduce) return                // a new column count re-renders at rest
  s.forEach((c, i) => {
    if (c === prev[i]) return
    const col = cols.value[i], [oldEl, curEl] = col.children as unknown as HTMLElement[], t = performance.now()
    oldEl.textContent = prev[i]; [oldEl, curEl].forEach(e => e.getAnimations().forEach(a => a.cancel()))
    if (t - (last[i] ?? -1e9) < DUR) { last[i] = t; oldEl.style.opacity = '0'; return }   // busy: snap, never show a stale digit
    last[i] = t; oldEl.style.opacity = '1'; const g = up ? 1 : -1
    curEl.animate([{ transform: `translateY(${g * 100 * (1 - START)}%)` }, { transform: 'none' }], { duration: DUR * (1 - START / 2), easing: 'cubic-bezier(.2,.8,.2,1)' })
    oldEl.animate([{ transform: `translateY(${-g * 100 * START}%)` }, { transform: `translateY(${-g * 100}%)` }], { duration: DUR, easing: 'cubic-bezier(.2,.8,.2,1)', fill: 'forwards' })
  })
})
</script>
<template>
  <span class="rd" aria-hidden="true">
    <span v-for="(d, i) in digits" :key="`${digits.length}-${i}`" :ref="el => (cols[i] = el as HTMLElement)" class="col"><i class="old" /><i>{{ d }}</i></span>
  </span>
</template>
<style scoped>
.rd { display: inline-flex; font-variant-numeric: tabular-nums; direction: ltr; }
.col { position: relative; width: .62em; height: 1.3em; overflow: hidden; }
.col i { position: absolute; inset: 0; font-style: normal; text-align: center; line-height: 1.3em; }
.col .old { opacity: 0; }
</style>
```

```vue
<!-- components/ValueSlider.vue -->
<script setup lang="ts">
import { ref, computed, onMounted, onBeforeUnmount } from 'vue'
import { useElementSize } from '@vueuse/core'
import RollingDigits from './RollingDigits.vue'
const model = defineModel<number>({ required: true })
const props = withDefaults(defineProps<{ min?: number; max?: number; unit?: string }>(), { min: 0, max: 100, unit: '%' })
const wrap = ref<HTMLElement>(), tail = ref<HTMLElement>(), { width } = useElementSize(wrap)
const shown = ref(false), THUMB = 40, FILL = 10, BUB = 72, PAD = 4   // reference ratios: disc = 4x the bar; box .66 x .39H of a disc .235H
const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches
const rtl = computed(() => (wrap.value ? getComputedStyle(wrap.value).direction === 'rtl' : false))
const x = computed(() => { const f = (model.value - props.min) / (props.max - props.min); return THUMB / 2 + (rtl.value ? 1 - f : f) * (width.value - THUMB) })
const bubble = computed(() => ({ transform: `translateX(${Math.max(BUB / 2 + PAD, Math.min(width.value - BUB / 2 - PAD, x.value)) - BUB / 2}px)` }))
let kb = 0, raf = 0, prevT = 0, lag = 0
// the comet: the fill's thick end TRAILS the thumb through a damped follower (tau 160 ms, measured from how the
// reference's comet decays after the drag stops); the wedge spans thumb..trail, tapering from the bar to the disc
function frame(t: number) {
  const dt = Math.min(64, t - prevT) || 16; prevT = t
  lag += (x.value - lag) * (1 - Math.exp(-dt / 160))
  const lagLen = reduce ? 0 : Math.min(width.value * 0.6, Math.abs(x.value - lag)), dir = x.value >= lag ? 1 : -1
  // ONE black drop with the disc (no rim): the wedge starts at the disc's centre and reaches .6R past its edge before
  // the lag begins, so a decaying comet ends as the reference's short point at rest; over the empty track it tapers to
  // a point, over the fill to the bar's thickness
  const len = lagLen > 0.5 ? lagLen + THUMB * 0.3 : 0
  if (tail.value) {
    tail.value.style.transform = `translateX(${dir > 0 ? x.value - len : x.value}px) scaleX(${len / 100})`
    const a0 = (THUMB - FILL) / 2, a1 = (THUMB + FILL) / 2
    tail.value.style.clipPath = dir > 0 ? `polygon(0 ${a0}px,100% 0,100% ${THUMB}px,0 ${a1}px)` : `polygon(0 0,100% ${THUMB / 2}px,0 ${THUMB}px)`
  }
  raf = requestAnimationFrame(frame)
}
onMounted(() => { lag = x.value; raf = requestAnimationFrame(frame)
  if (!reduce) {   // the reference: the track fades in (130 ms), then a grey disc appears and darkens (260 ms)
    wrap.value!.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 130 })
    wrap.value!.style.setProperty('--thumb', '#b9b9bd'); setTimeout(() => wrap.value!.style.removeProperty('--thumb'), 260) } })
onBeforeUnmount(() => cancelAnimationFrame(raf))
function onKey() { shown.value = true; clearTimeout(kb); kb = window.setTimeout(() => (shown.value = false), 900) }
</script>

<template>
  <div ref="wrap" class="vs">
    <div class="fill" :style="{ transform: `scaleX(${(rtl ? width - x : x) / (width || 1)})` }" />
    <div ref="tail" class="tail" />
    <input v-model.number="model" type="range" :min="min" :max="max" :aria-valuetext="`${model}${unit}`"
           @pointerdown="shown = true" @pointerup="shown = false" @pointercancel="shown = false" @keydown="onKey" @blur="shown = false">
    <output class="bub" :class="{ shown }" :style="bubble" aria-hidden="true"><RollingDigits :value="model" /></output>
  </div>
</template>

<style scoped>
.vs { position: relative; height: 40px; }
input { position: absolute; inset: 0; width: 100%; margin: 0; background: none; -webkit-appearance: none; appearance: none; }
input::-webkit-slider-runnable-track { height: 5px; border-radius: 3px; background: rgba(var(--v-theme-on-surface), .1); }   /* the faint thin track */
input::-webkit-slider-thumb { -webkit-appearance: none; width: 40px; height: 40px; margin-top: -17.5px; border-radius: 50%; border: 0; box-shadow: none; background: var(--thumb, rgb(var(--v-theme-on-surface))); transition: background-color 260ms; }   /* no rim: disc + comet read as one drop */
input::-moz-range-thumb { width: 40px; height: 40px; border: 0; border-radius: 50%; background: rgb(var(--v-theme-on-surface)); }
.fill { position: absolute; inset-inline: 0; top: 14.5px; height: 11px; border-radius: 6px; background: rgb(var(--v-theme-on-surface)); transform-origin: left center; z-index: 1; pointer-events: none; }   /* the thick bar */
:dir(rtl) .fill { transform-origin: right center; }
.tail { position: absolute; left: 0; top: 0; width: 100px; height: 40px; background: rgb(var(--v-theme-on-surface)); transform-origin: 0 0; z-index: 1; pointer-events: none; }
input { z-index: 2; }   /* the native thumb sits on the drawn fill and comet */
.bub { position: absolute; left: 0; bottom: calc(100% + 22px); min-width: 72px; height: 66px; padding: 0 12px; display: grid; place-items: center; border-radius: 14px;
       font-size: 34px; font-weight: 450; background: transparent; border: 2px solid rgba(var(--v-theme-on-surface), .2);   /* outlined: no fill, no shadow */
       pointer-events: none; opacity: 0; scale: .6; transform-origin: 50% 100%;
       transition: opacity 100ms var(--ease-in), scale 100ms var(--ease-in); }                        /* out: 100 ms */
.bub.shown { opacity: 1; scale: 1; transition: opacity 120ms var(--ease-out), scale 140ms var(--ease-out); }   /* in: no overshoot (high-frequency) */
@media (prefers-reduced-motion: reduce) { .bub { scale: 1; } }
</style>
```

> The bubble's `transform` follows the value with **no transition** (a follower left it 9–60 px off the thumb); the pop
> lives on `scale`/`opacity`, so the two never fight. Plain text instead of `RollingDigits` is the fallback for
> reduced motion and for values that can change faster than the eye.

---

## slide-to-confirm *(a deliberate commit: pay, send, go live)*

Hold-to-confirm's sibling for actions that are deliberate rather than destructive. The puck follows the finger **1:1** (it is the value under the finger, SKILL principle 10). Past the end it rubber-bands. Releasing short of 85% **snaps back fast**, and releasing past it commits and hands off to `success-morph`. Drag mechanics (pointer capture, one pointer, friction at the bounds) are `dragInertia`'s; this adds the commit rule and the non-drag path.

```ts
// useSlideToConfirm.ts: call from onMounted with the root element
export function slideToConfirm(root: HTMLElement, onConfirm: () => void, { threshold = 0.85 } = {}) {
  const puck = root.querySelector<HTMLElement>('.puck')!, trail = root.querySelector<HTMLElement>('.trail')!
  const max = root.clientWidth - puck.offsetWidth - 8, dir = getComputedStyle(root).direction === 'rtl' ? -1 : 1
  let id: number | null = null, x0 = 0, x = 0, moved = false, armed = false, done = false
  const set = (v: number) => { x = v; puck.style.transform = `translateX(${v * dir}px)`; trail.style.width = `${v + 56}px` }
  const confirm = () => { done = true; set(max); root.classList.add('done'); onConfirm() }
  puck.addEventListener('pointerdown', e => {
    if (done || id !== null) return; id = e.pointerId; x0 = e.clientX; moved = false
    puck.setPointerCapture(id); root.classList.remove('back')
  })
  puck.addEventListener('pointermove', e => {
    if (e.pointerId !== id) return
    const raw = (e.clientX - x0) * dir; if (Math.abs(raw) > 4) moved = true
    const past = raw - max
    set(Math.max(0, past > 0 ? max + past * 0.35 : raw))           // 1:1, rubber-band past the end
  })
  const up = (e: PointerEvent) => {
    if (e.pointerId !== id) return; id = null
    if (!moved) return                                              // a tap: the click handler owns it
    if (x >= max * threshold) confirm()
    else { root.classList.add('back'); set(0) }                     // snap back: you changed your mind
  }
  puck.addEventListener('pointerup', up); puck.addEventListener('pointercancel', up)
  puck.addEventListener('click', () => {                            // keyboard + single-tap path: two presses
    if (moved) { moved = false; return }                            // the click that ends a drag
    if (done) return
    if (armed) return confirm()
    armed = true; root.dataset.armed = ''                           // label: "Press again to pay"
    setTimeout(() => { if (!done) { armed = false; delete root.dataset.armed } }, 3000)
  })
}
```

```css
.slide { position: relative; width: 280px; height: 56px; border-radius: 28px; overflow: hidden; touch-action: none; user-select: none; }
.slide .trail { position: absolute; inset-block: 0; inset-inline-start: 0; width: 56px; border-radius: 28px; background: rgb(var(--v-theme-success)); }
.slide .puck  { position: absolute; top: 4px; inset-inline-start: 4px; width: 48px; height: 48px; border-radius: 50%; }
.slide.back .puck, .slide.back .trail { transition: transform 200ms var(--ease-out), width 200ms var(--ease-out); } /* the SNAP-BACK only */
@media (prefers-reduced-motion: reduce) { .slide.back .puck, .slide.back .trail { transition: none; } }
```

- **Distance commits, velocity does not.** This deliberately breaks `dragInertia`'s flick rule: a payment must never go through on an accidental throw.
- **The puck is a `<button>`**, so Enter/Space and a plain tap reach the same two-press path (WCAG 2.5.7: dragging needs a single-pointer alternative). The label reads "Press again to pay" while armed, and disarms after 3 s.
- **RTL:** distance is measured from the inline-start edge and the transform sign flips; the trail uses `inset-inline-start`, so it needs no mirroring.
- **Never transition the puck during the drag**, only on `.back`. A transition while following the finger makes it lag behind (principle 10).
- Pairs with liquid merge (`techniques.md` §6) when the pill should swallow the puck on commit.
- Measured 2026-12-07, headless Chromium, on exactly this code:
  - releasing at 50% returned to 0 within about 80 ms;
  - dragging 400 px against a 224 px track resisted to 286 px;
  - tap-tap, Enter-Enter, and Enter after an abandoned drag all confirmed;
  - in RTL, dragging toward the inline end confirmed and the wrong direction did nothing.

---

## `livePulse` *(a loop that means "live right now")*

Ambient class — read the four ambient rules in `decision-map.md` first. The loop is bound to the state with `v-if`, so it stops the moment the state does.

```vue
<template>
  <span class="live" :class="{ on: isLive }">
    <span class="dot" />
    <span v-if="isLive" class="ring" />
  </span>
</template>
<style scoped>
.live { position: relative; display: inline-grid; place-items: center; width: 10px; height: 10px; }
.dot  { width: 8px; height: 8px; border-radius: 50%; background: rgba(var(--v-theme-on-surface), 0.38); }
.live.on .dot { background: rgb(var(--v-theme-success)); }
.ring { position: absolute; inset: 0; border-radius: 50%; background: rgb(var(--v-theme-success));
        animation: live-ring 1.8s var(--ease-out) infinite; pointer-events: none; }
@keyframes live-ring { from { transform: scale(1); opacity: 0.5; } to { transform: scale(2.6); opacity: 0; } }
@media (prefers-reduced-motion: reduce) { .ring { display: none; } }   /* the green dot still says "live" */
</style>
```
> The ring is a *separate* element that scales — never pulse the dot's own `box-shadow` (paints every frame) or `width` (layout). The colour change on `.dot` is the real cue; the ring only adds "now".

---

## `attentionSheen` *(a bounded first-look sweep)*

A light band crosses the control a few times and then the control is still for good. This is the useful core of the "shimmer button" — with the infinite loop removed.

```vue
<template>
  <v-btn class="sheen" :class="{ armed }" @click="armed = false">Finish setup</v-btn>
</template>
<style scoped>
.sheen { position: relative; overflow: hidden; }
.sheen.armed::after { content: ''; position: absolute; inset: 0; pointer-events: none;
  background: linear-gradient(105deg, transparent 35%, rgba(255,255,255,0.35) 50%, transparent 65%);
  transform: translateX(-100%);
  animation: sheen 1.2s var(--ease-in-out) 600ms 3 forwards; }   /* 3 runs, then rests off-screen */
@keyframes sheen { to { transform: translateX(100%); } }
:dir(rtl) .sheen.armed::after { animation-direction: reverse; }    /* sweep with the reading direction */
@media (prefers-reduced-motion: reduce) { .sheen.armed::after { display: none; } }
</style>
```
> Where `armed` comes from is the actual design decision: it should be a real "not done yet" state (setup incomplete, feature unseen), persisted so the sheen doesn't re-arm on every visit. A sheen that greets the user every time is a nag.

---

## `themeReveal` *(View Transitions API — circle from the toggle)*

The browser snapshots old and new pages; you animate one `clip-path` on the new snapshot. Zero-dep.

```ts
import { nextTick } from 'vue'
import { useTheme } from 'vuetify'
import { EASE } from '@/composables/useMotionTokens'

// composable — useTheme() needs a component setup context, so call this from setup
export function useThemeReveal() {
  const theme = useTheme()
  return async function toggleTheme(e: MouseEvent) {
  const next = theme.global.current.value.dark ? 'light' : 'dark'
  const apply = async () => { theme.global.name.value = next; await nextTick() }   // Vuetify ≥3.8: theme.change(next)

  if (!document.startViewTransition || matchMedia('(prefers-reduced-motion: reduce)').matches) {
    return apply()                                    // instant swap — no fake fallback
  }
  const { left, top, width, height } = (e.currentTarget as HTMLElement).getBoundingClientRect()
  const x = left + width / 2, y = top + height / 2
  const r = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y))   // farthest corner

  const vt = document.startViewTransition(apply)
  await vt.ready
  document.documentElement.animate(
    { clipPath: [`circle(0px at ${x}px ${y}px)`, `circle(${r}px at ${x}px ${y}px)`] },
    { duration: 420, easing: EASE.inOut, pseudoElement: '::view-transition-new(root)' })
  }
}
```
```css
/* global, not scoped — turn off the default cross-fade so only the circle shows */
::view-transition-old(root), ::view-transition-new(root) { animation: none; mix-blend-mode: normal; }
```
> Coordinates come from `getBoundingClientRect`, so they're already right under RTL — don't flip them. The callback **must** await `nextTick()`: the browser takes the "new" snapshot when the callback's promise resolves, and Vue hasn't flushed the theme class until then. If the theme is also persisted (cookie / storage), do that inside `apply` too, so a reload mid-transition can't disagree.

---

## Vuetify specifics worth knowing

**Menus and dialogs should grow from their activator, not the viewport centre.** Vuetify supports this directly — set `origin` and use a scale transition, and the overlay reads as *coming from the thing you clicked* (law 1, causality) instead of appearing from nowhere:

```vue
<v-menu origin="top left" transition="scale-transition">…</v-menu>
<v-dialog origin="center center" transition="scale-transition">…</v-dialog>
```

**Tooltips: zero the delay once one is already open.** The first tooltip should wait; moving along a row of icons should not re-pay that wait each time. Share a flag across the group and drop `open-delay` to `0` while any of them is open:

```vue
<v-tooltip :open-delay="anyTooltipOpen ? 0 : 600" @update:model-value="v => anyTooltipOpen = v">
```
This is the single biggest perceived-speed win on an icon toolbar, and it costs one shared boolean.

**An entrance keyframe with `fill-mode: both` (or `forwards`) silently kills later `transform` hovers.** The filled final keyframe keeps applying `transform` after the animation ends, and animation values beat normal declarations — so `.card:hover { transform: translateY(-4px) }` never shows on anything that entered with a `revUp … both` reveal. Animate only `opacity` in the fill, end with `animation-fill-mode: backwards`, animate a wrapper instead of the hovered element, or put the lift on the `translate` property while the keyframe uses `transform`.

**Enter states without JS: `@starting-style`.** For an element that appears via `display`/`v-if`/popover, a CSS transition can start from a declared state instead of needing a keyframe or a `requestAnimationFrame` class toggle (Chrome 117+, Safari 17.5+, Firefox 129+; older browsers just skip the transition):

```css
.panel { transition: opacity .2s var(--ease-out), translate .2s var(--ease-out); }
@starting-style { .panel { opacity: 0; translate: 0 8px; } }
```

Inside a Vuetify `<v-*-transition>` keep Vuetify's classes; this is for plain elements. *(From [emilkowalski/skills](https://github.com/emilkowalski/skills) `emil-design-eng`, MIT.)*

---

## Verifying web motion

**Run the bundled harness first** — it mechanically checks everything on the skill's checklist that doesn't require human judgement:

```bash
node ~/agent-skills/skills/animate/scripts/verify-motion.mjs \
  --url http://localhost:8080/your-page \
  --selector ".the-animated-element" \
  --trigger ".the-button-that-starts-it" \
  --pw <dir containing a playwright install>     # e.g. this project: storage/playwright
```

It asserts: the combo fires at all · starts within ~100ms (law 5) · animates only compositor properties (principle 9 — it will name any layout-triggering property you animated) · settles rather than spinning forever · survives a mid-flight retrigger without restarting from zero (principle 6) · and under `prefers-reduced-motion`, that positional travel is **dropped** while a colour/opacity **cue survives** (principle 7). Checks that don't apply are reported as SKIP rather than a hollow pass. **Ambient loops (`livePulse`) fail "settles" by design** — run the harness with the live state switched *off* and confirm the ring is gone, which is the property that actually matters.

> Two gotchas it already handles, both of which cost real time to rediscover: `waitUntil: 'networkidle'` **never fires against a Vite dev server** (the HMR websocket holds the connection open — use `domcontentloaded`), and `waitForSelector` defaults to `state: 'visible'`, so a zero-size marker element times out (use `state: 'attached'`).

For anything the harness can't express, capture frames by hand. The two levers that turn "screenshot a blur" into a real check:

```ts
// 1. Freeze mid-state — slow EVERYTHING ~10–25× so a still frame lands inside the motion.
await page.addStyleTag({ content: `*, *::before, *::after {
  animation-duration: 4000ms !important; animation-delay: 0ms !important;
  transition-duration: 4000ms !important; transition-delay: 0ms !important; }` })
await trigger()                       // click / hover / mount the target
await page.waitForTimeout(800)        // ~mid-flight at the slowed rate
await page.screenshot({ path: 'mid.png' })   // check transform-origin, travel direction (incl. RTL), the secondary reaction firing

// 2. Exercise the reduced-motion branch — confirm the state still reads with transforms dropped.
await page.emulateMedia({ reducedMotion: 'reduce' })
await trigger()
await page.screenshot({ path: 'reduced.png' }) // the value/color/icon cue must still change — never "nothing happened"

// 3. RTL — confirm horizontal travel mirrors (and real-coordinate travel does NOT double-flip).
await page.emulateMedia(/* set dir=rtl on <html> via addStyleTag/evaluate */)
```

Check from the frames: smoothness, correct transform-origin, secondary reaction fires, RTL direction, reduced-motion still communicates the change. Animate `transform`/`opacity` only. **You still cannot judge *feel* (snappiness, jank on real hardware, the Nth-repeat) from frames — hand that to the user per the workflow's verification split.**
