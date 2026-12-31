# Screen patterns — answer the question with a picture, not a paragraph

A data screen exists to answer one question ("where is this order", "what runs out first", "what
do I do next"). Generic agent screens answer it with a table of fields or a block of text. The
screens worth copying answer it with a **visual device per fact**, backed by data the API shapes
for that device. Pick the archetype, use its devices, and hand the backend the contract in
[data-for-visuals.md](data-for-visuals.md).

Patterns distilled from studying commercial admin templates (codeandchill: Kerfa, Tavola, Cadra,
Fitlo). Reuse the ideas, never their code or assets.

## Suggest mode — tell the user before they ask

Whenever you **open** a data page you are not changing (web or Flutter), scan what it shows as
text and **propose** the upgrades in this shape, at most 5, biggest win first. Suggest; don't
restyle a page the user didn't ask you to change.

On a page you are **building or changing**, this is not a suggestion: apply the lookup below to
every field the page shows, and apply [Every number is a door](#every-number-is-a-door). List any
device you could not build (data missing) in the API contract table, not as a "later".

> **Visual upgrades for `<page>`** — the question this page answers: *"…"*
> | Now (text) | Show instead | Tells the user at a glance | Data needed | API has it? |
> | --- | --- | --- | --- | --- |
> | `Qty: 2` | stock meter with par tick, red/amber/green | "running low" without reading | `on_hand`, `par_level`, `severity` | `on_hand` only — add `par_level` |
> | `Status: in_transit` | order stepper, date under each step | where it is and how long each step took | `stages[]`, `status_history[]` | status only |

### Editing an existing page — do the ask, then say what would make the page better

An edit adds its one button and leaves a crowded page crowded, because nobody looked at the whole.
So on **every design edit to an existing page**, finish what was asked, then look at the rendered page
as its main reader would, at the width they use, and check it against
[key figures](#key-figures--the-format-follows-the-question),
[working lists on a phone](#working-lists-on-a-phone-ops-dispatch-support) and
[action hierarchy](#action-hierarchy-and-ergonomics-all-screens). End the reply with **at most three**
improvements, biggest win first:

> Done: added the Export button. This page could also be better:
> 1. **Filters take 3 rows, so 2 orders fit on a phone.** Fold them into one button with a count.
> 2. **"Late" looks like every other number.** Put it first.
>
> Want me to do either?

- **Suggest, don't apply.** Moving, folding, removing or reordering what people use daily waits for a
  yes. Showing a field with a better device in place is still applied, as in Suggest mode above.
- **Each one names something seen or measured** (rows visible, taps, what is hidden) and what the
  reader gains. "Could look more modern" is not a suggestion.
- **Silence is a good result.** Nothing real to say, or the edit is a typo, copy or colour fix: say
  nothing about the page.
- **A declined idea stays declined.** Read the app's *Declined ideas* first; when the user says no, add
  a line there (idea, date, their reason). It lives in the app's `DESIGN.md`, or in
  `docs/design-decisions.md` when there is none: never create a `DESIGN.md` just for this, because its
  presence means the app has a chosen identity. Raise an idea again only if the reason no longer holds,
  and say so.
- **A big change is shown, not described:** a before and after picture of the real page, then the ask.
- **No user in the conversation** (a delegated task): put the list in the PR/MR description or the
  report to the lead, never in the code.

### Field → device (the lookup)

| The data is… | Don't show | Show |
| --- | --- | --- |
| a quantity with a target, limit or par (stock, capacity, credit, quota, drivers on shift) | `12` / `12 of 30` | **threshold meter**, colour by server severity, tick at the target |
| a status in an ordered flow (order, shipment, onboarding, approval) | a status word or dropdown | **stage stepper** with dates; in a list row, a mini stepper or "3 of 5" ring |
| a status with no order (active, blocked, failed) | plain text | **status pill** (dot + tint) |
| money paid vs owed, used vs left | two numbers | **split well**: both figures over one bar |
| a percentage or completion | `67%` | **ring or bar** with the number inside/beside it |
| a deadline, ETA, expiry, run-out | a timestamp | **words for time** ("late by 2 days", "runs out tonight"), tinted by urgency |
| a trend or history | a column of numbers | **sparkline** (real series) + delta vs last period |
| a share of a whole (by category, stage, channel) | a totals table | **segmented bar** or ribbon with legend |
| shares where each part has its own count and amount (revenue by plan, orders by channel) | a plan / accounts / amount table | **labelled share bars**: one row per part, name at the start, "42 accounts · $51.4K · 61%" at the end, a thin bar under it, biggest first |
| movements that add up to a net (new / expansion / contraction / churn, stock in and out, cash in and out) | a table with a +/− column | **waterfall bars**: one bar per movement, height by size, a signed value label coloured by direction ("+$9.2K" green, "−$2.2K" red), then a muted **net** bar labelled "vs last period"; each bar starts where the previous one ended, and the net bar's top equals the last running total (check it with the numbers) |
| 2–4 short facts about one thing (distance, time, traffic; items, weight, total) | one run-on line "Label: value · Label: value" | **stat columns**: small label above, large value below, thin dividers between; colour only a value that carries a state ("Light" in green) |
| a count of related things (items, people, attachments) | `4 items` | "Oak chair **+3**", avatar stack, thumbnails |
| a person or customer | a name column | **avatar mark** + name |
| a remainder, headroom or not-yet part (rest of a pay period, capacity left, forecast) | a second number or plain track | **hatched segment** after the solid done part; hatch means "not yet / remaining" everywhere in the app |
| one value that is the point of a series (the anomaly, the current period, the worst) | all marks the same colour | **one mark in the accent**, the rest muted, labelled with its value and why it is highlighted |
| a row's state in a history or ledger (paid, scheduled, failed) | a status word at the end | **status glyph in a tinted circle** leading the row (✓ paid, 🕐 scheduled), word underneath |
| a date in a list (birthday, due, slot) | plain text | **date chip** + relative words ("in 9 weeks") |
| a category or type | a word | **colour-dot chip** or icon tile |
| a yes/no | "Yes"/"No" | icon or toggle, coloured only when it matters |
| a location or route | an address string | mini map or route line (only if location is the question) |
| a from → to pair (pickup and drop-off, origin and destination) | two "Label: value" lines side by side | **vertical route**: a start marker and an end marker joined by a line, small label above each value, Edit as one action for the pair |
| a choice among a few options that differ in price or trade-off (ride type, plan, delivery speed) | a radio-button table | **selectable cards**: icon tile, name, one secondary line merging the other columns ("4 min away · 1–4 passengers"), price at the end; the whole card is the hit target, the chosen one gets an outline and tint, and the primary button names the choice and price and updates with it ("Book Standard · $12.40") |
| long free text (notes, descriptions) | the full paragraph | a one-line summary + expand |
| a link, phone number or code the reader must act on, buried in a description | the raw string in the paragraph | **pull it out, near the top**: the action as a button ("Join video call"), the fallback right under it ("Join by phone", number and PIN, copy icon); remove it from the paragraph |
| the thing to do next | a generic "Save" | **value-carrying action** ("Record balance $4,611") |

### Key figures — the format follows the question

A row of identical cards (big number, tiny grey "▲2.4%") makes every metric look like the same
kind of fact, so the reader has to work out what each one is telling them. Decide the question each
card answers, give it that question's format, and print the question as a small muted line at the
foot of the card ("Are we on track?"), so a reader scans the questions to find their card.

| The card answers | Show |
| --- | --- |
| How many right now? | the value large with its freshness ("as of today, 09:00"); its comparison stays quiet (a total, a capacity or last period in small text), not a delta chip |
| Is it getting better? | the delta with arrow and sign, the period named ("↑ 12% vs last week"), coloured by whether this direction is good for *this* metric (more tickets is bad) — never a bare "▲2.4%" |
| What is the trend? | a sparkline of the real series, last point marked (draw the dot outside a `preserveAspectRatio="none"` SVG, or it squashes to an oval) |
| Will we hit the goal? | a progress bar with "76% of $50K · 12 days left"; amber or red when the pace misses |
| Are we meeting the standard (SLA, limit)? | a bar against a threshold tick, a status chip ("Below SLA"), and the standard in words under it ("SLA requires 99.9%") |
| What is the mix? | a segmented bar with a legend in % ("Open 40% · Pending 25% · Done 35%") |

Mixed formats share one grid of equal-height cards; the label, the number's size and its position
stay identical in every card, so the row still reads as one set.

**Who opens the page picks the lead number.** Name that person and the question they arrive with.
- "How are we doing?" (owner, manager, vendor): lead with the number, its change and one small chart.
- "What needs me?" (dispatcher, support): lead with the exceptions; a growth trend helps them fix nothing.
- "What do I do next?" (driver, picker): lead with the next task, no key figures above it.
- Two kinds of reader on one page: lead for the one who opens it most, and give the other an overview.

On a phone the lead is one card: the big number with its change and chart, then the other key figures
in a small row inside the same card. All stay visible; never put them behind a swipe (a carousel
showing "48 orders" hides "3 late"). With no trend to lead, the whole card is that one row: three
numbers, problems first ("3 Late | 2 No driver | 31/48 Delivered").

**A comparison must be fair, and must earn its place.**
- Add one only if it would change what the reader does. At most one chart per card; the other
  figures' history opens on tap.
- **A small note under a figure appears only when the figure is unusual or needs action.** On a normal
  day it is gone, so when it shows it means "look here". Never a note that says nothing ("so far").
- **Never show the same total twice:** "31/48 Delivered" replaces a separate "48 Orders" beside it.
- A day still in progress compares with the **same time of day**, never with a finished day.
- Where weekdays differ, compare with a **usual** one (average of the last four same weekdays), not
  a single day that may have been a holiday or a promotion. Name it: "↑ 12% vs a usual Thursday".
  Drop or relabel it when the past weeks are not usual (Ramadan, Eid, sales season, a new branch).
- A bad count that grows with volume (late, failed, returned) is judged by its **rate**: when it is above
  usual the card says "3 · usually 1", and the detail says "6% late, usually 2%".
- A queue waiting too long shows the age of its oldest item ("2 · oldest 25 min"), not a trend.
- Progress through a known total is written with it ("31/48"), not a trend, over a thin progress bar
  on the line where its neighbours carry their notes, so the column never looks unfinished.

### Every number is a door

A count or KPI the user cannot open is a claim they cannot check ("20 merchants" — which 20?).
On every page you build or change:
- **Every count, KPI, chip count and ranked-bar value opens its members**: a filtered list,
  or a drawer for small sets, showing per member the identity (name + avatar/thumbnail), the
  value that put it in the count, its status, and a link to the record. Web: the figure is a
  `router-link` / button to the filtered route or a URL-addressable drawer; Flutter: `InkWell`
  pushing the filtered route or a sheet.
- **The drawer total equals the headline.** Same filters, same period, same source query; a
  mismatch is a bug, not rounding. Show the count in the drawer title ("20 merchants · last 7 days").
- Sums and averages open the rows they were computed from, sorted by contribution, biggest first.
- Exempt only a number that *is* the member (a record's own price) or a pure running total shown
  as context. Say which, in the PR, if you exempt one.
- The members come from the `members` contract in [data-for-visuals.md](data-for-visuals.md)
  (rule 11), never from a client-side refilter of a paged list.

### Tables are not exempt
A table of plain text is the most overwhelming screen there is. In every table:
- each column passes through the lookup above — cells hold pills, mini meters, avatars, words for time;
- 5–7 columns max on desktop; the rest move to the row's drawer;
- sort worst-first by default when the page is about problems (late, low, behind);
- the first column is the identity (avatar/thumbnail + name + one-line summary), not an ID;
- every table has a **density toggle** (compact ↔ comfortable) in its header row, remembered per
  user; the row height tweens between the two (motion owned by `animate`);
- numbers right-aligned, tabular, with their unit; totals row or key figures above, not below;
- mobile: rows become stacked cards with the same devices, first N, then at most 5 more per tap
  with the remaining count, then "Show all" (see [Living state](#living-state--the-visual-moves-when-the-world-does)).
- **Show the exception, not the norm:** a value that is the same on most rows ("Active", "0.000",
  "Paid") leaves the cell blank; only the unusual row gets its chip ("Paused until 23 Nov"). Keep
  the field as a filter so it stays findable.
- **A row alert names its fix:** when one step resolves it, the chip *is* that action ("Assign
  driver", not "Unassigned"), not a status chip plus a second button. No one-step fix → plain chip.

### Living state — the visual moves when the world does

A picture that changes with real state (an ETA moves the vehicle, orders waiting fill the shop
window, shift progress moves the sun) is worth more than a static chart. Rules, learned from a
user rejecting a reference's look while loving its notions:
- **Take the notion, keep the look.** When a reference (a video, a site, another app) shows an
  idea the user likes, extract the mechanism — *which state drives which visual* — and build it in
  this app's own identity. Never restyle the screen to the reference's palette, type or
  illustration style, and don't offer that as an option.
- **Liked design → additive change.** If the user is happy with the current screen, the notion
  replaces one strip or card, not the page. Show "current" and "current + the notion" side by side.
- **Every visual carries a real value.** Level = quantity, position = progress, light = time that
  matters to this user (a shift, local sunrise/sunset, opening hours — mirrored in RTL). A readable
  tabular figure sits beside it. Decoration that encodes nothing is cut.
- **The app's own images first.** Before drawing anything, look for the app's assets and the code
  that already maps data to them (vehicle sprites by vehicle type, the vendor's banner and logo,
  product and category photos). Reuse that mapping. Draw only what has no asset.
- **A borrowed image must fit its context.** A banner or photo whose content contradicts where it
  sits is worse than a typeset fallback (store name in the scene's material). Always build the
  fallback for "no image".
- **Drawn art clears a bar or is cut.** One illustration style per product, layered depth
  (shading, reflection, interior), and variants by the product's real domain types (one shop front
  per shop category, not one generic shop). A flat, basic drawing reads as cheap — worse than none.
  **Missing art is generated in the app's own render style**: pass two or three of its existing
  renders as style references, ask for a transparent background, and judge the result on both
  theme grounds (a dark subject vanishes on a dark canvas without a rim light) before it ships.
- **Honest unknown.** Data down shows the object ghosted or hatched with "unavailable" and a retry,
  never an empty jar or an empty street.
- **Don't bury the daily controls.** A rich live view must not push the shortcuts people use every
  day below the first screen. Default compact (≈3 rows), expand on tap, and when users differ offer
  a remembered switch (e.g. Cards | Lanes). Measure where the shortcuts land at phone height.
- **Redesigning a screen people use daily ships with the old one as a choice.** The new layout
  is the default; a small "Layout: New | Classic" switch keeps the previous one, remembered per
  user. Both stay fully working until the user decides to retire Classic.
- **Reveal in steps.** "+N more" reveals at most 5 more per tap with the remaining count
  ("Show 5 more · 23 left"), offers "Show less", and hands off to the full filtered list once a
  dozen or so are shown. Test with a busy-day dataset (dozens of rows), not the happy three.
- **Where it belongs:** overviews and owner/merchant/vendor moments. Not the speed path (a till's
  sale flow, data entry), where it only costs time.

## Device vocabulary (build these once, in the kit — web and Flutter)

| Device | Replaces | Web (Vue/Vuetify) | Flutter |
| --- | --- | --- | --- |
| **Key figure** — big number, label, change vs a comparison, optional real sparkline | a summary sentence | `KeyFigure` (tabular-nums, count-up on first entrance only — never for a clock-derived or countdown value: 55 frames of untrue values measured) | `KeyFigure` widget, `TweenAnimationBuilder<double>` |
| **Stage stepper** — done ✓ / current ring / future hollow, connector filled to current, date under each reached step | a status dropdown or history table | `StageStepper` (not `v-stepper`, which is a wizard) | custom `Row` of `StepDot`s; vertical on narrow widths |
| **Threshold meter** — "2 / 6 kg" over a bar with a par/target tick; fill colour by server severity; can overfill | three numeric columns | `ThresholdMeter` | `ThresholdMeter` (`FractionallySizedBox` + tick) |
| **Split well** — paid vs balance (or used vs left) side by side over one bar | a payments table | `SplitWell` | same |
| **Proportional ribbon / segmented bar** — one segment per stage or category, sized by value, with legend | a totals table | `SegmentedBar` | `Row` of `Expanded(flex:)` |
| **Status pill** — dot at full strength on a ~12–15% tint of the same hue; meaning from a server enum | a status word | `StatusPill` | `StatusPill` |
| **Words for time** — "runs out tonight", "valid 3 more days", "late by 2 days", tinted by urgency | raw dates/decimals | i18n helper from `runs_out_at` / `due_at` | same helper |
| **Time-until** — big "42 min" with its word ("in", "left", "Late by"), a state chip, and a tick bar from day start to end with a Now marker. Minutes: ceil before the start, "Now" for ±1 min around it, floor after ("Late by 6 min"), ceil to the end while in progress; then Ended / Missed. Never "in 0 min" or "Late by 0" (a naive `Math.round` was wrong at 15 of 24 boundary probes). The card keeps its identity colour in every state; lateness changes the chip, the overdue ticks and the counting direction. Number isolated `dir=ltr` (unisolated "٤٢" rendered "٢٤"), unit from plural rules (`Intl.PluralRules`), bar fills from the inline start. Motion in `animate` (live number, tick meter). Measured in `animate/`assets/time-until-lab/`` | a raw "11:00" | `TimeUntil` (pure function of a clock you can fake in tests) | same |
| **Identity mark** — the person's photo when the record has one; otherwise initials on a soft pastel from the palette (dark text, tint fixed per record id). Same size and shape either way, and a photo URL that fails to load falls back to initials, never a broken-image icon | a name column | `AvatarMark` (`<img @error>` → initials) | `AvatarMark` (`CircleAvatar` + `onBackgroundImageError`) |
| **Value-carrying action** — the button says what it does with the number: "Record balance $4,611", "Add 4 pieces · $276", "→ Shipped" | "Submit", "Save" | `v-btn` text from `next_action` | same |
| **Counted tabs / chips** — every tab and filter chip carries its count; chips have a colour dot | a filter form | `v-tabs` + `v-chip-group` with badges | `ChoiceChip`s in a horizontal `ListView` |
| **Inline edit + undo** — −/+ stepper or toggle in the row; row, totals and header re-count; toast with Undo | an edit page | `v-snackbar` with Undo action | `SnackBar(action: Undo)` |
| **Linked record card** — work order / invoice / PO as a small card with its own progress and status inside the parent drawer | "see related" links | card + `router-link` | `ListTile` card |

All devices take colour from tokens and meaning from server enums — never invent thresholds in the
client.

## Archetypes

### 1. Board / pipeline list (orders, deals, tickets)
Question: *what is in each stage and what needs me?*
- Key-figure row (3–4) with a status pill each ("1 behind plan", "none late").
- Proportional ribbon over the board; columns with dot, count, stage sum.
- Card per item: identity mark, code, one-line summary ("4 × Oak chair +2 more"), **one
  stage-specific line** (quote countdown, production meter, carrier + ETA), flags (Rush), value,
  due chip, owner avatar.
- Owner filter as a segmented pill; tabs with counts. Drag between stages = `PATCH stage`.
- Mobile: columns become a horizontal snap scroller or stage tabs; cards full width.

### 2. Record detail (order, shipment, invoice) — a drawer that is a route
Question: *where is it, what is in it, what is still owed, what's next?*
- Header: big total + status pill + meta (placed, rep, ship-by).
- Stage stepper; line items with icon/thumbnail, "qty × unit · variant", right-aligned total;
  discount as its own negative row; split well for payment; linked record cards; account card.
- Sticky footer: **one** primary value-carrying action from `next_action`, one secondary.
- Drawer has a URL (back/Escape returns to the list), list stays visible and dimmed behind.
- Mobile: bottom sheet with grab handle (`showModalBottomSheet` / `DraggableScrollableSheet` in
  Flutter, `v-bottom-sheet` on web).

### 3. Stock / capacity list (inventory, drivers, slots)
Question: *what runs out or overloads first, and is it handled?*
- Key figures (value, below-par count, on order).
- Category chips with dot + count, a "problems only" toggle, search.
- Rows sorted **worst first**: threshold meter, words-for-time, inline count stepper with undo.
- Side cards: open orders (status, ETA, Receive), value by category (segmented bar), suppliers
  with shortfall badge and "On order" vs Order button.
- Item drawer: stat tiles, big meter, 14-day usage sparkline with daily average, linked PO, actions.
- Mobile: rows → stacked cards, first 8 + "Show all 26"; chips scroll horizontally.

### 4. Overview / dashboard
Question: *is anything off today, compared with usual?*
- **A "needs attention" panel in the first screenful, beside the main chart** (a side column of
  the chart row on desktop; directly under the key figures on a phone), never a full-width list
  that pushes the chart below the fold. Compact: 4–6 rows, then "Show all N". It fills its column:
  if items remain hidden, show as many as fit the panel's height (no more than a third of the
  panel empty while "Show all" has more); with fewer items, the panel shrinks rather than stretching
  to the chart's height. One row per open
  exception (late, below par, failed, unassigned, stale), worst first. Each row says the consequence in words
  ("3 orders miss today's cut-off", not "late: 3"), carries its fix inline (assign, retry, reorder,
  contact — a value-carrying action), and after the fix shows the handled state with Undo instead
  of vanishing. No exceptions → one calm line ("Nothing needs you · checked 2 min ago"), not an
  empty band.
- Key figures, each in the format its question needs ([Key figures — the format follows the question](#key-figures--the-format-follows-the-question)): a delta vs a [fair comparison](#key-figures--the-format-follows-the-question), a 7–30 point series, progress to a goal or a threshold; each opens its members.
  One of them may be the hero (inverted or larger) when it is the page's answer. One headline total
  per measure on the first screen: if the chart's figure and a key figure are different measures
  (paid vs sales after refunds), they differ in label *and* size, or the chart shows the key figure's
  measure — two near-identical totals side by side read as a bug.
- One main chart with the previous period as a dashed line (see the `dataviz` skill), visible in
  the first screenful at 1440×900.
- Controls (date range, filters) are compact and sit in the header row, not a card of their own
  above the content; explanatory text goes behind a disclosure.
- Ranked bars with thumbnails; live list with status pills.

### 5. Catalog / gallery (products, looks, listings)
Question: *which one do I want, and can I get it in one move?*
- Image-led cards on a tinted placeholder (tint from the image, so loading isn't grey).
- Bundle actions with the total in the label; drawer with per-item choices preselected (size from
  profile) and a live total.

### 6. Ops home / triage (dispatch, support, admin hubs)
Question: *what needs me right now?*
- The headline is the **exception**, as a tap target: "10 unassigned · 1 late", not a greeting,
  a shift clock or a module grid. Healthy reads as one calm line ("All on time").
- One ranked "needs you now" queue (late, at risk, stale, unassigned by age) with one-tap resolve
  inline; modules come after.
- Every module tile carries a live number or nothing — never a bare "Report".
- The biggest number is the decision, not the running total (4,843 delivered is context, not a hero).

### 7. People directory (users, staff, customers, vendors)
Question: *who is this, are they active, and how much do they use it?*
Only lists of people or other identities get this; orders, payments and other transaction lists
stay table-only, because they are scanned row by row.
- **Header row:** title + one muted sentence carrying the count and the sort ("All users · 2,847
  customers · sorted by last seen"), then the density toggle, then a **Table | Cards** segmented
  switch. The choice is remembered per user. Both views show the **same fields**: switching never
  hides or adds data.
- **Row (table view):** checkbox · identity mark + name, with the **phone number** muted underneath
  (email only when there is no phone; the phone is an LTR-isolated `<bdi dir="ltr">` in RTL) · plan
  as a pill (the top tier filled, the others quiet) · status as dot + word ("Active", "Trial · 9d
  left", "Invited") · a thin usage meter + its count ("142 sessions") · last seen in words ("Just
  now", "Invite sent 2d ago"). An inactive person's meter and count go muted. A selected row is
  lifted to a lighter surface, not tinted with the accent.
- **Card (cards view, 3 across on desktop):** top: identity mark, name, phone, a `⋯` row menu ·
  middle: plan pill + status · then two label/value pairs (Company, Last seen) · bottom: the usage
  meter full-width with its count on the right. Same selected state as the row.
- Above the list, the hero key figure may be a **people cluster**: overlapping photo/initials bubbles
  sized by activity with a "+2.1k" overflow bubble, instead of a chart.

### 8. Pass / live event (ticket, booking, meeting, pickup, delivery slot)
Question: *what do I need in my hand right now?*
- Write down **where the user is standing** when they open it (station floor, two minutes before a
  call, at the counter). The one or two facts that moment needs lead the screen at display size, above
  the code and every detail: a platform or gate is its own large tile (36–60px), not a chip or one of
  three equal stats. Keep the countdown large too, and the code fully in the first screenful.
- **The lead changes with the clock.** Days before: the date and how to change it. Minutes before: the
  countdown, the place and the one action (Join, Show code). After: the receipt or what is next.
- **Say how sure it is.** "Confirmed" only when the data says so; otherwise "Expected, check the
  boards" beside the value, never in the small print.
- Tested blind, two builds per side and two judges: with this and the buried-string row, the meeting
  screen won 4 of 4 and the ticket 3 of 4. In the same test "+" instead of a labelled "Choose size"
  button, and slots split by part of day for a short list, lost 3 of 4 each: don't add them.

## Bulk selection and bulk edit (any table where people change many rows at once)

**Checkboxes set the scope.**
- On desktop: row checkboxes plus a header checkbox (indeterminate when some are selected). On a phone
  they appear [only while selecting](#working-lists-on-a-phone-ops-dispatch-support). Selecting replaces
  the table header with a selection bar: "3 bookings selected", Clear selection, then the actions,
  each carrying the count ("Delete 3", "Edit 3"). Count, actions and row tint update on every click.
- Only a checkbox (or shift-click for a range) changes the selection. Expanding a row, opening its
  drawer or clicking a link in it never toggles it: stop the event at the control, and test it.
- Selection survives sorting and paging; say when it covers rows off screen ("3 selected · 1 on
  another page").

**Edit in a side panel, with the table still in view.**
- "Edit 3" opens a side panel (a bottom sheet on a phone); the table and its highlighted rows stay
  visible beside it. One collapsible section per selected record, headed by its identity and summary
  ("TK-48213 · SEA → AUS"). For "same value for all", offer it per field, not as a separate mode.

**Every change is marked and counted.**
- A changed field gets an "Edited" tag beside its label and a way to revert it. Each section header
  says "2 changes" or "No changes"; the panel header totals them ("3 changes in 2 bookings").

**Errors say where, and how to fix.**
- Validate on leaving a field, against that record's own rules. The message sits under the field and
  states the fix ("Economy allows up to 3", "Seat 9A is taken. Pick another seat"). The section
  header shows "1 error" and opens itself; the panel header shows "2 errors to fix" and jumps to the
  first when clicked.
- The save button names what it saves, counting only changed records ("Save 2 bookings"). With
  errors left it jumps to the first one instead of saving; with no changes it reads "No changes" and
  is disabled. Closing with unsaved changes asks once.
- Bulk delete is a batch operation, so per [interaction-design.md](interaction-design.md) it confirms
  first, naming the count and any rows not on screen ("Delete 3 bookings? 1 is hidden by your
  filter"), then offers Undo ("3 bookings deleted · Undo").

## Working lists on a phone (ops, dispatch, support)
- **Density:** at least 5–7 rows per phone screen. Header + filters + search take ≤ 30% of the
  first screen; collapse the stage rail into a segmented control or the app bar on scroll.
- **Filters fold when they need more than one row** (filters and sorting together): one button opens
  a sheet. The button carries the number of active filters, and each active filter is a removable chip
  beside the list title; a filtered list with no sign of it reads as missing records. A filter people
  switch all day stays visible.
- **A row holds who, what, when and one key value;** the rest opens on tap. Problems never hide:
  late, failed or unassigned keeps its chip on the closed row.
- **An occasional add form is not parked above the list.** It opens in a sheet from a labelled button
  ("New order", not a bare "+"). It stays on the page where adding is the main job (a till, a scanner).
- **Checkboxes appear only while selecting,** after "Select" or a long-press. A bar with the count and
  counted actions ("2 selected · Assign 2") then replaces the bottom navigation, until "Done".
  Desktop tables keep their checkboxes.
- **Per-row actions** are a trailing icon, swipe, or long-press — not a full-width button on every
  card. Swipe and long-press are shortcuts: the same actions also show in the opened row or a menu.
  Multi-select for bulk (dispatch 5 at once), per [Bulk selection and bulk edit](#bulk-selection-and-bulk-edit-any-table-where-people-change-many-rows-at-once).
- **No redundant labels:** don't repeat the active tab or filter in every row ("Unassigned" pill
  inside the Unassigned tab), and don't badge a count the screen already shows.
- **Truncation priority:** the name/identity keeps its width; times and meta shrink, move to the
  second line, or go compact ("14:05").
- **Time as the primary datum** where the job is time-bound: "late in 14m", urgency edge on the row.

## Action hierarchy and ergonomics (all screens)
- **One solid primary per screen.** Tonal/ghost is for secondary; a tonal primary on glass reads
  as disabled.
- **Thumb zone:** on phones the primary action, filter and close live in the bottom half or the
  bottom bar, not the top-right corner. Targets ≥ 44pt (iOS) / 48dp (Android).
- **Close ≠ back:** different icon and position; a sheet closes with ✕ or a drag, a page goes back
  with the platform chevron.
- **Destructive and rare actions are separated** from routine ones in action sheets (own group,
  danger tone, last), and icons differ per action — eight identical icons is a list of words.
- **No developer copy in the UI** ("Actions are applied on the live backend", debug labels,
  raw enum values).

## Localisation of data, not just strings
- Server enums (order status, module names, vehicle types) are mapped to translated labels on the
  client or sent as translated labels — never the raw server string in an Arabic UI.
- Hard-coded English in widgets is a bug even when the l10n file is complete; grep for literals.
- Phone numbers, IDs, amounts and times sit in LTR isolates (`<bdi>` / `Directionality(ltr)` /
  `⁦…⁩`): "97317000001+" and "AM 05:32 قبل" are bidi bugs.
- An Arabic typeface is bundled and set as fallback (Flutter `fontFamilyFallback`, web
  `unicode-range` stack) — system fallback has mismatched weight and metrics.
- Letter-spaced caps styling is Latin-only; Arabic section labels get weight or size instead.

## Motion for these devices (owned by `animate`)
Meters grow, steppers fill, ribbons grow `scaleX` from the start edge (mirror in RTL), key figures
count up — **once, on the shared entrance**, never on refresh. Drawer slides in, its sections
cascade top-down. Inline edits update instantly, then the header re-counts. Density changes tween
row height; Table ↔ Cards moves each row into its card (recipes in `animate`'s motion-system).

## Checklist
- [ ] The page's one question is written down, and the first screenful answers it.
- [ ] Every status, progress, quantity-vs-target and money-owed fact uses a device, not text.
- [ ] The page's main reader is named and picks the lead number; the other key figures stay visible, none behind a swipe.
- [ ] Every key figure has the comparison that helps its reader act (target, usual level, par, total, oldest waiting); an unfinished day is compared at the same time of day; small notes show only when something is unusual, and no total appears twice.
- [ ] Each key figure's format follows its question (now / better? / trend / goal / standard / mix), and the question is printed on the card.
- [ ] Movements show as waterfall bars, shares with counts as labelled share bars, short facts as stat columns, a few priced options as selectable cards.
- [ ] Bulk tables: selection bar with count, counted actions, expanding never selects, side-panel edit with per-field "Edited", change and error counts, and a save button that counts what it saves.
- [ ] Every count/KPI opens its members, and the members list's total equals the headline.
- [ ] Overview and ops pages show a compact "needs attention" panel beside the main chart, in the first screenful: consequence in words, inline fix, handled state.
- [ ] The primary action names its effect and its number.
- [ ] Devices come from the kit; a missing one is added to the kit, not hand-rolled in the page.
- [ ] The API contract for each device is listed ([data-for-visuals.md](data-for-visuals.md)).
- [ ] Mobile layout chosen per archetype (sheet, stacked cards, scrolling chips, bottom dock).
- [ ] Working lists show 5–7 rows per phone screen; row actions are icons/swipe, not full buttons, and swipe is never the only way.
- [ ] Editing an existing page: the ask is done, the whole page was looked at, and up to three measured improvements were suggested (or none were worth it); declined ideas were read first.
- [ ] Phone lists: folded filters show their count and chips, problems show on closed rows, checkboxes only while selecting, occasional add forms open from a labelled button.
- [ ] Every table has a remembered density toggle; people lists also have a remembered Table | Cards switch with identical fields in both.
- [ ] Identity marks show the photo when there is one and fall back to tinted initials (also on a failed load); the line under a person's name is the phone, not the email.
- [ ] One solid primary per screen, in the thumb zone; close and back look different.
- [ ] Table cells show only the exception (normal = blank); a row alert with a one-step fix is that action, not a chip plus a button.
- [ ] Zero values are neutral; non-zero counts keep their hue in its readable text tone; red/amber only for exceptions.
- [ ] No raw server enums, hard-coded English, or developer copy in the Arabic or English UI.
- [ ] Living visuals: each encodes a real value with the figure beside it, uses the app's own images and mapping before drawing, has a "no image" and a "data down" state, and keeps the daily shortcuts in the first screen (compact default or a remembered switch).
- [ ] A reference's notions were applied in this app's own look; nothing was restyled to the reference.
- [ ] "Show more" reveals ≤ 5 per tap with the remaining count and "Show less"; checked with dozens of rows.
