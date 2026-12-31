# Flutter / Dart

## Measure
- **Profile mode on a real, weaker phone** (`flutter run --profile`). Debug mode and emulators give wrong numbers.
- Frames: the budget is 16.7 ms at 60 Hz and 8.3 ms at 120 Hz, for the UI thread and the raster thread separately. DevTools shows which one misses. UI thread = build/layout/Dart code; raster = painting.
- Startup: `flutter run --profile --trace-startup` writes the times to `build/start_up_info.json`. Test a cold start after a force stop.
- Repeatable: an `integration_test` with `traceAction` for scroll, open and type; compare average, 90th and 99th percentile and missed frames.
- Rebuild counts in DevTools; memory while entering and leaving a screen ten times.
- Size: `flutter build apk --analyze-size --target-platform android-arm64` (or `appbundle`, `ipa`).
- Pure Dart: compile with `dart compile exe` and feed it to `ab.py`; plain `dart run` measures the JIT.

## Try
| Gap | Try |
|---|---|
| Slow start | First frame before plugins, network and storage; start independent setup together; open services on first use; saved data on screen first, then refresh |
| UI thread over budget | `const` widgets, smaller widgets with their own state, select one field of the state (`select`, `Selector`, `buildWhen`), nothing heavy in `build` |
| Long lists | `ListView.builder`/slivers, `itemExtent` or `prototypeItem`, no `shrinkWrap` on long lists, stable keys, pages |
| Raster over budget | Fewer `saveLayer` causes (`Opacity` on big subtrees, `Clip.antiAliasWithSaveLayer`, blurs), `RepaintBoundary` around what moves alone, smaller blur areas |
| Images | `cacheWidth`/`cacheHeight` or `ResizeImage` at display size, thumbnails from the server, `precacheImage` for the next one. Full size only in the zoom viewer |
| Animations | Pass the unchanging part as `child` of `AnimatedBuilder`; `FadeTransition` in place of rebuilding `Opacity` |
| Big JSON, search, crypto | `Isolate.run`; not for small work, since copying costs too. Fewer fields from the API is better |
| Local database | Index, batch in one transaction, watch narrow queries, database off the UI thread, WAL |
| Chatty network | One endpoint per screen, requests together, one reused client, cached reply plus refresh |
| Typing, scanning, tapping | React on the same frame, save in the background, debounce only the search |
| App size | Split per ABI, deferred components, remove unused packages, compress assets, subset fonts |

## Dart code
`Set`/`Map` for lookups, `StringBuffer`, typed lists for numbers, no repeated `toList()` in chains, no regex built inside a loop, no `await` in a loop for independent work.

## Traps
- `RepaintBoundary` everywhere uses memory and can be slower.
- Keep a deliberate look (glass, blur, motion): make it cheaper to draw; do not remove it without a yes.
- On desktop builds also check a large window, high scaling and resizing.
- No device available: say so. Rebuild counts and Dart timings can be proven; smoothness cannot.
