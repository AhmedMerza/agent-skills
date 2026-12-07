# Vue 3 / Vuetify motion recipes

Zero-dependency by default (WAAPI + CSS + Vue `<Transition>`). Where real spring physics or auto-FLIP helps, an optional lib is noted. Adapt selectors/refs to the real component. All examples assume `<script setup lang="ts">`.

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

  const anim = clone.animate(
    [
      { transform: 'translate(0,0) scale(1)', opacity: 1, offset: 0 },
      { transform: `translate(${dx * 0.5}px, ${dy * 0.5 - 60}px) scale(0.7)`, opacity: 1, offset: 0.6 }, // arc up
      { transform: `translate(${dx}px, ${dy}px) scale(0.25)`, opacity: 0.4, offset: 1 },
    ],
    { duration: DUR.fly, easing: EASE.inOut, fill: 'forwards' },
  )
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
function onAdd(e: MouseEvent) {
  flyToTarget(e.currentTarget as HTMLElement, cartIcon.value!, { reduce: reduce.value })
  cartCount.value++ // bump count; count-up combo can animate the number
}
```

---

## success-morph  *(button → spinner → self-drawing check)*

```vue
<script setup lang="ts">
import { ref } from 'vue'
type S = 'idle' | 'loading' | 'done'
const state = ref<S>('idle')
async function submit() {
  state.value = 'loading'
  try { await doThing(); state.value = 'done'; setTimeout(() => state.value = 'idle', 1600) }
  catch { state.value = 'idle' }
}
</script>

<template>
  <button class="morph-btn" :data-state="state" :disabled="state !== 'idle'" @click="submit">
    <Transition name="swap" mode="out-in">
      <span v-if="state === 'idle'" key="i"><slot>Submit</slot></span>
      <span v-else-if="state === 'loading'" key="l" class="spinner" />
      <svg v-else key="d" class="check" viewBox="0 0 24 24"><path d="M4 12 l5 5 L20 7" /></svg>
    </Transition>
  </button>
</template>

<style scoped>
.morph-btn { transition: background-color 240ms ease, transform var(--dur-release) var(--ease-overshoot); }
.morph-btn[data-state="done"] { background: rgb(var(--v-theme-success)); }
.swap-enter-active, .swap-leave-active { transition: opacity 160ms ease, transform 160ms var(--ease-out); }
.swap-enter-from { opacity: 0; transform: scale(0.8); }
.swap-leave-to   { opacity: 0; transform: scale(0.8); }
.spinner { width: 18px; height: 18px; border: 2px solid #fff6; border-top-color: #fff; border-radius: 50%; animation: spin 0.6s linear infinite; }
@keyframes spin { to { transform: rotate(360deg); } }
.check path { fill: none; stroke: #fff; stroke-width: 2.5; stroke-linecap: round; stroke-linejoin: round;
  stroke-dasharray: 24; stroke-dashoffset: 24; animation: draw var(--dur-travel) var(--ease-out) forwards; }
@keyframes draw { to { stroke-dashoffset: 0; } }
@media (prefers-reduced-motion: reduce) { .check path { animation: none; stroke-dashoffset: 0; } .swap-enter-from,.swap-leave-to { transform: none; } }
</style>
```

---

## list-stagger + FLIP  *(enter staggered; reorder/delete slides physically)*

Vue's `<TransitionGroup>` gives FLIP **for free** via `*-move`.

```vue
<template>
  <TransitionGroup name="stg" tag="div" class="list">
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

> **`by: 'char'` is LTR-only — gate it on locale. This is measured, not theoretical.** Arabic is cursive and contextually shaped, and per-character `inline-block` spans break it twice over: each letter falls back to its **isolated form** (joins vanish) and each span becomes its own **bidi run** (right-to-left order scrambles). Measured in Chrome against this app: `مرحبا بكم في أوريم` is **321.5px** intact vs **392.7px** split per character — +22%, visibly disconnected and mis-ordered. Split **per word** it measured 321.5px, a 0.0px delta. So `'word'`/`'line'` are safe in `ar`; `'char'` is a rendering bug there, not a style regression. `Intl.Segmenter` with `granularity: 'grapheme'` at least keeps combining marks and emoji intact — plain `[...str]` or `.split('')` does not.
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

## hold-to-confirm *(destructive actions, without a modal)*

A press-and-hold that fills to confirm. Replaces a confirm dialog for destructive-but-recoverable actions, and the physics do the persuading: **filling is slow and linear** (you're deciding), **release snaps back fast** (you changed your mind, and the UI should agree instantly).

```vue
<script setup lang="ts">
const held = ref(false)
let timer: number | undefined
const start = () => { held.value = true; timer = window.setTimeout(doDelete, 2000) }
const cancel = () => { held.value = false; clearTimeout(timer) }
</script>

<template>
  <button class="hold" :class="{ held }" @pointerdown="start" @pointerup="cancel" @pointerleave="cancel">
    <span class="fill" />Hold to delete
  </button>
</template>

<style scoped>
.fill { position: absolute; inset: 0; background: rgb(var(--v-theme-error));
        clip-path: inset(0 100% 0 0);                     /* empty */
        transition: clip-path 200ms var(--ease-out); }    /* the SNAP-BACK */
.hold.held .fill { clip-path: inset(0 0 0 0);
                   transition: clip-path 2000ms linear; } /* the FILL — linear, deliberate */
@media (prefers-reduced-motion: reduce) { .fill { transition: none; } }
</style>
```

> **Linear is correct here** — the one place the skill's no-linear rule doesn't apply. This is a progress readout, not a UI transition; easing it would misrepresent how much time is left. Tone is destructive, so per the tone rule there is no overshoot anywhere in this combo.
> Under reduced motion keep the mechanism (the hold still works, the fill just jumps) — never fall back to deleting on a single click.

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
