#!/usr/bin/env bash
# host-guard-test — staged load guard against a fake glab, a temp config.toml (fake tokens), temp state dir.
# No network, no real GitLab, never the real ~/.gitlab-runner/config.toml.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
guard_sh="${HOST_GUARD_SCRIPT:-$root/scripts/host-guard.sh}"
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
# FAIL CLOSED: a guard that does not honor the fakes would hit the real GitLab / real config.toml with a simulated
# high load. Nothing below may run unless the script is proven fake-aware. Fake glab first on PATH, GITLAB_HOST
# invalid, HOME a temp dir (so even a default ~/.gitlab-runner/config.toml is not the real one).
export GITLAB_HOST=invalid.localhost HOME="$t/home"
mkdir -p "$t/bin" "$t/home"
abort() { echo "ABORT: $* — not running any simulated load (would risk the real GitLab / config.toml)" >&2; exit 3; }
grep -q 'HOST_GUARD_GLAB' "$guard_sh" || abort "$guard_sh does not honor HOST_GUARD_GLAB"
pf=$(HOST_GUARD_STATE_DIR="$t/pf" HOST_GUARD_LOAD=10 HOST_GUARD_NOTIFY=0 HEAVY_DIR="$t/pf-heavy" HOST_GUARD_CONFIG="$t/pf.toml" \
     HOST_GUARD_ALERT_FILE="$t/pf-alert" PATH="$t/bin:$PATH" "$guard_sh" 2>&1 >/dev/null); pf_rc=$?
[ "$pf_rc" = 2 ] || abort "$guard_sh did not refuse test mode without HOST_GUARD_GLAB (exit $pf_rc)"
# (f) test mode without HOST_GUARD_CONFIG must refuse too, even with the fake glab set
pf=$(HOST_GUARD_STATE_DIR="$t/pf" HOST_GUARD_LOAD=10 HOST_GUARD_NOTIFY=0 HEAVY_DIR="$t/pf-heavy" HOST_GUARD_GLAB="$t/glab" \
     HOST_GUARD_ALERT_FILE="$t/pf-alert" PATH="$t/bin:$PATH" "$guard_sh" 2>&1 >/dev/null); pf_rc=$?
[ "$pf_rc" = 2 ] || abort "$guard_sh did not refuse test mode without HOST_GUARD_CONFIG (exit $pf_rc)"
[ ! -e "$t/pf/state.json" ] || abort "refused run still wrote state"

# Fake glab for queue lookups and the legacy resume path.
cat > "$t/glab" <<'G'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_LOG"
[ "$1" = api ] && shift
if [ "$1" = -X ]; then echo "PUT ${3} ${5}" >> "$FAKE_PUTS"; echo '{}'; exit 0; fi
case "$1" in
  runners/4)  echo '{"projects":[{"id":148},{"id":151}],"tag_list":["browser","mr"],"run_untagged":false}' ;;
  runners/5)  echo '{"projects":[{"id":151}],"tag_list":["browser"],"run_untagged":false}' ;;
  runners/3)  echo '{"projects":[{"id":148}],"tag_list":[],"run_untagged":true}' ;;
  runners/13) echo '{"projects":[{"id":151}],"tag_list":["native"],"run_untagged":false}' ;;
  'projects/148/jobs?scope%5B%5D=pending&per_page=100')
    case "${FAKE_QUEUE:-}" in
      backlog) echo '[{"tag_list":[]}]' ;;
      fail) exit 1 ;;
      *) echo '[]' ;;
    esac ;;
  'projects/151/jobs?scope%5B%5D=pending&per_page=100')
    case "${FAKE_QUEUE:-}" in
      backlog|fail) echo '[{"tag_list":["browser","mr"]},{"tag_list":["mr","browser"]},{"tag_list":["browser","extra"]},{"tag_list":[]}]' ;;
      tie) echo '[{"tag_list":["browser"]}]' ;;
      *) echo '[]' ;;
    esac ;;
  *) exit 1 ;;
esac
G
chmod +x "$t/glab"; cp "$t/glab" "$t/bin/glab"
printf '#!/usr/bin/env bash\n' > "$t/bin/ps"; chmod +x "$t/bin/ps"
# config.toml shaped like the real one: runner ids and limits as on the host, fake tokens, sub-tables.
mkcfg() { # args: id=limit overrides
  python3 - "$@" <<'P'
import sys
L = dict(zip([1,3,4,5,6,7,8,11,12,13,14,15], [1,2,6,2,8,2,1,3,5,6,1,2]))
for a in sys.argv[1:]: k, v = a.split('='); L[int(k)] = int(v)
out = ['concurrent = 40\ncheck_interval = 0\nshutdown_timeout = 0\n\n[session_server]\n  session_timeout = 1800\n\n']
for i, n in L.items():
    out.append(f'[[runners]]\n  limit = {n}\n  output_limit = 16384\n  name = "fake-runner-{i}"\n  url = "https://gitlab.invalid/"\n'
               f'  id = {i}\n  token = "glrt-FAKE{i:04d}xxxxxxxx"\n  token_obtained_at = 2026-01-01T00:00:00Z\n  executor = "docker"\n'
               f'  [runners.cache]\n    MaxUploadedArchiveSize = 0\n  [runners.docker]\n    image = "alpine"\n    privileged = false\n'
               f'    shm_size = 0\n' + ('    [runners.docker.services_tmpfs]\n      "/var/lib/mysql" = "rw"\n' if i == 11 else '') + '\n')
sys.stdout.write(''.join(out))
P
}
CFG="$t/config.toml"
export PATH="$t/bin:$PATH" FAKE_LOG="$t/glab.log" FAKE_PUTS="$t/puts.log"; : > "$FAKE_PUTS"
export HOST_GUARD_GLAB="$t/glab" HOST_GUARD_STATE_DIR="$t/state" HEAVY_DIR="$t/heavy" HOST_GUARD_ALERT_FILE="$t/alert" HOST_GUARD_NOTIFY=0
export HOST_GUARD_CONFIG="$CFG" HOST_GUARD_DISK_FREE_GB=500 HOST_GUARD_DISK_MIN_GB=30   # fake free GB: never read the real disk
guard() { HOST_GUARD_LOAD=$1 "$guard_sh" >/dev/null 2>&1; }
reset() { rm -rf "$t/state" "$t/heavy" "$t/alert"; : > "$FAKE_PUTS"; mkcfg > "$CFG" || fail "mkcfg"; chmod 640 "$CFG"; }
is_cfg() { mkcfg "$@" > "$t/want.toml" || fail "mkcfg"; cmp -s "$CFG" "$t/want.toml"; }
showdiff() { diff "$t/want.toml" "$CFG" | head -6 | tr '\n' ' '; }
reset; mkcfg > "$t/orig.toml"

# Replay timestamped load samples from guard.log at the incident's cron thresholds.
# Start each window with a fresh fake config and feed each sample through the real guard.
replay() {
    local fixture="$root/scripts/fixtures/host-guard/$1.txt"
    local marker day time sample epoch
    [ -s "$fixture" ] || fail "empty replay fixture: $1"
    reset
    mkdir -p "$t/state"
    while read -r marker day time sample; do
        [ "$marker" = '===' ] && [[ "$sample" == load5=* ]] || fail "bad replay header in $1"
        : > "$t/state/guard.log"
        epoch=$(date -u -d "$day $time" +%s) || fail "bad replay timestamp in $1"
        HOST_GUARD_HIGH=85 HOST_GUARD_LOW=70 HOST_GUARD_HEAVY_RESUME=70 HOST_GUARD_NOW="$epoch" guard "${sample#load5=}" ||
            fail "guard failed on $1 sample $day $time"
        awk -v time="$time" '
            /^  ALERT: .*stopped granting new heavy slots/ {print time, "pause"}
            /^  ALERT: .*lowered runner limits/ {print time, "cut"}
            /^  ALERT: .*heavy slots resumed/ {print time, "resume"}
            /^  restored runner limit/ {print time, "restore"}
        ' "$t/state/guard.log"
    done < "$fixture"
}
quiet=$(replay quiet) || fail "(replay) quiet night"
[ -z "$quiet" ] || fail "(replay) 2026-12-30 quiet night acted: $quiet"
echo "(replay) 2026-12-30 quiet night: no trip"

restored=$(replay restore) || fail "(replay) restore window"
[ "$restored" = $'02:02:01 pause\n02:07:01 cut\n02:17:01 resume\n02:17:01 restore\n02:22:01 restore' ] ||
    fail "(replay) 2026-12-31 restore window: ${restored:-no events}"
echo "(replay) 2026-12-31 restore window: $restored"

sawtooth=$(replay sawtooth) || fail "(replay) sawtooth window"
[ "$sawtooth" = $'03:12:01 pause\n03:52:01 cut' ] ||
    fail "(replay) 2026-12-31 sawtooth: expected pause at 03:12:01 and cut at 03:52:01, got ${sawtooth:-no events}"
echo "(replay) 2026-12-31 sawtooth: $sawtooth"

(
    export HOST_GUARD_HIGH=85 HOST_GUARD_LOW=70 HOST_GUARD_HEAVY_RESUME=70

    # A fresh high after 65 minutes in the band starts counting at one again.
    reset
    start=1798686000
    HOST_GUARD_NOW=$start guard 90 || fail "(expiry) initial high"
    for minute in {5..65..5}; do
        HOST_GUARD_NOW=$((start + minute * 60)) guard 75 || fail "(expiry) band at minute $minute"
    done
    HOST_GUARD_NOW=$((start + 70 * 60)) guard 90 || fail "(expiry) next high"
    [ ! -e "$t/heavy/PAUSE" ] && [ ! -s "$t/alert" ] || fail "(expiry) a single fresh high paused heavy"
    grep -q '"hi": 1,' "$t/state/state.json" || fail "(expiry) fresh high did not restart at one"

    # A state from before timestamps cannot carry its high count forward.
    reset; mkdir -p "$t/state"
    echo '{"hi": 3}' > "$t/state/state.json"
    guard 90 || fail "(legacy expiry) next high"
    [ ! -e "$t/heavy/PAUSE" ] && is_cfg || fail "(legacy expiry) reused an undated high count"

    # A gap in sampling can expire the count even if the next reading is high.
    reset
    for _ in 1 2 3; do HOST_GUARD_NOW=$start guard 100 || fail "(sampling gap) setup"; done
    HOST_GUARD_NOW=$((start + 60 * 60)) guard 100 || fail "(sampling gap) next high"
    is_cfg 13=2 4=3 || fail "(sampling gap) one high cut extra lanes after the hold expired"

    # Exactly LOW is in the hold band, so the next high is the second one.
    reset; guard 90; guard 70.0; guard 90
    [ -e "$t/heavy/PAUSE" ] || fail "(LOW boundary) lost the high count at exactly LOW"

    # After the cut, holding at three in the band must not repeat stage 2 or its alert.
    reset; guard 100; guard 100; guard 100
    is_cfg 13=2 4=3 || fail "(stage 2) setup did not cut runner limits"
    cp "$t/alert" "$t/after-cut"
    guard 75; guard 75
    cmp -s "$t/alert" "$t/after-cut" || fail "(stage 2) in-band readings alerted after the cut"

    # Leave the extra lanes eligible for a later cut, then exercise the disk-only path with hi=4 held.
    HOST_GUARD_KEEP=3,5 guard 100
    HOST_GUARD_DISK_FREE_GB=20 guard 75
    is_cfg 13=2 4=3 || fail "(extra lanes) disk-only action used the held high count"
    guard 100
    is_cfg 13=2 4=3 3=1 5=1 || fail "(extra lanes) fresh high did not cut the extra lanes"
) || exit 1

reset

# (a) stage 2 lowers exactly 13 6->2, 4 6->3 (#6 untouched by default); nothing else in the file changes; backup of the original
guard 150                       # hi=1: nothing
[ ! -e "$t/heavy/PAUSE" ] || fail "PAUSE at hi=1"
guard 150                       # hi=2: stage 1 only
[ -e "$t/heavy/PAUSE" ] || fail "no PAUSE at hi=2"
cmp -s "$CFG" "$t/orig.toml" || fail "config changed at hi=2"
guard 150                       # hi=3: stage 2
is_cfg 13=2 4=3 || fail "(a) limits after 3 high runs: $(showdiff)"
[ "$(stat -c %a "$CFG")" = 640 ] || fail "(a) config mode not kept: $(stat -c %a "$CFG")"
bak=$(ls "$t"/state/config.toml.bak-* 2>/dev/null | head -1)
[ -n "$bak" ] && cmp -s "$bak" "$t/orig.toml" || fail "(a) no backup identical to the original"
[ "$(stat -c %a "$bak")" = 600 ] || fail "(a) backup mode $(stat -c %a "$bak"), want 600 (holds runner tokens)"
[ ! -s "$FAKE_PUTS" ] || fail "(a) a runner was paused through glab: $(cat "$FAKE_PUTS")"
grep -q "runner 13 limit 6 -> 2" "$t/state/guard.log" && grep -q "runner 4 limit 6 -> 3" "$t/state/guard.log" || fail "(a) no per-runner change log"
grep -q "lowered runner limits #13 6->2, #4 6->3" "$t/alert" || fail "(a) alert: $(tail -1 "$t/alert")"
ls "$t"/.config.toml.* >/dev/null 2>&1 && fail "(a) temp file left behind"
# (b) 4th high run: also 3 2->1, 5 2->1
guard 150
is_cfg 13=2 4=3 3=1 5=1 || fail "(b) limits after 4th high run: $(showdiff)"
grep -q "^  limit = 8$" "$CFG" && ! grep -q "runner 6 limit" "$t/state/guard.log" || fail "(b) runner 6 (limit 8) touched by default targets"
[ "$(ls "$t"/state/config.toml.bak-* | wc -l)" = 1 ] || fail "(b) more than one backup in one episode"
# (e) staggered restore at load < 60 twice: one runner per run, reverse order (5,3,4,13), then byte-identical
guard 10                        # lo=1: nothing
is_cfg 13=2 4=3 3=1 5=1 || fail "(e) restored at lo=1"
guard 10; is_cfg 13=2 4=3 3=1 || fail "(e) restore #1 (5): $(showdiff)"
guard 150                       # spike mid-restore: lo resets
guard 10; is_cfg 13=2 4=3 3=1 || fail "(e) restored after spike at lo=1"
guard 10; is_cfg 13=2 4=3 || fail "(e) restore #2 (3): $(showdiff)"
guard 10; is_cfg 13=2 || fail "(e) restore #3 (4): $(showdiff)"
guard 10; cmp -s "$CFG" "$t/orig.toml" || fail "(e) not byte-identical to the original after the last restore"
grep -q '"limits": {}' "$t/state/state.json" && ! grep -q cfg_sha "$t/state/state.json" || fail "(e) state not cleared: $(cat "$t/state/state.json")"
[ ! -e "$t/heavy/PAUSE" ] || fail "(e) PAUSE not removed"
grep -q "all runner limits and heavy slots restored" "$t/alert" || fail "(e) no final restore alert"
guard 10; cmp -s "$CFG" "$t/orig.toml" || fail "(e) extra low run changed the file"
# a gone runner / limit already back gets dropped without a write
reset; guard 150; guard 150; guard 150
mkcfg 13=2 4=6 > "$CFG"; python3 -c "import json,hashlib,sys;p=sys.argv[1];s=json.load(open(p));s['cfg_sha']=hashlib.sha256(open(sys.argv[2],'rb').read()).hexdigest();json.dump(s,open(p,'w'))" "$t/state/state.json" "$CFG"
cp "$CFG" "$t/before.toml"; guard 10; guard 10
cmp -s "$CFG" "$t/before.toml" || fail "(e) wrote a runner whose limit was already back"
grep -q "runner 4: gone or limit already >= 6" "$t/state/guard.log" || fail "(e) no drop log for runner 4"

# A matching backlog moves #4 ahead of #5 and #3. Each shared project is read once.
reset; guard 150; guard 150; guard 150; guard 150; guard 10
: > "$FAKE_LOG"
FAKE_QUEUE=backlog guard 10
is_cfg 13=2 3=1 5=1 || fail "(queue) expected only runner 4 restored: $(showdiff)"
[ "$(grep -c 'api projects/' "$FAKE_LOG")" = 2 ] || fail "(queue) shared project jobs fetched more than once"
# The same queue falls back to #5 if a lookup fails, even with usable data from project 151.
reset; guard 150; guard 150; guard 150; guard 150; guard 10
FAKE_QUEUE=fail guard 10
is_cfg 13=2 4=3 3=1 || fail "(queue) expected runner 5 on API failure: $(showdiff)"
grep -q 'queue lookup failed' "$t/state/guard.log" || fail "(queue) failed lookup was not exercised"
# Both #4 and #5 can run the single browser-tagged job.
reset; guard 150; guard 150; guard 150; guard 150; guard 10
FAKE_QUEUE=tie guard 10
is_cfg 13=2 4=3 3=1 || fail "(queue) expected runner 5 on a tie: $(showdiff)"

# (c) no lane ever reaches 0: many high runs, targets of 0 for every runner
reset
for _ in 1 2 3 4 5 6 7 8; do HOST_GUARD_LIMITS="1:0,3:0,4:0,5:0,6:0,7:0,8:0,11:0,12:0,13:0,14:0,15:0" HOST_GUARD_LIMITS_HIGH="3:0,5:0" guard 150; done
grep -E '^\s*limit\s*=' "$CFG" | grep -vqE '=\s*[1-9][0-9]*\s*$' && fail "(c) a limit below 1: $(grep -E '^\s*limit' "$CFG" | tr '\n' ' ')"
is_cfg 3=1 4=1 5=1 6=1 7=1 11=1 12=1 13=1 15=1 || fail "(c) not every lane at 1: $(showdiff)"
reset; for _ in 1 2 3 4 5 6 7 8; do guard 150; done
is_cfg 13=2 4=3 3=1 5=1 || fail "(c) default targets after many high runs: $(showdiff)"
reset; for _ in 1 2 3 4; do HOST_GUARD_KEEP=13,5 guard 150; done
is_cfg 4=3 3=1 || fail "(c) HOST_GUARD_KEEP runner touched: $(showdiff)"

# (d) config changed by someone else after our write: next lowering and restore write nothing, alert once
reset; guard 150; guard 150; guard 150
is_cfg 13=2 4=3 || fail "(d) setup"
sed -i 's/output_limit = 16384/output_limit = 4096/' "$CFG"; cp "$CFG" "$t/theirs.toml"
guard 150                       # 4th high run would lower 3 and 5
cmp -s "$CFG" "$t/theirs.toml" || fail "(d) lowered limits in a config changed by someone else"
grep -q "config.toml changed by someone else; not touching" "$t/alert" || fail "(d) no hash-mismatch alert"
guard 10; guard 10; guard 10    # restore attempts
cmp -s "$CFG" "$t/theirs.toml" || fail "(d) restored limits in a config changed by someone else"
[ "$(grep -c 'changed by someone else' "$t/alert")" = 1 ] || fail "(d) mismatch alert repeated every run"
ls "$t"/.config.toml.* >/dev/null 2>&1 && fail "(d) temp file left behind"

# --- legacy: runners paused by older versions (state 'paused') are still resumed, one per run
reset; echo '{"paused": [4, 5], "heavy_paused": true}' > "$t/state.seed"; mkdir -p "$t/state"; cp "$t/state.seed" "$t/state/state.json"
guard 10; guard 10
[ "$(cat "$FAKE_PUTS")" = "PUT runners/5 paused=false" ] || fail "legacy resume #1: $(cat "$FAKE_PUTS")"
guard 10
[ "$(tr '\n' ' ' < "$FAKE_PUTS")" = "PUT runners/5 paused=false PUT runners/4 paused=false " ] || fail "legacy resume #2: $(cat "$FAKE_PUTS")"
cmp -s "$CFG" "$t/orig.toml" || fail "legacy resume touched config"

# --- disk trigger: first run below threshold -> stage 1 + 2; 30..40 GB stays; >40 restores; load-high+disk-ok unchanged
reset
HOST_GUARD_DISK_FREE_GB=20 guard 10    # load low, disk 20 < 30, first run
[ -e "$t/heavy/PAUSE" ] || fail "disk low: no PAUSE on first run"
is_cfg 13=2 4=3 || fail "disk low: limits wrong: $(showdiff)"
grep -q "ALERT: disk free 20.0 GB < 30" "$t/state/guard.log" || fail "no disk ALERT line in log"
HOST_GUARD_DISK_FREE_GB=35 guard 10; HOST_GUARD_DISK_FREE_GB=35 guard 10
[ -e "$t/heavy/PAUSE" ] && is_cfg 13=2 4=3 || fail "disk 35 (hysteresis band) restored"
for _ in 1 2 3 4; do HOST_GUARD_DISK_FREE_GB=45 guard 10; done
[ ! -e "$t/heavy/PAUSE" ] || fail "disk 45: PAUSE not removed"
cmp -s "$CFG" "$t/orig.toml" || fail "disk 45: limits not restored: $(diff "$t/orig.toml" "$CFG" | head -4 | tr '\n' ' ')"
reset; guard 150; guard 150
[ -e "$t/heavy/PAUSE" ] && cmp -s "$CFG" "$t/orig.toml" || fail "load high + disk ok changed config at hi=2"
grep -q "ALERT: disk" "$t/state/guard.log" && fail "disk ALERT with disk ok"

# --- heavy PAUSE has its own release (load < 70 twice), independent of the lowered limits
reset; guard 150; guard 150; guard 150
guard 65                         # hlo=1 only
[ -e "$t/heavy/PAUSE" ] || fail "heavy: PAUSE removed after one run at 65"
guard 65                         # hlo=2: PAUSE goes, limits stay lowered
[ ! -e "$t/heavy/PAUSE" ] || fail "heavy: PAUSE kept after two runs at 65"
is_cfg 13=2 4=3 || fail "heavy: limits restored at load 65: $(showdiff)"
rm -rf "$t/state" "$t/heavy"; guard 150; guard 150; guard 65
HOST_GUARD_DISK_FREE_GB=20 guard 65; HOST_GUARD_DISK_FREE_GB=20 guard 65
[ -e "$t/heavy/PAUSE" ] || fail "heavy: PAUSE removed while disk low"
echo "host-guard-test: PASS"
