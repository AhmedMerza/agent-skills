# House style — warm editorial glass

The complete default look for a **new** app, or one with no deliberate kit or tokens of its own.
It does not need a user-supplied reference. An app that already has a consistent system keeps it
only when the `design` Critique says "keep it"; a consistent but weak system gets this look on
each newly built page (page-scoped tokens) plus a "needs your yes" for the global change. The starter in the `design` skill is the canonical implementation; copy it
instead of improvising from framework defaults.

| Layer | starter source |
| --- | --- |
| Vue palettes + component defaults | `../../design/reference/starter/vue/house.js` |
| Vue tokens, radii, surfaces and component skin | `../../design/reference/starter/vue/tokens.css` |
| Vue entrance, travelling navigation and theme reveal | `../../design/reference/starter/vue/entrance.js` |
| Flutter theme + component defaults | `../../design/reference/starter/flutter/house_theme.dart` |
| Flutter surfaces and entrance widgets | `../../design/reference/starter/flutter/house_widgets.dart` |


## The look in one paragraph

Warm paper in light mode and warm deep glass in dark; near-white, mostly solid working surfaces
with a fine inset rim and long soft shadow; translucent blur only in persistent chrome, drawers and
overlays. Controls are rounded rectangles (12–14px), cards 20–24px, campaign media 24–26px, and only
chips, avatars and floating mobile navigation are full pills. One teal accent (`#0b7a73` light,
`#3cc2b5` dark) carries selection and consequence. One variable sans does hierarchy by weight,
figures are tabular, real imagery is structural, and operational pages are composed for their job
rather than poured into identical cards.

## Rules that make glass work (these are what separate it from glass-as-slop)

1. **Tokens first.** Glass fills, rims, lines, text tones and shadows are CSS custom properties keyed
   on `.v-theme--light` / `.v-theme--dark` — Vuetify theme colours can't carry alpha. No literal
   `rgba()`/hex in pages; a page full of literal values cannot follow the system when the theme changes.
2. **One backdrop, one blur value.** The gradient lives once, on a fixed layer behind the app
   (`.v-application::before`), never per section. One `--blur` token.
3. **Contrast against the worst backdrop pixel**, not against the token. Light glass at ~22% white
   lets the backdrop decide legibility: measure text on the lightest and darkest spot behind a card.
   Small accent-coloured text uses a contrast-fixed `--accent-text`, never the raw accent (the reference app's
   `#7367F0` is 3.8:1 on light glass — fine as a fill, too low for text). **The same goes for every
   status tone**: each has a bright for fills/dots and a per-theme *text* tone (web: `--house-good-text #1f6b3a`,
   `--house-warn-text #7a5200`, `--house-bad-text #a03324` on light). Bright amber/green/cyan text on light glass
   measured 1.1–1.8:1 in an ops admin app — a fixed "not theme-dependent" status palette is the bug.
   Keep the backdrop's darkest stop light enough that text tones still clear 4.5:1 over it.
4. **Blur is for surfaces, not rows.** Cards, bars, sheets, dialogs. Never per table row or list
   item, and drop to a solid surface (`--solid`) inside long tables, scroll-heavy lists and on
   `prefers-reduced-transparency`. Blur on hundreds of elements is a frame-rate bug on low-end phones.
   **Even one live blur over scrolling content is expensive on Android.** Measured on a Galaxy A16
   (90 Hz, profile build, 2026-11-12): an ops admin app with Glass rasterised at 27–38 ms per frame
   (27–37 fps, ~100% janky); the same list with Glass off ran at 12.9 ms (77 fps). On mobile, prefer a
   **pre-blurred static backdrop** (blur the gradient or photo once, as an image) and tinted
   translucent fills with no `BackdropFilter`; keep a live blur only where content truly scrolls
   under a bar *and* the device can afford it (gate by a measured tier or a setting). Full-screen
   `ShaderMask`/`saveLayer` fades cost a further ~3–4 ms per frame. **A Glass change is not done until
   it is profiled on a mid-range Android** (profile build, `Flutter.Frame` or `gfxinfo` p50/p90,
   Glass on vs off) and the numbers are in the MR.
5. **No glass on glass.** A card inside a card uses a well (`--well`) or nothing, never a second blur.
   A **solid** surface (sheet, dialog) gives its children a solid sub-palette (`--well`, `--line`):
   glass card tokens (22% fill, white rim) inside a solid sheet have no visible edge.
6. **Use radius to express role.** Buttons, fields and desktop navigation use 12–14px rounded
   rectangles. Status chips, avatars, compact toggles and the floating mobile navigation may be
   pills. Containers use the card scale; nested radius = outer minus padding. Making every control
   a pill erases hierarchy and reads like a generic component demo.
7. **Tones mean something.** Lime = success, coral = danger, sky = info. Never decorative. **Zero
   values are neutral ink** — "0 failed" in red is a false alarm. A **non-zero** count keeps its
   category hue in that hue's per-theme *text* tone (dark green, dark cyan…), so it is both
   colourful and readable; don't flatten healthy counts to black (users read an all-ink stat grid
   as "colour removed" — an ops admin app, 2026-11-12). Red/amber are reserved for exceptions; a running
   total (4,843 done) is context and can stay ink. One meaning per hue across the app.
   Every glass value — rim, blur, radius, shadow, scrim — is a token; a literal `sigma: 11` or
   `BoxShadow(color: Colors.black…)` in a widget is drift.
8. **Shadows are soft and tinted** (`--shadow`, `--shadow-pop`); the primary button may carry a faint
   accent glow — one, and nowhere else.

## Type

- One stack serving both locales: a Latin variable sans first, then an Arabic family limited to the
  Arabic `unicode-range` (the reference app: Urbanist → IBM Plex Sans Arabic → system). Self-host both.
- Body 14px / 500 / 1.45; card title 15/600; captions 11–12.5; page titles clamp(28px, …, 38px)/600
  with slight negative tracking (Latin only — never track Arabic).
- `font-variant-numeric: tabular-nums` on every number, KPI, price and table column.
- Arabic needs looser line-height than Latin at the same size when text is clamped (see `break-ui`).

## Vuetify defaults (author once, in `defaults.ts`)

`VBtn { rounded: 'lg' }`, `VChip { rounded: 'pill' }`, `VCard { rounded: 'xl', elevation: 0 }`
(the skin draws the surface, not elevation), fields `variant: 'outlined'`, density comfortable,
one outline icon set. Set it
here rather than per component so pages can't drift.

## Proportions (measured from the user's reference sites, 2026-11-14)

Use when there is no sibling screen to match. Four sites the user picked share these.
- **Type:** one variable sans, hierarchy by weight (500/600/700) inside a 12–18px range plus one
  big title: body 14/1.45 w500 (16 on content-heavy screens); page title ~37px/600/1.04,
  −0.025em, 28px at ≤834; card title 15–18/600–700; KPI value 22–26/600; labels 12–12.5;
  badges 11/700; tabular numerals on every figure.
- **Surfaces:** no CSS borders — a 1px inset ring (ink ~8% light / white rim dark) plus a long
  negative-spread shadow (`0 22–30px 44–60px -30px`). Real blur only on top bar, tab bar and
  overlays; cards fake glass with an alpha gradient (blur is a frame-rate cost — see the Glass
  rules above). Overlays are opaque.
- **Radii:** buttons and desktop selection 12–14; chips/avatars/mobile nav 999; cards 20–24;
  campaign cards and modals/drawers 26–28; fields 14; media
  inside a card = card radius − card padding.
- **Spacing:** grid gap 16 (10–12 on phones); card padding 18–24; page gutter 20–32 desktop,
  14–18 tablet, 12–14 phone.
- **Controls:** buttons 40–44 (primary CTA up to 52); chips 34–36; inputs 42–48; icon buttons
  36–52 with 17–22px icons; raise touch targets to ≥44 with `(pointer: coarse)`, not by width.
- **Layout:** content grid 4 columns at 1440, 2–3 at 834, 1–2 at 390, more at ultra-wide (below); KPI tiles ~320–340 × 135–140,
  four across on desktop; on phones one card with the lead number and the rest in a row
  ([Key figures](screen-patterns.md#key-figures--the-format-follows-the-question)); 4–5 tiles above the fold on desktop. Phone nav is a
  floating bottom pill (~64–66 high, ~10px from the edges); tablet uses a 60–80px icon rail.
- **Ultra-wide (≥1920; check at 2560×1440):** a desktop layout designed at 1440 must fill a wide
  screen with content, not margin. The user, 2026-11-19: "in ultra wide screen it becomes a lot of
  empty spaces which is bad".
  - Cap the *reading measure* (~75ch for copy), not the page. Page shells cap at ~1920–2200 or
    not at all; the ground, full-bleed bands and hero imagery run to the edges.
  - Grids add columns, never stretch tiles: `repeat(auto-fill, minmax(<min>, 1fr))`, so product
    grids run 5–6 columns at 1920 and 6–8 at 2560, with each tile within ±15% of its 1440 size.
  - Back-office: sidebar fixed, content fluid. At ≥1920 a dashboard gains a column (a side panel
    such as latest orders or activity) rather than stretching its chart and cards.
  - Fails: more than 25% of the 2560 width is empty side margin on a content page; a sparse row of
    cards with a long blank tail; a small filter card alone in a tall empty column.
- **Media:** product/photo cards 4:5 or 16:11, image 41–48% of the card height; on phones a
  horizontal card with a ~104px square thumb; hero/banner up to ~45–50% of viewport height.
  Real photos with explicit width/height and `object-fit: cover` — a fallback icon in a photo
  slot reads as broken.
- **Colour:** near-monochrome surfaces; colour is reserved for data and for the consequence of an
  action; status = saturated text on a 13–17% tint of the same hue.

## Composition — never a generic card dump

- Start with the question the page answers, then choose devices that answer it. Equal rounded cards
  are not a layout strategy.
- Commerce/catalogue pages are image-led: consistent portrait product crops, name, variant, price,
  stock and action stay semantically attached. Orders show product thumbnails in the piece summary.
- Operational dashboards begin with four readable KPIs, then a trend, ranking, recent work and
  exceptions. Colour explains data or urgency; it does not decorate every panel.
- Use one asymmetric editorial or feature moment where imagery belongs, balanced by calm working
  lists. Glass belongs to persistent chrome and depth moments, not every row.
- Empty image slots receive a deliberate placeholder with the same crop and tone. A generic icon in
  a product-photo slot reads as broken.

## Motion

Owned by the `animate` skill — its `reference/motion-system.md` is the house motion system, and
every built surface gets it. The house entrance is one shared composable, not per-page code —
see animate's "Page entrance" section.

## Accent variants (same system, different mood)

Token swaps only — the rules above don't change. Pick one per product; contrast-check the
light-mode text tone of each. A new consumer app whose subject has a colour of its own (a pool, sleep,
food) uses that for ground and accent instead of a row here: in blind one-change pairs, all eight AI
votes preferred pool blue to cream and teal on a swimming app.

| Variant | Light bg / text / accent | Dark bg / accent | Surface |
| --- | --- | --- | --- |
| Teal editorial (default) | `#f4f1ea` / `#1b1a17` / `#0b7a73` | `#171412` / `#3cc2b5` | solid work surfaces, glass chrome |
| Terracotta (warm, retail; not for screens that show late, failed or error states: too close to the status red) | `#e7e0d6` / `#1d1a16` / `#ad4622` | `#1c1916` / `#f0a07a` | glass over a photo |
| Navy pastel (ops, stock) | `#e8ecf6` / `#121a2e` / plum `#8e2a6b` | `#0a1222` / `#e3a9cf` | glass, pastel status gradients |
| Violet glass | `#E9ECE7` / ink / `#7367F0` | `#111513` / `#7367F0` | glass |
| Mono (ERP, dense) | `#efefec` / `#111` / black primary | `#0b0b0b` / white primary | glass cards, solid drawer |
