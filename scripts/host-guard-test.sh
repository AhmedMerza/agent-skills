#!/usr/bin/env bash
# host-guard-test — staged load guard against a fake glab, temp state dir. No network, no real GitLab.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
# Runners (all MR, not_protected, "xeroz mr" in name): 3,4 serve project 100; 5 serves 100 and 200; 9 serves 200 only (5 must end up kept).
cat > "$t/glab" <<'G'
#!/usr/bin/env bash
# args: api [-X PUT] runners... [-f paused=..]
echo "$*" >> "$FAKE_LOG"
[ "$1" = api ] && shift
if [ "$1" = -X ]; then echo "PUT ${3}" >> "$FAKE_PUTS"; echo "$*" | grep -q paused=true && touch "$FAKE_DIR/paused.${3#runners/}" || rm -f "$FAKE_DIR/paused.${3#runners/}"; echo '{}'; exit 0; fi
mk() { # id projects
  p=false; [ -e "$FAKE_DIR/paused.$1" ] && p=true
  echo "{\"id\":$1,\"description\":\"xeroz mr runner $1\",\"access_level\":\"not_protected\",\"tag_list\":[],\"paused\":$p,\"projects\":[$2]}"; }
case "$1" in
  runners\?*) echo '[{"id":3},{"id":4},{"id":5},{"id":9}]' ;;
  runners/3) mk 3 '{"id":100}' ;;
  runners/4) mk 4 '{"id":100}' ;;
  runners/5) mk 5 '{"id":100},{"id":200}' ;;
  runners/9) mk 9 '{"id":200}' ;;
esac
G
chmod +x "$t/glab"
export FAKE_DIR="$t" FAKE_LOG="$t/glab.log" FAKE_PUTS="$t/puts.log"; : > "$FAKE_PUTS"
export HOST_GUARD_GLAB="$t/glab" HOST_GUARD_STATE_DIR="$t/state" HEAVY_DIR="$t/heavy" HOST_GUARD_ALERT_FILE="$t/alert" HOST_GUARD_NOTIFY=0
guard() { HOST_GUARD_LOAD=$1 "$root/scripts/host-guard.sh" >/dev/null 2>&1; }
puts() { sort "$FAKE_PUTS" | tr '\n' ' '; }

guard 150                       # hi=1: nothing
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE at hi=1"
guard 150                       # hi=2: stage 1 only
[ -e "$t/heavy/PAUSE" ] || fail "no PAUSE at hi=2"
[ ! -s "$FAKE_PUTS" ] || fail "runner PUT at hi=2: $(puts)"
guard 150                       # hi=3: stage 2, descending id. 9 ok (5 still serves 200), 5 kept (last for 200), 4 ok, 3 ok (5 still serves 100)
[ "$(puts)" = "PUT runners/3 PUT runners/4 PUT runners/9 " ] || fail "stage 2 PUTs wrong: $(puts)"
[ ! -e "$t/paused.5" ] || fail "runner 5 (last for projects 100 and 200) was paused"
grep -q "project 200: kept runner \[5\]" "$t/alert" || fail "alert lacks kept runner for project 200: $(tail -2 "$t/alert")"
: > "$FAKE_PUTS"
guard 10; guard 10              # lo twice: resume
[ "$(puts)" = "PUT runners/3 PUT runners/4 PUT runners/9 " ] || fail "resume PUTs wrong: $(puts)"
ls "$t"/paused.* >/dev/null 2>&1 && fail "runners still paused"
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE not removed"
echo "host-guard-test: PASS"
