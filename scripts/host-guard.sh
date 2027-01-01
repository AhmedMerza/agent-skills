#!/usr/bin/env bash
# host-guard — run from cron every minute. See README.md for policy.
set -u
SD="${HOST_GUARD_STATE_DIR:-$HOME/.local/state/host-guard}"
# Simulated readings must never reach the production write targets.
if [ -n "${HOST_GUARD_STATE_DIR:-}${HOST_GUARD_LOAD:-}${HOST_GUARD_LOAD1:-}${HOST_GUARD_DISK_FREE_GB:-}${HOST_GUARD_KINGSTON_FREE_GB:-}${HOST_GUARD_PRESSURE_DIR:-}${HOST_GUARD_CPU_IDLE:-}${HOST_GUARD_MEM_AVAILABLE_GB:-}" ]; then
  if [ -z "${HOST_GUARD_GLAB:-}" ] || [ -z "${HOST_GUARD_CONFIG:-}" ] ||
     [ -z "${HOST_GUARD_STATE_DIR:-}" ] || [ -z "${HEAVY_DIR:-}" ] ||
     [ -z "${HOST_GUARD_ALERT_FILE:-}" ]; then
    echo "host-guard: simulations require explicit glab, config, state, heavy and alert paths" >&2
    exit 2
  fi
fi
mkdir -p "$SD"
[ -e "$SD/DISABLED" ] && exit 0
# The directory lock needs no disk allocation. Also take the legacy lock
# when available so an older guard cannot overlap during an upgrade.
exec 8<"$SD" || exit 1
flock -n 8 || exit 0
if { exec 9>>"$SD/lock"; }; then
  flock -n 9 || exit 0
fi
export SD
# glab host: set GITLAB_HOST in the crontab line (cron has no repo to infer it from)
[ -n "${GITLAB_HOST:-}" ] && export GITLAB_HOST
# caller PATH stays first (tests put a fake glab there); cron's minimal PATH gets the rest appended
export PATH="$PATH:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
exec python3 -I - "$@" <<'PY'
import os, json, time, subprocess, re, shutil, hashlib, tempfile, glob, sys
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
DISK_WARN, DISK_WARN_CLEAR, DISK_RESUME, DISK_CRITICAL = 60, 65, DISK_MIN + 10, 10
# Provisional recovery thresholds. PSI is the percent of time with at least one stalled task.
IDLE_MIN = float(os.environ.get('HOST_GUARD_IDLE_MIN', 20))
IDLE_BRAKE = float(os.environ.get('HOST_GUARD_IDLE_BRAKE', 15))
MEM_MIN = float(os.environ.get('HOST_GUARD_MEM_MIN_GIB', 80))
RAMP_SECONDS = int(os.environ.get('HOST_GUARD_RAMP_SECONDS', 180))
PSI_MAX = float(os.environ.get('HOST_GUARD_PSI_MAX', 40))
CPU_PSI60_MAX = float(os.environ.get('HOST_GUARD_CPU_PSI60_MAX', 30))
STAGE_SECONDS = 300
HIGH_EXPIRY = 3600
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
        return 0.0, 0.0
    try:
        with open(path) as f:
            some = next(line for line in f if line.startswith('some '))
        averages = dict(field.split('=') for field in some.split()[1:])
        return float(averages['avg10']), float(averages['avg60'])
    except (OSError, ValueError, KeyError, StopIteration):
        return None, None

def free_gb(mount, override):
    try:
        if override in os.environ:
            return float(os.environ[override])
        return shutil.disk_usage(mount).free / 2**30 if os.path.ismount(mount) else None
    except OSError:
        return None

fs = {mount: free_gb(mount, override) for mount, override in (
    ('/', 'HOST_GUARD_DISK_FREE_GB'), ('/kingston', 'HOST_GUARD_KINGSTON_FREE_GB'))}
(psi_cpu, psi_cpu60), (psi_io, psi_io60) = pressure('cpu'), pressure('io')

def available_capacity(elapsed):
    if fake_load:
        return (float(os.environ.get('HOST_GUARD_CPU_IDLE', 100 if load1 < LOW else 0)),
                float(os.environ.get('HOST_GUARD_MEM_AVAILABLE_GB', 120)))
    idle_pct = None
    previous_ticks = st.pop('cpu_ticks', None)
    try:
        with open('/proc/stat') as f:
            # Guest ticks are already counted in user/nice. I/O wait is not idle.
            fields = list(map(int, f.readline().split()[1:9]))
        total, idle = sum(fields), fields[3]
        st['cpu_ticks'] = [total, idle]
        if previous_ticks is not None and 0 <= elapsed <= STAGE_SECONDS:
            total_delta = total - previous_ticks[0]
            idle_delta = idle - previous_ticks[1]
            if total_delta > 0 and 0 <= idle_delta <= total_delta:
                idle_pct = 100 * idle_delta / total_delta
    except (OSError, ValueError, IndexError):
        pass
    try:
        with open('/proc/meminfo') as f:
            mem = next(int(line.split()[1]) / 2**20 for line in f if line.startswith('MemAvailable:'))
    except (OSError, ValueError, IndexError, StopIteration):
        mem = None
    return idle_pct, mem

out = []

def log(s): out.append(s)

def append_log(path, line):
    try:
        with open(path, 'a') as f:
            f.write(line + '\n')
    except OSError as e:
        print(f'host-guard: cannot write {path}: {e}', file=sys.stderr)

append_log(os.path.join(sd, 'pressure.jsonl'), json.dumps({
    'ts': datetime.fromtimestamp(sample_time).astimezone().isoformat(),
    'fs': fs, 'load1': load1, 'psi_cpu10': psi_cpu, 'psi_io10': psi_io,
}))

try:
    if os.path.getsize(logp) > 5_000_000:
        os.replace(logp, logp + '.1')
except FileNotFoundError:
    pass
except OSError as e:
    log(f'  cannot rotate {logp}: {e}')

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
DEV = re.compile(r'(vite|next (dev|start)|nuxt|webpack|artisan serve|npm run dev|pnpm (run )?dev|yarn dev|node .*(dev-server|serve))', re.I)
def old_dev():
    return [p for p in P if p['age'] > 86400 and DEV.search(p['args']) and 'host-guard' not in p['args']]

def alert(msg):
    line = f'{now} HOST-LOAD {msg}'
    append_log(ALERT, line)
    if os.environ.get('HOST_GUARD_NOTIFY', '1') != '0':   # same mechanism as lead watchdog.py alert()
        env = dict(os.environ); env.setdefault('DBUS_SESSION_BUS_ADDRESS', f'unix:path=/run/user/{os.getuid()}/bus')
        try: subprocess.run(['notify-send', '-u', 'critical', 'Host load guard', msg], env=env, timeout=2, check=False)
        except (OSError, subprocess.TimeoutExpired): pass
    log('  ALERT: ' + msg)

state_readable = True
try:
    with open(stp) as f:
        st = json.load(f)
    if not isinstance(st, dict):
        raise ValueError('expected a JSON object')
    for field, expected in (
        ('limits', dict), ('disk_rules', dict), ('runner_pauses', dict), ('paused', list),
    ):
        if field in st and type(st[field]) is not expected:
            raise ValueError(f'invalid {field}')
    for field, expected in (
        ('resume_stuck', dict), ('last_sample_at', int),
        ('last_resume_at', int), ('last_high_at', int), ('high_seconds', int),
        ('heavy_quiet_since', int), ('lane_quiet_since', int),
    ):
        if field in st and type(st[field]) is not expected:
            del st[field]
            alert(f'invalid {field} dropped from state')
    for runner, limit in st.get('limits', {}).items():
        if not runner.isdecimal() or type(limit) is not int or limit < 1:
            raise ValueError(f'invalid saved limit for runner {runner}')
    if 'last_ramp' in st:
        ramp = st['last_ramp']
        if (
            not isinstance(ramp, dict)
            or not isinstance(ramp.get('runner'), str) or not ramp['runner'].isdecimal()
            or any(type(ramp.get(key)) is not int or ramp[key] < 1 for key in ('limit', 'restore_to'))
            or ('at' in ramp and type(ramp['at']) is not int)
        ):
            del st['last_ramp']
            if not st.get('limits'):
                st.pop('cfg_sha', None)
            alert('invalid last_ramp dropped from state')
    if 'cpu_ticks' in st:
        ticks = st['cpu_ticks']
        if (not isinstance(ticks, list) or len(ticks) != 2
                or any(type(tick) is not int for tick in ticks) or not 0 <= ticks[1] <= ticks[0]):
            del st['cpu_ticks']
            alert('invalid cpu_ticks dropped from state')
    for runner, pause in st.get('runner_pauses', {}).items():
        if (
            not runner.isdecimal() or not isinstance(pause, dict)
            or pause.get('owner') != 'host-guard' or not isinstance(pause.get('reasons'), list)
            or not all(isinstance(reason, str) for reason in pause['reasons'])
        ):
            raise ValueError(f'invalid ownership for runner {runner}')
    for mount, rule in st.get('disk_rules', {}).items():
        if (
            not isinstance(rule, dict)
            or any(type(rule.get(flag)) is not bool for flag in ('low', 'warn', 'critical'))
            or not isinstance(rule.get('pending'), list)
            or not all(isinstance(r, str) and r.isdecimal() for r in rule['pending'])
        ):
            raise ValueError(f'invalid disk rule for {mount}')
except FileNotFoundError:
    st = {}
except (ValueError, UnicodeError) as e:
    bad = f'{stp}.bad-{sample_time}-{os.getpid()}'
    try:
        os.rename(stp, bad)
        alert(f'invalid state moved to {bad}: {e}')
    except OSError as rename_error:
        alert(f'invalid state in {stp}; quarantine failed: {rename_error}')
        state_readable = False
    st = {}
except OSError as e:
    alert(f'cannot read state {stp}: {e}')
    state_readable = False
    st = {}

st.setdefault('limits', {})   # {runner id (str): original limit}, in lowering order
st.pop('lo', None)
st.pop('hlo', None)
st.pop('hi', None)
# Use cron minute boundaries so launch jitter does not age a sample by an extra interval.
previous_sample = st.get('last_sample_at', 0)
elapsed = (sample_time // 60 - previous_sample // 60) * 60
cpu_idle, mem_available = available_capacity(elapsed)
P = procs()
log(f'=== {now} load5={load} load1={load1} psi_cpu10={psi_cpu} psi_io10={psi_io} '
    f'psi_cpu60={psi_cpu60} psi_io60={psi_io60} idle_pct={cpu_idle} mem_available_gib={mem_available} '
    f'(high>{HIGH:g} low<{LOW:g}) fs_free_gb={fs}')
for p in P[:15]:
    log(f'  pid={p["pid"]} user={p["user"]} cpu={p["cpu"]:.0f}% age={p["age"]//3600}h{p["age"]%3600//60:02d}m cwd={p["cwd"]} :: {p["args"]}')

psi_ok = all(value is not None and value <= PSI_MAX for value in (psi_cpu, psi_io))
capacity_ok = (
    psi_ok and psi_cpu60 is not None and psi_cpu60 < CPU_PSI60_MAX
    and psi_io60 is not None and psi_io60 <= PSI_MAX
    and cpu_idle is not None and cpu_idle >= IDLE_MIN
    and mem_available is not None and mem_available >= MEM_MIN
)
brake = (cpu_idle is not None and cpu_idle < IDLE_BRAKE
         or mem_available is not None and mem_available < MEM_MIN)
# The first CPU reading only establishes a tick baseline. Other measurements
# can still establish pressure while an idle delta is unavailable.
pressure_measured = (
    cpu_idle is not None or brake
    or any(value is not None and value > PSI_MAX for value in (psi_cpu, psi_io, psi_io60))
    or psi_cpu60 is not None and psi_cpu60 >= CPU_PSI60_MAX
)
load_high = load > HIGH and (load1 >= LOW or not psi_ok) and not capacity_ok and pressure_measured
last_high_at = st.get('last_high_at')
if (capacity_ok or (load1 < LOW and psi_ok) or last_high_at is None
        or sample_time - last_high_at >= HIGH_EXPIRY or elapsed < 0):
    st.pop('last_high_at', None)
    st['high_seconds'] = 0
if load_high:
    if st.get('last_high_at') == previous_sample:
        st['high_seconds'] = st.get('high_seconds', 0) + min(STAGE_SECONDS, max(0, elapsed))
    st['last_high_at'] = sample_time
st['last_sample_at'] = sample_time
high_seconds = st.get('high_seconds', 0)

def healthy_seconds(key, healthy):
    if not healthy:
        st.pop(key, None)
        return 0
    if elapsed > STAGE_SECONDS or elapsed < 0:
        st.pop(key, None)
    return sample_time - st.setdefault(key, sample_time)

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
    if not st['limits'] and 'last_ramp' not in st:   # first write of an episode (nothing lowered yet): back up the untouched file
        bak = os.path.join(sd, 'config.toml.bak-' + time.strftime('%Y%m%d-%H%M%S'))
        try:   # 0600 from creation, whatever the source mode: the file holds runner tokens
            with open(CFG, 'rb') as src, os.fdopen(os.open(bak, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), 'wb') as dst:
                shutil.copyfileobj(src, dst)
            ss = os.stat(CFG); os.utime(bak, ns=(ss.st_atime_ns, ss.st_mtime_ns))
        except OSError as e: log(f'  backup {bak} failed: {e}; not touching {CFG}'); return False
        log(f'  backed up {CFG} -> {bak}')
        for old in sorted(glob.glob(os.path.join(sd, 'config.toml.bak-*')))[:-5]:
            try: os.remove(old)
            except OSError as e: log(f'  cannot remove backup {old}: {e}')
    lm = cfg_limits(lines)
    for i, n in changes.items():
        j = lm[i][0]; m = LIM.match(lines[j]); lines[j] = m.group(1) + str(n).encode() + m.group(3)
    b = b''.join(lines); d = os.path.dirname(os.path.abspath(CFG))
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(dir=d, prefix='.config.toml.host-guard-')
        with os.fdopen(fd, 'wb') as f: f.write(b); f.flush(); os.fsync(f.fileno())
        shutil.copymode(CFG, tmp)
        # gitlab-runner may have rewritten the file since we read it (e.g. token rotation): never clobber that
        if hashlib.sha256(open(CFG, 'rb').read()).hexdigest() != read_sha:
            log(f'  {CFG} changed while we were writing; not replaced'); os.remove(tmp); return False
        os.replace(tmp, CFG)
    except OSError as e:
        log(f'  write {CFG} failed: {e}')
        if tmp is not None:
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
    # Restore one runner to its saved limit.
    b = cfg_read()
    if b is None: return None
    lines = b.splitlines(keepends=True); lm = cfg_limits(lines)
    k = restore_priority(lm); i, old = int(k), st['limits'][k]
    if i not in lm or lm[i][1] >= old:
        log(f'  runner {i}: gone or limit already >= {old}; dropped from the restore list without a write')
        if len(st['limits']) == 1 and 'last_ramp' not in st:
            st.pop('cfg_sha', None)
    elif cfg_write(lines, {i: old}, hashlib.sha256(b).hexdigest()):
        st['last_ramp'] = {'runner': k, 'limit': lm[i][1], 'restore_to': old, 'at': sample_time}
    else:
        return None
    del st['limits'][k]
    return f'{i}->{old}'

def step_back():
    step = st['last_ramp']
    runner = int(step['runner'])
    if runner in KEEP:
        st.pop('last_ramp')
        if not st['limits']:
            st.pop('cfg_sha', None)
        return
    b = cfg_read()
    if b is None: return
    lines = b.splitlines(keepends=True); lm = cfg_limits(lines)
    if runner in lm and lm[runner][1] == step['restore_to']:
        if not cfg_write(lines, {runner: step['limit']}, hashlib.sha256(b).hexdigest()):
            return
        st['limits'][step['runner']] = step['restore_to']
        alert(f'pressure rose: stepped runner {runner} back to limit {step["limit"]}')
    st.pop('last_ramp')
    if not st['limits']:
        st.pop('cfg_sha', None)

state_error_alerted = False

def save_state():
    global state_error_alerted
    if not state_readable:
        return False
    path = None
    try:
        fd, path = tempfile.mkstemp(dir=sd, prefix='.state-')
        with os.fdopen(fd, 'w') as f:
            json.dump(st, f)
            f.flush()
            os.fsync(f.fileno())
        os.replace(path, stp)
        return True
    except OSError as e:
        if not state_error_alerted:
            alert(f'cannot save state {stp}: {e}; new runner pauses require writable state')
            state_error_alerted = True
        return False
    finally:
        if path is not None:
            try: os.unlink(path)
            except FileNotFoundError: pass
            except OSError as e: log(f'  cannot remove state temp file {path}: {e}')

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
    rule['pending'] = [r for r in rule['pending'] if int(r) not in KEEP]
    if free is None:
        log(f'  disk reading unavailable: {mount}')
        if not rule.get('unavailable'):
            alert(f'disk reading unavailable: {mount}; retaining its existing hold')
            rule['unavailable'] = True
        continue
    rule.pop('unavailable', None)
    if free < DISK_WARN:
        log(f'  WARNING: disk free {free:.1f} GB on {mount} (< {DISK_WARN:g} GB)')
        if not rule['warn']:
            alert(f'disk free {free:.1f} GB on {mount} (< {DISK_WARN:g} GB)')
            rule['warn'] = True
    elif free >= DISK_WARN_CLEAR:
        rule['warn'] = False
    if free < DISK_MIN and not rule['low']:
        rule['low'] = True
        rule['pending'].extend(regular_runners)
        alert(f'disk free {free:.1f} GB < {DISK_MIN:g} on {mount}: holding new jobs')
    if free <= DISK_CRITICAL and not rule['critical']:
        rule['critical'] = True
        rule['pending'].extend(protected_runners)
        alert(f'disk free {free:.1f} GB on {mount}: holding protected lanes')
    elif free > DISK_CRITICAL and rule['critical']:
        rule['critical'] = False
        rule['pending'] = [r for r in rule['pending'] if r not in PROTECTED]
    if free >= DISK_RESUME:
        if rule['low']:
            log(f'  {mount} disk hold cleared at {free:.1f} GB')
        rule.update(low=False, critical=False, pending=[])

disk_low = any(rule['low'] for rule in disk_rules.values())
heavy_needed = disk_low or (load_high and high_seconds >= STAGE_SECONDS)
heavy_quiet = healthy_seconds('heavy_quiet_since',
                              not heavy_needed and (capacity_ok or (psi_ok and load1 < HRES)))
lane_quiet = healthy_seconds('lane_quiet_since', not disk_low and capacity_ok)

# A marker is self-identifying even when a previous run ended before saving state.
HEAVY_MARK = b'host-guard\n'

def guard_marker():
    try:
        with open(HEAVY_PAUSE, 'rb') as f:
            return f.read(len(HEAVY_MARK) + 1) == HEAVY_MARK
    except FileNotFoundError:
        return False
    except OSError as e:
        log(f'  cannot verify ownership of {HEAVY_PAUSE}: {e}')
        return False

st['heavy_paused'] = guard_marker()
if heavy_needed and not st['heavy_paused']:
    marker_dir = os.path.dirname(HEAVY_PAUSE)
    try:
        os.makedirs(marker_dir, exist_ok=True)
        # Publish the complete marker atomically without replacing anyone else's file.
        with tempfile.NamedTemporaryFile(dir=marker_dir) as marker:
            marker.write(HEAVY_MARK)
            marker.flush()
            os.link(marker.name, HEAVY_PAUSE)
        st['heavy_paused'] = True
        alert('stopped granting new heavy slots (disk hold or sustained high load)')
    except FileExistsError:
        pass
    except OSError as e:
        alert(f'cannot create {HEAVY_PAUSE}: {e}')
elif st['heavy_paused'] and heavy_quiet >= STAGE_SECONDS and guard_marker():
    try:
        os.remove(HEAVY_PAUSE)
    except FileNotFoundError:
        st['heavy_paused'] = False
    except OSError as e:
        alert(f'cannot remove {HEAVY_PAUSE}: {e}')
    else:
        st['heavy_paused'] = False
        alert('heavy slots resumed (disk hold cleared and current pressure low)')

pending = {
    runner: [mount for mount, rule in disk_rules.items() if runner in rule['pending']]
    for runner in RESUME_ORDER
}
pending = {runner: mounts for runner, mounts in pending.items() if mounts}

# Batch the observations and persist a single journal of pause intents before any PUT.
with ThreadPoolExecutor(max_workers=8) as pool:
    tracked = list(dict.fromkeys([*owned, *pending]))
    readings = dict(zip(tracked, pool.map(runner_paused, tracked)))
    for runner in list(owned):
        if readings[runner] is False:
            del owned[runner]
            log(f'  runner {runner}: already unpaused, dropped guard ownership')

    def finish_pause(runner):
        for mount in pending[runner]:
            reason = f'disk space on {mount}'
            if runner in owned and reason not in owned[runner]['reasons']:
                owned[runner]['reasons'].append(reason)
            disk_rules[mount]['pending'].remove(runner)

    intents = {}
    for runner, mounts in pending.items():
        if readings[runner] is True:
            finish_pause(runner)
        elif readings[runner] is False:
            intents[runner] = {'owner': 'host-guard', 'reasons': [f'disk space on {m}' for m in mounts]}
        else:
            log(f'  runner {runner}: cannot confirm pause; will check again if disk hold persists')

    owned.update(intents)
    if intents and save_state():
        def pause(runner):
            return set_runner_paused(runner, True) or runner_paused(runner) is True

        for runner, confirmed in zip(intents, pool.map(pause, intents)):
            if confirmed:
                finish_pause(runner)
                log(f'  runner {runner} paused by host-guard: {", ".join(owned[runner]["reasons"])}')
            else:
                log(f'  runner {runner}: pause result uncertain; retaining ownership until next status read')
    elif intents:
        for runner in intents:
            del owned[runner]

stuck = st.setdefault('resume_stuck', {})
for runner in list(stuck):
    if runner not in owned:
        del stuck[runner]

if 'last_ramp' in st:
    ramp_at = st['last_ramp'].get('at', st.get('last_resume_at', 0))
    if capacity_ok or ramp_at != previous_sample or not 0 <= elapsed <= STAGE_SECONDS:
        st.pop('last_ramp')
        if not st['limits']:
            st.pop('cfg_sha', None)
    elif brake and save_state():
        step_back()

if not disk_low and capacity_ok and sample_time // 60 > st.get('last_resume_at', 0) // 60:
    candidates = [r for r in dict.fromkeys((*RESUME_ORDER, *owned)) if r in owned]
    for runner in candidates:
        if readings.get(runner) is True and (
            set_runner_paused(runner, False) or runner_paused(runner) is False
        ):
            del owned[runner]
            stuck.pop(runner, None)
            st['last_resume_at'] = sample_time
            log(f'  resumed runner {runner} ({len(owned)} still paused by guard)')
            break
        reason = 'pause status unavailable' if readings.get(runner) is None else 'unpause write failed'
        if stuck.get(runner) != reason:
            alert(f'runner {runner}: resume stuck ({reason}); continuing with other runners')
            stuck[runner] = reason
    else:
        if lane_quiet >= RAMP_SECONDS and save_state():
            if st['limits']:
                restored = restore_one()
                if restored:
                    st['last_resume_at'] = sample_time
                    st['lane_quiet_since'] = sample_time
                    log(f'  restored runner limit {restored} ({len(st["limits"])} still lowered)')

if load_high and high_seconds >= 2 * STAGE_SECONDS and os.path.exists(HEAVY_PAUSE) and save_state():
    m = dict(TARGET)
    if high_seconds >= 3 * STAGE_SECONDS:
        m.update(TARGET_HIGH)
    done = set_limits(m)
    if done:
        st.pop('last_ramp', None)
        ch = ', '.join(f'#{i} {o}->{n}' for i, o, n in done)
        dev = ''.join(f'; dev server pid={p["pid"]} {p["age"]//86400}d cpu={p["cpu"]:.0f}% cwd={p["cwd"]}'
                      for p in old_dev()[:8])
        alert(f'{high_seconds:g}s of high load: lowered runner limits {ch} in {CFG}{dev}')

if load_high or disk_low:
    od = old_dev()
    log(f'  dev servers >24h (report only): ' + (', '.join(f'pid={p["pid"]}/{p["age"]//86400}d/{p["cpu"]:.0f}%/{p["cwd"]}' for p in od[:10]) or 'none'))
log(f'  lowered-by-guard={st["limits"]} paused-by-guard={owned}')
save_state()
append_log(logp, '\n'.join(out))
PY
