# Bottom navigation — which bar, and when

The tab bar is the most-tapped control in a phone app: hundreds of taps a day. A default grey
full-width bar is a missed chance; a theatrical one that slows navigation is worse. Pick the bar
from the app's world and its users. The motion for each style lives in
`../../animate/reference/nav-bars.md`.

## House default: the floating pill, not the fixed bar

- **Floating pill**: inset 12–16 px from the sides, `16 px + safe-area` from the bottom, full
  radius, house glass or solid surface, 3–5 destinations. This is the default. The full-width
  fixed bar is used only when the platform or the kit forces it, and that needs a reason in the PR.
- Content scrolls **under** the pill. Reserve the pill height + gap + safe area as bottom padding
  on every scroller, so the last row and its action are never hidden (see `break-ui`: a
  sticky/fixed element covering content).
- Targets ≥ 48 dp / 44 pt per item, even when the pill looks slim.
- **Labels on every item, always.** A bar where only the active tab names itself leaves the
  user guessing what the other icons open; the user rejected that (the expanding label) for
  exactly this reason. Icon-only is allowed only for ≤ 3 universal icons (home, search,
  profile) in a consumer app, never in a work tool.
- Hide on scroll-down and show on scroll-up only for content feeds. Never hide it in a task flow
  (checkout, a form, a till).
- The keyboard hides the pill. It must not ride above the keyboard.
- **The pill lives on phones only.** At tablet width and up, the same destinations move to a
  `NavigationRail` / side rail (per the layout table in `SKILL.md` step 1). A pill stretched
  across an 11" screen is the stretched-phone layout.
- **Nothing shows below or around the floating pill.** Content that scrolls under it reappears
  in the gap beneath it (a half-hidden card button under the nav reads as broken). Put a scrim
  behind the pill: page background colour, opaque from the screen bottom to the pill's centre,
  fading out ~24 dp above its top (above a raised centre button too); it never takes taps.
- A badge (count, dot) sits on the icon's top-end corner, from server data, and never moves the
  layout. It is a **fixed size** (16 dp high, 10–11 sp bold, 2 dp ring in the bar colour, capped
  at `99+`) and does **not** scale with OS text size: a `99+` that grows to cover the icon and
  crowd the next slot is a defect. Labels may scale only up to a cap (~1.3×) so every name stays
  whole; never ellipsize a tab label.
- No bottom bar at all for single-task tools (a till, a scanner, a kiosk) or with ≥ 6
  destinations. Use a rail, or a "More" sheet for the tail.

## Pick the style from the app's world

The signature can come from what the app *is*. Offer 2–3 that fit, with your pick first, during
the design step, and never ship a themed bar the user did not choose.

| Style | What it does | Fits | Avoid when |
|---|---|---|---|
| **Travelling indicator** | Every item shows icon + label; a tinted pill glides to the active one | the default for business, finance, commerce, ops, anything with domain-specific tabs | never wrong; just plain |
| **Expanding label** | Active item grows into a tinted pill with icon + label; the others stay icons only | rarely: 3 universal icons in a consumer app | the inactive tabs need names (almost always); rejected as a default |
| **Floating notch** | Active icon lifts out of the bar into a circle; the bar carves a notch under it | food, delivery, commerce, where one destination is the hero | the hero changes every tap and the notch never rests |
| **Gooey split** | Active dot stretches like gum toward the new tab and snaps | playful consumer: desserts, kids, social | finance, health, ops (reads as unserious) |
| **Sticker** | Active item is a tilted sticker that peels off and presses down on the new tab | journals, notes, creative, personal photo apps | dense business apps |
| **Route / next stop** | The bar is a line with stations; a small vehicle drives to the active stop | transit, delivery tracking, logistics, driver apps | tabs that are not a sequence and the metaphor confuses |
| **Mascot hop** | The brand mascot leaps to the active tab with a landing ripple | gamified learning, habit, kids, with a real mascot | there is no mascot, or users tap it 300×/day at work |
| **Spotlight** | No colour fills; a soft light cone sweeps to the active icon | dark, content-first media: cinema, video, photo | light themes (a cone on white is invisible) |
| **Liquid glass** | A refractive lens slides between icons and magnifies what is under it | music, media and lifestyle over rich imagery; iOS-style apps | low-end Android or web without the GPU path; flat text-only screens |

## Rules for any style

- **Navigation never waits for decoration.** The page switches on tap-down. The bar's motion
  (glide, gum, train, hop) plays alongside it, ≤ 300 ms (decorative tails ≤ 450 ms), and can
  be interrupted: a second tap mid-flight retargets.
- **The style must work in RTL** (the train drives the other way, the gum stretches to the
  start side) and with reduce-motion (a plain cross-fade of the active state).
- Work tools used all shift (POS, driver, warehouse) get the travelling indicator with every
  label visible, plus a raised centre action when one action is the hero. The playful styles are for consumer apps.
- One signature per app. The bar, the hero and the loading state should come from the same
  world, not from three unrelated gimmicks.
