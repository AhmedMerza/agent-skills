# Bottom-nav motion recipes

Which style to use and the bar's structure: `../../ui-polish/reference/bottom-navigation.md`.
Here is how each one moves. Every recipe holds to these rules:

- One persistent indicator that is **retargeted**, never destroyed and recreated.
- Spring on the travel, the page switches on tap-down, mirrored in RTL.
- Reduce-motion collapses the motion to an active-state cross-fade.

| Style | Motion | Flutter | Web (Vue) |
|---|---|---|---|
| Expanding label | The active pill's width springs (stiff, slight overshoot) while the label fades and slides in 60 ms behind it; the old one collapses at the same time, so the total width stays constant | Per item `AnimatedContainer` + `AnimatedSize`, label in `AnimatedOpacity`; spring via `SpringSimulation` on a shared controller | `grid-template-columns` transition, or GSAP `Flip` on the pill; label `clip-path` reveal |
| Floating notch | The circle lifts (`translateY -12..-16`, scale 1.08) and arcs to the new x; the bar's notch path follows its x with a softer spring so it trails slightly | `CustomPainter` bar path with the notch at an animated x; the circle is a `Positioned` on the same controller | SVG path `d` morph (GSAP MorphSVG or a computed path), circle on the same tween |
| Gooey split | Two blobs: the head travels and the tail follows late, joined by a metaball neck that thins and snaps; a small overshoot on arrival | `CustomPainter` with two circles + a bezier neck whose width is `f(distance)`; or blur + threshold `ColorFilter` | SVG `feGaussianBlur` + `feColorMatrix` alpha threshold ("goo" filter) on the indicator layer only |
| Sticker | The old sticker lifts (scale 1.1, shadow grows, rotate ±6°), travels, then presses down (scale 0.96 → 1, shadow snaps tight); a small peel skew at lift-off | `Transform` (rotate/scale) + animated `BoxShadow`; peel = a brief `Matrix4` skew | GSAP timeline: lift → travel → press, `filter: drop-shadow` |
| Route / next stop | The line is drawn; a vehicle drives along it with ease-in-out and a tiny bounce on stopping; the station dot pulses once; the line behind it fills with the active colour | `CustomPainter` line + vehicle sprite on an x tween; dot pulse = scale tween | SVG line + `stroke-dashoffset` fill; vehicle on GSAP `x` |
| Mascot hop | A parabolic arc (x linear, y ease-out up / ease-in down), squash on landing, 1–2 expanding ripple rings | Rive/Lottie mascot, or a sprite on two curves; ripples = scaling circles with fading opacity | the same with GSAP (`motionPath` or two tweens) + CSS ripple rings |
| Spotlight | A radial/conic light cone slides to the new icon with a soft spring; the active icon brightens and nothing gets a colour fill | `CustomPainter` radial gradient at an animated x, `BlendMode.plus` | `radial-gradient` on a pseudo-element, x via a CSS variable tweened by GSAP |
| Liquid glass | A lens with refraction slides between icons and magnifies them (1.15–1.25) as it passes; the edge highlight follows | `BackdropFilter` + `FragmentShader` for refraction and magnification; fall back to blur + scale on low-end devices | `backdrop-filter` + SVG `feDisplacementMap` (Chromium); Safari/Firefox fall back to a frosted pill with icon scale |

Verify with the motion pass (`../../app-teardown/motion-pass.sh` / `flutter/motion_pass.dart`)
using rapid taps across all tabs. The indicator must retarget mid-flight with no jump, and a
frame-time check on the cheapest target device must show no long frames from the shader styles.
