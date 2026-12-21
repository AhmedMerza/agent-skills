#!/usr/bin/env python3
"""Compute the ready-check verdict from jobs.md. Exit 0 ready, 1 not ready, 2 unusable file.
Self-check: verdict.py --test"""
import collections
import sys

FREQ = {"daily", "weekly", "monthly", "rare"}
RESULT = {"works", "partial", "missing", "broken", "untested"}
COLS = ["id", "role", "job", "freq", "need", "result", "evidence"]


def judge(text):
    rows, errors, seen = [], [], set()
    for line in text.splitlines():
        if not line.strip().startswith("|"):
            continue
        cells = [c.strip() for c in line.strip().replace("\\|", "\0").strip("|").split("|")]
        if cells[0].lower() == "id" or set("".join(cells)) <= set("-: "):
            continue
        if len(cells) != len(COLS):
            errors.append(f"wrong number of columns ({len(cells)}): {line.strip()[:90]}")
            continue
        r = dict(zip(COLS, cells))
        r["freq"], r["result"] = r["freq"].lower(), r["result"].lower()
        if r["freq"] not in FREQ or r["result"] not in RESULT:
            errors.append(f"{r['id']}: unknown freq/result '{r['freq']}'/'{r['result']}'")
        if r["id"] in seen:
            errors.append(f"{r['id']}: duplicate id")
        seen.add(r["id"])
        rows.append(r)
    if errors or not rows:
        return 2, errors or ["no job rows found"]
    out = []
    for role in sorted({r["role"] for r in rows}):
        n = collections.Counter(r["result"] for r in rows if r["role"] == role)
        out.append(f"{role}: " + " / ".join(f"{n[k]} {k}" for k in ("works", "partial", "missing", "broken", "untested")))
    unproven = [r for r in rows if r["result"] == "works" and not r["evidence"].strip("-— ")]
    bad = [r for r in rows if r["result"] != "works"]
    block = [r for r in bad if r["freq"] in ("daily", "weekly")] + unproven
    limits = [r for r in bad if r not in block]
    out += [f"BLOCKS {r['id']} [{r['freq']}, {r['result']}{', no evidence' if r in unproven else ''}] {r['job']}" for r in block]
    out += [f"LIMIT  {r['id']} [{r['freq']}, {r['result']}] {r['job']}" for r in limits]
    out.append("VERDICT: " + ("NOT READY" if block else "READY WITH LIMITS" if limits else "READY"))
    return (1 if block else 0), out


def test():
    head = "| id | role | job | freq | need from | result | evidence |\n|---|---|---|---|---|---|---|\n"
    row = lambda f, r, e="shot.png", i="J1": f"| {i} | clerk | x | {f} | old | {r} | {e} |\n"
    assert judge(head + row("daily", "works"))[1][-1] == "VERDICT: READY"
    assert judge(head + row("daily", "works", ""))[0] == 1
    for r in RESULT - {"works"}:
        assert judge(head + row("weekly", r))[0] == 1
    assert judge(head + row("rare", "missing"))[1][-1].endswith("WITH LIMITS")
    assert judge(head)[0] == judge(head + row("daily", "ok"))[0] == 2
    assert judge(head + row("daily", "works") * 2)[0] == 2
    assert judge(head + "| J1 | clerk | short |\n")[0] == 2
    assert judge(head + "| J1 | clerk | pay a \\| b | daily | old | works | x |\n")[1][-1] == "VERDICT: READY"
    print("ok")


if __name__ == "__main__":
    if sys.argv[1:] == ["--test"]:
        test()
        sys.exit(0)
    if len(sys.argv) != 2:
        print("usage: verdict.py jobs.md | --test", file=sys.stderr)
        sys.exit(2)
    try:
        code, lines = judge(open(sys.argv[1], encoding="utf-8").read())
    except OSError as e:
        code, lines = 2, [str(e)]
    print("\n".join(lines))
    sys.exit(code)
