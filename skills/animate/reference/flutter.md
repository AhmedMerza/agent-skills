# Flutter motion recipes

Built-in first (`AnimationController`, implicit widgets, `TweenAnimationBuilder`, `Hero`). `flutter_animate` recipes below apply only to repos that already use it and don't run `LeakTesting.enable()` — version 4.5.2 leaks an animation object per effect and leaves pending timers from `delay`, failing leak-checked suites (measured on a sibling Flutter app, 2026-11-12). Adapt widget names to the real tree. Honor reduced motion:

```dart
final reduce = MediaQuery.of(context).disableAnimations; // true → keep fades, drop big travel
```

## Shared curve tokens

```dart
const easeOut    = Cubic(0.23, 1, 0.32, 1);     // enters, feedback
const easeInOut  = Cubic(0.77, 0, 0.175, 1);     // on-screen movement
const overshoot  = Curves.easeOutBack;           // settle past then back
const bouncy     = Curves.elasticOut;            // use sparingly
const fastSlow   = Curves.fastOutSlowIn;
```

Spring (real physics) via `SpringSimulation`:
```dart
final spring = SpringDescription(mass: 1, stiffness: 300, damping: 20);
controller.animateWith(SpringSimulation(spring, 0, 1, 0));
```

### RTL (this app is bilingual ar/en — get the direction right)

Same rule as web: **vertical travel and scale are direction-agnostic — leave them alone.** Only **horizontal (X-axis) travel** flips under RTL — side drawers, `slideX` slide-ins, directional page/route transitions. Wrong-way motion reads as broken, not unstyled.

```dart
final rtl = Directionality.of(context) == TextDirection.rtl;  // honors inherited dir
final sx  = rtl ? -1.0 : 1.0;
// flutter_animate: multiply the X begin by the sign
widget.animate().slideX(begin: 0.2 * sx, end: 0, curve: easeOut);
// manual Offset travel: flip the dx only
final travel = Offset(24 * sx, 0);
```

Two things to prefer over manual sign-flipping where you can:
- **Logical layout primitives** — `AlignmentDirectional`, `EdgeInsetsDirectional`, `PositionedDirectional`. If the widget is placed with these, it mirrors automatically and implicit-animated motion between two logical positions inherits the correct direction with no `sx`.
- **Real-coordinate travel is already correct.** Don't flip offsets computed from `localToGlobal()` (e.g. the fly-to-cart overlay below) or `Hero` — those are in screen space and point the right way in RTL. A manual flip *breaks* them. The `sx` flip is only for *hardcoded* X begins/offsets.

---

## press-release  *(scale down on press, spring back)*

```dart
class Pressable extends StatefulWidget {
  final Widget child; final VoidCallback onTap;
  const Pressable({super.key, required this.child, required this.onTap});
  @override State<Pressable> createState() => _PressableState();
}
class _PressableState extends State<Pressable> {
  double _scale = 1;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTapDown: (_) => setState(() => _scale = 0.96),
    onTapUp:   (_) => setState(() => _scale = 1),
    onTapCancel: () => setState(() => _scale = 1),
    onTap: widget.onTap,
    child: AnimatedScale(
      scale: _scale,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutBack, // overshoot on release
      child: widget.child,
    ),
  );
}
```

---

## fly-to-target  *(add-to-cart)*

**RTL-safe as written** — `Hero` mirrors automatically, and the overlay travel uses real `localToGlobal()` coords, so the arc already points the right way; don't add an `sx` flip.

Two options:

**Across routes / shared element → `Hero`** (free physical travel):
```dart
// source and destination both wrap the item:
Hero(tag: 'product-$id', child: ProductThumb());
// pushing the cart route animates the thumb along a real arc automatically.
```

**Same screen → overlay travel** (clone flies to the cart icon, then badge pops):
```dart
Future<void> flyToCart(BuildContext context, GlobalKey sourceKey, GlobalKey cartKey, Widget ghost) async {
  if (MediaQuery.of(context).disableAnimations) { _bumpCart(); return; }
  final overlay = Overlay.of(context);
  final sBox = sourceKey.currentContext!.findRenderObject() as RenderBox;
  final cBox = cartKey.currentContext!.findRenderObject() as RenderBox;
  final start = sBox.localToGlobal(Offset.zero);
  final end = cBox.localToGlobal(cBox.size.center(Offset.zero));

  final ctrl = AnimationController(vsync: Navigator.of(context), duration: const Duration(milliseconds: 600));
  late OverlayEntry entry;
  entry = OverlayEntry(builder: (_) {
    final t = CurvedAnimation(parent: ctrl, curve: easeInOut);
    return AnimatedBuilder(animation: t, builder: (_, __) {
      final p = Offset.lerp(start, end - const Offset(0, 60) * (1 - t.value), Curves.easeOut.transform(t.value))!; // arc
      return Positioned(
        left: p.dx, top: p.dy,
        child: Opacity(opacity: 1 - t.value * 0.6,
          child: Transform.scale(scale: 1 - t.value * 0.75, child: ghost)),
      );
    });
  });
  overlay.insert(entry);
  await ctrl.forward();
  entry.remove(); ctrl.dispose();
  _bumpCart(); // secondary reaction
}
```
`_bumpCart()` runs the **count-up + badge-pop** below.

---

## success-morph  *(button → spinner → check)*

With `flutter_animate`:
```dart
enum BtnState { idle, loading, done }
// ...
AnimatedSwitcher(
  duration: const Duration(milliseconds: 220),
  transitionBuilder: (c, a) => ScaleTransition(
    scale: Tween(begin: 0.8, end: 1.0).animate(CurvedAnimation(parent: a, curve: easeOut)),
    child: FadeTransition(opacity: a, child: c)),
  child: switch (state) {
    BtnState.idle    => const Text('Submit', key: ValueKey('i')),
    BtnState.loading => const SizedBox(key: ValueKey('l'), width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
    BtnState.done    => const Icon(Icons.check, key: ValueKey('d'), color: Colors.white)
                          .animate().scale(curve: Curves.easeOutBack, duration: 320.ms),
  },
)
```
For a *drawing* check, use `flutter_animate`'s `.custom()` over a `CustomPaint` that strokes the path by `value`, or the `simple_animations` package.

---

## list-stagger + reorder slide

Stagger on build with `flutter_animate`:
```dart
ListView(children: [
  for (final (i, item) in items.indexed)
    Tile(item).animate().fadeIn(delay: (i * 45).ms, duration: 300.ms)
                        .slideY(begin: 0.15, end: 0, curve: easeOut),
])
```
Physical reorder/insert/remove → `AnimatedList` (items slide via `SizeTransition`/`SlideTransition`), or `ReorderableListView` for drag. For implicit list diffing with motion, the `animated_list_plus` / `implicitly_animated_reorderable_list` packages give FLIP-like slides.

RTL: the `slideY` enter above is direction-agnostic. Only if you switch to a horizontal `slideX` enter, or hand a horizontal `Offset` to an `AnimatedList` `SlideTransition`, do you flip the X begin with `sx` per the RTL section.

---

## skeleton-to-content

```dart
AnimatedSwitcher(
  duration: const Duration(milliseconds: 260),
  child: loading
    ? const SkeletonCard(key: ValueKey('s'))                 // shimmer via flutter_animate .shimmer()
    : RealCard(key: const ValueKey('c'), data: data)
        .animate().fadeIn(duration: 260.ms).blurXY(begin: 6, end: 0), // blur bridges the swap
)
```
Skeleton shimmer: `SkeletonCard().animate(onPlay: (c) => c.repeat()).shimmer(duration: 1100.ms)`.

---

## toast-snackbar  *(same-edge spring)*

Custom `SnackBar` content, or an overlay entry:
```dart
content.animate().slideY(begin: 1, end: 0, curve: Curves.easeOutBack, duration: 360.ms)
                 .fadeIn(duration: 200.ms);
// on dismiss: reverse with easeOut, faster (220.ms) — same edge.
// RTL: slideY is direction-agnostic — fine as-is. If you enter from a side edge
// instead (slideX), multiply begin by `sx` per the RTL section above.
```
Built-in `SnackBar` already animates; override `animation`/`behavior: SnackBarBehavior.floating` and wrap content for the spring.

---

## count-up + badge-pop

```dart
// roll the number
TweenAnimationBuilder<double>(
  tween: Tween(begin: prev.toDouble(), end: value.toDouble()),
  duration: const Duration(milliseconds: 500), curve: easeOut,
  builder: (_, v, __) => Text(v.round().toString(),
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),  // stops width jitter while rolling
)
// punch the badge whenever value changes (key off value):
Badge(...).animate(key: ValueKey(value)).scale(
  begin: const Offset(1,1), end: const Offset(1.3,1.3),
  curve: Curves.easeOutBack, duration: 150.ms).then().scale(
  begin: const Offset(1.3,1.3), end: const Offset(1,1), duration: 150.ms);
```
Add `HapticFeedback.lightImpact()` on the change — Flutter's secondary-reaction superpower.

---

## like-burst

```dart
GestureDetector(
  onTap: () { setState(() => liked = !liked); if (liked) { _ring(); HapticFeedback.lightImpact(); } },
  child: Stack(alignment: Alignment.center, children: [
    if (showRing) _Ring(),  // expanding fading circle via animate().scale().fadeOut()
    Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? Colors.red : Colors.grey)
        .animate(target: liked ? 1 : 0).scaleXY(end: 1.2, curve: Curves.easeOutBack, duration: 260.ms),
  ]),
)
// _Ring(): Container(decoration: BoxDecoration(border: ...)).animate()
//   .scaleXY(begin: 0.4, end: 1.8, curve: easeOut, duration: 420.ms).fadeOut();
```

---

## live-pulse  *(loops only while live)*

Ambient class — read the ambient rules in `decision-map.md` first.
```dart
Stack(alignment: Alignment.center, children: [
  if (isLive && !MediaQuery.disableAnimationsOf(context))
    Container(width: 8, height: 8, decoration: BoxDecoration(color: Colors.green, shape: BoxShape.circle))
        .animate(onPlay: (c) => c.repeat())
        .scaleXY(begin: 1, end: 2.6, curve: easeOut, duration: 1800.ms)
        .fadeOut(begin: 0.5, curve: easeOut, duration: 1800.ms),
  Container(width: 8, height: 8, decoration: BoxDecoration(
      color: isLive ? Colors.green : Colors.grey, shape: BoxShape.circle)),   // the real cue
])
```
The `if (isLive ...)` removes the ring widget, which disposes its controller — the loop can't outlive the state.

`attention-sheen` and `theme-reveal` are web-first: on Flutter, a bounded sheen is a `ShaderMask` + `.animate().shimmer()` with `onPlay: (c) => c.repeat(count: 3)`; a circular theme reveal needs a screenshot + `ClipPath` layer and isn't worth hand-rolling for most apps.

---

## Continuous drivers — the damped follower  *(build this FIRST)*

Same primitive as web (decision-map law 9): scroll/drag/pointer never binds 1:1 to a rendered value. Build once, reuse for every continuous driver.

```dart
import 'dart:math' as math;
import 'package:flutter/scheduler.dart';

/// catchUp: fraction of remaining distance closed per 60fps frame. 0.08–0.15 is the working range.
/// epsilon: how close counts as arrived, IN THE CALLER'S UNITS. 0.01 is sub-pixel for logical
///          pixels; pass 1e-4 for a normalized 0..1 driver like scroll progress.
class DampedValue {
  DampedValue(TickerProvider vsync, {double initial = 0, this.catchUp = 0.1, this.epsilon = 0.01})
      : value = ValueNotifier(initial), _target = initial, _current = initial {
    _ticker = vsync.createTicker(_tick)..start();
  }

  final double catchUp;
  final double epsilon;
  final ValueNotifier<double> value;   // watch this with ValueListenableBuilder
  double velocity = 0;                 // free by-product — feeds velocity-derived blur
  bool reduce = false;                 // set from MediaQuery.of(context).disableAnimations

  double _target, _current;
  late final Ticker _ticker;
  Duration _last = Duration.zero;

  set target(double v) => _target = v;

  void _tick(Duration now) {
    final dt = ((now - _last).inMicroseconds / 1000.0).clamp(0.0, 64.0); // clamp: backgrounded app must not teleport
    _last = now;
    if (reduce) {                                    // law 12: UNBIND, don't shorten
      _current = _target; velocity = 0;
    } else {
      final delta = _target - _current;
      if (delta.abs() < epsilon) {
        _current = _target; velocity = 0;                                // land exactly, stop burning frames
      } else {
        final step = delta * (1 - math.pow(1 - catchUp, dt / 16.67));    // frame-rate independent (120Hz devices)
        _current += step;
        // velocity is the DISPLACEMENT THIS FRAME, normalized to 60fps — NOT the remaining
        // distance, which is ~1/catchUp larger and pins any velocity-derived effect at its clamp.
        velocity = step * (16.67 / dt);
      }
    }
    value.value = _current;
  }

  void dispose() { _ticker.dispose(); value.dispose(); }
}
```

### `scrollScrub` — scroll drives a reveal

```dart
// in a State with SingleTickerProviderStateMixin
late final _damped = DampedValue(this, catchUp: 0.1, epsilon: 1e-4);  // 0..1 driver → tighter epsilon
final _scroll = ScrollController();

@override void initState() {
  super.initState();
  _scroll.addListener(() {
    final max = _scroll.position.maxScrollExtent;
    _damped.target = max <= 0 ? 0 : (_scroll.offset / max).clamp(0.0, 1.0);
  });
}
@override void didChangeDependencies() {
  super.didChangeDependencies();
  _damped.reduce = MediaQuery.of(context).disableAnimations;   // law 12
}
@override void dispose() { _damped.dispose(); _scroll.dispose(); super.dispose(); }

// law 10: a pure function of current position — scrubs backwards correctly, no one-shot state
ValueListenableBuilder<double>(
  valueListenable: _damped.value,
  builder: (_, t, child) => Opacity(
    opacity: 0.4 + t * 0.6,
    child: Transform.translate(offset: Offset(0, (1 - t) * 40), 
      child: Transform.scale(scale: 0.96 + t * 0.04, child: child)),
  ),
  child: const HeavySubtree(),   // passed as `child` so it is NOT rebuilt every frame
)
```

> **Pass the subtree as `child:`, not inside the builder.** The builder runs every frame; anything constructed in there is rebuilt 60–120×/sec. This is the single most common way a Flutter scrub effect becomes a jank source.
> **No `Curve` anywhere on a scrubbed value** (law 11) — a curve maps *time*→progress and the user owns time here. The shaping is `catchUp`.

### `pointerParallax` — desktop/web only, and that's a design decision

```dart
// There is no pointer on touch. Do NOT ship a degraded version — render the settled state.
final hasPointer = {TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}
    .contains(Theme.of(context).platform) || kIsWeb;

MouseRegion(
  onHover: (e) {
    final size = MediaQuery.of(context).size;
    const maxTravel = 12.0;                       // the clamp is NOT optional
    final nx = (e.position.dx / size.width  - 0.5) * 2;
    _dx.target = (nx * maxTravel * depth).clamp(-maxTravel, maxTravel);   // depth: 0 = pinned, 1 = foreground
  },
  child: ValueListenableBuilder<double>(
    valueListenable: _dx.value,
    builder: (_, x, child) => Transform.translate(offset: Offset(x, 0), child: child),
    child: layer,
  ),
)
```

> **RTL:** derived from **real pointer coordinates**, so it's already correct — do not apply the `sx` flip (same rule as `fly-to-target`/`Hero`).
> **Two-config springs** (`techniques.md` §3): the `catchUp` above is the *follow* regime. An entrance settle wants its own, stiffer config — typically a `SpringSimulation` with higher stiffness. One config cannot serve both.
> On touch-primary builds this whole widget should not exist. Gate it, don't tune it down.

### Velocity-derived blur, free from the follower

```dart
import 'dart:ui' as ui;
// techniques.md §2 — blur reads as SPEED: 0 at rest, clamped at the top.
final sigma = math.min(_damped.velocity.abs() * 0.6, 12.0);
ImageFiltered(
  imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
  child: child,
)
```
> Blur is a real render-pass cost on mobile GPUs — spend it on **one** widget, never inside a `ListView`. When `sigma` reaches 0, drop the `ImageFiltered` wrapper entirely rather than leaving a zero-blur filter in the tree.

---

## `momentumSnap` + `depthOverlay` — one spring that keeps its velocity *(inspired by Emil Kowalski's apple-design skill)*

The physics are the same as web (decision map; measured in `assets/fluid-gesture-lab/`). In Flutter both are an unbounded `AnimationController` driven by `animateWith(SpringSimulation(...))`. Retargeting passes the controller's own `velocity`, and a release passes the finger's.

```dart
SpringDescription springOf(double response, [double ratio = 1]) => SpringDescription.withDampingRatio(
    mass: 1, stiffness: math.pow(2 * math.pi / response, 2).toDouble(), ratio: ratio);

const decay = 0.993;                                   // per ms, as on web
const tau = decay / (1 - decay) / 1000;                // s ≈ .142: projected = pos + v·tau
final snapSpring = springOf(math.pi * tau);            // coasts like the projection; only the rounding adds force
```

**`momentumSnap`**: a carousel drawn from one offset (`Transform.translate(offset: Offset(-dir * pos.value, 0))` over a `Row`, or each item positioned from `pos.value`).

```dart
late final pos = AnimationController.unbounded(vsync: this);   // value = offset in px; item i rests at i * pitch

GestureDetector(
  onHorizontalDragStart: (_) => pos.stop(),                     // catch mid-flight: it stops under the finger
  onHorizontalDragUpdate: (d) => pos.value -= dir * d.primaryDelta!,   // 1:1; dir = -1 under TextDirection.rtl
  onHorizontalDragEnd: (DragEndDetails d) {
    final v = -dir * d.velocity.pixelsPerSecond.dx;              // the finger's velocity, content units, px/s
    final i = ((pos.value + v * tau) / pitch).round().clamp(0, count - 1);   // nearest to the PROJECTION
    if (MediaQuery.of(context).disableAnimations) { pos.value = i * pitch; return; }
    pos.animateWith(SpringSimulation(snapSpring, pos.value, i * pitch, v));  // seeded: no stall at release
  },
  child: ...,
)
```
Flutter's `VelocityTracker` already fits the recent samples and returns zero when the pointer stopped before lifting, so `DragEndDetails.velocity` needs no 60 ms rule. Add rubber-banding in `onHorizontalDragUpdate` past the ends (`max + ex·120/(120+ex)`). Buttons retarget with `SpringSimulation(snapSpring, pos.value, target, pos.velocity)`. **Inside a scrollable,** do the same in a `ScrollPhysics` subclass: override `createBallisticSimulation` to round `position.pixels + velocity * tau` to the item and return `ScrollSpringSimulation(snapSpring, position.pixels, target, velocity)`. `PageScrollPhysics` never moves more than one page per flick.

**`depthOverlay`**: one controller value `p` drives the page, scrim and sheet. On iOS-styled apps, check `showCupertinoSheet` (Flutter 3.29+) first, because it already recedes the previous route. Hand-roll it when you need the spring, a custom sheet, or interruption that keeps velocity.

```dart
late final p = AnimationController.unbounded(vsync: this);     // 0 closed … 1 open
final openSpring = springOf(.45), closeSpring = springOf(.32), fadeSpring = springOf(.18);

void setOpen(bool open, {double? velocity}) {
  final reduce = MediaQuery.of(context).disableAnimations;
  p.animateWith(SpringSimulation(reduce ? fadeSpring : open ? openSpring : closeSpring,
      p.value, open ? 1 : 0, velocity ?? p.velocity));         // p.velocity: a close mid-open reverses, no jump
}
// drag-to-dismiss on the sheet: p.value -= d.primaryDelta! / sheetH; on end,
// setOpen(p.value - d.velocity.pixelsPerSecond.dy / sheetH * tau > .5, velocity: -d.velocity.pixelsPerSecond.dy / sheetH)

AnimatedBuilder(animation: p, builder: (context, _) {
  final q = p.value.clamp(0.0, 1.0), reduce = MediaQuery.of(context).disableAnimations;
  return Stack(children: [
    const ColoredBox(color: Colors.black, child: SizedBox.expand()),   // shows as a rim when the page shrinks
    Transform.translate(offset: Offset(0, reduce ? 0 : 12 * q),
      child: Transform.scale(scale: reduce ? 1 : 1 - .06 * q, alignment: Alignment.topCenter,
        child: ClipRRect(borderRadius: BorderRadius.circular(reduce ? 0 : radius + 6 * q), child: page))),
    IgnorePointer(ignoring: q == 0, child: GestureDetector(onTap: () => setOpen(false),
      child: ColoredBox(color: Colors.black.withValues(alpha: .38 * q), child: const SizedBox.expand()))),
    Align(alignment: Alignment.bottomCenter, child: Transform.translate(
      offset: Offset(0, reduce ? 0 : (1 - p.value) * (sheetH + 40)),
      child: Opacity(opacity: reduce ? q : 1, child: sheet))),
  ]);
})
```
Dispose both controllers. The page stays critically damped (ratio 1), because a receding page that bounces past .94 reads as a glitch. Put the sheet in a `Semantics(scopesRoute: true, ...)` and give the scrim a dismiss label. Verify with `matchesGoldenFile` at `p` = 0, .5 and 1, plus a widget test that calls `setOpen(false)` halfway and checks `p.value` never jumps between pumps.

## Text segmentation + stagger order  *(techniques.md §1)*

```dart
enum Order { forward, reverse, centreOut, random }

/// Stagger index → delay rank. Order encodes WHERE the change came from (law 1).
int rank(int i, int n, Order order) => switch (order) {
  Order.reverse   => n - 1 - i,
  Order.centreOut => (i - (n - 1) / 2).abs().round(),
  Order.random    => (i * 2654435761) % n,        // deterministic — stable across rebuilds
  Order.forward   => i,
};
```
```dart
// Split by WORD (see the RTL warning below before reaching for characters).
final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

Semantics(                     // the split text is unreadable to TalkBack/VoiceOver — expose the intact string
  label: text,
  child: ExcludeSemantics(
    child: Wrap(children: [
      for (final (i, w) in words.indexed)
        Text('$w ').animate()
          .fadeIn(delay: (rank(i, words.length, order) * 45).ms, duration: 380.ms)
          .slideY(begin: 0.25, end: 0, curve: easeOut),
    ]),
  ),
)
```

> **Never split Arabic by character.** `text.characters` gives correct grapheme clusters (always prefer it over `split('')`, which mangles emoji and combining marks) — but putting each glyph in its own `Text` widget **breaks cursive shaping**, because each widget is shaped in isolation with no joining context, and each becomes its own bidi run so the right-to-left order scrambles too. Measured on the web side of this same bilingual app: a four-word Arabic welcome line rendered +22% wider split per character (321.5px → 392.7px) with visibly disconnected, mis-ordered glyphs; split per word the delta was 0.0px. Flutter shapes text per-widget the same way, so the failure carries over. Per-character is a rendering bug in `ar`, not a style choice — split by word or line.
> Gate on `MediaQuery.of(context).disableAnimations` — render the whole string at once, no stagger.
> Budget the **total** span: 40 words × 45ms is 1800ms before the last one lands. Law 2 applies to the last piece, not the first.

---

## Entrance timing: opacity apart from travel, beats from the screen opening

The measured detail/list rule in `motion-system.md`, in Flutter. Give the entrance widget an
optional fade duration so opacity finishes before the travel does. Snapshot its timing when it
starts: a parent that rebuilds with a recomputed delay must not remap an entrance that is already
running.
```dart
// in the entrance State: late final _delay = widget.delay, _fade = widget.fadeDuration;
final total = _delay + _duration;
final start = _delay.inMicroseconds / total.inMicroseconds;
final travel = Interval(start, 1, curve: Curves.easeOutCubic);           // 450 ms, 28 px
final fade = Interval(start, ((_delay + _fade).inMicroseconds / total.inMicroseconds)
    .clamp(start, 1.0), curve: Curves.easeOut);                          // 180 ms
```
Count beats from when the screen opened (a `Stopwatch` started in `initState`), and shift the
loaded part of the sequence by however late the data arrived:
```dart
Duration at(int beatMs) => Duration(milliseconds: math.max(0, beatMs - opened.elapsedMilliseconds));
// late = arrivedMs - firstDataBeat; each loaded beat += max(0, late)
```
Draw-ins (a `TweenAnimationBuilder` fill or line) wait by stretching the duration and starting an
`Interval` at `delay / (delay + draw)`, which needs no `Timer` and leaves none pending in tests.

## Verifying Flutter motion
Hot-reload and screenshot, drive via `flutter test` golden frames, or describe the curve/duration choices and confirm against the tokens above. Prefer implicit widgets (`AnimatedScale/Opacity/Switcher`) and `Transform`/`Opacity` over rebuilding layout; gate big travel behind `disableAnimations`.

**Re-trigger test: interruptibility can't be judged from code.** For every motion the user can trigger again mid-flight (a tab bounce, an error shake, a toggle, an expander), write a widget test. Trigger it, `pump` halfway through, trigger it again, then `pump(16ms)` twice. Read the animated value (`tester.widget<Transform>(…)`, or the controller through a test key) on each frame, and assert the step across the re-trigger is no bigger than the steps before it. The usual failure is `controller.forward(from: 0)` on every trigger: the value snaps back to its start. Fix it with `forward()` (it retargets from the current value), or restart only when `!controller.isAnimating`. A one-shot draw-in that only plays on mount needs no test.
