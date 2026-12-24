#!/usr/bin/env bash
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
heavy_bin="${HEAVY_BIN:-$root/scripts/heavy}"
dir=$(mktemp -d)
sleep_pids=()
cleanup() {
  for pid in "${sleep_pids[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  rm -rf "$dir"
}
trap cleanup EXIT

run_detached() {
  local marker=$1
  "$heavy_bin" bash -c 'setsid sleep 60 & echo "$!" > "$1"' bash "$marker"
}

marker="$dir/detached.pid"
HEAVY_DIR="$dir/slots" HEAVY_SLOTS=1 run_detached "$marker"
sleep_pid=$(cat "$marker")
sleep_pids+=("$sleep_pid")
started="$dir/second.started"
HEAVY_DIR="$dir/slots" HEAVY_SLOTS=1 "$heavy_bin" bash -c 'touch "$1"' bash "$started" &
second=$!
for _ in $(seq 1 12); do
  [ -e "$started" ] && break
  sleep 0.5
done
kill "$second" 2>/dev/null || true
wait "$second" 2>/dev/null || true
[ -e "$started" ] || { echo "detached descendant pinned the slot" >&2; exit 1; }

set +e
HEAVY_DIR="$dir/slots" HEAVY_SLOTS=1 "$heavy_bin" false
status=$?
set -e
[ "$status" -eq 1 ] || { echo "exit code was $status, expected 1" >&2; exit 1; }

child_pid="$dir/child.pid"
HEAVY_DIR="$dir/slots" HEAVY_SLOTS=1 "$heavy_bin" bash -c 'echo "$BASHPID" > "$1"; sleep 60' bash "$child_pid" &
heavy_pid=$!
for _ in $(seq 1 10); do
  [ -s "$child_pid" ] && break
  sleep 0.1
done
kill -TERM "$heavy_pid"
wait "$heavy_pid" 2>/dev/null || true
child=$(cat "$child_pid")
for _ in $(seq 1 20); do
  kill -0 "$child" 2>/dev/null || break
  sleep 0.1
done
if kill -0 "$child" 2>/dev/null; then
  echo "TERM did not stop child" >&2
  exit 1
fi

# --- lanes: test command takes a test slot; non-test takes the batch slot, test slots stay free ---
ld="$dir/lanes"
HEAVY_DIR="$ld" HEAVY_SLOTS=1 HEAVY_BATCH_SLOTS=1 "$heavy_bin" bash -c 'sleep 30' >/dev/null 2>&1 &
batch1=$!; sleep_pids+=("$batch1")
sleep 1
# a test-shaped command (fake "pytest" with -k target) must start although the batch slot is held
mkdir -p "$dir/bin"; printf '#!/bin/sh\ntouch "$TESTMARK"\n' > "$dir/bin/pytest"; chmod +x "$dir/bin/pytest"
export TESTMARK="$dir/test.ran"
HEAVY_DIR="$ld" HEAVY_SLOTS=1 HEAVY_BATCH_SLOTS=1 PATH="$dir/bin:$PATH" "$heavy_bin" pytest -k foo >"$dir/lane.out" 2>&1
[ -e "$TESTMARK" ] || { echo "test command blocked by batch lane" >&2; exit 1; }
grep -q "(test)" "$dir/lane.out" && grep -q "test slot" "$dir/lane.out" || { echo "test command did not use test lane/slot" >&2; cat "$dir/lane.out" >&2; exit 1; }
# python -m unittest: a named module is a test run; the bare whole suite stays in the batch lane
printf '#!/bin/sh\nexit 0\n' > "$dir/bin/python3"; chmod +x "$dir/bin/python3"
HEAVY_DIR="$ld" HEAVY_SLOTS=1 PATH="$dir/bin:$PATH" timeout 10 "$heavy_bin" python3 -m unittest tests.test_x 2>&1 | grep -q "test slot" || { echo "named unittest module did not use the test lane" >&2; exit 1; }
HEAVY_DIR="$dir/whole" PATH="$dir/bin:$PATH" timeout 10 "$heavy_bin" bash -c 'python3 -m unittest tests.test_x' 2>&1 | grep -q "batch slot" || { echo "unittest inside bash -c was refused or left the batch lane" >&2; exit 1; }
for whole in "" discover; do
  HEAVY_DIR="$dir/whole" PATH="$dir/bin:$PATH" timeout 10 "$heavy_bin" python3 -m unittest $whole 2>&1 | grep -q "batch slot" || { echo "whole unittest suite left the batch lane" >&2; exit 1; }
done
rm "$dir/bin/python3"
# a second batch command must wait while the batch slot is held
b2="$dir/b2.started"
HEAVY_DIR="$ld" HEAVY_BATCH_SLOTS=1 HEAVY_POLL=1 "$heavy_bin" bash -c 'touch "$1"' bash "$b2" >/dev/null 2>&1 &
b2pid=$!; sleep_pids+=("$b2pid")
sleep 2
[ ! -e "$b2" ] || { echo "second batch ran while batch slot held" >&2; exit 1; }
kill "$b2pid" 2>/dev/null; kill "$batch1" 2>/dev/null; wait 2>/dev/null

# --- PAUSE: a waiter does not start; removing PAUSE lets it start ---
pd="$dir/pause"; mkdir -p "$pd"; touch "$pd/PAUSE"
ps_mark="$dir/pause.started"
HEAVY_DIR="$pd" HEAVY_POLL=1 "$heavy_bin" bash -c 'touch "$1"' bash "$ps_mark" >"$dir/pause.out" 2>&1 &
pp=$!; sleep_pids+=("$pp")
sleep 2
[ ! -e "$ps_mark" ] || { echo "ran despite PAUSE" >&2; exit 1; }
grep -q "host busy" "$dir/pause.out" || { echo "no pause message" >&2; exit 1; }
rm "$pd/PAUSE"
for _ in $(seq 1 10); do [ -e "$ps_mark" ] && break; sleep 0.5; done
[ -e "$ps_mark" ] || { echo "did not start after PAUSE removed" >&2; exit 1; }
wait "$pp" 2>/dev/null

echo "heavy-test: PASS"
