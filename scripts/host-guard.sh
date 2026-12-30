#!/usr/bin/env bash
# host-guard — load guard for the shared dev host. Run from cron every 5 min. Never kills workloads.
#  * every run: append 5-min load + top 15 processes (cpu, age, cwd, user) to ~/.local/state/host-guard/guard.log
#  * 5-min load > HIGH (100), staged: 2 consecutive runs -> stage 1: stop granting NEW heavy slots (touch
#    $HEAVY_DIR/PAUSE, default /tmp/heavy-slots; running jobs continue). 3rd consecutive run, stage 1 in place ->
#    stage 2: LOWER the `limit = N` of heavy runner lanes in config.toml (HOST_GUARD_CONFIG, default
#    ~/.gitlab-runner/config.toml; gitlab-runner reloads it on change). Never pauses a runner,
#    never below 1 (no lane ever reaches 0). Targets HOST_GUARD_LIMITS (default 13:2,4:3); from the 4th
#    consecutive high run also HOST_GUARD_LIMITS_HIGH (default 3:1,5:1). Ids in HOST_GUARD_KEEP (comma-separated) are
#    never touched. Each write: hash guard (config changed by someone else since our last write -> alert, write
#    nothing), backup to $STATE_DIR/config.toml.bak-<ts> (mode 0600: it holds runner tokens) once per episode (last 5
#    kept), only that runner block's limit line rewritten, temp file + fsync + os.replace. Original limits kept in
#    state.json 'limits'.
#    If gitlab-runner rewrote config.toml (e.g. token rotation) while limits are lowered, the guard alerts and stops touching it.
#    Recover: check the file, then delete cfg_sha from state.json.
#    Writes HOST-LOAD-ALERT + desktop alert, lists dev servers (vite/node/next/artisan serve) older than 24 h (report only)
#  * load < LOW (60) on 2 consecutive runs: restore ONE runner per run to its saved limit, prioritizing the most
#    matching pending jobs and using reverse lowering order for ties or missing queue data. Runners still in a legacy
#    state 'paused' list (older versions paused runners via glab) are resumed the same way, one per run.
#  * heavy PAUSE has its OWN release, independent of the runner list/resume below: 5-min load < HEAVY_RESUME_LOAD (70,
#    HOST_GUARD_HEAVY_RESUME) on 2 consecutive runs (state 'hlo') and disk not low -> remove $HEAVY_DIR/PAUSE. Runners stay paused.
#  * disk: free space on DISK_MOUNT (/) < HOST_GUARD_DISK_MIN_GB (30) on the FIRST run -> same stage 1 + stage 2 as high load
#    (disk fills in minutes), ALERT line in the log. Resume needs load low AND disk free > MIN + 10 GB. Never deletes files.
#  * main-fix: while a guarded lane is cut, lend it up to two slots from other lanes for pending labeled MR jobs.
#    GitLab reads use existing glab auth or HOST_GUARD_TOKEN_FILE (see README).
# Disable: `touch ~/.local/state/host-guard/DISABLED` (runs exit at once) or remove its crontab line.
# Env overrides (tests): HOST_GUARD_{HEAVY_RESUME,DISK_MOUNT,DISK_MIN_GB,DISK_FREE_GB (fake free GB),HIGH,LOW,LOAD,STATE_DIR,ALERT_FILE,NOTIFY=0,GLAB,KEEP,CONFIG,LIMITS,LIMITS_HIGH}, HEAVY_DIR; GITLAB_HOST for glab
set -u
SD="${HOST_GUARD_STATE_DIR:-$HOME/.local/state/host-guard}"
# Test mode (simulated load / custom state dir) must never reach the real GitLab: require the fake glab.
if [ -n "${HOST_GUARD_STATE_DIR:-}${HOST_GUARD_LOAD:-}${HOST_GUARD_DISK_FREE_GB:-}" ] && [ -z "${HOST_GUARD_GLAB:-}" ]; then
  echo "host-guard: refusing test mode (HOST_GUARD_STATE_DIR/LOAD/DISK_FREE_GB set) without HOST_GUARD_GLAB" >&2; exit 2
fi
# ...and never the real gitlab-runner config.toml: require an explicit (temp) HOST_GUARD_CONFIG too.
if [ -n "${HOST_GUARD_STATE_DIR:-}${HOST_GUARD_LOAD:-}${HOST_GUARD_DISK_FREE_GB:-}" ] && [ -z "${HOST_GUARD_CONFIG:-}" ]; then
  echo "host-guard: refusing test mode (HOST_GUARD_STATE_DIR/LOAD/DISK_FREE_GB set) without HOST_GUARD_CONFIG" >&2; exit 2
fi
mkdir -p "$SD"
[ -e "$SD/DISABLED" ] && exit 0
if [ "${1:-}" != --mainfix-lookup ]; then
  exec 9>"$SD/lock"; flock -n 9 || exit 0
fi
export SD
# glab host: set GITLAB_HOST in the crontab line (cron has no repo to infer it from)
[ -n "${GITLAB_HOST:-}" ] && export GITLAB_HOST
# caller PATH stays first (tests put a fake glab there); cron's minimal PATH gets the rest appended
export PATH="$PATH:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
exec python3 -I - "$0" "$@" <<'PY'
import os, sys, json, time, subprocess, re, shutil, hashlib, tempfile, glob, unicodedata, signal, pickle, itertools
sd = os.environ['SD']
HIGH = float(os.environ.get('HOST_GUARD_HIGH', 100)); LOW = float(os.environ.get('HOST_GUARD_LOW', 60)); HRES = float(os.environ.get('HOST_GUARD_HEAVY_RESUME', 70))
KEEP = {int(x) for x in os.environ.get('HOST_GUARD_KEEP', '').split(',') if x.strip()}
CFG = os.environ.get('HOST_GUARD_CONFIG') or os.path.expanduser('~/.gitlab-runner/config.toml')
def idmap(v): return {int(k): int(n) for k, n in (x.split(':') for x in v.split(',') if x.strip())}
TARGET = idmap(os.environ.get('HOST_GUARD_LIMITS', '13:2,4:3')); TARGET_HIGH = idmap(os.environ.get('HOST_GUARD_LIMITS_HIGH', '3:1,5:1'))
GLAB = os.environ.get('HOST_GUARD_GLAB', 'glab'); HEAVY_PAUSE = os.path.join(os.environ.get('HEAVY_DIR', '/tmp/heavy-slots'), 'PAUSE')
ALERT = os.environ.get('HOST_GUARD_ALERT_FILE', '/srv/dev/projects/.claude/lead-xeroz-pos/HOST-LOAD-ALERT')
DISK_MOUNT = os.environ.get('HOST_GUARD_DISK_MOUNT', '/'); DISK_MIN = float(os.environ.get('HOST_GUARD_DISK_MIN_GB', 30))
logp = os.path.join(sd, 'guard.log'); stp = os.path.join(sd, 'state.json')
now = time.strftime('%F %T')
load = float(os.environ.get('HOST_GUARD_LOAD') or open('/proc/loadavg').read().split()[1])
try: disk = float(os.environ.get('HOST_GUARD_DISK_FREE_GB') or shutil.disk_usage(DISK_MOUNT).free / 2**30)
except OSError: disk = None
def sync_dir(directory):
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try: os.fsync(fd)
    finally: os.close(fd)

def save_state(state):
    fd, tmp = tempfile.mkstemp(dir=sd, prefix='.state-')
    try:
        with os.fdopen(fd, 'w') as f:
            json.dump(state, f)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, stp)
        sync_dir(sd)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

try: st = json.load(open(stp))
except (OSError, ValueError): st = {}
st.setdefault('hi', 0); st.setdefault('lo', 0); st.setdefault('hlo', 0); st.setdefault('paused', []); st.setdefault('heavy_paused', False); st.setdefault('disk_low', False)
st.setdefault('limits', {})   # {runner id (str): original limit}, in lowering order
out = []
def log(s): out.append(s)

def sha(b):
    return hashlib.sha256(b).hexdigest()

def clean_code(value):
    # GitLab tag/label codes can contain invisible pasted formatting.
    digits = str.maketrans('٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789')
    return ''.join(c for c in value if unicodedata.category(c) not in ('Cc', 'Cf')).replace('\u00a0', ' ').strip().translate(digits)

def tags(value):
    if not isinstance(value, list) or not all(isinstance(tag, str) for tag in value):
        raise ValueError('invalid tag or label list')
    return {clean_code(tag) for tag in value}

def positive_id(value):
    if type(value) is not int or value < 1:
        raise ValueError('invalid GitLab ID')
    return value

def mainfix_lookup(runner_ids):
    env = os.environ.copy()
    context = 'authentication'
    ref = None
    try:
        token_file = env.get('HOST_GUARD_TOKEN_FILE')
        if token_file and not (env.get('GITLAB_TOKEN') or env.get('GITLAB_ACCESS_TOKEN') or env.get('OAUTH_TOKEN')):
            with open(token_file) as f:
                env['GITLAB_TOKEN'] = f.read().rstrip('\r\n')
            if not env['GITLAB_TOKEN']:
                raise ValueError('empty token')

        def get(endpoint):
            nonlocal context
            context = endpoint
            r = subprocess.run([GLAB, 'api', endpoint], capture_output=True, text=True,
                               timeout=5, env=env)
            if r.returncode:
                raise ValueError('GitLab read failed')
            return json.loads(r.stdout)

        def pages(endpoint):
            query = '&' if '?' in endpoint else '?'
            for page in itertools.count(1):
                rows = get(f'{endpoint}{query}per_page=100&page={page}')
                if not isinstance(rows, list): raise ValueError('invalid GitLab list')
                yield from rows
                if len(rows) < 100: return

        routes = {}
        for i in sorted(runner_ids):
            try:
                runner = get(f'runners/{i}')
                projects = {positive_id(p['id']) for p in runner['projects']}
                untagged = runner['run_untagged']
                if not projects or not isinstance(untagged, bool):
                    raise ValueError('incomplete runner routing')
                routes[i] = projects, tags(runner['tag_list']), untagged
            except (OSError, subprocess.TimeoutExpired, KeyError, TypeError, ValueError):
                log(f'  main-fix lookup skipped runner #{i}: routing unavailable or empty')
        if not routes: raise ValueError('no runner routing')

        # A lane with unknown routing cannot safely lend slots.
        pending, serving, refs = {}, runner_ids - routes.keys(), set()
        for project in sorted({p for projects, _, _ in routes.values() for p in projects}):
            for mr in pages(f'projects/{project}/merge_requests?state=opened&labels=main-fix'):
                if 'main-fix' not in tags(mr['labels']): continue
                iid = positive_id(mr['iid'])
                ref = f'{project} !{iid}'
                head = get(f'projects/{project}/merge_requests/{iid}')['head_pipeline']
                if head is None: continue
                pipelines = [head]
                seen = set()
                for pipe in pipelines:
                    p, pid = positive_id(pipe['project_id']), positive_id(pipe['id'])
                    if (p, pid) in seen: continue
                    seen.add((p, pid))
                    endpoint = f'projects/{p}/pipelines/{pid}'
                    for job in pages(f'{endpoint}/jobs'):
                        status = job['status']
                        if status in ('running', 'preparing') and job['runner']:
                            serving.add(positive_id(job['runner']['id']))
                        if status != 'pending':
                            continue
                        job_tags = tags(job['tag_list'])
                        job_id = positive_id(job['id'])
                        for i, (projects, lane_tags, untagged) in routes.items():
                            if p in projects and (job_tags <= lane_tags if job_tags else untagged):
                                serving.add(i)
                                pending.setdefault(i, set()).add((p, job_id))
                                refs.add(ref)
                    for bridge in pages(f'{endpoint}/bridges'):
                        if bridge['downstream_pipeline'] is not None:
                            pipelines.append(bridge['downstream_pipeline'])
                ref = None
        # Zero means an eligible donor. Missing lanes are serving a fix or
        # have unknown routing, so a cached count cannot let them donate.
        counts = {i: len(pending.get(i, ())) for i in runner_ids if i in pending or i not in serving}
        return counts, refs
    except (OSError, subprocess.TimeoutExpired, KeyError, TypeError, ValueError):
        # Response bodies and stderr may contain secrets.
        scope = f' ({ref})' if ref else ''
        log(f'  main-fix lookup failed at {context}{scope}')
        return None

if sys.argv[2:3] == ['--mainfix-lookup']:
    snapshot = mainfix_lookup(set(map(int, sys.argv[3:])))
    pickle.dump((snapshot, out), sys.stdout.buffer)
    sys.exit()

def discover(runner_ids):
    try:
        child = subprocess.Popen(['bash', sys.argv[1], '--mainfix-lookup', *map(str, runner_ids)],
                                 stdout=subprocess.PIPE, start_new_session=True)
        try:
            payload, _ = child.communicate(timeout=20)
        except subprocess.TimeoutExpired:
            try: os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError: pass
            child.stdout.close()
            child.poll()
            log('  main-fix lookup failed (overall timeout)')
            return None
        snapshot, messages = pickle.loads(payload)
        out.extend(messages)
        return snapshot
    except (OSError, EOFError, pickle.UnpicklingError):
        log('  main-fix lookup failed (discovery process)')
        return None

if os.path.exists(logp) and os.path.getsize(logp) > 5_000_000:
    os.replace(logp, logp + '.1')
    sync_dir(sd)
st.pop('pending_write', None)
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
log(f'=== {now} load5={load} hi={st["hi"]} lo={st["lo"]} (high>{HIGH:g} low<{LOW:g}) disk_free={"?" if disk is None else f"{disk:.1f}"}GB (min {DISK_MIN:g})')
for p in P[:15]:
    log(f'  pid={p["pid"]} user={p["user"]} cpu={p["cpu"]:.0f}% age={p["age"]//3600}h{p["age"]%3600//60:02d}m cwd={p["cwd"]} :: {p["args"]}')

st['hi'] = st['hi'] + 1 if load > HIGH else 0
st['lo'] = st['lo'] + 1 if load < LOW else 0
st['hlo'] = st['hlo'] + 1 if load < HRES else 0

# disk: trips on the first run below MIN; clears only above MIN+10 (hysteresis); in between keeps its state
disk_new = False
if disk is not None:
    if disk < DISK_MIN: disk_new = not st['disk_low']; st['disk_low'] = True
    elif disk > DISK_MIN + 10: st['disk_low'] = False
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
        try: subprocess.run(['notify-send', '-u', 'critical', 'Host load guard', msg], env=env, timeout=10, check=False)
        except (OSError, subprocess.TimeoutExpired): pass
    log('  ALERT: ' + msg)

# --- config.toml limit lines. Each [[runners]] block: its own `id = N` / `limit = N` lines before the first sub-table.
LIM = re.compile(rb'^(\s*limit\s*=\s*)(\d+)([ \t]*(?:#[^\r\n]*)?\r?\n?)$'); RID = re.compile(rb'^\s*id\s*=\s*(\d+)\s*$')
def cfg_read():
    try: b = open(CFG, 'rb').read()
    except OSError as e: log(f'  cannot read {CFG}: {e}'); return None
    digest = sha(b)
    if st.get('cfg_sha') and digest != st['cfg_sha']:
        log(f'  {CFG} changed by someone else since our last write; not touching it')
        if st.get('cfg_alerted') != digest:   # alert once per foreign version, log every run
            st['cfg_alerted'] = digest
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
def cfg_write(lines, changes, read_sha, next_state):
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
        with os.fdopen(fd, 'wb') as f:
            f.write(b)
            shutil.copymode(CFG, tmp)
            f.flush()
            os.fsync(f.fileno())
        originals = next_state['limits'] | st['limits']
        if originals != st['limits'] or 'guard_limits' in next_state:
            # Make the ordinary limits durable before replacing them on disk.
            prepared = dict(next_state, limits=originals, cfg_sha=read_sha)
            if 'guard_limits' in next_state:
                prepared['guard_limits'] = st.get('guard_limits', {}) | next_state['guard_limits']
            save_state(prepared)
        # gitlab-runner may have rewritten the file since we read it (e.g. token rotation): never clobber that
        if sha(open(CFG, 'rb').read()) != read_sha:
            log(f'  {CFG} changed while we were writing; not replaced'); os.remove(tmp); return False
        os.replace(tmp, CFG)
    except OSError as e:
        log(f'  write {CFG} failed: {e}')
        try: os.remove(tmp)
        except OSError: pass
        return False
    sync_dir(d)
    next_state['cfg_sha'] = sha(b)
    next_state.pop('cfg_alerted', None)
    for i, n in changes.items(): log(f'  runner {i} limit {lm[i][1]} -> {n}')
    return True
DONORS = list(dict.fromkeys([12, 15, 11, 1, *TARGET, *TARGET_HIGH]))
PROTECTED = KEEP | {6, 7, 8}

def guard_limits(lm):
    saved = st.get('guard_limits', {})
    return {i: (j, saved.get(str(i), n)) for i, (j, n) in lm.items()}

def mainfix_limits(base, orig, pending):
    desired = base.copy()
    donors = [i for i in DONORS if i in base and i not in PROTECTED and pending.get(i) == 0]
    for i in sorted(pending):
        if i not in base or i in KEEP or str(i) not in orig:
            continue
        wanted = min(pending[i], 2, orig[str(i)] - base[i])
        for donor in donors:
            take = min(wanted, desired[donor] - 1)
            if take <= 0: continue
            desired[donor] -= take
            desired[i] += take
            wanted -= take
            if not wanted: break
    return desired

def apply_limits(b, base, orig, desired=None):
    lines = b.splitlines(keepends=True)
    lm = cfg_limits(lines)
    next_state = dict(st, limits=orig)
    if desired is None or desired == base:
        desired = base
        next_state.pop('guard_limits', None)
    else:
        # Keep the normal cut levels and uncut limits while the file shows
        # loan-adjusted limits. These are inputs to the next run, never debts.
        next_state['guard_limits'] = {str(i): n for i, n in base.items() if desired[i] != n}
    writes = {i: n for i, n in desired.items() if n != lm[i][1]}
    if any(type(n) is not int or n < 1 for n in writes.values()):
        log('  invalid runner limit; not writing config')
        return False
    if writes and not cfg_write(lines, writes, sha(b), next_state):
        return False
    if not orig and 'guard_limits' not in next_state:
        next_state.pop('cfg_sha', None)
    st.clear()
    st.update(next_state)
    if writes: save_state(st)
    return True

def set_limits(m):
    b = cfg_read()
    if b is None: return []
    lm = guard_limits(cfg_limits(b.splitlines(keepends=True)))
    ch = {}
    for i, t in m.items():
        if i in KEEP: continue
        if i not in lm: log(f'  runner {i}: no [[runners]] block with id = {i} and a limit line; skipped'); continue
        if max(1, t) < lm[i][1]: ch[i] = max(1, t)
    if not ch: return []
    orig = dict(st['limits'])
    for i in ch: orig.setdefault(str(i), lm[i][1])
    base = {i: ch.get(i, n) for i, (_, n) in lm.items()}
    if not apply_limits(b, base, orig): return []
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
    lm = guard_limits(cfg_limits(b.splitlines(keepends=True)))
    k = restore_priority(lm); i, old = int(k), st['limits'][k]
    orig = dict(st['limits'])
    del orig[k]
    if i not in lm or lm[i][1] >= old:
        log(f'  runner {i}: gone or limit already >= {old}; dropped from the restore list without a write')
        changes = {}
    else:
        changes = {i: old}
    base = {i: changes.get(i, n) for i, (_, n) in lm.items()}
    if not apply_limits(b, base, orig): return None
    return f'{i}->{old}'

if disk_new: alert(f'disk free {disk:.1f} GB < {DISK_MIN:g} on {DISK_MOUNT}: pausing new heavy slots and lowering heavy runner limits (restore when load low and disk > {DISK_MIN+10:g} GB). Nothing killed or deleted')
if st['hlo'] >= 2 and not st['disk_low'] and st['heavy_paused']:
    # own release for the heavy pause (not tied to the paused-runner list, which drains one per run)
    try:
        os.remove(HEAVY_PAUSE)
    except FileNotFoundError: pass
    except OSError as e: log(f'  cannot remove {HEAVY_PAUSE}: {e}')
    st['heavy_paused'] = False
    alert(f'load {load} < {HRES:g} twice: heavy slots resumed (runner limits still lowered: {st["limits"]}, paused: {st["paused"]})')
if st['hi'] >= 2 or st['disk_low']:
    # stage 1: stop granting new heavy slots (idempotent; running jobs continue)
    try:
        os.makedirs(os.path.dirname(HEAVY_PAUSE), exist_ok=True); open(HEAVY_PAUSE, 'a').close()
        if not st['heavy_paused'] and st['hi'] >= 2:
            alert(f'5-min load {load} > {HIGH:g} twice: stopped granting new heavy slots ({HEAVY_PAUSE}); runner limits untouched unless load stays high. Nothing killed')
        st['heavy_paused'] = True
    except OSError as e: log(f'  cannot create {HEAVY_PAUSE}: {e}')
if (st['hi'] >= 3 or st['disk_low']) and st['heavy_paused']:
    # stage 2: lower heavy lane limits (no runner is paused; every lane keeps >= 1 slot). 4th high run: more lanes.
    m = dict(TARGET)
    if st['hi'] >= 4: m.update(TARGET_HIGH)
    done = set_limits(m)
    if done:
        od = old_dev()
        extra = ''.join(f'; dev server pid={p["pid"]} {p["age"]//86400}d cpu={p["cpu"]:.0f}% cwd={p["cwd"]}' for p in od[:8])
        ch = ', '.join(f'#{i} {o}->{n}' for i, o, n in done)
        alert(f'5-min load {load} > {HIGH:g} {st["hi"]} runs: lowered runner limits {ch} in {CFG} (restored one per run when load < {LOW:g} twice). Nothing paused or killed{extra}')
    elif st['hi'] == 3 and not st['disk_low']:
        alert(f'5-min load {load} > {HIGH:g} 3 runs; no runner limit left to lower (already lowered: {st["limits"]}; HOST_GUARD_KEEP and limit 1 are never lowered)')
elif st['lo'] >= 2 and not st['disk_low'] and (st['paused'] or st['limits'] or st['heavy_paused']):
    # Staggered: ONE runner per run, legacy paused runners first. A load spike stops restores.
    done = []
    if st['paused']:   # legacy: runners paused through glab by older versions of this script
        i = st['paused'][-1]
        p = sh([GLAB, 'api', '-X', 'PUT', f'runners/{i}', '-f', 'paused=false'])
        if p.returncode: log(f'  resume {i} failed: {p.stderr.strip()[:100]}')
        else:
            st['paused'].pop(); done.append(f'resumed {i}')
            log(f'  resumed runner {i} ({len(st["paused"])} still paused)')
    elif st['limits']:
        r = restore_one()
        if r: done.append(r); log(f'  restored runner limit {r} ({len(st["limits"])} still lowered)')
    was = False
    if not st['paused'] and not st['limits']:
        try: os.remove(HEAVY_PAUSE)
        except FileNotFoundError: pass
        except OSError as e: log(f'  cannot remove {HEAVY_PAUSE}: {e}')
        was = st['heavy_paused']; st['heavy_paused'] = False
    if done or was: alert(f'load {load} < {LOW:g} twice: restored {done}; ' + (f'still lowered {st["limits"]}, paused {st["paused"]}' if st['paused'] or st['limits'] else 'all runner limits and heavy slots restored'))
# Normal cuts and restores finish before the bounded lookup.
if st['limits'] or st.get('guard_limits') or st.get('mainfix_pending'):
    b = cfg_read()
    if b is not None:
        lm = cfg_limits(b.splitlines(keepends=True))
        managed = set(DONORS) | {int(k) for k in st['limits']}
        if st['limits']:
            save_state(st)
            snapshot = discover((managed & lm.keys()) - KEEP)
        else:
            snapshot = {}, set()
        if snapshot is None:
            failures = st.get('mainfix_failures', 0) + 1
            pending = {int(i): n for i, n in st.get('mainfix_pending', {}).items()} if failures < 3 else {}
            refs = set()
            if failures == 3 and st.get('mainfix_pending'):
                log('  main-fix lookup failed 3 runs; returning borrowed slots')
        else:
            pending, refs = snapshot
            failures = 0
        if any(pending.values()):
            st['mainfix_pending'] = pending
        else:
            st.pop('mainfix_pending', None)
        if failures and 'mainfix_pending' in st:
            st['mainfix_failures'] = failures
        else:
            st.pop('mainfix_failures', None)
        base = {i: n for i, (_, n) in guard_limits(lm).items()}
        desired = mainfix_limits(base, st['limits'], pending)
        if desired != base and any(n != lm[i][1] for i, n in desired.items()):
            log(f'  main-fix {", ".join(sorted(refs))}: funded slots {sum(desired[i] - base[i] for i in base if desired[i] > base[i])}')
        if desired != base or st.get('guard_limits'):
            apply_limits(b, base, st['limits'], desired)
if load > HIGH or st['disk_low']:
    od = old_dev()
    log(f'  dev servers >24h (report only): ' + (', '.join(f'pid={p["pid"]}/{p["age"]//86400}d/{p["cpu"]:.0f}%/{p["cwd"]}' for p in od[:10]) or 'none'))
log(f'  lowered-by-guard={st["limits"]} paused-by-guard={st["paused"]}')
open(logp, 'a').write('\n'.join(out) + '\n')
save_state(st)
PY
