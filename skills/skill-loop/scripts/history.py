#!/usr/bin/env python3
"""What every past run of a skill has in common: waste that one run cannot show.

Reads Claude Code session transcripts (~/.claude/projects/**/*.jsonl). No model runs. A run starts
when the skill is loaded and ends at the next skill, or when a person types, so it can include
work that only followed the skill: read a few runs before believing a number.

usage: history.py                 rank skills by the time their runs took
       history.py --skill NAME    where that skill's runs spend time and tokens, and what they all repeat
       history.py --self-test
"""
import argparse, glob, json, os, re, shutil, statistics, sys, tempfile, time
from collections import Counter, defaultdict
from datetime import datetime, timezone
from multiprocessing import Pool

COMMAND = re.compile(r"(?:^|[;&|\n(]\s*)((?:git|glab|gh|curl|adb|npx|npm|php|flutter|dart|heavy|podman|docker|node|pytest|python3?|make) [\w:./-]+)")
INLINE = re.compile(r"\b(?:python3?|node|ruby|perl)\b[^\n]*<<-?\s*['\"]?(\w+)['\"]?[^\n]*\n(.*?)\n\s*\1\b", re.S)
OWN_FILE = re.compile(r"/skills/([\w-]+/[\w./-]+\.(?:md|py|sh|mjs|js))")
CALL_CAP = 620  # seconds: a longer foreground call means the session was stopped, not working


def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def runs(path, cutoff=0):
    """(tokens in the session's first turn, [run] for every skill loaded in it)"""
    out, cur, pending, first = [], None, {}, 0

    def close():
        nonlocal cur
        if cur and cur["actions"]:
            out.append(cur)
        cur = None

    with open(path, errors="replace") as fh:
        for line in fh:
            try:
                d = json.loads(line)
                t = ts(d["timestamp"])
            except (ValueError, KeyError, TypeError):
                continue
            m = d.get("message") if isinstance(d.get("message"), dict) else {}
            c, name = m.get("content"), None
            if t < cutoff:
                continue
            if d.get("type") == "user" and not d.get("isMeta") and (isinstance(c, str) or any(b.get("type") == "text" for b in c or [] if isinstance(b, dict))):
                typed = re.search(r"<command-name>/?([\w:-]+)", c) if isinstance(c, str) else None
                if typed:
                    name = typed[1]
                elif not (isinstance(c, str) and c.lstrip().startswith("<")):  # a notification is not a person
                    close()
            blocks = [b for b in c if isinstance(b, dict)] if isinstance(c, list) else []
            for b in blocks:
                if b.get("type") == "tool_use" and b.get("name") == "Skill":
                    name = (b.get("input") or {}).get("skill")
            if name:
                close()
                cur = dict(name=name, id=d.get("uuid") or f"{path}:{t}", start=t, end=t, tool=0.0, actions=0,
                           turns={}, files=Counter(), cmds=set(), inline=0)
                continue
            u = m.get("usage") if d.get("type") == "assistant" else None
            read = sum(u.get(k) or 0 for k in ("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")) if u else 0
            first = first or read
            if not cur:
                continue
            cur["end"] = t
            if u:
                cur["turns"][m.get("id")] = (read, u.get("output_tokens") or 0)
            for b in blocks:
                if b.get("type") == "tool_use":
                    i = b.get("input") or {}
                    pending[b["id"]] = t
                    cur["actions"] += 1
                    cmd = str(i.get("command") or "")
                    cur["files"].update(set(OWN_FILE.findall(cmd + " " + str(i.get("file_path") or ""))))
                    inline = INLINE.findall(cmd)
                    cur["inline"] += sum(len(body) for _, body in inline)
                    cur["cmds"] |= set(COMMAND.findall(INLINE.sub("", cmd))) | ({"a script written on the spot"} if inline else set())
                elif b.get("type") == "tool_result" and b.get("tool_use_id") in pending:
                    cur["tool"] += min(t - pending.pop(b["tool_use_id"]), CALL_CAP)
    close()
    return first, out


def read(job):
    try:
        return "/subagents/" in job[0], *runs(*job)
    except OSError:
        return True, 0, []


def collect(root, days, workers=4):
    cutoff = time.time() - days * 86400
    files = [f for f in glob.glob(os.path.join(root, "**", "*.jsonl"), recursive=True) if os.path.getmtime(f) > cutoff]
    with Pool(workers) as pool:
        got = pool.map(read, [(f, cutoff) for f in files], 8)
    # What a fresh session loads anyway. Low quartile, because a resumed session starts full.
    firsts = sorted(first for sub, first, _ in got if first and not sub)
    base = firsts[len(firsts) // 4] if firsts else 0
    return [dict(r, base=base) for r in {r["id"]: r for *_, rs in got for r in rs}.values()]  # one of each resumed copy


med = lambda values: statistics.median(values) if values else 0


def carried(r):
    """(earlier conversation the run read again on every turn, all tokens it read)"""
    reads = [x[0] for x in r["turns"].values()]
    return (min(max(0, reads[0] - r["base"]) * len(reads), sum(reads)), sum(reads)) if reads else (0, 0)


def ranking(found, least=3):
    groups = defaultdict(list)
    for r in found:
        groups[r["name"]].append(r)
    rows = ["| skill | runs | min | actions | in tools | loaded at start | old conversation, share of all tokens read |", "|---|--:|--:|--:|--:|--:|--:|"]
    for name, v in sorted(groups.items(), key=lambda kv: -sum(r["end"] - r["start"] for r in kv[1])):
        if len(v) < least:
            continue
        old, total = map(sum, zip(*map(carried, v)))
        span = sum(r["end"] - r["start"] for r in v)
        rows.append(f"| {name} | {len(v)} | {med([r['end'] - r['start'] for r in v]) / 60:.1f} | {med([r['actions'] for r in v]):.0f} "
                    f"| {100 * min(1, sum(r['tool'] for r in v) / max(span, 1)):.0f}% "
                    f"| {med([next(iter(r['turns'].values()), (0,))[0] for r in v]) / 1000:.0f}k | {100 * old / max(total, 1):.0f}% |")
    rows.append(f"\nA fresh session starts at about {found[0]['base'] / 1000:.0f}k tokens; that part is not counted as old conversation.") if found else None
    return "\n".join(rows)


def detail(found, name):
    v = [r for r in found if r["name"] == name]
    if not v:
        return f"No runs of {name} found."
    n = len(v)
    out_tokens = sum(x[1] for r in v for x in r["turns"].values())
    files, cmds = Counter(k for r in v for k in r["files"]), Counter(k for r in v for k in r["cmds"])
    twice = sum(c - 1 for r in v for c in r["files"].values())
    share = lambda counter, least: [f"  {100 * c // n:3}%  {k}" for k, c in counter.most_common(12) if c * 100 >= least * n] or ["  none"]
    return "\n".join([ranking(v, 1), "",
                      f"Scripts written on the spot: {100 * sum(r['inline'] for r in v) / 4 / max(out_tokens, 1):.0f}% of the text these runs wrote (about 4 characters a token).",
                      f"The same skill file opened again in one run: {twice} times.",
                      "Skill files opened, share of runs:", *share(files, 10),
                      "Commands used, share of runs (in most runs and always the same: a script could do it):", *share(cmds, 25)])


def self_test():
    d = tempfile.mkdtemp()
    try:
        stamp = lambda s: datetime.fromtimestamp(time.time() - 5000 + s, timezone.utc).isoformat()
        def ai(s, i, blocks, read=100_000, out=50):
            return dict(type="assistant", uuid=f"u{i}", timestamp=stamp(s), message=dict(id=f"m{i}", content=blocks, usage=dict(cache_read_input_tokens=read, output_tokens=out)))
        def use(i, cmd):
            return [dict(type="tool_use", id=f"t{i}", name="Bash", input=dict(command=cmd))]
        def done(s, i):
            return dict(type="user", timestamp=stamp(s), message=dict(content=[dict(type="tool_result", tool_use_id=f"t{i}", content="ok")]))
        skill = [dict(type="tool_use", id="s", name="Skill", input=dict(skill="demo"))]
        lines = [ai(0, 0, skill), ai(10, 1, use(1, "cat /h/skills/demo/ref.md; git log -1")), done(20, 1),
                 ai(30, 2, use(2, "python3 - <<'E'\nprint('git push')\nE"), 120_000), done(90, 2),
                 dict(type="user", timestamp=stamp(95), message=dict(content="<task-notification>x</task-notification>")),
                 ai(100, 3, use(3, "sleep 9; cat /h/skills/demo/ref.md"), 140_000), done(5000, 3),
                 dict(type="user", timestamp=stamp(5001), message=dict(content="thanks, next thing")),
                 ai(5002, 4, use(4, "rm x")), done(5003, 4)]
        for name in ("a", "copy"):  # a resumed session repeats the run
            with open(f"{d}/{name}.jsonl", "w") as f:
                f.writelines(json.dumps(x) + "\n" for x in lines)
        found = [dict(r, base=40_000) for r in collect(d, 1, 2)]
        assert len(found) == 1, found
        r = found[0]
        assert (r["name"], r["actions"], round(r["tool"])) == ("demo", 3, 10 + 60 + CALL_CAP), r
        assert carried(r) == (180_000, 360_000), carried(r)
        assert collect(d, 1, 2)[0]["base"] == 100_000
        assert "git log" in r["cmds"] and "git push" not in r["cmds"], r["cmds"]
        text = detail(found, "demo")
        assert "| 50% |" in text and "opened again in one run: 1" in text and "100%  demo/ref.md" in text and "100%  a script written" in text, text
        assert "demo" not in ranking(found) and "No runs" in detail(found, "other")
    finally:
        shutil.rmtree(d)
    print("history.py self-test ok")


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--skill")
    ap.add_argument("--days", type=float, default=14)
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        sys.exit(self_test())
    os.nice(10)
    data = collect(a.root, a.days)
    print(detail(data, a.skill) if a.skill else ranking(data))
