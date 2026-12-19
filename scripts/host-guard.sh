#!/usr/bin/env bash
# host-guard — load guard for the shared dev host. Run from cron every 5 min. NEVER kills anything.
#  * every run: append 5-min load + top 15 processes (cpu, age, cwd, user) to ~/.local/state/host-guard/guard.log
#  * 5-min load > HIGH (100), staged: 2 consecutive runs -> stage 1: stop granting NEW heavy slots (touch
#    $HEAVY_DIR/PAUSE, default /tmp/heavy-slots; running jobs continue). 3rd consecutive run, stage 1 in place ->
#    stage 2: PAUSE extra non-protected GitLab MR runners (name has "mr", access_level not_protected, never
#    protected/release) in descending id order, but NEVER the last active MR runner of any project it serves
#    (every MR/final pipeline keeps flowing). Writes HOST-LOAD-ALERT + desktop alert, lists dev servers
#    (vite/node/next/artisan serve) older than 24 h (report only)
#  * load < LOW (60) on 2 consecutive runs: resume exactly the runners this script paused (state.json) and
#    remove the heavy PAUSE file
# Disable: `touch ~/.local/state/host-guard/DISABLED` (runs exit at once) or remove its crontab line.
# Env overrides (tests): HOST_GUARD_{HIGH,LOW,LOAD,STATE_DIR,ALERT_FILE,NOTIFY=0,GLAB}, HEAVY_DIR; GITLAB_HOST for glab
set -u
SD="${HOST_GUARD_STATE_DIR:-$HOME/.local/state/host-guard}"
# Test mode (simulated load / custom state dir) must never reach the real GitLab: require the fake glab.
if [ -n "${HOST_GUARD_STATE_DIR:-}${HOST_GUARD_LOAD:-}" ] && [ -z "${HOST_GUARD_GLAB:-}" ]; then
  echo "host-guard: refusing test mode (HOST_GUARD_STATE_DIR/HOST_GUARD_LOAD set) without HOST_GUARD_GLAB" >&2; exit 2
fi
mkdir -p "$SD"
[ -e "$SD/DISABLED" ] && exit 0
exec 9>"$SD/lock"
flock -n 9 || exit 0
export SD
# glab host: set GITLAB_HOST in the crontab line (cron has no repo to infer it from)
[ -n "${GITLAB_HOST:-}" ] && export GITLAB_HOST
# caller PATH stays first (tests put a fake glab there); cron's minimal PATH gets the rest appended
export PATH="$PATH:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
exec python3 -I - "$@" <<'PY'
import os, sys, json, time, subprocess, re
sd = os.environ['SD']
HIGH = float(os.environ.get('HOST_GUARD_HIGH', 100)); LOW = float(os.environ.get('HOST_GUARD_LOW', 60))
GLAB = os.environ.get('HOST_GUARD_GLAB', 'glab'); HEAVY_PAUSE = os.path.join(os.environ.get('HEAVY_DIR', '/tmp/heavy-slots'), 'PAUSE')
ALERT = os.environ.get('HOST_GUARD_ALERT_FILE', '/srv/dev/projects/.claude/lead-xeroz-pos/HOST-LOAD-ALERT')
logp = os.path.join(sd, 'guard.log'); stp = os.path.join(sd, 'state.json')
now = time.strftime('%F %T')
load = float(os.environ.get('HOST_GUARD_LOAD') or open('/proc/loadavg').read().split()[1])
if os.path.exists(logp) and os.path.getsize(logp) > 5_000_000: os.replace(logp, logp + '.1')
try: st = json.load(open(stp))
except Exception: st = {}
st.setdefault('hi', 0); st.setdefault('lo', 0); st.setdefault('paused', []); st.setdefault('heavy_paused', False)
out = []
def log(s): out.append(s)

def sh(cmd, t=30):
    try: return subprocess.run(cmd, capture_output=True, text=True, timeout=t)
    except Exception as e: return subprocess.CompletedProcess(cmd, 99, '', str(e))

def procs():
    r = sh(['ps', '-eo', 'pid=,user=,pcpu=,etimes=,args=', '--sort=-pcpu'])
    rows = []
    for l in r.stdout.splitlines():
        p = l.split(None, 4)
        if len(p) < 5: continue
        try: cwd = os.readlink(f'/proc/{p[0]}/cwd')
        except OSError: cwd = '?'
        rows.append(dict(pid=p[0], user=p[1], cpu=float(p[2]), age=int(p[3]), args=p[4][:110], cwd=cwd))
    return rows
P = procs()
log(f'=== {now} load5={load} hi={st["hi"]} lo={st["lo"]} (high>{HIGH:g} low<{LOW:g})')
for p in P[:15]:
    log(f'  pid={p["pid"]} user={p["user"]} cpu={p["cpu"]:.0f}% age={p["age"]//3600}h{p["age"]%3600//60:02d}m cwd={p["cwd"]} :: {p["args"]}')

st['hi'] = st['hi'] + 1 if load > HIGH else 0
st['lo'] = st['lo'] + 1 if load < LOW else 0

DEV = re.compile(r'(vite|next (dev|start)|nuxt|webpack|artisan serve|npm run dev|pnpm (run )?dev|yarn dev|node .*(dev-server|serve))', re.I)
def old_dev():
    return [p for p in P if p['age'] > 86400 and DEV.search(p['args']) and 'host-guard' not in p['args']]

def runners():
    r = sh([GLAB, 'api', 'runners?per_page=100'])
    if r.returncode: log(f'  glab list failed: {r.stderr.strip()[:150]}'); return None
    res = []
    for x in json.loads(r.stdout):
        d = sh([GLAB, 'api', f'runners/{x["id"]}'])
        if d.returncode: continue
        res.append(json.loads(d.stdout))
    return res

def is_mr(r):
    name = f'{r.get("description") or ""} {" ".join(r.get("tag_list") or [])}'.lower()
    return (r.get('access_level') == 'not_protected' and 'xeroz' in name
            and re.search(r'(?<![a-z])mr(?![a-z])', name) and not re.search(r'protected|release', name))

def alert(msg):
    line = f'{now} HOST-LOAD {msg}'
    try:
        with open(ALERT, 'a') as f: f.write(line + '\n')
    except OSError as e: log(f'  cannot write {ALERT}: {e}')
    if os.environ.get('HOST_GUARD_NOTIFY', '1') != '0':   # same mechanism as lead watchdog.py alert()
        env = dict(os.environ); env.setdefault('DBUS_SESSION_BUS_ADDRESS', f'unix:path=/run/user/{os.getuid()}/bus')
        try: subprocess.run(['notify-send', '-u', 'critical', 'Host load guard', msg], env=env, timeout=10, check=False)
        except (OSError, subprocess.TimeoutExpired): pass
    log('  ALERT: ' + msg)

if st['hi'] >= 2:
    # stage 1: stop granting new heavy slots (idempotent; running jobs continue)
    try:
        os.makedirs(os.path.dirname(HEAVY_PAUSE), exist_ok=True); open(HEAVY_PAUSE, 'a').close()
        if not st['heavy_paused']:
            alert(f'5-min load {load} > {HIGH:g} twice: stopped granting new heavy slots ({HEAVY_PAUSE}); MR runners untouched unless load stays high. Nothing killed')
        st['heavy_paused'] = True
    except OSError as e: log(f'  cannot create {HEAVY_PAUSE}: {e}')
if st['hi'] >= 3 and st['heavy_paused']:
    # stage 2: pause extra MR runners, never the last active MR runner of any project
    rs = runners()
    newly = []; kept = {}
    if rs is not None:
        mr = [r for r in rs if is_mr(r)]
        projs = lambda r: [pr['id'] for pr in r.get('projects') or []] or ['*']
        active = {}
        for r in mr:
            if not r.get('paused'):
                for pid in projs(r): active[pid] = active.get(pid, 0) + 1
        for r in sorted(mr, key=lambda r: -r['id']):
            if r.get('paused') or r['id'] in st['paused']: continue
            last = [pid for pid in projs(r) if active[pid] <= 1]
            if last:
                for pid in last: kept.setdefault(pid, []).append(r['id'])
                continue
            p = sh([GLAB, 'api', '-X', 'PUT', f'runners/{r["id"]}', '-f', 'paused=true'])
            if p.returncode == 0:
                newly.append(r['id']); st['paused'].append(r['id'])
                for pid in projs(r): active[pid] -= 1
            else: log(f'  pause {r["id"]} failed: {p.stderr.strip()[:100]}')
    kept_s = '; '.join(f'project {pid}: kept runner {ids}' for pid, ids in sorted(kept.items(), key=str)) or 'none needed'
    if newly:
        od = old_dev()
        extra = ''.join(f'; dev server pid={p["pid"]} {p["age"]//86400}d cpu={p["cpu"]:.0f}% cwd={p["cwd"]}' for p in od[:8])
        alert(f'5-min load {load} > {HIGH:g} 3 runs: paused extra MR runners {newly}; last MR runner kept per project ({kept_s}) (resume automatically when load < {LOW:g} twice). Nothing killed{extra}')
    elif st['hi'] == 3:
        alert(f'5-min load {load} > {HIGH:g} 3 runs; no extra MR runners to pause (already paused: {st["paused"]}; kept: {kept_s})')
elif st['lo'] >= 2 and (st['paused'] or st['heavy_paused']):
    left = []
    for i in st['paused']:
        p = sh([GLAB, 'api', '-X', 'PUT', f'runners/{i}', '-f', 'paused=false'])
        if p.returncode: left.append(i); log(f'  resume {i} failed: {p.stderr.strip()[:100]}')
    done = [i for i in st['paused'] if i not in left]
    st['paused'] = left
    try: os.remove(HEAVY_PAUSE)
    except FileNotFoundError: pass
    except OSError as e: log(f'  cannot remove {HEAVY_PAUSE}: {e}')
    was = st['heavy_paused']; st['heavy_paused'] = False
    if done or was: alert(f'load {load} < {LOW:g} twice: resumed MR runners {done} and heavy slots')
if load > HIGH:
    od = old_dev()
    log(f'  dev servers >24h (report only): ' + (', '.join(f'pid={p["pid"]}/{p["age"]//86400}d/{p["cpu"]:.0f}%/{p["cwd"]}' for p in od[:10]) or 'none'))
log(f'  paused-by-guard={st["paused"]}')
open(logp, 'a').write('\n'.join(out) + '\n')
json.dump(st, open(stp, 'w'))
PY
