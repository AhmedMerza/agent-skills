#!/usr/bin/env bash
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
heavy_bin="${HEAVY_BIN:-$root/scripts/heavy}"
unset HEAVY_PRIORITY
dir=$(mktemp -d)
sleep_pids=()
run_groups=()
cleanup() {
  for pid in "${run_groups[@]}"; do
    kill -KILL -- "-$pid" 2>/dev/null || true
  done
  for pid in "${run_groups[@]}"; do
    wait "$pid" 2>/dev/null || true
  done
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

fail() { echo "$*" >&2; exit 1; }
await_output() {
  local pattern=$1 file=$2 attempts=${3:-60} attempt
  for ((attempt = 0; attempt < attempts; attempt++)); do
    grep -Eq "$pattern" "$file" 2>/dev/null && return
    sleep 0.1
  done
  if [ -e "$file" ]; then tail -20 "$file" >&2; fi
  fail "missing '$pattern' in $file"
}

positional_test_lanes() {
  local runner=$1
  mkdir -p "$dir/bin"
  printf '#!/bin/sh\nexit 0\n' > "$dir/bin/$runner"
  chmod +x "$dir/bin/$runner"
  export PATH="$dir/bin:$PATH"
  case "$runner" in
    node)
      assert_lane batch node --test
      assert_lane batch node --test --test-reporter tests/reporter.mjs
      assert_lane test node --test tests/a.test.js
      assert_lane test node --test --test-reporter spec checks 'other checks'
      assert_lane test node --test -- -check.js
      ;;
    dart)
      assert_lane batch dart test
      assert_lane batch dart test --reporter expanded
      assert_lane test dart test test/a_test.dart
      assert_lane test dart test --reporter expanded checks
      ;;
  esac
  echo "$runner-test-lanes: PASS"
}

assert_lane() {
  local lane=$1 output
  shift
  output=$("$heavy_bin" "$@" 2>&1) || fail "$*: $output"
  [[ "$output" == *"$lane slot "*' acquired '* ]] ||
    fail "$*: expected $lane lane, got: $output"
}

shell_test_lanes() (
  mkdir -p "$dir/test/softpos_native" "$dir/test/integration/build" "$dir/scripts"
  touch "$dir/test/softpos_native/run.sh" "$dir/test/integration/build/run.sh" "$dir/scripts/run.sh"
  cd "$dir" || exit 1
  assert_lane test bash test/softpos_native/run.sh
  assert_lane test /usr/bin/bash ./test/softpos_native/run.sh
  assert_lane batch bash test/integration/build/run.sh
  assert_lane test sh test/softpos_native/run.sh
  assert_lane test sh ./test/softpos_native/run.sh
  assert_lane batch sh test/integration/build/run.sh
  assert_lane batch bash scripts/run.sh
  assert_lane batch bash -c 'bash test/softpos_native/run.sh'
  echo "shell-test-lanes: PASS"
)

queue_fixture() {
  export HEAVY_DIR="$dir/$1-slots" HEAVY_POLL=0.1 HEAVY_PROGRESS=1 HEAVY_BATCH_SLOTS=1
  mkdir "$HEAVY_DIR"
  exec 7>"$HEAVY_DIR/batch1"
  flock 7
}

enqueue() {
  local number=$1 bin=${2:-$heavy_bin} order=${3:-$dir/order}
  : > "$dir/waiter-$number"
  setsid "$bin" bash -c 'echo "$1" >> "$2"' bash "$number" "$order" \
    7>&- >"$dir/waiter-$number" 2>&1 &
  waiter=$!
  run_groups+=("$waiter")
}

legacy_heavy() {
  if [ -n "${HEAVY_LEGACY_BIN:-}" ]; then
    legacy_bin=$HEAVY_LEGACY_BIN
    echo "legacy heavy: $legacy_bin"
    return
  fi
  legacy_bin="$dir/legacy-heavy"
  if git -C "$root" show origin/main:scripts/heavy > "$legacy_bin" 2>/dev/null ||
     { [ "${GITHUB_ACTIONS:-}" = true ] &&
       git -C "$root" fetch --depth=1 --no-tags origin main:refs/remotes/origin/main &&
       git -C "$root" show origin/main:scripts/heavy > "$legacy_bin"; }; then
    echo "legacy heavy: origin/main:scripts/heavy"
  else
    sed '/^queue_has_predecessor() {/,/^}/d; s/queue_has_older/queue_has_predecessor/g; /^    ticket=/s/${3:-}//' \
      "$heavy_bin" > "$legacy_bin" || fail "could not build the legacy FIFO fixture"
    echo "legacy heavy: simulated legacy FIFO (origin/main unavailable)"
  fi
  chmod +x "$legacy_bin" || fail "could not make the legacy heavy fixture executable"
}

priority_order() {
  local scenario=$1 i order="$dir/priority-$1.order" expected last legacy_bin status=0 priority_pid log_command
  queue_fixture "priority-$scenario"
  case "$scenario" in
    order)
      expected=$'4\n1\n2\n3'; last=3
      for i in 1 2 3; do
        enqueue "$i" "$heavy_bin" "$order"
        await_output "queued $i of $i waiting" "$dir/waiter-$i"
      done
      HEAVY_PRIORITY=1 enqueue 4 "$heavy_bin" "$order"
      priority_pid=$waiter
      # Check admission order before checking the new status marker, so old
      # heavy fails this regression specifically on ordering.
      await_output 'queued [0-9]+ of 4 waiting' "$dir/waiter-4"
      [ ! -e "$order" ] || fail "priority bypassed the batch slot cap"
      [ ! -e "$HEAVY_DIR/priority.log" ] || fail "priority was logged before admission"
      ;;
    pause)
      expected=$'2\n1'; last=1
      touch "$HEAVY_DIR/PAUSE"
      flock -u 7
      enqueue 1 "$heavy_bin" "$order"
      await_output 'host busy' "$dir/waiter-1"
      HEAVY_OWNER=0 HEAVY_PRIORITY=1 enqueue 2 "$heavy_bin" "$order"
      await_output 'host busy' "$dir/waiter-2"
      await_output 'queued 1 of 2 waiting, slots used 0/1 \[priority\]' "$dir/waiter-2"
      [ ! -e "$order" ] || fail "priority bypassed PAUSE"
      rm "$HEAVY_DIR/PAUSE"
      ;;
    fifo)
      expected=$'2\n3\n1'; last=1
      enqueue 1 "$heavy_bin" "$order"
      await_output 'queued 1 of 1 waiting' "$dir/waiter-1"
      for i in 2 3; do
        HEAVY_PRIORITY=1 enqueue "$i" "$heavy_bin" "$order"
        await_output "queued $((i - 1)) of $i waiting.*\[priority\]" "$dir/waiter-$i"
      done
      ;;
    lanes)
      expected=1; last=1
      HEAVY_PRIORITY=1 enqueue 1 "$heavy_bin" "$order"
      await_output 'slots used 1/1 \[priority\]' "$dir/waiter-1"
      mkdir -p "$dir/priority-bin"
      printf '#!/bin/sh\nexit 0\n' > "$dir/priority-bin/pytest"
      chmod +x "$dir/priority-bin/pytest"
      PATH="$dir/priority-bin:$PATH" assert_lane test pytest -k target
      PATH="$dir/priority-bin:$PATH" HEAVY_PRIORITY=1 "$heavy_bin" pytest >"$dir/priority-full" 2>&1 || status=$?
      [ "$status" -eq 64 ] || fail "priority allowed an untargeted test (exit $status)"
      [ ! -e "$order" ] || fail "batch priority used an available test slot"
      ;;
    mixed)
      last=3
      legacy_heavy
      enqueue 1 "$legacy_bin" "$order"
      await_output 'queued 1 of 1 waiting' "$dir/waiter-1"
      HEAVY_PRIORITY=1 enqueue 2 "$heavy_bin" "$order"
      await_output 'queued 1 of 2 waiting.*\[priority\]' "$dir/waiter-2"
      enqueue 3 "$legacy_bin" "$order"
      await_output 'queued 3 of 3 waiting' "$dir/waiter-3"
      ;;
    swap)
      local link="$dir/installed-heavy" boot old_sequence real_heavy rollback="$dir/rollback-heavy"
      expected=$'2\n1'; last=1
      read -r boot < /proc/sys/kernel/random/boot_id
      # A pre-change foreground waiter can invoke the new registration helper
      # during a swap. Its call lacks the priority argument.
      old_sequence=$("$heavy_bin" --queue-transaction "$HEAVY_DIR/queue-batch.lock" "$boot" register "$$" 0) ||
        fail "new helper rejected the old registration arguments"
      rmdir "$HEAVY_DIR/queue-batch.lock.ticket.$old_sequence.$$.0.$boot" ||
        fail "old registration did not create a normal ticket"

      real_heavy=$(realpath "$heavy_bin")
      printf '#!/bin/sh\nexit 97\n' > "$rollback"
      chmod +x "$rollback"
      ln -s "$real_heavy" "$link"
      ln -s "$rollback" "$link.next"
      mkdir "$dir/swap-bin"
      cat > "$dir/swap-bin/realpath" <<'SH'
#!/bin/sh
if [ "${2:-}" = "$SWAP_LINK" ]; then
  mv -Tf "$SWAP_LINK.next" "$SWAP_LINK" || exit 1
fi
exec "$SWAP_REALPATH" "$@"
SH
      chmod +x "$dir/swap-bin/realpath"
      SWAP_LINK="$link" SWAP_REALPATH="$(command -v realpath)" PATH="$dir/swap-bin:$PATH" \
        timeout 5 "$link" true 7>&- >"$dir/swap-start.out" 2>&1 || status=$?
      [ "$status" -eq 97 ] || fail "launch during rollback mixed executable versions (exit $status)"

      ln -sfn "$real_heavy" "$link"
      enqueue 1 "$link" "$order"
      await_output 'queued 1 of 1 waiting' "$dir/waiter-1"
      HEAVY_PRIORITY=1 enqueue 2 "$link" "$order"
      await_output 'queued 1 of 2 waiting.*\[priority\]' "$dir/waiter-2"
      legacy_bin=${HEAVY_LEGACY_BIN:-$rollback}
      ln -s "$legacy_bin" "$link.next" && mv -Tf "$link.next" "$link" || fail "rollback swap failed"
      ;;
    in-place)
      local installed="$dir/working-heavy"
      expected=$'1\n2'; last=2
      legacy_heavy
      cp -p "$heavy_bin" "$installed" && cp -p "$legacy_bin" "$installed.old" ||
        fail "could not stage the in-place rollback fixture"
      mkdir "$dir/replace-bin"
      cat > "$dir/replace-bin/setsid" <<'SH'
#!/usr/bin/env bash
if [[ ${4:-} == --queue-transaction && ${7:-} == register && -f "$3.old" ]]; then
  mv -f -- "$3.old" "$3" || exit 1
fi
exec "$REAL_SETSID" "$@"
SH
      chmod +x "$dir/replace-bin/setsid"
      enqueue 1 "$legacy_bin" "$order"
      await_output 'queued 1 of 1 waiting' "$dir/waiter-1"
      REAL_SETSID="$(command -v setsid)" PATH="$dir/replace-bin:$PATH" \
        HEAVY_PRIORITY=1 enqueue 2 "$installed" "$order"
      await_output 'queued 2 of 2 waiting' "$dir/waiter-2"
      cmp -s "$installed" "$legacy_bin" || fail "registration helper did not use the rolled-back executable"
      ;;
  esac
  flock -u 7
  await_output "^$last\$" "$order" 150
  for i in "${run_groups[@]}"; do
    wait "$i" || fail "priority ($scenario): waiter $i failed"
  done
  run_groups=()
  exec 7>&-
  if [ "$scenario" = mixed ]; then
    # The older old waiter can race the priority ticket. The younger old
    # waiter must see both tickets and wait its turn.
    case "$(cat "$order")" in
      $'1\n2\n3'|$'2\n1\n3') ;;
      *) fail "mixed-version start order was $(paste -sd, "$order")" ;;
    esac
  else
    [ "$(cat "$order")" = "$expected" ] ||
      fail "priority ($scenario) start order was $(paste -sd, "$order"); expected $(tr '\n' ',' <<< "$expected" | sed 's/,$//')"
  fi
  if [ "$scenario" = order ]; then
    grep -Eq 'queued 1 of 4 waiting, slots used 1/1 \[priority\]' "$dir/waiter-4" ||
      fail "priority status omitted the priority marker or queue position"
    printf -v log_command '%q ' bash -c 'echo "$1" >> "$2"' bash 4 "$order"
    printf -v log_command 'pid=%s cwd=%q command=%s' "$priority_pid" "$PWD" "${log_command% }"
    [ -f "$HEAVY_DIR/priority.log" ] || fail "priority admission was not logged"
    [ "$(wc -l < "$HEAVY_DIR/priority.log")" -eq 1 ] &&
      grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{4} ' "$HEAVY_DIR/priority.log" &&
      [[ "$(cat "$HEAVY_DIR/priority.log")" == *" $log_command" ]] ||
      fail "priority log did not contain exactly one admission with time, pid, cwd and command"
  fi
  echo "priority-$scenario: PASS"
}

owner_priority() (
  local output
  queue_fixture owner-priority
  touch "$HEAVY_DIR/PAUSE"
  output=$(HEAVY_OWNER=1 HEAVY_PRIORITY=1 timeout 5 "$heavy_bin" true 2>&1) ||
    fail "owner+priority did not run during PAUSE: $output"
  [[ "$output" == *"owner slot 1/1 acquired "* ]] || fail "owner+priority missed its reserved slot: $output"
  [ ! -e "$HEAVY_DIR/priority.log" ] || fail "owner admission was logged as priority"
  echo "priority-owner: PASS"
)

fifo_order() {
  local i expected actual
  queue_fixture fifo
  for ((i = 1; i <= 20; i++)); do
    enqueue "$i"
    await_output 'queued [0-9]+ of [0-9]+ waiting' "$dir/waiter-$i"
  done
  flock -u 7
  await_output '^20$' "$dir/order" 150
  for i in "${run_groups[@]}"; do
    wait "$i" || fail "waiter $i failed"
  done
  run_groups=()
  exec 7>&-
  expected=$(seq 20)
  actual=$(cat "$dir/order")
  [ "$actual" = "$expected" ] || fail "FIFO start order was $(paste -sd, "$dir/order"); expected 1 through 20"
  echo "fifo-order (20 waiters): PASS"
}

fifo_killed_waiter() {
  local first second third boot reused_ticket
  queue_fixture killed
  enqueue 1; first=$waiter
  await_output 'queued 1 of 1 waiting' "$dir/waiter-1"
  enqueue 2; second=$waiter
  await_output 'queued 2 of 2 waiting' "$dir/waiter-2"
  kill -KILL -- "-$first" || fail "could not kill the head waiter"
  wait "$first" 2>/dev/null || true
  await_output 'queued 1 of 1 waiting' "$dir/waiter-2"
  # Simulate PID reuse by adding an older ticket with the live PID and
  # a different start time. It must not add to the visible queue.
  read -r boot < /proc/sys/kernel/random/boot_id
  reused_ticket="$HEAVY_DIR/queue-batch.lock.ticket.1.$second.0.$boot"
  mkdir "$reused_ticket"
  enqueue 3; third=$waiter
  await_output 'queued 1 of 2 waiting' "$dir/waiter-2"
  await_output 'queued 2 of 2 waiting' "$dir/waiter-3"
  [ ! -e "$reused_ticket" ] || fail "reused PID ticket was not cleaned up"
  awk '/queued [0-9]+ of [0-9]+ waiting/ {
    for (i = 1; i <= NF; i++) if ($i == "queued") position = $(i+1) + 0
    if (previous && position > previous) exit 1
    previous = position
  }' "$dir/waiter-2" || fail "waiter 2 moved backwards in the queue"
  flock -u 7
  await_output '^3$' "$dir/order"
  wait "$second" && wait "$third" || fail "a surviving waiter failed"
  run_groups=()
  exec 7>&-
  [ "$(cat "$dir/order")" = $'2\n3' ] || fail "surviving waiters ran out of order"
  echo "fifo-killed-waiter and monotonic position: PASS"
}

# Wrap flock only for these fixtures. Record successful slot locks before
# heavy can start the payload, and stop the designated waiter while the
# queue lock is held.
instrument_flock() {
  local real_flock
  real_flock=$(command -v flock)
  mkdir -p "$dir/instrumented-bin"
  cat > "$dir/instrumented-bin/flock" <<'SH'
#!/usr/bin/env bash
if [[ ${!#} == 8 && -n ${PROBE_STATUS:-} && $1 != -x ]]; then
  touch "$PROBE_STATUS"
fi
if [[ $1 == -x && -n ${PROBE_MUTEX:-} ]]; then
  touch "$PROBE_MUTEX"
fi
if [[ $1 == -n && -n ${STOP_BEFORE_SLOT_LOCK:-} &&
      -s "$STOP_BEFORE_SLOT_LOCK" && ! -e "$STOP_BEFORE_SLOT_LOCK.stopped" ]]; then
  read -r target < "$STOP_BEFORE_SLOT_LOCK"
  kill -STOP -- "-$target" || exit 1
  until [[ $(ps -o stat= -p "$target") == T* ]]; do sleep 0.01; done
  touch "$STOP_BEFORE_SLOT_LOCK.stopped"
fi
"$REAL_FLOCK" "$@" || exit "$?"
if [[ $1 == -x && -n ${STOP_WAITER:-} && ! -e "$STOP_WAITER.stopped" ]]; then
  read -r target < "$STOP_WAITER"
  touch "$STOP_WAITER.stopped"
  kill -STOP -- "-$target"
elif [[ $1 == -n && $2 =~ ^[0-9]+$ && -n ${RECORD_ADMISSION:-} ]]; then
  if [[ $(readlink "/proc/$$/fd/$2") == "$HEAVY_DIR"/batch[123] ]]; then
    printf '%s\n' "$WAITER_NUMBER" >> "$RECORD_ADMISSION"
  fi
fi
SH
  chmod +x "$dir/instrumented-bin/flock"
  export REAL_FLOCK="$real_flock"
  export PATH="$dir/instrumented-bin:$PATH"
}

fifo_stopped_registration() {
  local stopped later
  queue_fixture stopped-registration
  instrument_flock
  STOP_WAITER="$dir/to-stop" setsid bash -c 'echo "$$" > "$1"; shift; exec "$@"' bash \
    "$dir/to-stop" "$heavy_bin" true 7>&- >"$dir/stopped.out" 2>&1 &
  stopped=$!
  run_groups+=("$stopped")
  # The flock wrapper creates this marker immediately before stopping the group.
  timeout 5 bash -c 'until [ -e "$1" ]; do sleep 0.05; done' bash "$dir/to-stop.stopped" ||
    fail "registration did not reach the queue mutex"
  enqueue 2; later=$waiter
  flock -u 7
  await_output '^2$' "$dir/order"
  [[ $(ps -o stat= -p "$stopped") == T* ]] || fail "the registration waiter was not stopped"
  kill -CONT -- "-$stopped"
  wait "$later" && wait "$stopped" || fail "a registration waiter failed"
  run_groups=()
  exec 7>&-
  echo "fifo-stopped-registration: PASS"
}

fifo_stopped_admission() {
  local first second third
  local -a first_ticket
  queue_fixture stopped-admission
  touch "$HEAVY_DIR/PAUSE"
  instrument_flock
  STOP_BEFORE_SLOT_LOCK="$dir/stop-before-slot" enqueue 1; first=$waiter
  await_output 'queued 1 of 1 waiting' "$dir/waiter-1"
  first_ticket=("$HEAVY_DIR"/queue-batch.lock.ticket.*."$first".*)
  printf '%s\n' "$first" > "$dir/stop-before-slot"
  enqueue 2; second=$waiter
  await_output 'queued 2 of 2 waiting' "$dir/waiter-2"
  flock -u 7
  rm "$HEAVY_DIR/PAUSE"
  timeout 5 bash -c 'until [ -e "$1" ]; do sleep 0.05; done' bash "$dir/stop-before-slot.stopped" ||
    fail "the first waiter was not stopped immediately before the slot flock"
  await_output '^2$' "$dir/order"
  [[ $(ps -o stat= -p "$first") == T* ]] || fail "the second payload ran only after the first waiter resumed"
  [ -d "${first_ticket[0]}" ] || fail "the stopped waiter lost its original ticket"

  touch "$HEAVY_DIR/PAUSE"
  enqueue 3; third=$waiter
  await_output 'queued 1 of 1 waiting' "$dir/waiter-3"
  kill -CONT -- "-$first"
  timeout 3 bash -c 'while [[ $(ps -o stat= -p "$1") == T* ]]; do sleep 0.01; done' bash "$first" ||
    fail "the first waiter did not resume"
  rm "$HEAVY_DIR/PAUSE"
  await_output '^3$' "$dir/order"
  wait "$first" && wait "$second" && wait "$third" || fail "an admission waiter failed"
  run_groups=()
  exec 7>&-
  [ "$(cat "$dir/order")" = $'2\n1\n3' ] || fail "the resumed waiter did not reclaim its original position"
  echo "fifo-stopped-admission (SIGSTOP immediately before slot flock): PASS"
}

fifo_pause_before_ack() {
  local waiter log="$dir/pause-before-ack.out"
  local -a ticket
  queue_fixture pause-before-ack
  # Hold the ack until PAUSE has been created after the reservation arrives.
  cat > "$dir/delay-ack" <<'SH'
read() {
  builtin read "$@" || return "$?"
  if [[ ${2:-} == acquired && ! -e "$HEAVY_DIR/pause-injected" ]]; then
    : > "$HEAVY_DIR/PAUSE"
    : > "$HEAVY_DIR/pause-injected"
  fi
}
SH
  BASH_ENV="$dir/delay-ack" setsid "$heavy_bin" bash -c 'echo "payload started"' \
    7>&- >"$log" 2>&1 &
  waiter=$!
  run_groups+=("$waiter")
  await_output 'queued 1 of 1 waiting' "$log"
  ticket=("$HEAVY_DIR"/queue-batch.lock.ticket.*."$waiter".*)
  flock -u 7
  await_output 'host busy|^payload started$' "$log"
  [ -e "$HEAVY_DIR/PAUSE" ] || fail "PAUSE was not injected before ack"
  if grep -q '^payload started$' "$log"; then fail "payload started while PAUSE was set"; fi
  [ -d "${ticket[0]}" ] || fail "PAUSE removed the original ticket"
  flock -n 7 || fail "PAUSE left the reservation locked"
  exec 7>&-
  rm "$HEAVY_DIR/PAUSE"
  await_output '^payload started$' "$log"
  wait "$waiter" || fail "waiter failed after PAUSE was removed"
  run_groups=()
  echo "fifo-pause-before-ack: PASS"
}

fifo_concurrent_admission() {
  local i entry number seq
  local -a ticket_order=() waiters=() expected=()
  export HEAVY_DIR="$dir/admission" HEAVY_BATCH_SLOTS=3 HEAVY_POLL=0.05 HEAVY_PROGRESS=60
  mkdir "$HEAVY_DIR"
  touch "$HEAVY_DIR/PAUSE"
  exec 7>"$HEAVY_DIR/queue-batch.lock"
  flock 7
  instrument_flock
  for ((i = 1; i <= 12; i++)); do
    PROBE_MUTEX="$dir/probe-$i" RECORD_ADMISSION="$dir/admissions" WAITER_NUMBER=$i \
      setsid "$heavy_bin" bash -c 'until [ -e "$1" ]; do sleep 0.05; done' bash "$dir/release" \
      7>&- >"$dir/admit-$i" 2>&1 &
    waiters[i]=$!
    run_groups+=("$!")
  done
  timeout 8 bash -c 'until [ "$(find "$1" -name "probe-*" | wc -l)" -eq 12 ]; do sleep 0.05; done' bash "$dir" ||
    fail "all 12 registrants did not contend for the mutex"
  flock -u 7
  exec 7>&-
  # All contenders have registered with PAUSE still set. Derive arrival
  # order from their tickets, independently of launch and payload timing.
  for i in "${!waiters[@]}"; do
    await_output 'queued [0-9]+ of [0-9]+ waiting' "$dir/admit-$i"
    for entry in "$HEAVY_DIR"/queue-batch.lock.ticket.*."${waiters[i]}".*; do
      [ -d "$entry" ] || fail "waiter $i has no ticket"
      seq=${entry#*.lock.ticket.}
      ticket_order[${seq%%.*}]=$i
    done
  done
  expected=("${ticket_order[@]}")
  number=${expected[0]}
  kill -STOP -- "-${waiters[number]}"
  timeout 3 bash -c 'until [[ $(ps -o stat= -p "$1") == T* ]]; do sleep 0.01; done' bash "${waiters[number]}" ||
    fail "first ticket did not stop"
  rm "$HEAVY_DIR/PAUSE"
  await_output "^${expected[3]}$" "$dir/admissions"
  [ "$(cat "$dir/admissions")" = "$(printf '%s\n' "${expected[@]:1:3}")" ] ||
    fail "three free slots were not admitted in runnable ticket order"
  [[ $(ps -o stat= -p "${waiters[number]}") == T* ]] || fail "head was no longer stopped"
  kill -CONT -- "-${waiters[number]}"
  timeout 3 bash -c 'while [[ $(ps -o stat= -p "$1") == T* ]]; do sleep 0.01; done' bash "${waiters[number]}" ||
    fail "first ticket did not resume"
  touch "$dir/release"
  await_output "^${expected[11]}$" "$dir/admissions"
  for i in "${run_groups[@]}"; do wait "$i" || fail "an admission waiter failed"; done
  run_groups=()
  [ "$(cat "$dir/admissions")" = "$(printf '%s\n' "${expected[@]:1:3}" "${expected[0]}" "${expected[@]:4}")" ] ||
    fail "contended admissions did not follow ticket order after the head resumed"
  echo "fifo-concurrent-admission (12 contenders, 3 slots, stopped/resumed head): PASS"
}

paused_legacy_cancel() {
  local legacy status=0
  export HEAVY_DIR="$dir/legacy" HEAVY_POLL=0.1
  mkdir "$HEAVY_DIR"
  touch "$HEAVY_DIR/PAUSE"
  if [ -n "${HEAVY_LEGACY_BIN:-}" ]; then
    setsid "$HEAVY_LEGACY_BIN" true >"$dir/legacy.out" 2>&1 &
    legacy=$!
    run_groups+=("$legacy")
    await_output 'host busy' "$dir/legacy.out"
  else
    # Pre-FIFO heavy retained this lock for its whole wait under PAUSE.
    exec 7>"$HEAVY_DIR/queue-batch.lock"
    flock 7
  fi
  instrument_flock
  PROBE_MUTEX="$dir/detached-lock-attempt" "$heavy_bin" --detach legacy-cancel touch "$dir/legacy.ran" 7>&- >/dev/null ||
    fail "could not start the detached waiter"
  run_groups+=("$(cat "$HEAVY_RUN_DIR/legacy-cancel.pid")")
  timeout 4 bash -c 'until [ -e "$1" ]; do sleep 0.05; done' bash "$dir/detached-lock-attempt" ||
    fail "detached waiter did not reach the legacy mutex"
  timeout 3 "$heavy_bin" --cancel legacy-cancel || fail "cancel blocked behind the legacy mutex during PAUSE"
  "$heavy_bin" --wait legacy-cancel --max 1 || status=$?
  [ "$status" -eq 143 ] && [ -e "$HEAVY_DIR/PAUSE" ] && [ ! -e "$dir/legacy.ran" ] ||
    fail "detached cancellation did not finish cleanly under PAUSE (exit $status)"
  unset 'run_groups[-1]'
  if [ -n "${HEAVY_LEGACY_BIN:-}" ]; then
    kill -KILL -- "-$legacy"
    wait "$legacy" 2>/dev/null || true
    unset 'run_groups[-1]'
  else
    exec 7>&-
  fi
  echo "paused-legacy-cancel: PASS"
}

pause_with_slow_progress() {
  local pid released started
  local HEAVY_DIR="$dir/slow-progress-slots"
  mkdir "$HEAVY_DIR" "$dir/slow-progress-bin"
  touch "$HEAVY_DIR/PAUSE"
  cat > "$dir/slow-progress-bin/awk" <<'SH'
#!/usr/bin/env bash
if [[ ${!#} == /proc/locks ]]; then
  : > "$PROGRESS_ENTERED"
  sleep 8
  echo 0
else
  exec "$REAL_AWK" "$@"
fi
SH
  cat > "$dir/slow-progress-bin/setsid" <<'SH'
#!/usr/bin/env bash
if [[ ${4:-} == --queue-slot-status ]]; then
  : > "$PROGRESS_ENTERED"
  sleep 8
  echo 0
  exit
fi
exec "$REAL_SETSID" "$@"
SH
  chmod +x "$dir/slow-progress-bin/"{awk,setsid}
  REAL_AWK="$(command -v awk)" REAL_SETSID="$(command -v setsid)" \
    PATH="$dir/slow-progress-bin:$PATH" PROGRESS_ENTERED="$dir/progress-entered" \
    HEAVY_POLL=1 HEAVY_PROGRESS=60 setsid "$heavy_bin" bash -c 'echo "$EPOCHREALTIME" > "$1"' bash "$dir/started" \
    >"$dir/slow-progress.out" 2>&1 &
  pid=$!
  run_groups+=("$pid")
  timeout 6 bash -c 'until [[ -e $1 ]]; do sleep 0.05; done' bash "$dir/progress-entered" ||
    fail "waiter did not reach the progress read"
  [ ! -e "$dir/started" ] || fail "waiter ran despite PAUSE"
  released=$EPOCHREALTIME
  rm "$HEAVY_DIR/PAUSE"
  timeout 10 bash -c 'until [[ -s $1 ]]; do sleep 0.05; done' bash "$dir/started" ||
    fail "waiter never started after PAUSE removal"
  read -r started < "$dir/started"
  awk -v released="$released" -v started="$started" 'BEGIN {
    elapsed = started - released
    printf "pause-with-slow-progress: %.3fs after PAUSE removal (limit 5s)\n", elapsed
    exit !(elapsed >= 0 && elapsed < 5)
  }' || fail "slow progress blocked admission after PAUSE removal"
  wait "$pid" || fail "waiter exited unsuccessfully"
  run_groups=()
}

queue_reporter_term() {
  local pid reader status=0
  mkdir "$HEAVY_DIR"
  touch "$HEAVY_DIR/PAUSE"
  exec 7<"$HEAVY_DIR"
  flock 7
  instrument_flock
  mkfifo "$dir/reporter-stderr"
  setsid bash -c 'cat "$1"; echo EOF' bash "$dir/reporter-stderr" 7>&- >"$dir/reporter.out" &
  reader=$!
  run_groups+=("$reader")
  PROBE_STATUS="$dir/status-entered" HEAVY_PROGRESS=60 setsid "$heavy_bin" true \
    7>&- 2>"$dir/reporter-stderr" &
  pid=$!
  run_groups+=("$pid")
  timeout 5 bash -c 'until [[ -e $1 ]]; do sleep 0.05; done' bash "$dir/status-entered" ||
    fail "waiter did not reach the directory lock"
  kill -TERM "$pid"
  wait "$pid" || status=$?
  unset 'run_groups[-1]'
  [ "$status" -eq 143 ] || fail "queued waiter exited $status after TERM"
  exec 7>&-
  await_output '^EOF$' "$dir/reporter.out"
  wait "$reader"
  run_groups=()
  if grep -q 'estimated queue position' "$dir/reporter.out"; then
    fail "queue reporter printed after its waiter exited"
  fi
  echo "queue-reporter-term: PASS"
}

queue_reporter_rate() {
  local pid count
  mkdir -p "$HEAVY_DIR"
  touch "$HEAVY_DIR/PAUSE"
  HEAVY_POLL=0.1 HEAVY_PROGRESS=1 setsid "$heavy_bin" true >"$dir/rate.out" 2>&1 &
  pid=$!
  run_groups+=("$pid")
  await_output 'estimated queue position' "$dir/rate.out"
  sleep 5.5
  count=$(grep -c 'estimated queue position' "$dir/rate.out")
  kill -TERM "$pid"
  wait "$pid" 2>/dev/null || true
  run_groups=()
  [ "$count" -ge 6 ] && [ "$count" -le 7 ] ||
    fail "expected 6–7 queue reports, got $count"
  echo "queue-reporter-rate ($count reports): PASS"
}

queue_reporter_lock_timeout() {
  local status=0
  mkdir -p "$HEAVY_DIR"
  exec 7<"$HEAVY_DIR"
  flock 7
  timeout 8 "$heavy_bin" --queue-slot-status "$HEAVY_DIR" batch 1 7>&- || status=$?
  exec 7>&-
  [ "$status" -eq 1 ] || fail "directory lock probe exited $status, expected 1"
  echo "queue-reporter-lock-timeout: PASS"
}

queue_free_slot() {
  local pid
  # PAUSE keeps an existing, unlocked slot available while the waiter reports.
  touch "$HEAVY_DIR/PAUSE" "$HEAVY_DIR/batch1"
  setsid "$heavy_bin" true >"$dir/free-slot.out" 2>&1 &
  pid=$!
  run_groups+=("$pid")
  await_output 'estimated queue position: queued 1 of 1 waiting, slots used 0/1' "$dir/free-slot.out"
  rm "$HEAVY_DIR/PAUSE"
  wait "$pid" || fail "free-slot waiter exited unsuccessfully"
  run_groups=()
  echo "queue-free-slot: PASS"
}

fifo_poll_cost() {
  local i mode=$1
  queue_fixture "poll-$mode"
  if [ "$mode" = paused ]; then touch "$HEAVY_DIR/PAUSE"; fi
  export HEAVY_PROGRESS=60
  for ((i = 1; i <= 32; i++)); do
    setsid bash -x "$heavy_bin" true 7>&- >"$dir/poll-$i" 2>&1 &
    run_groups+=("$!")
  done
  for ((i = 1; i <= 32; i++)); do
    await_output '^\[heavy\] estimated queue position' "$dir/poll-$i"
  done
  sleep 0.6
  for ((i = 1; i <= 32; i++)); do
    [ "$(grep -c '^+ queue_snapshot$' "$dir/poll-$i")" -eq 1 ] ||
      fail "$mode waiter $i ran extra full ticket scans between progress reports"
  done
  for i in "${run_groups[@]}"; do kill -KILL -- "-$i" 2>/dev/null || true; done
  for i in "${run_groups[@]}"; do wait "$i" 2>/dev/null || true; done
  run_groups=()
  exec 7>&-
  echo "fifo-poll-cost ($mode, 32 waiters): PASS"
}

playwright_regressions() {
  local status=0
  mkdir -p "$dir/bin"
  printf '#!/bin/sh\ntouch "$TESTMARK"\n' > "$dir/bin/npx"
  chmod +x "$dir/bin/npx"
  export PATH="$dir/bin:$PATH" TESTMARK="$dir/playwright-wrapper.ran"

  if [ "${1:-}" != playwright-options ]; then
    "$heavy_bin" /usr/bin/env npx playwright test >"$dir/playwright-wrapper" 2>&1 || status=$?
    [ "$status" -eq 64 ] && [ ! -e "$TESTMARK" ] || fail "wrapped bare Playwright reached the runner (exit $status)"
    "$heavy_bin" /usr/bin/env npx playwright test tests/a.spec.ts >"$dir/playwright-wrapper" 2>&1 ||
      fail "wrapped targeted Playwright was refused"
    [ -e "$TESTMARK" ] && grep -q 'test slot' "$dir/playwright-wrapper" ||
      fail "wrapped targeted Playwright missed the test lane"
    echo "playwright-wrappers: PASS"
  fi

  if [ "${1:-}" != playwright-wrappers ]; then
    "$heavy_bin" npx playwright test --workers 2 tests/cart.spec.ts >"$dir/playwright-workers" 2>&1 ||
      fail "Playwright --workers 2 with a spec was refused"
    grep -q 'test slot' "$dir/playwright-workers" || fail "Playwright --workers missed the test lane"
    rm "$TESTMARK"
    status=0
    "$heavy_bin" npx playwright test --unknown=value tests/a.spec.ts >"$dir/playwright-unknown" 2>&1 || status=$?
    [ "$status" -eq 64 ] && [ ! -e "$TESTMARK" ] &&
      grep -q 'unrecognized Playwright test option: --unknown' "$dir/playwright-unknown" ||
      fail "unknown Playwright option was not named and refused (exit $status)"
    echo "playwright-options: PASS"
  fi
}

playwright_effective_target() {
  local regression=$1 status=0
  local -a command
  mkdir -p "$dir/bin"
  printf '#!/bin/sh\ntouch "$TESTMARK"\n' > "$dir/bin/npx"
  chmod +x "$dir/bin/npx"
  export PATH="$dir/bin:$PATH" TESTMARK="$dir/$regression.ran"

  case "$regression" in
    playwright-last-grep)
      command=(npx --offline playwright test)
      "$heavy_bin" "${command[@]}" --grep apple >"$dir/playwright-effective" 2>&1 ||
        fail "Playwright with a nonempty grep was refused"
      grep -q 'test slot' "$dir/playwright-effective" || fail "Playwright grep missed the test lane"
      rm "$TESTMARK"
      command+=(--grep apple --grep '')
      ;;
    playwright-versioned)
      command=(npx --offline playwright@1.53.1 test)
      ;;
  esac
  "$heavy_bin" "${command[@]}" >"$dir/playwright-effective" 2>&1 || status=$?
  [ "$status" -eq 64 ] && [ ! -e "$TESTMARK" ] ||
    fail "$regression allowed the full suite to reach npx (exit $status)"
  if [ "$regression" = playwright-last-grep ]; then
    status=0
    "$heavy_bin" npx playwright test -gapple --grep= >"$dir/playwright-effective" 2>&1 || status=$?
    [ "$status" -eq 64 ] && [ ! -e "$TESTMARK" ] ||
      fail "an empty --grep= did not override an attached -g value (exit $status)"
  fi
  "$heavy_bin" "${command[@]}" tests/a.spec.ts >"$dir/playwright-effective" 2>&1 &&
    [ -e "$TESTMARK" ] && grep -q 'test slot' "$dir/playwright-effective" ||
    fail "$regression refused an explicitly targeted spec"
  echo "$regression: PASS"
}

cancel_ignoring_term() {
  local mode=${1:-cancel} pid status=0 child_state
  "$heavy_bin" --detach "$mode-ignoring-term" bash -c '
    trap "" TERM
    echo "$$" > "$1"
    exec sleep 30
  ' bash "$dir/ignoring.pid" >/dev/null || fail "could not detach TERM-ignoring fixture"
  pid=$(cat "$HEAVY_RUN_DIR/$mode-ignoring-term.pid")
  run_groups+=("$pid")
  await_output '^[0-9]+$' "$dir/ignoring.pid"
  if [ "$mode" = direct-term ]; then
    kill -TERM "$pid" || fail "could not signal the published PID"
  else
    timeout 14 "$heavy_bin" --cancel cancel-ignoring-term || fail "cancel did not return after escalating"
  fi
  "$heavy_bin" --wait "$mode-ignoring-term" --max 12 || status=$?
  flock -n "$HEAVY_DIR/batch1" true || fail "TERM-ignoring payload left the batch slot locked (wait exit $status)"
  [ "$status" -eq 143 ] || fail "TERM-ignoring cancellation returned $status, expected 143"
  child_state=$(ps -o stat= -p "$(cat "$dir/ignoring.pid")" || true)
  [[ -z "$child_state" || "$child_state" == Z* ]] || fail "TERM-ignoring payload still running"
  unset 'run_groups[-1]'
  echo "$mode-ignoring-term: PASS"
}

# The decided capacity: 8 test slots, 3 for everything else, 1 for the owner that also skips PAUSE.
# An uncommitted edit of these numbers was once wiped by a git reset and nobody noticed for days.
default_slots() (
  export HEAVY_DIR="$dir/defaults" HEAVY_POLL=1
  unset HEAVY_SLOTS HEAVY_BATCH_SLOTS HEAVY_OWNER
  mkdir -p "$HEAVY_DIR" "$dir/bin"
  printf '#!/bin/sh\nexit 0\n' > "$dir/bin/pytest"; chmod +x "$dir/bin/pytest"
  PATH="$dir/bin:$PATH"
  local lane want i
  for lane in "slot 8 test pytest -k x" "batch 3 batch true"; do
    set -- $lane; want=$2
    # Hold all but the last slot: the run must get the last one. Hold it too: the run must wait.
    for ((i = 1; i < want; i++)); do exec {fd}>"$HEAVY_DIR/$1$i"; flock "$fd"; done
    timeout 5 "$heavy_bin" "${@:4}" 2>&1 | grep -q "$3 slot $want/$want acquired" || fail "$3 lane does not have $want slots"
    exec {fd}>"$HEAVY_DIR/$1$want"; flock "$fd"
    if timeout 3 "$heavy_bin" "${@:4}" >/dev/null 2>&1; then fail "$3 lane has more than $want slots"; fi
  done
  touch "$HEAVY_DIR/PAUSE"
  HEAVY_OWNER=1 timeout 5 "$heavy_bin" true 2>&1 | grep -q 'owner slot 1/1' || fail "owner run did not get its own slot during a pause"
  # A terminal alone means a person; a terminal opened by a coding agent does not.
  local -a person=(env -u CLAUDECODE -u CODEX_THREAD_ID -u CODEX_CI -u AI_AGENT -u GEMINI_CLI -u QWEN_CODE)
  "${person[@]}" timeout 5 script -qec "$heavy_bin true" /dev/null </dev/null | grep -q 'owner slot 1/1' || fail "terminal run did not use the owner slot"
  "${person[@]}" timeout 5 script -qec "$heavy_bin --detach owner true" /dev/null </dev/null >/dev/null
  "$heavy_bin" --wait owner --max 5 >/dev/null || fail "detached terminal run did not keep the owner slot"
  if "${person[@]}" CODEX_CI=1 timeout 3 script -qec "$heavy_bin true" /dev/null </dev/null | grep -q 'owner slot'; then
    fail "an agent took the owner slot"
  fi
  echo "default-slots: PASS"
)

# Allow a single regression to be run against a deliberately reverted fix.
export HEAVY_DIR="$dir/regression-slots" HEAVY_RUN_DIR="$dir/runs"
export HEAVY_SLOTS=1 HEAVY_BATCH_SLOTS=1 HEAVY_OWNER=0
case "${1:-}" in
  priority-order|priority-pause|priority-fifo|priority-lanes|priority-mixed|priority-swap|priority-in-place) priority_order "${1#priority-}"; exit ;;
  priority-owner) owner_priority; exit ;;
  fifo-order) fifo_order; exit ;;
  fifo-stopped-registration) fifo_stopped_registration; exit ;;
  fifo-stopped-admission) fifo_stopped_admission; exit ;;
  fifo-pause-before-ack) fifo_pause_before_ack; exit ;;
  fifo-concurrent-admission) fifo_concurrent_admission; exit ;;
  paused-legacy-cancel) paused_legacy_cancel; exit ;;
  pause-with-slow-progress) pause_with_slow_progress; exit ;;
  queue-reporter-term) queue_reporter_term; exit ;;
  queue-reporter-rate) queue_reporter_rate; exit ;;
  queue-reporter-lock-timeout) queue_reporter_lock_timeout; exit ;;
  queue-free-slot) mkdir "$HEAVY_DIR"; queue_free_slot; exit ;;
  fifo-poll-cost-paused) fifo_poll_cost paused; exit ;;
  fifo-poll-cost-saturated) fifo_poll_cost saturated; exit ;;
  fifo-killed-waiter) fifo_killed_waiter; exit ;;
  shell-test-lanes) shell_test_lanes; exit ;;
  node-test-lanes) positional_test_lanes node; exit ;;
  dart-test-lanes) positional_test_lanes dart; exit ;;
  playwright-wrappers|playwright-options) playwright_regressions "$1"; exit ;;
  playwright-last-grep|playwright-versioned) playwright_effective_target "$1"; exit ;;
  cancel-ignoring-term) cancel_ignoring_term; exit ;;
  direct-term-ignoring-term) cancel_ignoring_term direct-term; exit ;;
  default-slots) default_slots; exit ;;
  "") ;;
  *) fail "unknown regression: $1" ;;
esac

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

queue_free_slot

# Hold the only slot and queue a foreground run ahead of a detached run.
exec 7>"$HEAVY_DIR/batch1"
flock 7
"$heavy_bin" true 7>&- >"$dir/foreground" 2>&1 &
foreground=$!
sleep_pids+=("$foreground")
await_output 'estimated queue position: queued 1 of 1 waiting, slots used 1/1' "$dir/foreground"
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

# FINDING 1: cancelling a queued run releases its place without running the payload.
exec 7>"$HEAVY_DIR/batch1"
flock 7
"$heavy_bin" --detach cancel-queued touch "$dir/cancel-queued.ran" 7>&- >/dev/null
queued_pid=$(cat "$HEAVY_RUN_DIR/cancel-queued.pid")
run_groups+=("$queued_pid")
await_output 'estimated queue position:' "$HEAVY_RUN_DIR/cancel-queued.log"
"$heavy_bin" --cancel cancel-queued
status=0
"$heavy_bin" --wait cancel-queued --max 4 || status=$?
[ "$status" -eq 143 ] || fail "queued cancellation returned $status, expected 143"
exec 7>&-
flock -w 3 "$HEAVY_DIR/queue-batch.lock" true || fail "queued cancellation left the queue locked"
[ ! -e "$dir/cancel-queued.ran" ] || fail "cancelled queued payload started"
unset 'run_groups[-1]'
echo "cancel-queued: PASS"

# A TERM to the advertised PID must also stop grandchildren and release the slot.
"$heavy_bin" --detach cancel-running bash -c '
  sleep 30 &
  echo "$!" > "$1"
  wait
' bash "$dir/leaf.pid" >/dev/null
running_pid=$(cat "$HEAVY_RUN_DIR/cancel-running.pid")
run_groups+=("$running_pid")
await_output '^[0-9]+$' "$dir/leaf.pid"
kill -TERM "$running_pid"
status=0
"$heavy_bin" --wait cancel-running --max 4 || status=$?
[ "$status" -eq 143 ] || fail "running cancellation returned $status, expected 143"
leaf_state=$(ps -o stat= -p "$(cat "$dir/leaf.pid")" || true)
[[ -z "$leaf_state" || "$leaf_state" == Z* ]] || fail "cancelled payload grandchild still running"
flock -n "$HEAVY_DIR/batch1" true || fail "running cancellation left the batch slot locked"
unset 'run_groups[-1]'
echo "cancel-running: PASS"

# FINDING 2: option values do not count as selectors, but -g does.
rm "$TESTMARK"
for option in --config --reporter --project; do
  status=0
  "$heavy_bin" npx playwright test "$option" tests/playwright.config.ts >"$dir/playwright-option" 2>&1 || status=$?
  [ "$status" -eq 64 ] && [ ! -e "$TESTMARK" ] || fail "Playwright $option value counted as a target"
done
"$heavy_bin" npx playwright test --config tests/playwright.config.ts -g checkout >"$dir/playwright-grep" 2>&1 ||
  fail "Playwright -g checkout was refused"
[ -e "$TESTMARK" ] && grep -Eq 'test slot' "$dir/playwright-grep" || fail "Playwright -g missed the test lane"
echo "playwright-option-selectors: PASS"

# FINDING 3: an old rc alone must prevent a new generation.
"$heavy_bin" --detach previous false >/dev/null
status=0
"$heavy_bin" --wait previous --max 4 || status=$?
[ "$status" -eq 1 ] && [ "$(cat "$HEAVY_RUN_DIR/previous.rc")" = 1 ] ||
  fail "previous command did not record exit code 1"
rm "$HEAVY_RUN_DIR"/previous.{pid,log,identity,status}
status=0
"$heavy_bin" --detach previous true >"$dir/stale-state" 2>&1 || status=$?
[ "$status" -eq 1 ] && [ ! -e "$HEAVY_RUN_DIR/previous.pid" ] &&
  grep -q 'state already exists' "$dir/stale-state" || fail "detach accepted a stale rc"
echo "stale-run-state: PASS"

# FINDING 4: simulate PID reuse by pointing at a real live session leader
# with the wrong start time in the recorded identity.
"$heavy_bin" --detach identity-donor sleep 30 >/dev/null
donor_pid=$(cat "$HEAVY_RUN_DIR/identity-donor.pid")
run_groups+=("$donor_pid")
printf '%s\n' "$donor_pid" > "$HEAVY_RUN_DIR/recycled.pid"
read -r boot_id start < "$HEAVY_RUN_DIR/identity-donor.identity"
printf '%s %s\n' "$boot_id" "$((start + 1))" > "$HEAVY_RUN_DIR/recycled.identity"
status=0
"$heavy_bin" --wait recycled --max 0 >"$dir/identity-result" 2>&1 || status=$?
[ "$status" -eq 1 ] && grep -q 'exited without an exit code' "$dir/identity-result" ||
  fail "wait accepted a recycled PID"
"$heavy_bin" --cancel identity-donor
status=0
"$heavy_bin" --wait identity-donor --max 4 || status=$?
[ "$status" -eq 143 ] || fail "identity fixture did not cancel"
unset 'run_groups[-1]'
echo "recycled-run-pid: PASS"

fifo_order
for scenario in order pause fifo lanes mixed swap in-place; do priority_order "$scenario"; done
owner_priority || exit 1
rm "$dir/order"
fifo_killed_waiter
original_path=$PATH
rm "$dir/order"
fifo_stopped_registration
rm "$dir/order"
export PATH="$original_path"
fifo_stopped_admission
rm "$dir/order"
export PATH="$original_path"
fifo_pause_before_ack
fifo_concurrent_admission
export PATH="$original_path"
paused_legacy_cancel
export PATH="$original_path"
pause_with_slow_progress
HEAVY_DIR="$dir/reporter-term-slots" queue_reporter_term
export PATH="$original_path"
HEAVY_DIR="$dir/reporter-rate-slots" queue_reporter_rate
HEAVY_DIR="$dir/reporter-lock-slots" queue_reporter_lock_timeout
fifo_poll_cost paused
fifo_poll_cost saturated
default_slots
shell_test_lanes
positional_test_lanes node
positional_test_lanes dart
playwright_regressions
playwright_effective_target playwright-last-grep
playwright_effective_target playwright-versioned
cancel_ignoring_term
cancel_ignoring_term direct-term

echo "heavy-test: PASS"
