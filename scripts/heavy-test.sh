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

echo "heavy-test: PASS"
