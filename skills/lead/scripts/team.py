#!/usr/bin/env python3
"""Set up a lead team in Agent Worlds: a top lead over sub-leads, each a long-running parentless session.

  team.py self  --session <your id> --label "<label>" --dir <coordination folder> --role top --world <id> [--repos a,b]
  team.py start --folder <path> --label "<label>" --dir <coordination folder> --role sub --world <id> --repos a,b \\
                --top "<top lead's label>" --task-file <kickoff.md>

`self` labels the calling lead and registers what it owns. `start` starts a sub-lead as a normal session (never
aw_spawn: a spawned session is a one-task worker and ends at its first turn), labels it and registers it. Both write
<dir>/OWNS.json, which a status check can read to route each repo's problems to its lead, and print the watchdog
cron line for that lead (installing it changes the user's crontab: show it and get a yes).

The coordination folder must already hold DECISIONS.md with the lead's role as its first entry: that is the file
every restart re-reads. Reads the Agent Worlds endpoint and token from $AGENT_WORLDS_HOME (default ~/.config/agent-worlds).
"""
import argparse, json, os, time, urllib.error, urllib.request
from pathlib import Path

HOME = Path(os.environ.get('AGENT_WORLDS_HOME', Path.home() / '.config/agent-worlds'))
LABEL_MAX = 40


def call(path, body=None, method=None):
    try:
        url = (HOME / 'endpoint').read_text().split('\n')[0].strip()
        token = (HOME / 'token').read_text().split('\n')[0].strip()
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(url + path, data, {'x-aw-token': token, 'content-type': 'application/json'}, method=method)
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        raise SystemExit(f'Agent Worlds refused {path}: {e.code} {e.read().decode(errors="replace")[:200]}')
    except (OSError, ValueError) as e:
        raise SystemExit(f'cannot reach Agent Worlds ({HOME}): {e}. Is it running?')


def preflight(o, session_id=None):
    """Everything that can fail before anything is created or started."""
    if not (o.dir / 'DECISIONS.md').exists():
        raise SystemExit(f'{o.dir}/DECISIONS.md is missing: write the role as its first entry, then run this again.')
    taken = [s for s in call('/api/state')['sessions'] if s.get('label') == o.label and s['id'] != session_id]
    if taken:
        raise SystemExit(f'label "{o.label}" is already on session {taken[0]["id"][:8]}. Pick a unique label (the watchdog finds '
                         f'a lead by it), or, if that is your own session from before a restart, end it in Agent Worlds first.')


def register(o, session_id):
    call(f'/api/sessions/{session_id}/label', {'label': o.label})
    for name in ('STATE.md', 'REQUESTS.md', 'ROADMAP.md'):
        f = o.dir / name
        if not f.exists():
            f.write_text(f'# {name[:-3]} — {o.label}\n\nNOT SEEDED YET.\n')
    owns = {'label': o.label, 'role': o.role, 'world': o.world, 'repos': [r for r in (o.repos or '').split(',') if r],
            'top': o.top, 'dir': str(o.dir)}
    (o.dir / 'OWNS.json').write_text(json.dumps(owns, indent=1) + '\n')
    me = Path(__file__).resolve().parent / 'watchdog.py'
    print(f'labelled {session_id[:8]} "{o.label}"; wrote {o.dir}/OWNS.json')
    print(f'watchdog (needs the user\'s yes to add to crontab):\n*/5 * * * * python3 {me} --label "{o.label}" --dir {o.dir} >> {o.dir}/watchdog-cron.log 2>&1')


def start(o):
    task = Path(o.task_file).read_text()
    world = next((w for w in call('/api/state')['worlds'] if w['id'] == o.world), None)
    if not world:
        raise SystemExit(f'no world "{o.world}"')
    folder = str(Path(o.folder).resolve())
    if folder not in world['repos']:
        call(f"/api/worlds/{o.world}", {'repos': world['repos'] + [folder]}, 'PATCH')
    before = {s['id'] for s in call('/api/state')['sessions']}
    tmux = call('/api/sessions', {'worldId': o.world, 'repo': folder, 'agent': 'claude', 'worktree': False, 'task': task}).get('tmuxSession')
    for _ in range(30):
        time.sleep(2)
        # match the tmux session Agent Worlds just made for it; never a session someone else opened in that folder meanwhile
        new = [s for s in call('/api/state')['sessions'] if s['id'] not in before and not s.get('parent') and not s.get('label')
               and ((s.get('tmux') or {}).get('session') == tmux if tmux else str(Path(s.get('repo') or '').resolve()) == folder)]
        if len(new) == 1:
            return register(o, new[0]['id'])
    raise SystemExit('the session did not show up within 60 s: look in Agent Worlds, then run `team.py self` for it.')


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument('cmd', choices=('self', 'start'))
    a.add_argument('--label', required=True, help=f'unique, at most {LABEL_MAX} characters, e.g. "SHOP ★ TOP LEAD"')
    a.add_argument('--dir', required=True, type=Path, help='coordination folder (outside any repo, never /tmp)')
    a.add_argument('--role', required=True, choices=('top', 'sub', 'ci'))
    a.add_argument('--world', required=True, help='Agent Worlds world id')
    a.add_argument('--repos', help='comma-separated repo names this lead owns (for routing)')
    a.add_argument('--top', help="the top lead's label (sub-leads)")
    a.add_argument('--session', help='self: your session id (your own entry in aw_agents)')
    a.add_argument('--folder', help='start: the folder the sub-lead runs in (a repo in the world is fine)')
    a.add_argument('--task-file', help='start: file holding the kickoff prompt')
    o = a.parse_args()
    if len(o.label) > LABEL_MAX:
        raise SystemExit(f'label is {len(o.label)} characters; the limit is {LABEL_MAX}')
    o.dir = o.dir.resolve()
    if str(o.dir).startswith('/tmp/'):
        raise SystemExit('the coordination folder must survive a reboot: not under /tmp')
    if o.cmd == 'self':
        if not o.session:
            raise SystemExit('self needs --session')
        preflight(o, o.session)
        register(o, o.session)
    else:
        if not (o.folder and o.task_file):
            raise SystemExit('start needs --folder and --task-file')
        preflight(o)
        start(o)


if __name__ == '__main__':
    main()
