#!/usr/bin/env python3
"""Action timeline of one agent run, with the waste flagged.

Reads a `claude -p --output-format stream-json --verbose` stream, or a session transcript
(~/.claude/projects/*/*.jsonl). Both carry ISO timestamps on assistant and tool-result events.
`run` is the tool's own time, `gap` is the wait before the call (model thinking, queueing).
Flags are candidates to read, not verdicts.

usage: waste.py STREAM.jsonl [...]   |   waste.py --self-test
"""
import json, re, sys
from datetime import datetime

BIG = 10_000  # characters of tool output, about 2.5k tokens
READONLY = re.compile(r"^\s*(cat|ls|grep|rg|head|tail|wc|find|sed -n|git (log|show|diff|status))\b")
# a real number only: `grep "sleep ..."` or `sleep 1.2.3` is text, not a wait
SLEEP = re.compile(r"\bsleep\s+(\d+(?:\.\d+)?|\.\d+)([smh]?)(?![\w.])|\b(until|while)\b.*\bsleep\b", re.S)


def ts(d):
    t = d.get("timestamp")
    return datetime.fromisoformat(t.replace("Z", "+00:00")).timestamp() if t else None


def parse(lines):
    acts, by_id, texts, result = [], {}, [], {}
    last = first = end = None
    idle = 0.0  # waiting for a person, in a transcript
    for line in lines:
        try:
            d = json.loads(line)
        except ValueError:
            continue
        kind, t = d.get("type"), ts(d)
        message = d.get("message")
        content = message.get("content") if isinstance(message, dict) else None
        human = (kind == "user" and not d.get("isMeta") and not d.get("isSynthetic") and not d.get("isSidechain")
                 and (isinstance(content, str) or any(isinstance(b, dict) and b.get("type") == "text" for b in content or [])))
        if t:
            if human and end:
                idle, last = idle + t - end, t
            first, end = first or t, t
        if kind == "result":
            result = d
            continue
        if not isinstance(content, list):
            continue
        for b in content:
            if not isinstance(b, dict):
                continue
            if kind == "assistant" and b.get("type") == "tool_use":
                a = dict(name=b["name"], input=b.get("input") or {}, start=t, end=None, out="", error=False,
                         turn=d["message"].get("id") or d.get("request_id") or b["id"], sub=bool(d.get("parent_tool_use_id")),
                         gap=(t - last) if t and last else None, after=len(texts))
                acts.append(a)
                by_id[b["id"]] = a
            elif kind == "assistant" and b.get("type") == "text":
                texts.append(b.get("text", ""))
            elif kind == "user" and b.get("type") == "tool_result" and b.get("tool_use_id") in by_id:
                a, c = by_id[b["tool_use_id"]], b.get("content")
                a["out"] = "\n".join(x.get("text", "") for x in c if isinstance(x, dict)) if isinstance(c, list) else str(c or "")
                a["error"], a["end"], last = bool(b.get("is_error")), t, t
        if kind == "assistant" and last is None:
            last = first
    texts.append(str(result.get("result", "")))
    return acts, texts, result, (end - first - idle) if first and end else None


def target(a):
    i = a["input"]
    return str(i.get("command") or i.get("file_path") or i.get("pattern") or i.get("skill") or i.get("url") or json.dumps(i))


def readonly(a):
    return a["name"] in ("Read", "Grep", "Glob") or (a["name"] == "Bash" and bool(READONLY.match(target(a))))


def flags(acts, texts):
    out, seen = [], {}
    for n, a in enumerate(acts, 1):
        t = target(a)
        if a["name"] in ("Edit", "Write"):
            seen = {k: v for k, v in seen.items() if k[:2] != ("Read", t)}  # every range of that file
        key = (a["name"], t, a["input"].get("offset"), a["input"].get("limit"))
        if a["name"] in ("Read", "Bash", "Grep", "Glob"):
            if key in seen:
                out.append((n, "repeat", f"same {'file read' if a['name'] == 'Read' else 'call'} as #{seen[key]}: {t[:70]}"))
            else:
                seen[key] = n
        if a["error"]:
            out.append((n, "failed", f"{t[:60]} -> {a['out'].strip()[:70]}"))
        m = SLEEP.search(t) if a["name"] in ("Bash", "Monitor") else None
        if m:
            sec = float(m[1]) * {"": 1, "s": 1, "m": 60, "h": 3600}[m[2]] if m[1] else None
            out.append((n, "sleep/poll", f"{'declared %.0fs: ' % sec if sec else ''}{t[:70]}"))
        if len(a["out"]) > BIG:
            out.append((n, "big output", f"{len(a['out'])} chars: {t[:60]}"))
        if a["name"] == "Read" and len(a["out"]) > 500 and not a["error"]:
            later = " ".join([*texts[a["after"]:], *(target(x) + json.dumps(x["input"]) for x in acts[n:])])
            words = set(re.findall(r"[A-Za-z_][\w-]{7,}", a["out"]))
            if t.rsplit("/", 1)[-1] not in later and not any(w in later for w in words):
                out.append((n, "unused?", f"nothing from it shows up later: {t[:70]}"))
    # one read-only call per turn, several turns in a row, none needing the previous output
    turns = {}
    for n, a in enumerate(acts, 1):
        turns.setdefault(a["turn"], []).append((n, a))
    chain = []
    for calls in [*turns.values(), []]:
        n, a = calls[0] if len(calls) == 1 else (None, None)
        ok = bool(a) and readonly(a) and not a["sub"]
        needs = ok and any(w in p["out"] for _, p in chain for w in re.findall(r"[\w./-]{4,}", target(a)) if "/" in w or "." in w)
        if ok and not needs:
            chain.append((n, a))
            continue
        if len(chain) > 1:
            out.append((chain[0][0], "serial", f"#{chain[0][0]}-#{chain[-1][0]}: {len(chain)} independent reads in {len(chain)} turns, batch them"))
        chain = [(n, a)] if ok else []
    return sorted(out)


def report(lines):
    acts, texts, res, wall = parse(lines)
    s = lambda v: "-" if v is None else f"{v:.1f}"
    wall = res["duration_ms"] / 1000 if res.get("duration_ms") else wall
    rows = [f"{'wall' if res else 'span (transcript: may include waiting)'} {s(wall)}s  actions {len(acts)}  turns {res.get('num_turns', '-')}  cost ${res.get('total_cost_usd', '-')}",
            "  #   gap   run   out  action"]
    for n, a in enumerate(acts, 1):
        run = a["end"] - a["start"] if a["end"] and a["start"] else None
        rows.append(f"{n:3} {s(a['gap']):>5} {s(run):>5} {len(a['out']):>5}  {'> ' if a['sub'] else ''}{a['name']} {' '.join(target(a).split())[:80]}")
    f = flags(acts, texts)
    rows.append(f"flags ({len(f)}):" if f else "flags: none. No waste worth fixing is a valid result.")
    rows += [f"  #{n} {k}: {' '.join(m.split())}" for n, k, m in f]
    return "\n".join(rows)


def self_test():
    def call(i, name, inp, out, t, err=False):
        stamp = lambda s: f"2030-01-01T00:00:{s:02d}Z"
        return [json.dumps(dict(type="assistant", timestamp=stamp(t), message=dict(id=f"m{i}", content=[dict(type="tool_use", id=f"t{i}", name=name, input=inp)]))),
                json.dumps(dict(type="user", timestamp=stamp(t + 2), message=dict(content=[dict(type="tool_result", tool_use_id=f"t{i}", content=out, is_error=err)])))]
    lines = [*call(1, "Read", {"file_path": "/w/a.md"}, "zzzunrelatedword " * 40, 1),
             *call(2, "Read", {"file_path": "/w/b.md"}, "qqqneveragain " * 40, 5),
             *call(3, "Read", {"file_path": "/w/a.md"}, "x", 9),
             *call(4, "Bash", {"command": "sleep 30"}, "", 13),
             *call(5, "Bash", {"command": "false"}, "boom", 17, True),
             *call(6, "Bash", {"command": "seq 9999"}, "1\n" * 9999, 21)]
    text = report(lines + [json.dumps(dict(type="system", subtype="permission_denied", message="denied"))])
    for want in ("unused?", "repeat: same file read as #1", "failed: false", "sleep/poll: declared 30s", "big output", "serial: #1-#3", "22.0s"):
        assert want in text, (want, text)
    clean = report(call(1, "Bash", {"command": "make"}, "ok", 1))
    assert "No waste worth fixing" in clean, clean
    # what must stay quiet, or be subtracted
    quiet = report([*call(1, "Read", {"file_path": "/w/a.md", "limit": 5}, "x", 1), *call(2, "Edit", {"file_path": "/w/a.md"}, "ok", 5),
                    *call(3, "Read", {"file_path": "/w/a.md", "limit": 5}, "y", 9)])
    assert "repeat" not in quiet, quiet
    quiet = report([*call(1, "Grep", {"pattern": "todo"}, "/w/src/x.py", 1), *call(2, "Read", {"file_path": "/w/src/x.py"}, "x", 5)])
    assert "serial" not in quiet, quiet
    subagent = [json.dumps(dict(json.loads(x), parent_tool_use_id="p")) for i in (1, 2)
                for x in call(i, "Read", {"file_path": f"/w/{i}.md"}, "x", i * 4)]
    quiet = report(subagent)
    assert "serial" not in quiet, quiet
    quiet = report([*call(1, "Read", {"file_path": "/w/c.md"}, "parse_widget_rows " * 40, 1), *call(2, "Bash", {"command": "grep parse_widget_rows ."}, "x", 5)])
    assert "unused?" not in quiet, quiet
    for text_only in ('grep -rn "sleep ..." lib', "rg 'sleep .' src", 'echo "add a sleep 1.2.3 here"'):
        quiet = report(call(1, "Bash", {"command": text_only}, "x", 1))
        assert "sleep/poll" not in quiet, quiet
    poll = report(call(1, "Bash", {"command": "until curl -s localhost; do sleep $N; done"}, "x", 1))
    assert "sleep/poll" in poll, poll
    person = lambda t: json.dumps(dict(type="user", timestamp=f"2030-01-01T00:00:{t:02d}Z", message=dict(content="next")))
    said = json.dumps(dict(type="assistant", timestamp="2030-01-01T00:00:03Z", message=dict(content=[dict(type="text", text="done")])))
    span = report([person(0), *call(1, "Bash", {"command": "make"}, "ok", 1), said, person(50), *call(2, "Bash", {"command": "make -k"}, "ok", 51)])
    assert "(transcript: may include waiting) 6.0s" in span and "  2   1.0   2.0" in span, span
    print("waste.py self-test ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    elif len(sys.argv) > 1:
        for p in sys.argv[1:]:
            print(f"== {p}\n{report(open(p, errors='replace'))}")
    else:
        sys.exit(__doc__)
