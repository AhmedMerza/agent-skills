#!/usr/bin/env bash
# host-guard — run from cron every minute. See README.md for policy.
set -u
SD="${HOST_GUARD_STATE_DIR:-$HOME/.local/state/host-guard}"
# Simulated readings must never reach the production write targets.
if [ -n "${HOST_GUARD_STATE_DIR:-}${HOST_GUARD_LOAD:-}${HOST_GUARD_LOAD1:-}${HOST_GUARD_DISK_FREE_GB:-}${HOST_GUARD_KINGSTON_FREE_GB:-}${HOST_GUARD_PRESSURE_DIR:-}" ]; then
  if [ -z "${HOST_GUARD_GLAB:-}" ] || [ -z "${HOST_GUARD_CONFIG:-}" ] ||
     [ -z "${HOST_GUARD_STATE_DIR:-}" ] || [ -z "${HEAVY_DIR:-}" ] ||
     [ -z "${HOST_GUARD_ALERT_FILE:-}" ]; then
    echo "host-guard: simulations require explicit glab, config, state, heavy and alert paths" >&2
    exit 2
  fi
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
import os, json, time, subprocess, re, shutil, hashlib, tempfile, glob
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
sd = os.environ['SD']
HIGH = float(os.environ.get('HOST_GUARD_HIGH', 100)); LOW = float(os.environ.get('HOST_GUARD_LOW', 60)); HRES = float(os.environ.get('HOST_GUARD_HEAVY_RESUME', 70))
KEEP = {int(x) for x in os.environ.get('HOST_GUARD_KEEP', '').split(',') if x.strip()}
CFG = os.environ.get('HOST_GUARD_CONFIG') or os.path.expanduser('~/.gitlab-runner/config.toml')
def idmap(v): return {int(k): int(n) for k, n in (x.split(':') for x in v.split(',') if x.strip())}
TARGET = idmap(os.environ.get('HOST_GUARD_LIMITS', '13:2,4:3')); TARGET_HIGH = idmap(os.environ.get('HOST_GUARD_LIMITS_HIGH', '3:1,5:1'))
GLAB = os.environ.get('HOST_GUARD_GLAB', 'glab'); HEAVY_PAUSE = os.path.join(os.environ.get('HEAVY_DIR', '/tmp/heavy-slots'), 'PAUSE')
ALERT = os.environ.get('HOST_GUARD_ALERT_FILE', '/srv/dev/projects/.claude/lead-xeroz-pos/HOST-LOAD-ALERT')
DISK_MIN = float(os.environ.get('HOST_GUARD_DISK_MIN_GB', 30))
DISK_WARN, DISK_RESUME, DISK_CRITICAL = 60, DISK_MIN + 10, 10
PSI_MAX = 40  # provisional percent of time with at least one stalled task (avg10)
RESUME_ORDER = ('17', '19', '15', '11', '12', '1', '3', '4', '5', '13', '14', '6', '7', '8')
PROTECTED = {'6', '7', '8'}
logp = os.path.join(sd, 'guard.log'); stp = os.path.join(sd, 'state.json')
fake_load = os.environ.get('HOST_GUARD_LOAD')
sample_time = int(os.environ.get('HOST_GUARD_NOW') or time.time()) if fake_load else int(time.time())
now = time.strftime('%F %T', time.localtime(sample_time))
if fake_load:
    load = float(fake_load)
    load1 = float(os.environ.get('HOST_GUARD_LOAD1', fake_load))
else:
    with open('/proc/loadavg') as f:
        load1, load = map(float, f.read().split()[:2])

def pressure(resource):
    path = os.path.join(os.environ.get('HOST_GUARD_PRESSURE_DIR', '/proc/pressure'), resource)
    if fake_load and 'HOST_GUARD_PRESSURE_DIR' not in os.environ:
        return 0.0
    try:
        with open(path) as f:
            some = next(line for line in f if line.startswith('some '))
        return float(dict(field.split('=') for field in some.split()[1:])['avg10'])
    except (OSError, ValueError, KeyError, StopIteration):
        return None

def free_gb(mount, override):
    try:
        if override in os.environ:
            return float(os.environ[override])
        return shutil.disk_usage(mount).free / 2**30 if os.path.ismount(mount) else None
    except OSError:
        return None

fs = {mount: free_gb(mount, override) for mount, override in (
    ('/', 'HOST_GUARD_DISK_FREE_GB'), ('/kingston', 'HOST_GUARD_KINGSTON_FREE_GB'))}
psi_cpu, psi_io = pressure('cpu'), pressure('io')
with open(os.path.join(sd, 'pressure.jsonl'), 'a') as f:
    f.write(json.dumps({'ts': datetime.fromtimestamp(sample_time).astimezone().isoformat(),
                        'fs': fs, 'load1': load1, 'psi_cpu10': psi_cpu, 'psi_io10': psi_io}) + '\n')

if os.path.exists(logp) and os.path.getsize(logp) > 5_000_000: os.replace(logp, logp + '.1')
try:
    with open(stp) as f:
        st = json.load(f)
except FileNotFoundError:
    st = {}
st.setdefault('hi', 0); st.setdefault('hlo', 0); st.setdefault('lo', 0)
st.setdefault('heavy_paused', False)
st.setdefault('limits', {})   # {runner id (str): original limit}, in lowering order
out = []
def log(s): out.append(s)

def sh(cmd, t=30):
    try: return subprocess.run(cmd, capture_output=True, text=True, timeout=t)
    except Exception as e: return subprocess.CompletedProcess(cmd, 99, '', str(e))

def procs():
    r = sh(['ps', '-eo', 'pid=,user=,pcpu=,etimes=,args=', '--sort=-pcpu'], t=3)
    rows = []
    for l in r.stdout.splitlines():
        p = l.split(None, 4)
        if len(p) < 5: continue
        try: cwd = os.readlink(f'/proc/{p[0]}/cwd')
        except OSError: cwd = '?'
        rows.append(dict(pid=p[0], user=p[1], cpu=float(p[2]), age=int(p[3]), args=p[4][:110], cwd=cwd))
    return rows
P = procs()
log(f'=== {now} load5={load} load1={load1} psi_cpu10={psi_cpu} psi_io10={psi_io} '
    f'hi={st["hi"]} (high>{HIGH:g} low<{LOW:g}) fs_free_gb={fs}')
for p in P[:15]:
    log(f'  pid={p["pid"]} user={p["user"]} cpu={p["cpu"]:.0f}% age={p["age"]//3600}h{p["age"]%3600//60:02d}m cwd={p["cwd"]} :: {p["args"]}')

psi_ok = all(value is not None and value <= PSI_MAX for value in (psi_cpu, psi_io))
load_high = load > HIGH and (load1 >= LOW or not psi_ok)
last_high_at = st.get('last_high_at')
if (load1 < LOW and psi_ok) or last_high_at is None or sample_time - last_high_at >= 60 * 60:
    st['hi'] = 0
# Keep the escalation cadence when cron changes from five minutes to one.
if load_high and (not st['hi'] or sample_time // 60 - last_high_at // 60 >= 5):
    st['hi'] += 1
    st['last_high_at'] = sample_time
st['lo'] = st['lo'] + 1 if psi_ok and load1 < LOW else 0
st['hlo'] = st['hlo'] + 1 if psi_ok and load1 < HRES else 0

DEV = re.compile(r'(vite|next (dev|start)|nuxt|webpack|artisan serve|npm run dev|pnpm (run )?dev|yarn dev|node .*(dev-server|serve))', re.I)
def old_dev():
    return [p for p in P if p['age'] > 86400 and DEV.search(p['args']) and 'host-guard' not in p['args']]

def alert(msg):
    line = f'{now} HOST-LOAD {msg}'
    try:
        with open(ALERT, 'a') as f: f.write(line + '\n')
    except OSError as e: log(f'  cannot write {ALERT}: {e}')
    if os.environ.get('HOST_GUARD_NOTIFY', '1') != '0':   # same mechanism as lead watchdog.py alert()
        env = dict(os.environ); env.setdefault('DBUS_SESSION_BUS_ADDRESS', f'unix:path=/run/user/{os.getuid()}/bus')
        try: subprocess.run(['notify-send', '-u', 'critical', 'Host load guard', msg], env=env, timeout=2, check=False)
        except (OSError, subprocess.TimeoutExpired): pass
    log('  ALERT: ' + msg)

# --- config.toml limit lines. Each [[runners]] block: its own `id = N` / `limit = N` lines before the first sub-table.
LIM = re.compile(rb'^(\s*limit\s*=\s*)(\d+)(.*)$', re.S); RID = re.compile(rb'^\s*id\s*=\s*(\d+)\s*$')
def cfg_read():
    try: b = open(CFG, 'rb').read()
    except OSError as e: log(f'  cannot read {CFG}: {e}'); return None
    sha = hashlib.sha256(b).hexdigest()
    if st.get('cfg_sha') and sha != st['cfg_sha']:
        log(f'  {CFG} changed by someone else since our last write; not touching it')
        if st.get('cfg_alerted') != sha:   # alert once per foreign version, log every run
            st['cfg_alerted'] = sha
            alert(f'config.toml changed by someone else; not touching it ({CFG}). Lowered limits still saved: {st["limits"]}. '
                  f'Check the file (backups in {sd}), then delete "cfg_sha" from {stp} to let the guard continue')
        return None
    return b
def cfg_limits(lines):
    # {runner id: (line index, limit)}; a runner with no limit line (0 = unlimited) is not managed
    res, cur, lim, top = {}, None, None, False
    def flush():
        if cur is not None and lim is not None: res[cur] = lim
    for i, l in enumerate(lines):
        s = l.strip()
        if s == b'[[runners]]': flush(); cur, lim, top = None, None, True; continue
        if s.startswith(b'['): top = False; continue
        if not top: continue
        m = RID.match(l)
        if m: cur = int(m.group(1)); continue
        m = LIM.match(l)
        if m and int(m.group(2)) > 0: lim = (i, int(m.group(2)))
    flush(); return res
def cfg_write(lines, changes, read_sha):
    # changes {id: new}; returns True when written. Same-dir temp file, fsync, mode copied, atomic replace.
    if not st['limits']:   # first write of an episode (nothing lowered yet): back up the untouched file
        bak = os.path.join(sd, 'config.toml.bak-' + time.strftime('%Y%m%d-%H%M%S'))
        try:   # 0600 from creation, whatever the source mode: the file holds runner tokens
            with open(CFG, 'rb') as src, os.fdopen(os.open(bak, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'wb') as dst:
                shutil.copyfileobj(src, dst)
            ss = os.stat(CFG); os.utime(bak, ns=(ss.st_atime_ns, ss.st_mtime_ns))
        except OSError as e: log(f'  backup {bak} failed: {e}; not touching {CFG}'); return False
        log(f'  backed up {CFG} -> {bak}')
        for old in sorted(glob.glob(os.path.join(sd, 'config.toml.bak-*')))[:-5]: os.remove(old)
    lm = cfg_limits(lines)
    for i, n in changes.items():
        j = lm[i][0]; m = LIM.match(lines[j]); lines[j] = m.group(1) + str(n).encode() + m.group(3)
    b = b''.join(lines); d = os.path.dirname(os.path.abspath(CFG))
    fd, tmp = tempfile.mkstemp(dir=d, prefix='.config.toml.host-guard-')
    try:
        with os.fdopen(fd, 'wb') as f: f.write(b); f.flush(); os.fsync(f.fileno())
        shutil.copymode(CFG, tmp)
        # gitlab-runner may have rewritten the file since we read it (e.g. token rotation): never clobber that
        if hashlib.sha256(open(CFG, 'rb').read()).hexdigest() != read_sha:
            log(f'  {CFG} changed while we were writing; not replaced'); os.remove(tmp); return False
        os.replace(tmp, CFG)
    except OSError as e:
        log(f'  write {CFG} failed: {e}')
        try: os.remove(tmp)
        except OSError: pass
        return False
    st['cfg_sha'] = hashlib.sha256(b).hexdigest(); st.pop('cfg_alerted', None)
    for i, n in changes.items(): log(f'  runner {i} limit {lm[i][1]} -> {n}')
    return True
def set_limits(m):
    # lower (never raise, never below 1) the limits in m; returns [(id, old, new)] actually written
    b = cfg_read()
    if b is None: return []
    lines = b.splitlines(keepends=True); lm = cfg_limits(lines); ch = {}
    for i, t in m.items():
        if i in KEEP: continue
        if i not in lm: log(f'  runner {i}: no [[runners]] block with id = {i} and a limit line; skipped'); continue
        if max(1, t) < lm[i][1]: ch[i] = max(1, t)
    if not ch or not cfg_write(lines, ch, hashlib.sha256(b).hexdigest()): return []
    for i in ch: st['limits'].setdefault(str(i), lm[i][1])
    return [(i, lm[i][1], n) for i, n in ch.items()]
def restore_priority(lm):
    order = list(reversed(st['limits']))
    fallback = order[0]
    if len(order) == 1: return fallback
    candidates = [k for k in order if int(k) in lm and lm[int(k)][1] < st['limits'][k]]
    if not candidates: return fallback

    deadline = time.monotonic() + 8
    def get(endpoint):
        remaining = deadline - time.monotonic()
        if remaining <= 0: raise ValueError('time budget exceeded')
        r = sh([GLAB, 'api', endpoint], t=min(2, remaining))
        if r.returncode: raise ValueError(f'{endpoint} (glab exit {r.returncode})')
        return json.loads(r.stdout)

    def tags(value):
        if not isinstance(value, list) or not all(isinstance(tag, str) for tag in value):
            raise ValueError('invalid tag list')
        return set(value)

    try:
        runners = {}
        for k in candidates:
            r = get(f'runners/{k}')
            projects = {p['id'] for p in r['projects']}
            if not projects or not all(type(p) is int and p > 0 for p in projects):
                raise ValueError(f'missing or invalid projects for runner {k}')
            if not isinstance(r['run_untagged'], bool):
                raise ValueError(f'invalid run_untagged for runner {k}')
            runners[k] = projects, tags(r['tag_list']), r['run_untagged']

        # Pending jobs are unassigned. Share each project queue across its runners and cap
        # the run at two calls per candidate overall. A full page may hide matching jobs.
        project_ids = dict.fromkeys(p for projects, _, _ in runners.values() for p in sorted(projects))
        if len(project_ids) > len(candidates): raise ValueError('project lookup budget exceeded')
        pending = {}
        for p in project_ids:
            jobs = get(f'projects/{p}/jobs?scope%5B%5D=pending&per_page=100')
            if not isinstance(jobs, list) or len(jobs) >= 100:
                raise ValueError(f'invalid or potentially truncated queue for project {p}')
            pending[p] = [tags(job['tag_list']) for job in jobs]
    except (KeyError, TypeError, ValueError) as e:
        log(f'  queue lookup failed: {e}; using reverse lowering order')
        return fallback

    counts = {
        k: sum(job <= runner_tags if job else untagged for p in projects for job in pending[p])
        for k, (projects, runner_tags, untagged) in runners.items()
    }
    # max keeps the first candidate on a tie, preserving reverse lowering order.
    winner = max(counts, key=counts.__getitem__)
    return winner if counts[winner] else fallback

def restore_one():
    # restore one runner to its saved limit; returns a description or None
    b = cfg_read()
    if b is None: return None
    lines = b.splitlines(keepends=True); lm = cfg_limits(lines)
    k = restore_priority(lm); i, old = int(k), st['limits'][k]
    if i not in lm or lm[i][1] >= old:
        log(f'  runner {i}: gone or limit already >= {old}; dropped from the restore list without a write')
    elif not cfg_write(lines, {i: old}, hashlib.sha256(b).hexdigest()): return None
    del st['limits'][k]
    if not st['limits']: st.pop('cfg_sha', None)
    return f'{i}->{old}'

def save_state():
    fd, path = tempfile.mkstemp(dir=sd, prefix='.state-')
    try:
        with os.fdopen(fd, 'w') as f:
            json.dump(st, f)
        os.replace(path, stp)
    finally:
        if os.path.exists(path):
            os.unlink(path)

def runner_paused(runner):
    result = sh([GLAB, 'api', f'runners/{runner}'], t=3)
    try:
        paused = json.loads(result.stdout)['paused'] if result.returncode == 0 else None
    except (KeyError, TypeError, ValueError):
        paused = None
    return paused if type(paused) is bool else None

def set_runner_paused(runner, paused):
    result = sh([GLAB, 'api', '-X', 'PUT', f'runners/{runner}', '-F',
                 'paused=true' if paused else 'paused=false'], t=3)
    if result.returncode:
        log(f'  runner {runner}: paused={paused} failed (glab exit {result.returncode})')
    return result.returncode == 0

# Both filesystems back the same runner pool, but trip and clear independently.
disk_rules = st.setdefault('disk_rules', {})
owned = st.setdefault('runner_pauses', {})
for runner in st.pop('paused', []):
    owned.setdefault(str(runner), {'owner': 'host-guard', 'reasons': ['legacy host-guard pause']})
regular_runners = [r for r in RESUME_ORDER if r not in PROTECTED and int(r) not in KEEP]
protected_runners = [r for r in RESUME_ORDER if r in PROTECTED and int(r) not in KEEP]
if st.pop('disk_low', False) and '/' not in disk_rules:
    disk_rules['/'] = {'low': True, 'critical': False, 'warn': True, 'pending': regular_runners.copy()}
for mount, free in fs.items():
    rule = disk_rules.setdefault(mount, {'low': False, 'critical': False, 'warn': False, 'pending': []})
    if free is None:
        log(f'  disk reading unavailable: {mount}')
        continue
    if free < DISK_WARN:
        log(f'  WARNING: disk free {free:.1f} GB on {mount} (< {DISK_WARN:g} GB)')
        if not rule['warn']:
            alert(f'disk free {free:.1f} GB on {mount} (< {DISK_WARN:g} GB)')
    rule['warn'] = free < DISK_WARN
    if free < DISK_MIN and not rule['low']:
        rule['low'] = True
        rule['pending'].extend(regular_runners)
        alert(f'disk free {free:.1f} GB < {DISK_MIN:g} on {mount}: holding new jobs')
    if free <= DISK_CRITICAL and not rule['critical']:
        rule['critical'] = True
        rule['pending'].extend(protected_runners)
        alert(f'disk free {free:.1f} GB on {mount}: holding protected lanes')
    if free >= DISK_RESUME:
        if rule['low']:
            log(f'  {mount} disk hold cleared at {free:.1f} GB')
        rule.update(low=False, critical=False, pending=[])

disk_low = any(rule['low'] for rule in disk_rules.values())
disk_known = all(value is not None for value in fs.values())
pending = {
    runner: [mount for mount, rule in disk_rules.items() if runner in rule['pending']]
    for runner in RESUME_ORDER
}
pending = {runner: mounts for runner, mounts in pending.items() if mounts}
save_state()

# Bound per-runner requests and do independent calls in parallel on a disk trip.
# Only the main thread changes ownership or writes state.
with ThreadPoolExecutor(max_workers=8) as pool:
    tracked = list(dict.fromkeys([*owned, *pending]))
    readings = dict(zip(tracked, pool.map(runner_paused, tracked)))
    for runner in list(owned):
        if readings[runner] is False:
            del owned[runner]
            log(f'  runner {runner}: already unpaused, dropped guard ownership')
    save_state()

    previously_owned = set(owned)

    def try_pause(runner):
        paused = readings[runner]
        if runner in previously_owned or paused is True:
            return 'unchanged'
        if paused is False and set_runner_paused(runner, True):
            return 'paused'
        return 'retry'

    outcomes = pool.map(try_pause, pending)
    for runner, outcome in zip(pending, outcomes):
        if outcome == 'retry':
            log(f'  runner {runner}: cannot confirm pause; will check again if disk hold persists')
            continue
        if outcome == 'paused':
            owned[runner] = {'owner': 'host-guard', 'reasons': []}
        for mount in pending[runner]:
            reason = f'disk space on {mount}'
            if runner in owned and reason not in owned[runner]['reasons']:
                owned[runner]['reasons'].append(reason)
            disk_rules[mount]['pending'].remove(runner)
        if runner in owned:
            log(f'  runner {runner} paused by host-guard: {", ".join(owned[runner]["reasons"])}')
        save_state()

# Older versions could claim an existing thermal hold in state.json. Preserve
# that marker when upgrading, while recognizing the old guard's empty marker.
HEAVY_MARK = b'host-guard\n'
if st['heavy_paused']:
    try:
        with open(HEAVY_PAUSE, 'rb') as f:
            st['heavy_paused'] = f.read(len(HEAVY_MARK) + 1) in (b'', HEAVY_MARK)
    except FileNotFoundError:
        st['heavy_paused'] = False
    except OSError as e:
        st['heavy_paused'] = False
        log(f'  cannot verify ownership of {HEAVY_PAUSE}: {e}')

heavy_needed = disk_low or (load_high and st['hi'] >= 2)
if heavy_needed and not st['heavy_paused']:
    try:
        os.makedirs(os.path.dirname(HEAVY_PAUSE), exist_ok=True)
        with open(HEAVY_PAUSE, 'xb') as f:
            f.write(HEAVY_MARK)
        st['heavy_paused'] = True
        alert('stopped granting new heavy slots (disk hold or sustained high load)')
    except FileExistsError:
        pass  # a pause owned by another process or a person
    except OSError as e:
        log(f'  cannot create {HEAVY_PAUSE}: {e}')
elif not heavy_needed and st['heavy_paused'] and disk_known and st['hlo'] >= 2:
    try:
        os.remove(HEAVY_PAUSE)
    except FileNotFoundError:
        pass
    except OSError as e:
        log(f'  cannot remove {HEAVY_PAUSE}: {e}')
    if not os.path.exists(HEAVY_PAUSE):
        st['heavy_paused'] = False
        alert('heavy slots resumed (disk hold cleared and current pressure low)')

recovery = disk_known and not disk_low and psi_ok and load1 < LOW
if recovery and sample_time - st.get('last_resume_at', 0) >= 60:
    if owned:
        runner = next((r for r in RESUME_ORDER if r in owned), next(iter(owned)))
        if readings.get(runner) is True and set_runner_paused(runner, False):
            del owned[runner]
            st['last_resume_at'] = sample_time
            save_state()
            log(f'  resumed runner {runner} ({len(owned)} still paused by guard)')
        elif readings.get(runner) is None:
            log(f'  runner {runner}: pause status unavailable, retrying resume on next run')
    elif st['lo'] >= 2 and st['limits']:
        restored = restore_one()
        if restored:
            st['last_resume_at'] = sample_time
            log(f'  restored runner limit {restored} ({len(st["limits"])} still lowered)')

if load_high and st['hi'] >= 3 and os.path.exists(HEAVY_PAUSE):
    m = dict(TARGET)
    if st['hi'] >= 4:
        m.update(TARGET_HIGH)
    done = set_limits(m)
    if done:
        ch = ', '.join(f'#{i} {o}->{n}' for i, o, n in done)
        dev = ''.join(f'; dev server pid={p["pid"]} {p["age"]//86400}d cpu={p["cpu"]:.0f}% cwd={p["cwd"]}'
                      for p in old_dev()[:8])
        alert(f'{st["hi"]} high readings: lowered runner limits {ch} in {CFG}{dev}')

if load_high or disk_low:
    od = old_dev()
    log(f'  dev servers >24h (report only): ' + (', '.join(f'pid={p["pid"]}/{p["age"]//86400}d/{p["cpu"]:.0f}%/{p["cwd"]}' for p in od[:10]) or 'none'))
log(f'  lowered-by-guard={st["limits"]} paused-by-guard={owned}')
save_state()
with open(logp, 'a') as f:
    f.write('\n'.join(out) + '\n')
PY
