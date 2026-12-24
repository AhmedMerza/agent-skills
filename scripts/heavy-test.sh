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
  if [ -s "$dir/runs/demo.pid" ]; then
    exec 7>&-
    HEAVY_RUN_DIR="$dir/runs" "$heavy_bin" --wait demo --max 10 >/dev/null 2>&1 || true
  fi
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

fail() { echo "$*" >&2; exit 1; }
await_output() {
  local pattern=$1 file=$2
  for _ in $(seq 1 60); do
    grep -Eq "$pattern" "$file" 2>/dev/null && return
    sleep 0.1
  done
  cat "$file" >&2
  fail "missing '$pattern' in $file"
}

# Both help aliases must return while PAUSE is set and never create a queue lock.
export HEAVY_DIR="$dir/new-slots" HEAVY_RUN_DIR="$dir/runs"
export HEAVY_BATCH_SLOTS=1 HEAVY_POLL=1 HEAVY_PROGRESS=1
mkdir "$HEAVY_DIR"
touch "$HEAVY_DIR/PAUSE"
for flag in --help -h; do
  output=$(timeout 2 "$heavy_bin" "$flag") || fail "$flag did not return"
  [[ "$output" == *'usage: heavy'* ]] || fail "$flag did not print usage"
done
[ ! -e "$HEAVY_DIR/queue-batch.lock" ] || fail "help used the batch queue"
rm "$HEAVY_DIR/PAUSE"

# Hold the only slot and queue a foreground run ahead of a detached run.
exec 7>"$HEAVY_DIR/batch1"
flock 7
"$heavy_bin" true 7>&- >"$dir/foreground" 2>&1 &
foreground=$!
sleep_pids+=("$foreground")
await_output 'queued 1 of 1 waiting, slots used 1/1' "$dir/foreground"
paths=$(timeout 3 "$heavy_bin" --detach demo bash -c '
  if read -r line; then exit 99; fi
  echo "detached payload"
  sleep 3
  exit 7
' 7>&- <<< 'unexpected stdin') || fail "detach did not return while the slot was held"
for suffix in log pid rc; do
  [[ "$paths" == *"$HEAVY_RUN_DIR/demo.$suffix"* ]] || fail "detach omitted the .$suffix path"
done
[ -s "$HEAVY_RUN_DIR/demo.pid" ] || fail "detach did not record a PID"
await_output 'queued 2 of 2 waiting, slots used 1/1' "$HEAVY_RUN_DIR/demo.log"
await_output 'queued 1 of 2 waiting, slots used 1/1' "$dir/foreground"
status=0
"$heavy_bin" --wait demo --max 2 >"$dir/wait-queued" || status=$?
[ "$status" -eq 124 ] || fail "queued wait returned $status, expected 124"
grep -Eq 'queued 2 of 2 waiting, slots used 1/1' "$dir/wait-queued" || fail "wait did not show queue position"
grep -Eq 'still running/queued, call --wait again' "$dir/wait-queued" || fail "wait omitted retry message"
[ ! -e "$HEAVY_RUN_DIR/demo.rc" ] || fail "detached command bypassed the slot"
flock -u 7
exec 7>&-
wait "$foreground"
status=0
"$heavy_bin" --wait demo >"$dir/wait-running" || status=$?
[ "$status" -eq 7 ] || fail "finished wait returned $status, expected 7"
[ "$(cat "$HEAVY_RUN_DIR/demo.rc")" = 7 ] || fail "detach did not record command exit code"
grep -Eq 'running for [0-9]+s' "$dir/wait-running" || fail "wait did not show running time"
grep -Eq 'detached payload' "$HEAVY_RUN_DIR/demo.log" || fail "detach did not capture command output"

# Playwright uses the test lane and refuses a full suite without invoking npx.
printf '#!/bin/sh\ntouch "$TESTMARK"\n' > "$dir/bin/npx"
chmod +x "$dir/bin/npx"
export PATH="$dir/bin:$PATH" TESTMARK="$dir/playwright.ran"
status=0
"$heavy_bin" npx playwright test >"$dir/playwright-full" 2>&1 || status=$?
[ "$status" -eq 64 ] && [ ! -e "$TESTMARK" ] || fail "untargeted Playwright run was not refused"
"$heavy_bin" npx playwright test example.spec.ts >"$dir/playwright-targeted" 2>&1
[ -e "$TESTMARK" ] && grep -Eq 'test slot' "$dir/playwright-targeted" || fail "targeted Playwright run missed the test lane"

echo "heavy-test: PASS"
