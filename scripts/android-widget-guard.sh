#!/usr/bin/env bash
# Fails when Android home-screen widget code sizes itself from the launcher's reported size.
# Usage: android-widget-guard.sh [repo dir]   Exit 0 clean (or no widgets), 1 findings, 2 could not run.
# Why: SizeMode.Exact composes one layout per size the launcher *reports*; foldables, MagicOS and
# HyperOS report sizes that are not the widget's real box (a MagicOS foldable's cover screen:
# a 40 dp dial in a 147x176 dp widget). Use SizeMode.Responsive with your own sizes instead.
# See skills/ui-polish/reference/android-home-widgets.md.
set -uo pipefail
dir=${1:-.}
[ -d "$dir" ] || { echo "android-widget-guard: no such dir: $dir" >&2; exit 2; }
# Widget code = Kotlin/Java files that define a GlanceAppWidget or AppWidgetProvider.
mapfile -t files < <(grep -rlE --include='*.kt' --include='*.java' \
  -e 'GlanceAppWidget\(\)|: *GlanceAppWidget|extends AppWidgetProvider|: *AppWidgetProvider\(' "$dir" 2>/dev/null \
  | grep -v -e '/build/' -e '/test/' -e '/androidTest/')
[ ${#files[@]} -eq 0 ] && { echo "android-widget-guard: no Android widget code"; exit 0; }
hits=$(grep -nE 'SizeMode\.Exact' "${files[@]}" 2>/dev/null)
if [ -n "$hits" ]; then
  echo "$hits" | sed 's/^/SizeMode.Exact (trusts launcher-reported sizes; use SizeMode.Responsive): /'
  exit 1
fi
echo "android-widget-guard: clean (${#files[@]} widget files)"
