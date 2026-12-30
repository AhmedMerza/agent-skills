# Interaction Design

## The Eight Interactive States

Every interactive element needs these states designed:

| State | When | Visual Treatment |
|-------|------|------------------|
| **Default** | At rest | Base styling |
| **Hover** | Pointer over (not touch) | Subtle lift, color shift |
| **Focus** | Keyboard/programmatic focus | Visible ring |
| **Active** | Being pressed | Pressed in, darker |
| **Disabled** | Not interactive | Reduced opacity, no pointer |
| **Loading** | Processing | Spinner, skeleton |
| **Error** | Invalid state | Red border, icon, message |
| **Success** | Completed | Green check, confirmation |

**The common miss**: Designing hover without focus, or vice versa. Keyboard users never see hover states.

**Flutter has no CSS state pseudo-classes.** States come from `WidgetStateProperty`/`WidgetState.hovered|focused|pressed|disabled|selected` (renamed from `MaterialStateProperty`), or explicit widgets: `InkWell`/`GestureDetector` for press, `MouseRegion` for hover, `Focus`/`FocusNode` for focus. Hover only fires on desktop/web — touch never sees it. Disabled has no separate flag: `onPressed: null` *is* the disabled state.

## Focus Rings: Do Them Right

**Never `outline: none` without replacement.**

```css
button:focus { outline: none; }

button:focus-visible {
  outline: 2px solid var(--color-accent);
  outline-offset: 2px;
}
```

**Flutter**

```dart
Focus(
  onFocusChange: (has) => setState(() => _focused = has),
  child: InkWell(focusColor: theme.accentColor, onTap: () {}, child: label),
)
```

Flutter draws no focus ring by default on most custom widgets — you opt in explicitly via `focusColor`/`Focus`, unlike the browser's built-in outline.

**Focus ring design**: High contrast (3:1 minimum), 2-3px thick, offset from element, consistent everywhere.

## Form Design

**Placeholders aren't labels**—they disappear on input. Always use visible `<label>` elements. **Validate on blur**, not on every keystroke (exception: password strength). Place errors **below** fields with `aria-describedby`.

### Forms that say what is wrong

Nobody should have to guess which fields are needed, or click a button and see nothing happen.

1. **Required is visible before typing.** Mark required fields (`*`, explained once at the top of the
   form). When nearly all are required, mark the few "(optional)" ones instead. A field that becomes
   required because of another choice gets its mark at that moment.
2. **The submit button stays clickable while the form is incomplete.** Never
   `:disabled="!isFormValid"`: a grey button cannot say what is missing. Disable it only while the
   request is running, or when there is truly nothing to do ("No changes").
3. **Clicking it with errors:** show every error at once under its field, then scroll to the first
   wrong field and focus it, clear of sticky headers and the phone keyboard. If it sits in a closed
   tab, step or section, open that first. An uploader, map or custom picker takes focus too, on its
   main control.
4. **Say what is left beside the button:** "2 fields left". Clicking it goes to the first one.
   Announce it politely (`aria-live="polite"`).
5. **Server errors take the same path:** under their fields, first one focused. An error that
   belongs to no visible field shows in words beside the button, never only in a toast or the console.
6. **An error clears as soon as its field is right.** Typed values survive every failure.

Put steps 3–5 in one shared helper per app; look for an existing one first.

### Vuetify Form Patterns

- On submit: `const { valid, errors } = await form.value.validate()`. If not valid, `await nextTick()`,
  then find the first `.v-input--error` in the form, `scrollIntoView({ block: 'center' })` and focus
  its input with `preventScroll: true`. Use the DOM order, not the order of `errors`.
- A field inside an unmounted `v-window-item`, `v-expansion-panel` or `v-if` is not validated at all:
  keep it mounted (`eager`) or validate its data, then open its panel.
- Inertia: do the same in `onError`, after the errors have rendered.

- `v-text-field` has built-in label, error messages, and validation via `:rules`
- Use `v-form` with `ref` for programmatic validation
- Error messages appear below fields automatically
- Use `persistent-hint` for format guidance that doesn't disappear

### Flutter Form Patterns

- On submit: `formKey.currentState!.validateGranularly()` returns the wrong fields. Pick the topmost
  one, `Scrollable.ensureVisible(field.context, alignment: 0.3)`, then `requestFocus()` on its
  `FocusNode`. A lazy `ListView` does not build off-screen fields, so they are not validated: use a
  `SingleChildScrollView` + `Column` for forms.

- `TextFormField` + `InputDecoration(labelText:, errorText:)` for built-in label/error display
- Wrap fields in a `Form` with a `GlobalKey<FormState>` for programmatic validation (`formKey.currentState!.validate()`)
- Set `autovalidateMode: AutovalidateMode.onUserInteraction` to validate after first interaction, not every keystroke
- `FormField<T>` for custom fields that need the same validation/error plumbing

## Loading States

### Feedback for actions

For each button, form, toggle, or menu action that waits on a request, follow the state from
tap to settled result. The user should see an immediate response on the control or affected
item; if work continues, label the pending action (for example, "Saving…") and prevent a
second conflicting submission. Keep unrelated controls usable. When the request resolves,
show the changed value or a specific confirmation. On failure, restore the actionable state,
keep entered data, explain what failed in plain language, and offer retry or the relevant next
step. Surface integration errors in the UI, not only in logs or the console.

Use feedback proportional to the action: a fast local toggle may need only its changed state;
a save or payment needs explicit pending and final status. Do not show a success toast for a
request that has not succeeded. If using an optimistic update, roll it back visibly on failure.
Make status text available to assistive technology, and do not rely on a spinner or color alone
to explain what is happening.

**Optimistic updates**: Show success immediately, rollback on failure. Use for low-stakes actions, not payments.
**Skeleton screens > spinners**—they preview content shape and feel faster. The skeleton has the
*same shape as the devices* it stands for (a pill-sized block, a meter-height bar, a stepper of
dots), so nothing jumps when data lands; chrome that doesn't depend on data (title, tabs, filters)
renders real, not as a skeleton.
**Sections load and fail on their own:** no page-wide spinner waiting on the slowest request. Each
data section (key figures, table, side panel) has its own fixed-size skeleton, its own visible
error with Retry, and the rest of the page keeps working. A section component that catches an
error must surface it — a caught error the page never renders is a silent blank. Data already
shown stays when the user returns; refresh it in the background.
**Image placeholders are tinted**, never grey: use a dominant/average colour from the API
(`image.tint`) or the category tone, so a loading grid already looks like itself.
**Inline edits are instant**: −/+ steppers and toggles update the row and the header totals at
once, save in the background, and roll back with a message if the server rejects.

### Vue Loading Patterns

```vue
<template>
  <v-skeleton-loader v-if="loading" type="card" />
  <div v-else>{{ content }}</div>
</template>
```

### Flutter Loading Patterns

```dart
loading
    ? const _SkeletonCard()   // custom shimmer widget
    : ContentCard(data: content)
```

Flutter has no built-in skeleton widget — build one with a pulsing `AnimatedOpacity`/gradient shimmer, or swap subtrees like above.

## Never freeze the page

Search, filter, sort, paging and refresh leave the rest of the page usable: the user can keep typing,
scroll, open the menu or leave. No full-page overlay, and no disabled search box, while a list loads.

**A fast server does not mean a fast screen.** The common cause is the browser drawing every row in
one go after the answer has already arrived. A spinner or skeleton does not fix that; it freezes too.
*(An admin table of 100 rows locked the page for 0.7–1.2 s per sort or page change, and users waited
2–3 s for rows on a quick server. Drawing the visible rows first cut the worst freeze on its busiest
page from 918 to 136 ms.)*

**Limits, with 100+ real rows:** no freeze over **200 ms**, and first usable rows within **300 ms** of
the server's answer. Measure both with `qa-sweep`'s `interaction-probe.js`; never judge by feel.

- **Reuse the app's shared table** if it already does this. If it does not, fix the shared table, not
  the one page.
- **Draw what fits the screen first,** then add the rest in short steps (~20 ms), yielding between
  them. Remove old rows in steps too: unmounting 100 rows is as slow as drawing them. Very long lists:
  virtual scrolling (`v-data-table-virtual`; Flutter `ListView.builder`, never
  `ListView(children: [...])` for a long list).
- **Keep rows cheap.** Menus, tooltips and dialogs mount on first hover, focus or click, not one per
  row. Format and translate fixed words once, not per cell. No deep watchers over all rows. One
  changed row or checkbox must not redraw the others (`v-memo`).
- **Typing stays local.** The box shows each letter at once; the request waits ~300 ms after the last
  one. Filtering in the browser over many rows is debounced too, and heavy parsing goes to a worker
  (Flutter: `compute`).
- **The newest search wins.** Cancel or ignore the older request, so a slow old answer never replaces
  newer rows, clears the newer loading state, or overwrites what the user is typing.
- **Hold the size.** The table keeps its height and column widths while loading, so nothing jumps.

**Find the cause before fixing:** compare the server's response time with the time rows appear. If the
gap is on the browser's side, record a performance profile and fix the longest task in it.

## Overlay Positioning

Dropdowns inside `overflow: hidden` containers will be clipped. Solutions:

### Vuetify's Built-in Handling

Vuetify's `v-menu`, `v-select`, `v-autocomplete` use `<Teleport to="body">` internally—they escape overflow containers automatically. This is one of Vuetify's strongest features.

### Flutter's Built-in Handling

Flutter has no DOM to clip against — `showModalBottomSheet`, `showDialog`, and `Navigator` push into the app's overlay stack above everything, so there's no overflow-clipping problem to solve. Focus trapping inside these is handled for you, unlike on the web.

### Custom Overlays

For custom overlays outside Vuetify components:

```vue
<Teleport to="body">
  <div class="custom-dropdown" :style="dropdownPosition">
    <!-- content -->
  </div>
</Teleport>
```

Calculate position from trigger's `getBoundingClientRect()`. Recalculate on scroll and resize.

### Anti-Patterns

- `position: absolute` inside `overflow: hidden` — will be clipped
- Arbitrary `z-index: 9999` — use semantic z-index scale
- Rendering overlay inline without escape hatch from parent's stacking context

## Destructive Actions: Undo > Confirm

**Undo is better than confirmation dialogs**—users click through confirmations mindlessly. Remove from UI immediately, show undo toast, actually delete after toast expires.

Use confirmation only for:
- Truly irreversible actions (account deletion)
- High-cost actions
- Batch operations

The same goes for non-destructive state changes — receive a PO, mark shipped, change a count,
move a stage: do it, show "Marked shipped · Undo" for ~5s. Undo needs backend support (the previous
value or a revert endpoint); list it in the data contract. Vue: `v-snackbar` with an action;
Flutter: `SnackBar(action: SnackBarAction(label: undo))`.

## Keyboard Navigation

### Roving Tabindex

For component groups (tabs, menu items, radio groups), one item is tabbable; arrow keys move within:

```html
<div role="tablist">
  <button role="tab" tabindex="0">Tab 1</button>
  <button role="tab" tabindex="-1">Tab 2</button>
  <button role="tab" tabindex="-1">Tab 3</button>
</div>
```

Vuetify's `v-tabs`, `v-btn-toggle`, and `v-radio-group` handle roving tabindex automatically.

**Flutter**: arrow-key/D-pad traversal within a group uses `FocusTraversalGroup`; widgets like `TabBar` handle it internally, same idea as Vuetify above.

## Gesture Discoverability

Swipe-to-delete and similar gestures are invisible. Always provide a visible fallback (menu with "Delete"). Don't rely on gestures as the only way to perform actions.

---

**Avoid**: Removing focus indicators without alternatives. Using placeholder text as labels. Touch targets <44×44px (web/iOS) / <48×48dp (Flutter Material — `MaterialTapTargetSize`, button `minimumSize`). Generic error messages. Custom controls without ARIA/keyboard support.
