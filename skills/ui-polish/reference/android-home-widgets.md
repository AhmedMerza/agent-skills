# Android home-screen widgets (and iOS WidgetKit)

Use this reference before building or changing a home-screen widget: Jetpack Glance, `RemoteViews`,
or a Flutter app bridging to either. The launcher owns the surface and decides the widget's real
size, so a widget that looks right on one phone can be broken on the next. Every rule below comes
from a widget that shipped broken.

> **Why this file exists (2026-12-22, an ops admin app's first widget release):** three Glance widgets passed
> device checks on two Samsung phones (One UI), iOS fixture renders, a persona walkthrough, ui-audit
> and mr-review. On the owner's own phone (a foldable on MagicOS, cover screen) the shift dial
> rendered at 40 dp in a 147×176 dp widget, and the header and two lines were cut ("break…",
> "left this mon…", the ↻ clipped). Cause: `SizeMode.Exact` trusts the sizes the launcher reports, and
> MagicOS on a folded phone reports sizes that are not the cover screen's. Every check had used one
> launcher family, so nothing caught it.

## Sizing: never trust the reported size

- **Do not use `SizeMode.Exact`** for a widget whose bitmaps, text or row choices depend on its size.
  It composes one layout per size the launcher *reports* (`OPTION_APPWIDGET_SIZES`, or min/max
  pairs), and launchers report wrong sizes: foldables (cover vs inner screen), MagicOS, HyperOS.
- **Use `SizeMode.Responsive(setOf(...))`** with your own sizes. On Android 12+ the host shows the
  largest layout that fits the widget's **real** size, whatever was reported. At most 16 sizes
  (RemoteViews' limit): pick them around real cells. For a 2×2: widths 110/145/170/200 and heights
  110/170/210/250 dp. For a 4×2: widths 140/250/320/400 and heights 110/170/230/300 dp. Include the
  `minResizeWidth`/`minResizeHeight` size, or a resized-small widget gets a layout bigger than itself.
- A drawn device (ring, dial, meter) sized from `LocalSize` is then sized to the chosen layout, which
  is at most one step smaller than the real box. Note the step in the PR when it visibly shrinks a
  device on a common phone.
- `scripts/android-widget-guard.sh <repo>` fails on `SizeMode.Exact` in widget code. Run it before
  calling widget work done; `ship-check` runs it.

## Text must fit the narrowest layout

- Every line must fit the **narrowest** size you declare, in **English and Arabic**, at font scale 1.0
  and 1.3. A cut line ("break…") is a defect, not polish.
- Below ~160 dp wide the header has room for the title and ↻ only: drop the time. Below ~190 dp,
  drop a line's second half ("Started 08:10 · breaks 0h 10m" becomes "Started 08:10") or use a
  shorter string, never an ellipsis.
- **Every state, not just the one on screen today.** List each string a line can show (clocked in, on
  break, off shift, loading, not linked, unavailable, target reached, error) and check its length
  against the narrowest width: ~6.6 dp per character at 12 sp bold, ~5.8 at 11 sp. A device check
  only sees the state the account is in, so the on-break line shipped cut ("On break since 08:…")
  after every on-shift screenshot passed. Strings that can't fit get a narrow variant, or `maxLines = 2`
  where the layout reserves the height.
- Glance `Row` keeps only 10 children; launchers lay out a multi-word `TextView` left to right, so an
  Arabic sentence of separate words is one `Text` per word.

## Staleness must not depend on background work

- Honor (MagicOS) and Xiaomi (HyperOS) hold WorkManager jobs for long periods (seen: 45 min on a
  MagicOS foldable with no run). A widget that only re-checks "Out of date" when its periodic worker redraws
  it will show old numbers as current. The stale label must appear on time without that run: schedule
  a redraw for `fetchedAt + staleAfter` (an inexact `AlarmManager` alarm, not only WorkManager), as
  iOS does with a timeline entry.
- Say in the PR that these OEMs restrict background refresh, and what the user can change
  (Battery → App launch → manage manually / no restrictions).

## Device matrix (required before "done")

Check the real widget, placed on a real home screen, on:

1. **Two launcher families at least:** Samsung One UI plus one other (Honor MagicOS, Xiaomi HyperOS,
   or Pixel Launcher). One family is not a device check.
2. **A foldable cover screen**, and the owner's own phone whenever it is connected: its model, adb
   id and quirks are in [owner-devices.local.md](owner-devices.local.md) (gitignored; read it if
   present). A foldable has two displays, so screencap needs one:
   `adb exec-out screencap -d <id> -p` (ids from `adb shell dumpsys SurfaceFlinger --display-id`).
3. **The narrowest resize** (`minResizeWidth`×`minResizeHeight`) and the default size.
4. **English and Arabic, light and dark, each look** the widget offers.

For each, record the widget's measured size in dp (screenshot pixels ÷ density) beside the size of
its dial or device. A device under ~60% of the box's short side, or any cut line, is a defect. If a
device in the matrix cannot be reached, say which one and keep the PR draft.

## iOS WidgetKit

Sizes come from the widget family and the device class, not from the app. Render every supported
family at the smallest device size (iPhone SE / mini class) and the largest, in both languages; the
narrow rules above apply unchanged.
