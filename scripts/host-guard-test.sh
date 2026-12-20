#!/usr/bin/env bash
# host-guard-test — staged load guard against a fake glab, temp state dir. No network, no real GitLab.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
guard_sh="${HOST_GUARD_SCRIPT:-$root/scripts/host-guard.sh}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
# FAIL CLOSED: a guard that does not honor the fake glab would hit the real GitLab with a simulated high load.
# Nothing below may run unless the script is proven fake-aware. Fake glab is first on PATH, GITLAB_HOST is invalid.
export GITLAB_HOST=invalid.localhost
mkdir -p "$t/bin"
abort() { echo "ABORT: $* — not running any simulated load (would risk the real GitLab)" >&2; exit 3; }
grep -q 'HOST_GUARD_GLAB' "$guard_sh" || abort "$guard_sh does not honor HOST_GUARD_GLAB"
pf=$(HOST_GUARD_STATE_DIR="$t/pf" HOST_GUARD_LOAD=10 HOST_GUARD_NOTIFY=0 HEAVY_DIR="$t/pf-heavy" \
     HOST_GUARD_ALERT_FILE="$t/pf-alert" PATH="$t/bin:$PATH" "$guard_sh" 2>&1 >/dev/null); pf_rc=$?
[ "$pf_rc" = 2 ] || abort "$guard_sh did not refuse test mode without HOST_GUARD_GLAB (exit $pf_rc)"
# Runners (all MR, not_protected, "xeroz mr" in name). Lane rule: 3,4,5,9 share one tag set (lane A), 13 is alone in
# lane B. Stage 2 pauses 9,5,4 (descending) and never 3 (last of lane A) or 13 (last of lane B).
cat > "$t/glab" <<'G'
#!/usr/bin/env bash
# args: api [-X PUT] runners... [-f paused=..]
echo "$*" >> "$FAKE_LOG"
[ "$1" = api ] && shift
if [ "$1" = -X ]; then echo "PUT ${3}" >> "$FAKE_PUTS"; echo "$*" | grep -q paused=true && touch "$FAKE_DIR/paused.${3#runners/}" || rm -f "$FAKE_DIR/paused.${3#runners/}"; echo '{}'; exit 0; fi
mk() { # id projects
  p=false; [ -e "$FAKE_DIR/paused.$1" ] && p=true
  tags="${3:-\"xeroz-mr-a\"}"; [ "$1" = 13 ] && tags='"xeroz-mr-native"'
  echo "{\"id\":$1,\"description\":\"xeroz mr runner $1\",\"access_level\":\"not_protected\",\"tag_list\":[$tags],\"paused\":$p,\"projects\":[$2]}"; }
if [ "${FAKE_SET:-}" = incident ]; then   # 2026-12-20: runner -> projects -> tags as seen live
  case "$1" in
    runners\?*) echo '[{"id":3},{"id":4},{"id":5},{"id":9},{"id":10},{"id":13},{"id":14}]' ;;
    runners/3) mk 3 '{"id":148}' '"xeroz-mr-148"' ;;
    runners/4) mk 4 '{"id":148},{"id":151}' '"xeroz-mr-151"' ;;
    runners/5) mk 5 '{"id":148}' '"xeroz-full","xeroz-full-mr-148"' ;;
    runners/9) mk 9 '{"id":148}' '"xeroz-shell-mr-148"' ;;   # stale/offline
    runners/10) mk 10 '{"id":151}' '"xeroz-shell-mr-151"' ;;
    runners/13) mk 13 '{"id":151}' '"xeroz-mr-151-native"' ;;
    runners/14) mk 14 '{"id":151}' '"xeroz-mr-151-sqlite-burst"' ;;
  esac
  exit 0
fi
case "$1" in
  runners\?*) echo '[{"id":3},{"id":4},{"id":5},{"id":9},{"id":13}]' ;;
  runners/3) mk 3 '{"id":100}' ;;
  runners/4) mk 4 '{"id":100}' ;;
  runners/5) mk 5 '{"id":100},{"id":200}' ;;
  runners/9) mk 9 '{"id":200}' ;;
  runners/13) mk 13 '{"id":200}' ;;
esac
G
chmod +x "$t/glab"; cp "$t/glab" "$t/bin/glab"
export PATH="$t/bin:$PATH" FAKE_DIR="$t" FAKE_LOG="$t/glab.log" FAKE_PUTS="$t/puts.log"; : > "$FAKE_PUTS"
export HOST_GUARD_GLAB="$t/glab" HOST_GUARD_STATE_DIR="$t/state" HEAVY_DIR="$t/heavy" HOST_GUARD_ALERT_FILE="$t/alert" HOST_GUARD_NOTIFY=0
export HOST_GUARD_DISK_FREE_GB=500 HOST_GUARD_DISK_MIN_GB=30   # fake free GB: never read the real disk
guard() { HOST_GUARD_LOAD=$1 "$guard_sh" >/dev/null 2>&1; }
puts() { sort "$FAKE_PUTS" | tr '\n' ' '; }

guard 150                       # hi=1: nothing
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE at hi=1"
guard 150                       # hi=2: stage 1 only
[ -e "$t/heavy/PAUSE" ] || fail "no PAUSE at hi=2"
[ ! -s "$FAKE_PUTS" ] || fail "runner PUT at hi=2: $(puts)"
guard 150                       # hi=3: stage 2 pauses everything except the keep list 3,13
[ "$(puts)" = "PUT runners/4 PUT runners/5 PUT runners/9 " ] || fail "stage 2 PUTs wrong (want 4,5,9 only): $(puts)"
[ ! -e "$t/paused.3" ] && [ ! -e "$t/paused.13" ] || fail "keep-list runner 3/13 was paused"
grep -q "kept: last runner of each tag lane" "$t/alert" || fail "alert lacks kept note: $(tail -2 "$t/alert")"
: > "$FAKE_PUTS"
guard 10; guard 10              # lo twice: resume ONE runner (last paused = 4), rest stay paused; heavy PAUSE released on its own (load<70)
[ "$(puts)" = "PUT runners/4 " ] || fail "staggered resume #1 wrong: $(puts)"
[ ! -e "$t/heavy/PAUSE" ] && [ -e "$t/paused.9" ] && [ -e "$t/paused.5" ] && [ ! -e "$t/paused.4" ] || fail "state after resume #1"
guard 150                       # spike mid-resume: lo resets, nothing more resumed
guard 10                        # lo=1 only
[ "$(puts)" = "PUT runners/4 " ] || fail "resume after spike / at lo=1: $(puts)"
guard 10                        # lo=2: next one (5)
[ "$(puts)" = "PUT runners/4 PUT runners/5 " ] || fail "staggered resume #2 wrong: $(puts)"
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE back while runner 9 still paused"
guard 10                        # last one (9): list empty
[ "$(puts)" = "PUT runners/4 PUT runners/5 PUT runners/9 " ] || fail "staggered resume #3 wrong: $(puts)"
ls "$t"/paused.* >/dev/null 2>&1 && fail "runners still paused"
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE not removed"
grep -q "resumed runner 9 (0 still paused)" "$t/state/guard.log" || fail "no per-runner resume log line"
grep -q "runners?per_page" "$FAKE_LOG" || fail "fake glab never saw the runner list call (guard not using it)"

# --- disk trigger: first run below threshold pauses (stage 1 + 2); 30..40 GB stays paused; >40 resumes; load-high+disk-ok unchanged
: > "$FAKE_PUTS"; rm -rf "$t/state" "$t/heavy" "$t/alert"
HOST_GUARD_DISK_FREE_GB=20 guard 10    # load low, disk 20 < 30, first run
[ -e "$t/heavy/PAUSE" ] || fail "disk low: no PAUSE on first run"
[ "$(puts)" = "PUT runners/4 PUT runners/5 PUT runners/9 " ] || fail "disk low: stage 2 PUTs wrong: $(puts)"
[ ! -e "$t/paused.3" ] && [ ! -e "$t/paused.13" ] || fail "disk low: keep-list runner paused"
grep -q "ALERT: disk free 20.0 GB < 30" "$t/state/guard.log" || fail "no disk ALERT line in log"
: > "$FAKE_PUTS"
HOST_GUARD_DISK_FREE_GB=35 guard 10; HOST_GUARD_DISK_FREE_GB=35 guard 10
[ -e "$t/heavy/PAUSE" ] && [ -e "$t/paused.4" ] || fail "disk 35 (hysteresis band) resumed"
[ ! -s "$FAKE_PUTS" ] || fail "disk 35: unexpected PUTs: $(puts)"
HOST_GUARD_DISK_FREE_GB=45 guard 10; HOST_GUARD_DISK_FREE_GB=45 guard 10; HOST_GUARD_DISK_FREE_GB=45 guard 10
[ ! -e "$t/heavy/PAUSE" ] || fail "disk 45: PAUSE not removed"
ls "$t"/paused.* >/dev/null 2>&1 && fail "disk 45: runners still paused"
rm -rf "$t/state" "$t/heavy"; : > "$FAKE_PUTS"
HOST_GUARD_DISK_FREE_GB=500 guard 150; HOST_GUARD_DISK_FREE_GB=500 guard 150
[ -e "$t/heavy/PAUSE" ] && [ ! -s "$FAKE_PUTS" ] || fail "load high + disk ok changed (hi=2)"
HOST_GUARD_DISK_FREE_GB=500 guard 150
[ "$(puts)" = "PUT runners/4 PUT runners/5 PUT runners/9 " ] || fail "load high + disk ok hi=3 wrong: $(puts)"
grep -q "ALERT: disk" "$t/state/guard.log" && fail "disk ALERT with disk ok"

# --- regression 2026-12-20: runner #4 (tag xeroz-mr-151) is also assigned to project 148, whose jobs never use that tag.
# Per-project counting made #4 look like 148's remaining runner and paused 148's real lanes (#3, #5) and 151's native lane (#13).
# Every runner here is alone in its tag lane, so none may be paused and the "no extra MR runners" path must run.
rm -rf "$t/state" "$t/heavy" "$t/alert" "$t"/paused.*; : > "$FAKE_PUTS"
export FAKE_SET=incident
guard 150; guard 150; guard 150
[ ! -s "$FAKE_PUTS" ] || fail "incident: paused a last-of-lane runner: $(puts)"
ls "$t"/paused.* >/dev/null 2>&1 && fail "incident: a runner got paused"
grep -q "no extra MR runners to pause" "$t/state/guard.log" || fail "incident: no 'no extra MR runners to pause' line"
# --- heavy PAUSE has its own release (load < 70 twice), independent of the paused-runner list
rm -rf "$t/state" "$t/heavy" "$t/alert" "$t"/paused.*; : > "$FAKE_PUTS"; unset FAKE_SET
guard 150; guard 150; guard 150  # spike: PAUSE + runners 4,5,9 paused
: > "$FAKE_PUTS"
guard 65                         # hlo=1 only
[ -e "$t/heavy/PAUSE" ] || fail "heavy: PAUSE removed after one run at 65"
guard 65                         # hlo=2: PAUSE goes, runners stay
[ ! -e "$t/heavy/PAUSE" ] || fail "heavy: PAUSE kept after two runs at 65"
[ -e "$t/paused.4" ] && [ -e "$t/paused.5" ] && [ -e "$t/paused.9" ] || fail "heavy: runners resumed at load 65"
[ ! -s "$FAKE_PUTS" ] || fail "heavy: runner PUT at load 65: $(puts)"
rm -rf "$t/state" "$t/heavy"; guard 150; guard 150; guard 65
HOST_GUARD_DISK_FREE_GB=20 guard 65; HOST_GUARD_DISK_FREE_GB=20 guard 65
[ -e "$t/heavy/PAUSE" ] || fail "heavy: PAUSE removed while disk low"
echo "host-guard-test: PASS"
