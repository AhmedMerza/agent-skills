#!/usr/bin/env python3
"""Keeps a world-mode lead alive from outside Claude. Run it from cron every 5 minutes.

  */5 * * * * python3 <this file> --label <lead's label> --dir <coordination folder>
  (or --repo <lead repo name> for a lead that is the only parentless Claude session in its folder)

A lead that forgets to schedule its next wake-up, or fills its context, cannot notice by itself. This does:
  - quiet for --quiet minutes        -> types a wake-up into it; still quiet the next time -> desktop alert
  - waiting on a permission prompt   -> desktop alert only, never types into a prompt
  - context over --max-tokens / 50%  -> tells it to write its files and restart
  - <dir>/RESTART exists             -> waits for the turn to end, types /clear, then the resume prompt (only if STATE.md is fresh)
  - Agent Worlds itself restarted    -> nudges an idle lead, which gets no mail until it has acted once
  - <dir>/PAUSED exists              -> does nothing
It talks to the local Agent Worlds server only. --dry-run prints the actions and does nothing.
"""
import argparse, fcntl, json, os, subprocess, time, urllib.request
from pathlib import Path

TAG = '[Agent Worlds] Watchdog: '  # this prefix keeps the prompt from counting as yours (it must not reset the aw_send cap)
WATCH = 270                        # seconds one run keeps looking for the end of the turn: mail can wake the lead again within 2 s
UNSEEN = 120                       # seconds a known lead may stay 'starting' after Agent Worlds restarted
FRESH = 30 * 60                    # STATE.md must have been written this recently before a /clear


def find_lead(sessions, repo, label=None):
    """The lead by its label (unique, kept across /clear) or, without one, by its folder's name."""
    own = [s for s in sessions if (s.get('label') == label if label else s['repoName'] == repo) and s['agent'] == 'claude' and not s.get('parent')]
    return max(own, key=lambda s: s['startedAt'], default=None)


def asks_in_dialog(s):
    """Waiting on something other than a plain question: text typed now could answer it."""
    return s['state'] == 'waiting' and (s.get('card') or {}).get('kind') != 'asking'


def pane(s):
    return (s.get('tmux') or {}).get('pane')


def at_prompt(s):
    if asks_in_dialog(s):
        return False
    return s['state'] in ('idle', 'done', 'error', 'waiting') or (s.get('busy') or {}).get('kind') == 'background'


def decide(s, now, mem, quiet_s, max_tokens, restart_at=None, state_at=None):
    """(actions, new memory). now and the file times are in seconds; Agent Worlds reports milliseconds."""
    mem = dict(mem)
    if s is None:
        told = mem.get('gone')
        mem['gone'] = True
        return ([] if told else [('alert', 'No lead session is running.')]), mem
    mem.pop('gone', None)
    # After a restart of Agent Worlds the lead's card says 'starting' until its next hook. In a pane where the lead
    # already ran that means it sits idle; in any other pane it really is starting, perhaps on a trust prompt.
    unseen = s['state'] == 'starting'
    if unseen and (mem.get('pane') != pane(s) or now - s['startedAt'] / 1000 < UNSEEN):
        return [], mem
    if not unseen:
        mem['pane'] = pane(s)
    last = max([e['t'] for e in s.get('log') or []] + [s['startedAt']]) / 1000
    quiet = now - last
    if asks_in_dialog(s):
        if quiet < quiet_s or mem.get('dialog') == last:
            return [], mem
        mem['dialog'] = last
        return [('alert', 'The lead is waiting for you in its terminal (a permission prompt or a dialog).')], mem
    if restart_at is not None and (unseen or at_prompt(s)):
        if state_at is not None and restart_at - state_at <= FRESH:
            return [('restart', None)], {'pane': pane(s)}
        if mem.get('stale') == restart_at:
            return [], mem
        mem['stale'] = restart_at
        return [('type', 'RESTART was requested but STATE.md is old. Rewrite STATE.md, then create RESTART again.')], mem
    if unseen:
        if mem.get('unseen') == s['startedAt']:
            return [], mem
        mem['unseen'] = s['startedAt']
        return [('type', 'Agent Worlds was restarted. Call aw_inbox and aw_agents, carry on, and schedule your next wake-up.')], mem
    if quiet >= quiet_s:
        due = (s.get('busy') or {}).get('nextAt')
        if due and due / 1000 > now:
            return [], mem  # it has a wake-up coming
        if now - mem.get('poked', 0) < quiet_s:
            return [], mem
        # A poke that landed shows up in the log, so quiet would have started again from it
        ignored = mem.get('poked', 0) > last
        mem['poked'] = now
        text = f'nothing has moved for {int(quiet // 60)} minutes. Read STATE.md and REQUESTS.md, call aw_inbox and aw_agents, act, and schedule your next wake-up.'
        return [('type', text)] + ([('alert', f'The lead has been silent for {int(quiet // 60)} minutes and did not answer a wake-up.')] if ignored else []), mem
    ctx = s.get('context') or {}
    used, limit = ctx.get('used') or 0, ctx.get('limit') or 0
    if (used >= max_tokens or (limit and used >= limit / 2)) and now - mem.get('full', 0) >= 3600:
        mem['full'] = now
        return [('type', f'your context is at {used // 1000}k tokens. Follow "Restart, don\'t grow" in the lead skill now: bring REQUESTS.md, DECISIONS.md and STATE.md up to date, create the RESTART file, and end your turn. You will be cleared and resumed. If mail wakes you first, add what changed to STATE.md and end the turn again.')], mem
    return [], mem


class Server:
    def __init__(self, home):
        self.url = (home / 'endpoint').read_text().split('\n')[0].strip()
        self.token = (home / 'token').read_text().split('\n')[0].strip()

    def call(self, path, body=None):
        data = None if body is None else json.dumps(body).encode()
        req = urllib.request.Request(self.url + path, data, {'x-aw-token': self.token, 'content-type': 'application/json'})
        with urllib.request.urlopen(req, timeout=10) as r:
            return json.load(r)

    def sessions(self):
        return self.call('/api/state')['sessions']

    def type(self, s, text):
        self.call(f"/api/sessions/{s['id']}/input", {'text': text})


def alert(text):
    env = dict(os.environ)
    env.setdefault('DBUS_SESSION_BUS_ADDRESS', f'unix:path=/run/user/{os.getuid()}/bus')  # cron has none
    try:
        subprocess.run(['notify-send', '-u', 'critical', 'Lead watchdog', text], env=env, timeout=10, check=False)
    except (OSError, subprocess.TimeoutExpired):
        pass


def restart(server, s, folder, repo, label=None):
    (folder / 'RESTART').unlink()  # first: a second run must never clear the fresh session
    server.type(s, '/clear')
    for _ in range(15):
        time.sleep(2)
        new = find_lead(server.sessions(), repo, label)
        if new and new['id'] != s['id'] and new['state'] != 'starting':
            time.sleep(3)
            server.type(new, f'{TAG}you were restarted on purpose. Use the lead skill in world mode. Read {folder}/STATE.md, REQUESTS.md, DECISIONS.md and ROADMAP.md in full, then aw_agents and aw_inbox, schedule your next wake-up, and carry on.')
            return True
    return False


def mtime(p):
    return p.stat().st_mtime if p.exists() else None


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    who = a.add_mutually_exclusive_group(required=True)
    who.add_argument('--repo', help="the lead's repo name, as Agent Worlds shows it")
    who.add_argument('--label', help="the lead's label in Agent Worlds (set it with team.py); needed when other sessions share its folder")
    a.add_argument('--dir', required=True, type=Path, help='coordination folder with STATE.md')
    a.add_argument('--quiet', type=int, default=45, help='minutes')
    a.add_argument('--max-tokens', type=int, default=300_000)
    a.add_argument('--home', type=Path, default=Path(os.environ.get('AGENT_WORLDS_HOME', Path.home() / '.config/agent-worlds')))
    a.add_argument('--dry-run', action='store_true')
    o = a.parse_args()
    if (o.dir / 'PAUSED').exists():
        return
    lock = open(o.dir / '.watchdog.lock', 'w')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return  # the previous run is still waiting for the turn to end
    memfile = o.dir / '.watchdog.json'
    try:
        mem = json.loads(memfile.read_text())
    except (OSError, ValueError):
        mem = {}
    try:
        server = Server(o.home)
        mem.pop('down', None)
        end = time.time() + WATCH
        while True:
            s = find_lead(server.sessions(), o.repo, o.label)
            acts, mem = decide(s, time.time(), mem, o.quiet * 60, o.max_tokens, mtime(o.dir / 'RESTART'), mtime(o.dir / 'STATE.md'))
            if acts or o.dry_run or not (o.dir / 'RESTART').exists() or time.time() >= end:
                break
            time.sleep(1)
    except OSError as e:
        acts = [] if mem.get('down') else [('alert', f'Agent Worlds does not answer: {e}')]
        mem['down'] = True
    if o.dry_run:
        print(acts or 'nothing to do')
        return
    for kind, text in acts:
        try:
            if kind == 'type':
                server.type(s, TAG + text)
            elif kind == 'restart' and not restart(server, s, o.dir, o.repo, o.label):
                kind, text = 'alert', 'The lead was cleared but did not come back. Open its terminal.'
        except OSError as e:
            kind, text = 'alert', f'Could not reach the lead: {e}'
        if kind == 'alert':
            alert(text)
        with open(o.dir / 'watchdog.log', 'a') as f:
            f.write(f"{time.strftime('%F %T')} {kind} {text or ''}\n")
    tmp = memfile.with_suffix('.tmp')
    tmp.write_text(json.dumps(mem))
    tmp.replace(memfile)


if __name__ == '__main__':
    main()
