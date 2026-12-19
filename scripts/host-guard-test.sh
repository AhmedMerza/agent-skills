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
# Runners (all MR, not_protected, "xeroz mr" in name). Default keep list is 3,13. #4 shares project 100 with #3 but has another
# tag (project assignment != job eligibility), so it must still be paused. 3,13 must never be PUT; 4,5,9 must be.
cat > "$t/glab" <<'G'
#!/usr/bin/env bash
# args: api [-X PUT] runners... [-f paused=..]
echo "$*" >> "$FAKE_LOG"
[ "$1" = api ] && shift
if [ "$1" = -X ]; then echo "PUT ${3}" >> "$FAKE_PUTS"; echo "$*" | grep -q paused=true && touch "$FAKE_DIR/paused.${3#runners/}" || rm -f "$FAKE_DIR/paused.${3#runners/}"; echo '{}'; exit 0; fi
mk() { # id projects
  p=false; [ -e "$FAKE_DIR/paused.$1" ] && p=true
  echo "{\"id\":$1,\"description\":\"xeroz mr runner $1\",\"access_level\":\"not_protected\",\"tag_list\":[\"xeroz-mr-$1\"],\"paused\":$p,\"projects\":[$2]}"; }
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
grep -q "kept runners: 3, 13 (HOST_GUARD_KEEP)" "$t/alert" || fail "alert lacks kept runners: $(tail -2 "$t/alert")"
: > "$FAKE_PUTS"
guard 10; guard 10              # lo twice: resume
[ "$(puts)" = "PUT runners/4 PUT runners/5 PUT runners/9 " ] || fail "resume PUTs wrong: $(puts)"
ls "$t"/paused.* >/dev/null 2>&1 && fail "runners still paused"
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE not removed"
grep -q "runners?per_page" "$FAKE_LOG" || fail "fake glab never saw the runner list call (guard not using it)"
echo "host-guard-test: PASS"
