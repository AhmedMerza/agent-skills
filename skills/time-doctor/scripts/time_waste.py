#!/usr/bin/env python3
"""Rank where time went in local Claude Code and Codex history.

Read-only, standard library only. Numbers are estimates from transcript timestamps:
use them to choose what to measure, never as the proof of a fix.
"""
import argparse, contextlib, glob, io, json, os, re, shutil, sys, tempfile, time
from collections import defaultdict
from datetime import datetime, timezone
from multiprocessing import Pool

WAIT, PROMPT = 'waiting', 'not running (approval prompt or stall)'
STOPPED = 'stopped session (over 1 h, nobody waited)'
LONG_SLEEP = 30  # seconds: shorter pauses are usually pacing a device or a poll
# First match wins, so a command that builds and then greps counts as a build.
CLASSES = [(n, re.compile(r'^(?:(?:php|npx|bunx|node|bash|sh|python3?|-m|-d\S*) )*(?:' + p + r')', re.I)) for n, p in [
    ('windows/installer build', r'flutter build (windows|msix)|(dart run )?msix:|iscc\b|makensis\b|msbuild\b|\S+\.iss\b'),
    ('android build', r'flutter build (apk|appbundle|aab)|gradlew?\b'),
    ('tests', r'(flutter|dart|go|cargo) test|artisan test|(phpunit|pest|paratest|pytest|vitest|jest)\b|unittest\b|(npm|pnpm|yarn)( run)? test|playwright test'),
    ('other build', r'flutter build|(npm|pnpm|yarn)( run)? build|vite build|(docker|podman|cargo|go) build|make\b'),
    ('analyze/codegen', r'(flutter|dart) analyze|(dart run |flutter pub run )?build_runner|(phpstan|vue-tsc|tsc|eslint|rector|pint)\b'),
    ('deps install', r'(npm|pnpm|yarn) (ci|install|i)\b|composer (install|update)|(flutter |dart )?pub get|pip3? install'),
    ('deploy/release', r'\S*(deploy|release|prod-go)\S*\.(sh|py)\b|(dep )?deploy\b|kubectl (apply|rollout)'),
    ('CI api/watch', r'glab (ci|api|mr|pipeline)|gh (run|pr|api)\b'),
    ('database', r'(mysql|mariadb|psql|mysqldump)\b'),
    ('browser/device', r'(agent-browser|chromium|adb)\b|\S*browse\.mjs|playwright\b'),
    ('remote', r'(ssh|scp|rsync)\b'),
    ('git', r'git\b'),
]]
RANK = {n: i for i, (n, _) in enumerate(CLASSES)}
# Real work: a loop or watcher around one of these is not waiting.
WORK = {'windows/installer build', 'android build', 'tests', 'other build', 'analyze/codegen', 'deps install', 'deploy/release'}
WATCH = re.compile(r'(tail -[fF]|inotifywait|wait\b|adb (-\S+ \S+ )?wait-for|gh run watch|glab ci (status --live|trace)|((bash|sh) )?wait[\w-]*\.sh)')
QUICK = {'ls', 'cat', 'sed', 'head', 'tail', 'grep', 'rg', 'echo', 'wc', 'cp', 'mv', 'mkdir', 'ln',
         'stat', 'pwd', 'date', 'printf', 'cut', 'sort', 'uniq', 'test', '[', 'true', 'export', 'cd'}
QUICK_GIT = {'status', 'log', 'diff', 'show', 'branch', 'rev-parse', 'add'}
KEYWORDS = {'do', 'then', 'else', 'elif', 'if', 'while', 'until', 'done', 'fi', '!', '{', '}'}
WRAPPERS = {'heavy', 'nice', 'nohup', 'time', 'stdbuf', 'sudo', 'xvfb-run', 'setsid', 'ionice', 'exec', 'command', 'env', 'timeout', 'fvm'}
NESTING = {'ssh', 'bash', 'sh', 'zsh', 'powershell', 'pwsh', 'cmd'}
COMPLAINT = re.compile(
    r"\btoo (slow|long|careful|much time)|\b(so|very|still|really) slow|\bwhy\b.{0,60}\b(long|slow|wait\w*)\b|"
    r"\b(taking|takes|took)\b.{0,30}\b(too long|forever|\d+ ?min)|\bwast\w*\b.{0,30}\btime|\btime\b.{0,20}\bwast|"
    r"\b\d+ ?(mins?|minutes|hours?)\b.{0,50}\b(wast|why|too (long|much)|should)|\b(nobody|no one)\b.{0,30}\busing|\bwhy\b.{0,60}\b\d+ ?(min|hour)|"
    r"\bspeed (it |this |them |things )?up\b|\b(in )?parall?el\b|\bfaster\b|\bwhy .{0,30}\btonight\b", re.I)
QUOTED = re.compile('\x00(\\d+)\x00')  # stands for one quoted string, and stays inside its word


class Segment(list):
    condition = False  # between while/until and its do


def shell_segments(cmd, depth=0):
    """Executable segments as token lists. Heredoc bodies, quoted text and comments are not commands."""
    # A heredoc needs its closing line: `<<<word` and the shift in `$((1<<n))` are not one.
    cmd = re.sub(r"(?<!<)<<(?!<)-?\s*(['\"]?)(\w+)\1([^\n]*)\n.*?\n\s*\2\b", r'\3', cmd, flags=re.S)
    quotes = []

    def hide(m):
        if m[0].startswith('#'):
            return ''
        quotes.append(m[0][1:-1])
        return f'\x00{len(quotes) - 1}\x00'

    # One pass, so an apostrophe in a comment opens no string and a # inside a string starts no comment.
    cmd = re.sub(r"'[^']*'|\"(?:\\.|[^\"\\])*\"|(?<![^\s;|&(])#[^\n]*", hide, cmd)
    cmd = cmd.replace('\\\n', ' ')
    cmd = re.sub(r'\d*>&\d|&>\s*\S+|\d*>>?\s*[^\s;|&]+', ' ', cmd)
    out, condition = [], False
    for part in re.split(r'[;\n|&()]+', cmd):
        toks = part.split()
        while toks:
            t = toks[0]
            q = QUOTED.fullmatch(t)
            if q and re.fullmatch(r'[\w./$~{}-]+', quotes[int(q[1])]):
                toks = [quotes[int(q[1])]] + toks[1:]  # a quoted program path is still the program
            elif t in KEYWORDS or re.match(r'^[A-Za-z_]\w*=', t):
                condition = t in ('while', 'until') or (condition and t != 'do')
                toks = toks[1:]
            elif os.path.basename(t) in WRAPPERS:
                wrapper, toks = os.path.basename(t), toks[1:]
                while toks and (toks[0].startswith('-') or re.match(r'^[A-Za-z_]\w*=', toks[0])):
                    takes_value = toks[0] in ('-C', '-n', '-k', '-s', '-u')
                    toks = toks[2 if takes_value else 1:]
                if wrapper == 'timeout' and toks:
                    toks = toks[1:]
            else:
                break
        if not toks:
            continue
        out.append(Segment(toks))
        out[-1].condition = condition
        if depth < 2 and os.path.basename(toks[0]) in NESTING:
            for t in toks[1:]:
                q = QUOTED.fullmatch(t)
                if q and ' ' in quotes[int(q[1])]:
                    out += shell_segments(quotes[int(q[1])], depth + 1)
    return out


def head(toks):
    return ' '.join(os.path.basename(t.rstrip('/')) or t for t in toks[:5])


def classify(toks):
    h = head(toks)
    return next((n for n, p in CLASSES if p.match(h)), 'other')


def signature(toks):
    """Same command in another worktree, on another file or commit, gets the same signature."""
    out = [os.path.basename(toks[0]) or toks[0]]
    for t in toks[1:]:
        t = QUOTED.sub('S', t)
        if t.startswith('$') or '/$' in t:
            t = '$V'
        elif '/' in t or re.search(r'\.(php|dart|py|ts|js|vue|sh|mjs|apk|json)$', t):
            flag = t.split('=', 1)[0] + '=' if t.startswith('-') and '=' in t else ''
            t = flag + 'PATH'
        else:
            t = re.sub(r'\b[0-9a-f]{7,40}\b', 'H', t)
            t = re.sub(r'\d+', 'N', t)
        if not (out and t == 'PATH' == out[-1]):
            out.append(t)
    return ' '.join(out[:8])[:90]


def sleep_seconds(toks):
    total = 0.0
    for t in toks[1:]:
        m = re.match(r'^(\d+(?:\.\d+)?)([smh]?)$', t)
        total += float(m[1]) * {'': 1, 's': 1, 'm': 60, 'h': 3600}[m[2]] if m else 0
    return total


def attribute(cmd, seconds, timeout_ms=None, rejected=False, background=False):
    """[(class, signature, seconds)] for one Bash call. A wait and real work are split."""
    segs = shell_segments(cmd)
    if not segs:
        return [('other', '(empty)', seconds)]
    heads = [head(s) for s in segs]
    work = [s for s in segs if os.path.basename(s[0]) not in ('sleep', 'cd', 'echo', 'for', 'seq', 'export', 'set', 'source', '.', '[', 'test')
            and re.match(r'[\w./$~-]*[A-Za-z]', s[0])]
    best = min(work, key=lambda s: RANK.get(classify(s), 99), default=segs[0])
    cls, sig = classify(best), signature(best) if work else 'nothing else'
    sleeps = sum(sleep_seconds(s) for s in segs if os.path.basename(s[0]) == 'sleep')
    loop = re.search(r'(^|[;\n&|]\s*)(while|until|for)\s', cmd) and any(h.startswith('sleep ') for h in heads)
    watcher = any(WATCH.match(h) for h in heads)
    # Work outside the poll condition is what took the time: `for f in *; do flutter test $f; sleep 1; done`.
    real = [x for x in work if classify(x) in WORK and not x.condition and not WATCH.match(head(x))] if loop or watcher else []
    if real:
        best = min(real, key=lambda x: RANK[classify(x)])
        cls, sig = classify(best), signature(best)
    all_quick = all(os.path.basename(s[0]) in QUICK or (os.path.basename(s[0]) == 'git' and len(s) > 1 and s[1] in QUICK_GIT)
                    for s in segs)
    if not background:
        # A foreground call is killed at its timeout, so longer than that means it was not running.
        if rejected or seconds > (timeout_ms or 120000) / 1000 + 20 or (all_quick and not loop and not watcher and seconds > 60):
            return [(STOPPED if seconds > 3600 else PROMPT, sig, seconds)]
    if (loop or watcher) and not real:
        inner = next((s for s in work if os.path.basename(s[0]) not in ('tail', 'grep', 'wait', 'break')), best)
        return [(WAIT, ('loop: ' if loop else 'watch: ') + (signature(inner) if work else 'sleep'), seconds)]
    if sleeps and not (loop and real):  # a loop's pauses can't be told from its work
        waited = min(seconds, sleeps)
        rest = [(cls, sig, seconds - waited)] if seconds - waited >= 1 else []
        return [(WAIT, 'fixed sleep, then ' + sig, waited)] + rest
    return [(cls, sig, seconds)]


def ts(s):
    return datetime.fromisoformat(s.replace('Z', '+00:00')).timestamp()


def typed_text(content):
    """What a person typed: pasted blocks, injected tags and agent messages are not their words."""
    x = content if isinstance(content, str) else ' '.join(b.get('text', '') for b in content if isinstance(b, dict))
    x = re.sub(r'<pasted_content.*?(</pasted_content[^>]*>|\Z)', ' ', x, flags=re.S)
    x = re.sub(r'<system-reminder.*?(</system-reminder[^>]*>|\Z)', ' ', x, flags=re.S).strip()
    if not x or len(x) > 1500 or x.startswith(('<', '[', '{', '#', 'You are', 'Caveat:', 'Base directory')):
        return ''
    return ' '.join(x.split())


def read_file(job):
    path, cutoff, deadline = job
    if time.time() > deadline:
        return None
    pending, background, calls, complaints, partial = {}, {}, [], [], False
    sub = '/subagents/' in path
    project = path.split('/projects/', 1)[-1].split('/')[0]
    try:
        fh = open(path, errors='replace')
    except OSError:
        return None

    def add(i, start, end, cmd, timeout_ms, rejected, bg):
        calls.append((i, start, end, project, bg, 'sleep' in cmd,
                      attribute(cmd, max(0.0, end - start), timeout_ms, rejected, bg)))

    with fh:
        for n, line in enumerate(fh):
            if n % 200 == 0 and time.time() > deadline:
                partial = True
                break
            if len(line) > 3_000_000:
                continue
            note = '<task-notification>' in line and background
            user = not sub and '"type":"user"' in line and '"tool_result"' not in line
            if not (note or user or '"tool_use"' in line or '"tool_result"' in line):
                continue
            try:
                d = json.loads(line)
                t = ts(d['timestamp'])
            except (ValueError, KeyError, TypeError):
                continue
            if t < cutoff:
                continue
            if note:
                for tid in re.findall(r'<task-id>([\w-]+)</task-id>', line):
                    if tid in background:
                        i, start, cmd = background.pop(tid)
                        add(i, start, t, cmd, None, False, True)
                continue
            m = d.get('message')
            m = m.get('content') if isinstance(m, dict) else None
            if d.get('type') == 'user' and user and not d.get('isMeta') and m:
                x = typed_text(m)
                if x and COMPLAINT.search(x):
                    complaints.append((t, project, x[:220]))
            if not isinstance(m, list):
                continue
            for b in m:
                if not isinstance(b, dict):
                    continue
                if b.get('type') == 'tool_use' and b.get('name') == 'Bash':
                    pending[b['id']] = (t, b.get('input', {}))
                elif b.get('type') == 'tool_result' and b.get('tool_use_id') in pending:
                    i = b['tool_use_id']
                    start, inp = pending.pop(i)
                    text = str(b.get('content'))[:600]
                    started = re.search(r'(?:running in background with ID:|background task ID:?) ([\w-]+)', text)
                    if started:
                        background[started[1]] = (i, start, inp.get('command', ''))
                    else:
                        add(i, start, t, inp.get('command', ''), inp.get('timeout'),
                            bool(b.get('is_error')) and "doesn't want to proceed" in text, False)
    return calls, complaints, partial, os.path.getmtime(path)


def read_codex(job):
    """Codex rollouts log each command with its own start and end, whatever turn it finished in."""
    path, cutoff, deadline = job
    if time.time() > deadline:
        return None
    calls, partial, project, asleep = [], False, 'codex', {}
    try:
        fh = open(path, errors='replace')
    except OSError:
        return None
    with fh:
        for n, line in enumerate(fh):
            if n % 200 == 0 and time.time() > deadline:
                partial = True
                break
            command, pause = '"CommandExecution"' in line, '"function_call"' in line and '"name":"sleep"' in line
            woke = asleep and '"function_call_output"' in line
            if not (n == 0 or command or pause or woke) or len(line) > 3_000_000:
                continue
            try:
                d = json.loads(line)
                p, t = d['payload'], ts(d['timestamp'])
                if n == 0:
                    project = 'codex ' + os.path.basename(p.get('cwd') or '')
                elif t < cutoff:
                    continue
                elif pause and p.get('name') == 'sleep':
                    asleep[p['call_id']] = t
                elif woke and p.get('call_id') in asleep:  # real length: a message can end a pause early
                    start = asleep.pop(p['call_id'])
                    calls.append((p['call_id'], start, t, project, False, True, [(WAIT, 'fixed sleep, then (agent clock)', t - start)]))
                elif command and (p.get('item') or {}).get('type') == 'CommandExecution':
                    start, end, cmd = p['started_at_ms'] / 1000, p['completed_at_ms'] / 1000, p['item']['command']
                    cmd = cmd[-1] if isinstance(cmd, list) else str(cmd)
                    # no foreground timeout to compare with, so nothing here is called a prompt or a stall
                    calls.append((p['item']['id'], start, end, project, False, 'sleep' in cmd,
                                  attribute(cmd, max(0.0, end - start), timeout_ms=float('inf'))))
            except (ValueError, KeyError, TypeError, IndexError):
                continue
    return calls, [], partial, os.path.getmtime(path)


def read_any(job):
    return (read_codex if job[0] else read_file)(job[1:])


def wall(spans):
    """Union of intervals: parallel sessions waiting at the same moment count once."""
    total, end = 0.0, 0.0
    for a, b in sorted(spans):
        if b > end:
            total += b - max(a, end)
            end = b
    return total


def pct(sorted_values, p):
    return sorted_values[min(len(sorted_values) - 1, int(len(sorted_values) * p))]


def mine(root, days, project, budget, workers, codex=None):
    started = time.time()
    cutoff, deadline = started - days * 86400, started + budget
    files = [(False, f) for f in glob.glob(os.path.join(root, '**', '*.jsonl'), recursive=True)
             if os.path.getmtime(f) > cutoff and (not project or project in os.path.relpath(f, root))]
    for f in glob.glob(os.path.join(codex, '**', '*.jsonl'), recursive=True) if codex else ():
        if os.path.getmtime(f) > cutoff:
            with open(f, errors='replace') as fh:
                if not project or project in fh.readline(4000):  # the first line holds the working folder
                    files.append((True, f))
    files.sort(key=lambda x: os.path.getmtime(x[1]), reverse=True)
    jobs = [(is_codex, f, cutoff, deadline) for is_codex, f in files]
    seen, calls, complaints, done, partial, oldest = set(), [], {}, 0, 0, started
    with Pool(max(1, workers)) as pool:
        for r in pool.imap_unordered(read_any, jobs, chunksize=1):
            if r is None:
                continue
            done += 1
            partial += r[2]
            oldest = min(oldest, r[3])
            for c in r[0]:  # a resumed session copies earlier calls into its new file
                if c[0] not in seen:
                    seen.add(c[0])
                    calls.append(c)
            for t, p, text in r[1]:
                complaints.setdefault(text[:80], (t, p, text))
    return {'files': len(files), 'codex': sum(c for c, _ in files), 'read': done, 'partial': partial, 'oldest': oldest,
            'seconds': time.time() - started, 'calls': calls,
            'complaints': sorted(complaints.values(), reverse=True)}


def report(data, days, top):
    classes, spans, groups, mentions = defaultdict(lambda: [[], 0.0]), defaultdict(list), defaultdict(list), 0
    for _, start, end, _, bg, has_sleep, parts in data['calls']:
        mentions += has_sleep and not any(p[0] == WAIT for p in parts)
        at = start
        for cls, sig, sec in parts:
            if bg:
                classes[cls][1] += sec
            else:
                classes[cls][0].append(sec)
                spans[cls].append((at, at + sec))
            at += sec
            if cls not in (PROMPT, STOPPED) and not (bg and cls == WAIT):  # a background wait blocks nobody: that is the fix
                groups[(cls, sig)].append(sec)
    day = lambda t: datetime.fromtimestamp(t, timezone.utc).strftime('%Y-%m-%d %H:%M')
    print(f"Coverage: {data['read']}/{data['files']} transcript files ({data['codex']} Codex) from the last {days} days, newest first, "
          f"{len(data['calls'])} shell commands, {data['seconds']:.0f}s.")
    if data['read'] < data['files'] or data['partial']:
        print(f"INCOMPLETE: time cap hit ({data['files'] - data['read']} files unread, {data['partial']} cut short); "
              f"read back to files last written {day(data['oldest'])}Z. Use --budget or --project.")
    print('"summed" adds parallel sessions; "wall" counts overlapping time once.')
    print('\n| class | calls | summed h | wall h | p50 s | p90 s | background h |\n|---|--:|--:|--:|--:|--:|--:|')
    for cls, (fg, bg) in sorted(classes.items(), key=lambda kv: -(sum(kv[1][0]) + kv[1][1])):
        q = sorted(fg) or [0]
        print(f'| {cls} | {len(fg)} | {sum(fg) / 3600:.1f} | {wall(spans[cls]) / 3600:.1f} | '
              f'{pct(q, .5):.0f} | {pct(q, .9):.0f} | {bg / 3600:.1f} |')
    pauses = [(sec, sig, c[3]) for c in data['calls'] if not c[4] for cls, sig, sec in c[6]
              if cls == WAIT and sig.startswith('fixed sleep') and sec >= LONG_SLEEP]
    if pauses:
        by = defaultdict(lambda: [0, 0.0])
        for sec, _, where in pauses:
            key = re.split(r'-+worktrees', where)[0][-40:]
            by[key][0] += 1
            by[key][1] += sec
        print(f'\nBlind waits: {len(pauses)} fixed sleeps of {LONG_SLEEP}+ s in the foreground, {sum(p[0] for p in pauses) / 3600:.1f} h. '
              'Not all of it is waste: read what they waited for. The loss is the time after it was ready, and one model turn per pause.')
        for key, (n, sec) in sorted(by.items(), key=lambda kv: -kv[1][1])[:6]:
            print(f'- {sec / 3600:.1f} h in {n}: {key}')
    print(f'\n{mentions} calls only mention "sleep" (text, file content): counted by what they ran, not as waiting.')
    print('\nSlowest repeated commands (run 2+ times, by total; stalls excluded)')
    print('| total h | runs | p50 s | max s | class | command |\n|--:|--:|--:|--:|---|---|')
    repeated = [(sum(v), sorted(v), k) for k, v in groups.items() if len(v) > 1 and k[0] not in ('other', 'git')]
    for total, v, (cls, sig) in sorted(repeated, reverse=True)[:top]:
        print(f"| {total / 3600:.1f} | {len(v)} | {pct(v, .5):.0f} | {v[-1]:.0f} | {cls} | `{sig.replace('|', '/')}` |")
    print(f"\nUser time complaints ({len(data['complaints'])}, newest first; matched by wording, so read them)")
    for t, p, text in data['complaints'][:top]:
        print(f'- {day(t)} [{p[-30:]}] {text}')


def self_test():
    def one(cmd, sec, **kw):
        return attribute(cmd, sec, **kw)

    assert one('sleep 90; cat log', 92)[0][::2] == (WAIT, 90)
    assert one('until test -f done; do sleep 5; done', 100, timeout_ms=600000)[0][::2] == (WAIT, 100)
    assert one("git commit -m 'drop the sleep 30'", 2)[0][0] == 'git'
    assert one("cat > a.sh <<'EOF'\nsleep 600\nflutter test\nEOF", 1)[0][0] == 'other'
    assert one('export A=1; until curl -s x; do sleep 5; done', 50)[0][1] == 'loop: curl -s x'
    assert [p[0] for p in one('sleep 2; heavy flutter test test/a_test.dart', 60)] == [WAIT, 'tests']
    assert one('git status', 3600)[0][0] == PROMPT and one('git status', 9000)[0][0] == STOPPED
    assert one('heavy flutter build apk --debug', 590, timeout_ms=600000)[0][0] == 'android build'
    assert one('ssh box "cd x && flutter build windows"', 100)[0][0] == 'windows/installer build'
    a = one('cd /w/a && heavy php artisan test tests/A.php --filter=x1', 9)[0][1]
    b = one('cd /w/b; timeout 300 php artisan test tests/Feature/B.php --filter=y2', 9)[0][1]
    assert a.replace('xN', 'S') == b.replace('yN', 'S') == 'php artisan test PATH --filter=S', (a, b)
    for cmd, want in [('FOO="a b" pytest -k x', 'tests'), ('PATH="$HOME/bin:$PATH" flutter test', 'tests'),
                      ('JAVA_HOME="/opt/j dk" ./gradlew assembleDebug', 'android build'),
                      ('"$HOME/flutter/bin/flutter" test', 'tests'), ('fvm flutter test test/a_test.dart', 'tests'),
                      ('fvm flutter build apk', 'android build'),
                      ('read a <<<hello\nflutter test test/a_test.dart\nhello', 'tests'),
                      ('echo $((1<<n))\nflutter test test/a_test.dart', 'tests'),
                      ('ls # later; flutter test', 'other'), ("# don't\nflutter test\n# it's done", 'tests')]:
        assert one(cmd, 30)[0][0] == want, (cmd, one(cmd, 30))
    for cmd, want in [('flutter build apk & flutter build web & wait', 'android build'),
                      ('for f in a b c; do flutter test $f; sleep 1; done', 'tests'),
                      ('adb wait-for-device && flutter build apk', 'android build'),
                      ('while ! grep -q up log; do sleep 5; done; npm run build', 'other build'),
                      ('until curl -s localhost; do sleep 2; done', WAIT),
                      ('while ! grep -q done log; do sleep 5; done', WAIT),
                      ('until pytest -q smoke; do sleep 5; done', WAIT),
                      ('for i in 1 2 3; do curl -s x && break; sleep 5; done', WAIT),
                      ('bash wait-deploy.sh', WAIT)]:
        got = [p[0] for p in one(cmd, 600, timeout_ms=600000)]
        assert got == [want], (cmd, got)
    assert one('npm test', 5, rejected=True)[0][0] == PROMPT
    assert one('cat log', 90)[0][0] == PROMPT  # under the timeout, but far too long for cat
    assert one('npm test', 500, background=True)[0][0] == 'tests'
    for cmd in ('tail -f build.log', 'gh run watch 12'):
        assert one(cmd, 100)[0][0] == WAIT, (cmd, one(cmd, 100))
    assert typed_text('ok\n<system-reminder>it is too slow</system-reminder>') == 'ok'
    assert typed_text('<pasted_content id="1">it takes too long</pasted_content id="1">') == ''
    assert COMPLAINT.search('why is this taking so long')
    assert wall([(0, 10), (5, 12), (20, 21)]) == 13

    d = tempfile.mkdtemp()
    try:
        os.makedirs(f'{d}/projects/demo')
        now = time.time()

        def rec(kind, offset, content):
            stamp = datetime.fromtimestamp(now - 4000 + offset, timezone.utc).isoformat()
            return json.dumps({'type': kind, 'timestamp': stamp, 'message': {'content': content}}, separators=(',', ':'))

        def use(i, cmd, **kw):
            return [{'type': 'tool_use', 'id': i, 'name': 'Bash', 'input': {'command': cmd, **kw}}]

        def res(i, text='ok'):
            return [{'type': 'tool_result', 'tool_use_id': i, 'content': text}]

        lines = [rec('user', 0, 'why does the build take 20 min'),
                 rec('assistant', 1, use('a', 'npm test')), rec('user', 61, res('a')),
                 rec('assistant', 70, use('b', 'npm test', run_in_background=True)),
                 rec('user', 71, res('b', 'Command running in background with ID: bg1. Output')),
                 rec('user', 370, '<task-notification>\n<task-id>bg1</task-id>\n</task-notification>'),
                 rec('assistant', 380, use('c', 'npm test')),
                 rec('user', 385, [{'type': 'tool_result', 'tool_use_id': 'c', 'is_error': True,
                                    'content': "The user doesn't want to proceed with this tool use."}])]
        for name in ('s1', 's2'):  # s2 is a resumed copy and must not double-count
            with open(f'{d}/projects/demo/{name}.jsonl', 'w') as f:
                f.write('\n'.join(lines) + '\n')
        data = mine(f'{d}/projects', 1, None, 30, 2)
        got = sorted((c[4], c[6][0][0], round(c[6][0][2])) for c in data['calls'])
        assert got == [(False, PROMPT, 5), (False, 'tests', 60), (True, 'tests', 300)], got
        assert len(data['complaints']) == 1 and data['read'] == 2
        os.makedirs(f'{d}/codex')
        ms = int((now - 3000) * 1000)
        stamp = lambda s: datetime.fromtimestamp(now - 2900 + s, timezone.utc).isoformat()
        rows = [{'type': 'session_meta', 'payload': {'cwd': '/w/shop'}},
                {'type': 'event_msg', 'payload': {'type': 'item_completed', 'started_at_ms': ms, 'completed_at_ms': ms + 400_000,
                                                  'item': {'type': 'CommandExecution', 'id': 'e1', 'command': ['/bin/sh', '-lc', 'npm test']}}},
                {'type': 'event_msg', 'payload': {'type': 'item_completed', 'started_at_ms': ms, 'completed_at_ms': ms + 45_000,
                                                  'item': {'type': 'CommandExecution', 'id': 'e2', 'command': ['/bin/sh', '-lc', 'sleep 45; cat log']}}},
                {'type': 'response_item', 'payload': {'type': 'function_call', 'name': 'sleep', 'call_id': 'c1', 'arguments': '{"duration_ms":600000}'}},
                {'type': 'response_item', 'payload': {'type': 'function_call_output', 'call_id': 'c1', 'output': ''}}]
        for name in ('r1', 'r2'):  # a resumed rollout repeats earlier items
            with open(f'{d}/codex/{name}.jsonl', 'w') as f:
                f.writelines(json.dumps({'timestamp': stamp(60 * (row is rows[-1])), **row}, separators=(',', ':')) + '\n' for row in rows)
        both = mine(f'{d}/projects', 1, None, 30, 2, f'{d}/codex')
        got = sorted((c[6][0][0], round(c[6][0][2])) for c in both['calls'] if c[3] == 'codex shop')
        assert got == [('tests', 400), (WAIT, 45), (WAIT, 60)] and both['codex'] == 2, got
        assert not mine(f'{d}/projects', 1, 'elsewhere', 30, 2, f'{d}/codex')['files']
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            report(both, '1', 5)
        assert 'Blind waits: 2 fixed sleeps' in out.getvalue(), out.getvalue()
        real, ticks = time.time, iter([0.0])
        time.time = lambda: next(ticks, 10.0)  # the cap passes after the file is opened
        try:
            assert read_file((f'{d}/projects/demo/s1.jsonl', 0, 5.0))[2], 'partial flag'
        finally:
            time.time = real
        capped = mine(f'{d}/projects', 1, None, -1, 2)
        assert capped['read'] == 0 and capped['files'] == 2
    finally:
        shutil.rmtree(d)
    print('self-test: OK')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--days', type=float, default=14)
    ap.add_argument('--project', help='only transcripts whose path contains this text')
    ap.add_argument('--top', type=int, default=15, help='rows in the repeated-command and complaint lists')
    ap.add_argument('--budget', type=float, default=60, help='stop reading after this many seconds')
    ap.add_argument('--workers', type=int, default=min(4, os.cpu_count() or 1))
    ap.add_argument('--root', default=os.path.expanduser('~/.claude/projects'))
    ap.add_argument('--codex-root', default=os.path.expanduser('~/.codex/sessions'), help='empty string skips Codex')
    ap.add_argument('--self-test', action='store_true')
    args = ap.parse_args()
    if hasattr(os, 'nice'):
        os.nice(10)
    if args.self_test:
        return self_test()
    data = mine(args.root, args.days, args.project, args.budget, min(8, args.workers), args.codex_root)
    if not data['files']:
        sys.exit(f'No transcripts under {args.root} for these filters.')
    report(data, f'{args.days:g}', args.top)


if __name__ == '__main__':
    main()
