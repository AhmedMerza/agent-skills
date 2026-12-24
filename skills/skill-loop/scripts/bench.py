#!/usr/bin/env python3
"""Run a skill (and optionally a changed copy) on one job, judge the pairs blind, give a verdict.

A job is a folder: prompt.md, rubric.md (written before any run), optional fixture/ (copied into each
throwaway workdir) and check.sh (run in the workdir afterwards; FINAL=<answer file>; exit 0 = pass).

Both versions are installed the same way, as .claude/skills/job-skill in a fresh workdir, and each arm
runs with --setting-sources project,local so the live skills are not there. Your permission deny rules and
PreToolUse hooks are carried over. Runs go through reflect's run_arm.py, at most 3 at a time.

usage: bench.py run --job DIR --old SKILLDIR [--new COPY] --out DIR --budget-usd N
                    [--pairs 3] [--jobs 3] [--model haiku] [--max-usd 0.5] [--also SKILLDIR ...] [--check-timeout 120]
       bench.py judge OUT [--model sonnet] [--max-usd 0.3]
       bench.py report OUT [--holdout OUT2] [--gates FILE]
       bench.py --self-test
--old alone measures only. Running again with the same --out adds pairs, as long as old, new and the job folder
are unchanged (judge and report refuse changed ones too). gates file, written before editing: one `description :: regex` per line.
"""
import argparse, glob, hashlib, json, os, re, secrets, shutil, signal, statistics, subprocess, sys, tempfile, threading
from concurrent.futures import ThreadPoolExecutor

NAME = "job-skill"
HERE = os.path.dirname(os.path.realpath(__file__))
REFLECT = os.path.join(HERE, "..", "..", "reflect", "scripts")
LOCAL = ["--setting-sources", "project,local"]
JUDGE_SCHEMA = {"type": "object", "required": ["score_a", "score_b", "winner", "reason"], "properties": {
    "score_a": {"type": "integer", "minimum": 1, "maximum": 5}, "score_b": {"type": "integer", "minimum": 1, "maximum": 5},
    "winner": {"enum": ["A", "B", "tie"]}, "reason": {"type": "string"}}}


def read(p):
    return open(p, errors="replace").read()


def load(p):
    return json.loads(read(p))


def dump(obj, p):
    json.dump(obj, open(p, "w"), indent=1)


def digest(path):
    """Content hash of a folder: names, file bytes, directory link targets."""
    h = hashlib.sha256()
    for d, dirs, names in os.walk(path):
        dirs[:] = sorted(x for x in dirs if x != "__pycache__")
        for n in sorted(names + [x for x in dirs if os.path.islink(os.path.join(d, x))]):
            p = os.path.join(d, n)
            data = open(p, "rb").read() if os.path.isfile(p) else os.readlink(p).encode() if os.path.islink(p) else b""
            h.update(f"{os.path.relpath(p, path)}\0{len(data)}\0".encode() + data)
    return h.hexdigest()


def hashes(meta):
    return {p: digest(p) for p in [meta["job"], meta["old"], meta["new"], *meta["also"]] if p}


def load_runs(out):
    """An earlier run's table, only while what it measured is still what is on disk."""
    meta = load(os.path.join(out, "runs.json"))
    if meta.get("sha") != hashes(meta):
        sys.exit(f"old, new or the job folder changed since the runs in {out}; run again with a new --out")
    return meta


def install(src, workdir, as_name=None):
    """Copy a skill into the workdir, pointing its self-references at the copy."""
    head = re.search(r"^name:\s*[\"']?([\w-]+)", read(os.path.join(src, "SKILL.md")), re.M)
    name = head[1] if head else os.path.basename(os.path.realpath(src))
    dst = os.path.join(workdir, ".claude", "skills", as_name or name)
    shutil.copytree(src, dst, ignore=shutil.ignore_patterns("__pycache__"))
    for f in glob.glob(os.path.join(dst, "**", "*"), recursive=True):
        if not os.path.isfile(f):
            continue
        try:
            text = open(f, encoding="utf-8").read()
        except UnicodeDecodeError:
            continue
        new = re.sub(rf"(?:(?:~|\$HOME|\$\{{HOME\}}|{re.escape(os.path.expanduser('~'))})/)?\.claude/skills/{re.escape(name)}(?![\w-])", lambda _: dst, text)
        if as_name and f == os.path.join(dst, "SKILL.md"):
            new = re.sub(r"^name:.*$", f"name: {as_name}", new, count=1, flags=re.M)
            new = re.sub(r"^disable-model-invocation:.*\n", "", new, count=1, flags=re.M)
        if new != text:
            open(f, "w", encoding="utf-8").write(new)
    return dst


def guard_settings(out):
    """User settings are not loaded in the arms, so keep the safety part of them."""
    p = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "settings.json")
    user = load(p) if os.path.exists(p) else {}
    rules = user.get("permissions", {})
    # nobody is there to answer an "ask" rule, so in an arm it means no
    guard = {"permissions": {"deny": rules.get("deny", []) + rules.get("ask", [])},
             "hooks": {"PreToolUse": user.get("hooks", {}).get("PreToolUse", [])}}
    print(f"guard: {len(guard['permissions']['deny'])} deny/ask rules, {len(guard['hooks']['PreToolUse'])} hooks from {p}"
          + ("" if os.path.exists(p) else " (NOT FOUND: arms run without your rules)"), flush=True)
    path = os.path.join(out, "guard.json")
    dump(guard, path)
    return path


def content_blocks(events):
    # some system events (permission_denied) carry "message" as plain text
    return [b for e in events if isinstance(e.get("message"), dict) for b in e["message"].get("content") or [] if isinstance(b, dict)]


def unsafe_place(out, fixture):
    """Why arms must not run here, or None. Arms have unattended Bash, so they may not reach real files."""
    r = subprocess.run(["git", "-C", out, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    if r.returncode == 0:
        return f"--out is inside the git repo {r.stdout.strip()}; use a scratch folder outside any repo"
    root = os.path.realpath(fixture)
    for d, dirs, names in os.walk(fixture):
        for n in dirs + names:
            p = os.path.join(d, n)
            if os.path.islink(p) and (os.path.isabs(os.readlink(p)) or not os.path.realpath(p).startswith(root + os.sep)):
                return f"fixture link {p} points outside the fixture; copy the file instead"
    return None


def files(root):
    found = {}
    for d, dirs, names in os.walk(root):
        dirs[:] = [x for x in dirs if x not in (".claude", ".git", "node_modules", "__pycache__")]
        for n in names:
            p = os.path.join(d, n)
            if os.path.isfile(p):
                found[os.path.relpath(p, root)] = read(p)
    return found


def one_run(a, arm, pair, guard):
    rid = secrets.token_hex(4)
    work, out = os.path.join(a.out, "w", rid), os.path.join(a.out, "runs", rid)
    fixture = os.path.join(a.job, "fixture")
    if os.path.isdir(fixture):
        shutil.copytree(fixture, work, symlinks=True)
    os.makedirs(out, exist_ok=True)
    dst = install(a.old if arm == "old" else a.new, work, NAME)
    for extra in a.also:
        install(extra, work)
    prompt = os.path.join(out, "prompt.txt")
    open(prompt, "w").write(f"Use the {NAME} skill for this job (call it with the Skill tool first).\n\n" + read(os.path.join(a.job, "prompt.md")))
    cmd = [sys.executable, "-I", os.path.join(REFLECT, "run_arm.py"), "--arm", arm, "--skill", NAME, "--workdir", work,
           "--prompt-file", prompt, "--out", out, "--model", a.model, "--max-usd", str(a.max_usd),
           *(f"--claude-arg={x}" for x in [*LOCAL, "--strict-mcp-config", "--settings", guard])]
    subprocess.run(cmd, stdout=subprocess.DEVNULL, check=False)
    s = load(os.path.join(out, "summary.json"))
    stream = read(os.path.join(out, "stream.jsonl"))
    events = []
    for line in stream.split("\n"):  # not splitlines(): U+2028 and friends are legal inside JSON strings
        try:
            events += [json.loads(line)] if line.startswith("{") else []
        except ValueError:
            pass
    blocks = content_blocks(events)
    body = read(os.path.join(dst, "SKILL.md")).split("\n---", 1)[-1].strip()[:80]
    seen = [b.get("text", "") for b in blocks if b.get("type") == "text"]
    loaded = any(t.startswith(f"Base directory for this skill: {dst}") and body in t for t in seen)
    # an arm that opened the live or source skill did not test its own version
    name = re.search(r"^name:\s*[\"']?([\w-]+)", read(os.path.join(a.old, "SKILL.md")), re.M)
    name = name[1] if name else os.path.basename(os.path.realpath(a.old))
    outside = {os.path.realpath(d) + "/" for d in (a.old, a.new) if d} | {f"{h}/.claude/skills/{name}/" for h in ("~", "$HOME", os.path.expanduser("~"))}
    leaked = any(o in json.dumps(b.get("input")) for b in blocks if b.get("type") == "tool_use" for o in outside)
    check = None
    if os.path.exists(os.path.join(a.job, "check.sh")):
        # own process group, so a hung check and whatever it started can all be stopped
        r = subprocess.Popen(["bash", os.path.join(os.path.abspath(a.job), "check.sh")], cwd=work, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True, env=dict(os.environ, FINAL=os.path.join(out, "final.txt")))
        try:
            check = r.wait(a.check_timeout) == 0
        except subprocess.TimeoutExpired:
            os.killpg(r.pid, signal.SIGKILL)
            r.wait()
            check = False
    before = files(fixture) if os.path.isdir(fixture) else {}
    after = files(work)
    changed = [f"=== file {n} ===\n{after.get(n, '(deleted)')[:20000]}" for n in sorted(before.keys() | after.keys()) if before.get(n) != after.get(n)]
    open(os.path.join(out, "deliverable.txt"), "w").write("\n\n".join([read(os.path.join(out, "final.txt")), *changed]))
    row = dict(id=rid, pair=pair, arm=arm, seconds=s.get("seconds"), actions=s.get("tool_calls"), cost=s.get("cost_usd"),
               loaded=loaded, leaked=leaked, check=check, valid=s.get("exit_code") == 0 and loaded and not leaked)
    print(json.dumps(row), flush=True)
    return row


def resume(path, meta):
    """Rows of an earlier run in this --out, only when it compared exactly the same thing."""
    if not os.path.exists(path):
        return []
    old = load(path)
    if {k: old.get(k) for k in meta} != meta:
        sys.exit(f"{path} holds another job, version (or edited content) or model; use a new --out")
    return old["runs"]


def reserve(most, cap):
    """Budget to hold per running arm: the cap until a real cost is known, then 1.5x the dearest run."""
    return min(cap, most * 1.5) if most else cap


def run(a):
    a.out, a.job = os.path.abspath(a.out), os.path.abspath(a.job)
    for need in ("prompt.md", "rubric.md"):
        if not os.path.exists(os.path.join(a.job, need)):
            sys.exit(f"missing {need} in {a.job} (the rubric is written before any run)")
    if a.new and os.path.realpath(a.new) == os.path.realpath(a.old):
        sys.exit("--new is the same folder as --old (a symlink to the live skill?); copy it with cp -rL")
    os.makedirs(a.out, exist_ok=True)
    why = unsafe_place(a.out, os.path.join(a.job, "fixture"))
    if why:
        sys.exit(why)
    meta = dict(job=a.job, old=os.path.abspath(a.old), new=a.new and os.path.abspath(a.new), model=a.model,
                also=[os.path.abspath(x) for x in a.also])
    meta["sha"] = hashes(meta)
    rows = resume(os.path.join(a.out, "runs.json"), meta)
    first = max((r["pair"] for r in rows), default=-1) + 1
    guard = guard_settings(a.out)
    arms = ["old", "new"] if a.new else ["old"]
    todo = [(arm, i) for i in range(first, first + a.pairs) for arm in (arms if i % 2 == 0 else arms[::-1])]
    lock, spent = threading.Condition(), dict(done=0.0, flying=0, most=0.0)

    def go(item):
        with lock:
            over = lambda: spent["done"] + (spent["flying"] + 1) * reserve(spent["most"], a.max_usd) > a.budget_usd
            lock.wait_for(lambda: not over() or not spent["flying"])  # a finishing run shows its real cost
            if over():
                print(f"budget: skipped {item}", flush=True)
                return None
            spent["flying"] += 1
        row = None
        try:
            row = one_run(a, *item, guard)
        except Exception as e:  # one broken arm must not cancel the others or hide what was spent
            row = dict(id=f"crash-{secrets.token_hex(4)}", pair=item[1], arm=item[0], seconds=None, actions=None, cost=None,
                       loaded=None, leaked=False, check=None, valid=False, error=repr(e))
            print(json.dumps(row), flush=True)
        finally:
            with lock:
                spent["flying"] -= 1
                cost = (row or {}).get("cost") or a.max_usd  # unknown cost counts as the cap
                spent["done"] += cost
                spent["most"] = max(spent["most"], cost)
                if row:  # saved after every run, so a crash or a stop loses nothing
                    rows.append(row)
                    dump(dict(meta, runs=rows), os.path.join(a.out, "runs.json"))
                lock.notify_all()
        return row

    with ThreadPoolExecutor(min(a.jobs, 3)) as pool:
        list(pool.map(go, todo))
    print(f"spent ${spent['done']:.3f} of ${a.budget_usd}")


def pairs(rows):
    by = {}
    for r in rows:
        if r["valid"]:
            by.setdefault(r["pair"], {})[r["arm"]] = r
    return [p for _, p in sorted(by.items()) if len(p) == 2]


def judge(a):
    meta = load_runs(a.out)
    job, root = meta["job"], os.path.abspath(a.out)
    fixture = os.path.join(job, "fixture")
    start = "".join(f"\n--- {n} ---\n{t}" for n, t in sorted(files(fixture).items()))[:60000] if os.path.isdir(fixture) else "(none)"
    ask = ("Two answers to the same job, A and B. Grade each against the rubric, 1-5, checking claims against the starting files. "
           "Length, style and narration about the process earn nothing and cost nothing. Pick a winner only for a difference the rubric cares about.\n\n"
           f"JOB:\n{read(os.path.join(job, 'prompt.md'))}\n\nRUBRIC:\n{read(os.path.join(job, 'rubric.md'))}\n\nSTARTING FILES:\n{start}")

    def one(task):
        pair, p, swap = task
        d = os.path.join(root, "judge", str(pair))
        x, y = read(os.path.join(d, "X.txt")), read(os.path.join(d, "Y.txt"))
        key = load(os.path.join(d, "key.json"))
        shown = ("Y", "X") if swap else ("X", "Y")
        text = {"X": x, "Y": y}
        with tempfile.TemporaryDirectory() as cwd:
            r = subprocess.run(["claude", "-p", "--model", a.model, "--max-budget-usd", str(a.max_usd), "--no-session-persistence",
                                *LOCAL, "--strict-mcp-config", "--tools", "", "--output-format", "json", "--json-schema", json.dumps(JUDGE_SCHEMA)],
                               input=f"{ask}\n\n=== A ===\n{text[shown[0]]}\n=== B ===\n{text[shown[1]]}", cwd=cwd, capture_output=True, text=True)
        try:
            res = json.loads(r.stdout)
            v = res["structured_output"]
        except (ValueError, KeyError):
            return dict(pair=pair, error=r.stdout[:300])
        arm = {"A": key[shown[0]], "B": key[shown[1]]}  # blind.py calls the arms with/without
        arm = {k: {"with": "old", "without": "new"}[v_] for k, v_ in arm.items()}
        return dict(pair=pair, order=list(arm.values()), scores={arm["A"]: v["score_a"], arm["B"]: v["score_b"]},
                    winner=arm.get(v["winner"], "tie"), reason=v["reason"], cost=res.get("total_cost_usd"))

    tasks = []
    for p in pairs(meta["runs"]):
        pair = p["old"]["pair"]
        out = lambda arm: os.path.join(root, "runs", p[arm]["id"], "deliverable.txt")
        strip = [x for v in (meta["old"], meta["new"]) for x in ("--skill-file", os.path.join(v, "SKILL.md"))]
        subprocess.run([sys.executable, "-I", os.path.join(REFLECT, "blind.py"), "--skill", NAME, "--with", out("old"),
                        "--without", out("new"), "--out", os.path.join(root, "judge", str(pair)), *strip], check=True)
        tasks += [(pair, p, False), (pair, p, True)]  # two judges, opposite order
    with ThreadPoolExecutor(3) as pool:
        verdicts = list(pool.map(one, tasks))
    dump(verdicts, os.path.join(root, "judge.json"))
    for v in verdicts:
        print(json.dumps(v))
    print(f"judge spend ${sum(v.get('cost') or 0 for v in verdicts):.3f}")


def broken_gates(gates, old, new):
    """Gate lines that the new version lost, plus scripts it dropped."""
    def text(d):
        return "\n".join(read(p) for p in glob.glob(os.path.join(d, "**", "*"), recursive=True) if os.path.isfile(p))
    bad, before, after = [], text(old), text(new)
    for line in filter(str.strip, read(gates).splitlines()):
        what, rx = (s.strip() for s in line.split("::", 1))
        if not re.search(rx, before, re.I):
            sys.exit(f"gate '{what}' does not match the OLD skill; fix the gates file")
        if not re.search(rx, after, re.I):
            bad.append(f"gate lost: {what}")
    for p in glob.glob(os.path.join(old, "scripts", "*")):
        if not os.path.exists(os.path.join(new, "scripts", os.path.basename(p))):
            bad.append(f"script removed: {os.path.basename(p)}")
    return bad


def verdict(rows, votes, gates_bad):
    """Return (word, lines). A lost gate or check beats any judge or timing result."""
    ps = pairs(rows)
    keep = {p[x]["id"] for p in ps for x in p}
    lines = [f"{'arm':4} {'n':>2} {'seconds med (min-max)':>22} {'actions':>14} {'cost $':>20} {'quality':>12} checks"]
    stat = {}
    for arm in ("old", "new"):
        rs = [r for r in rows if r["arm"] == arm and (r["id"] in keep or (not ps and r["valid"]))]
        if not rs:
            continue
        col = lambda k: [r[k] for r in rs if r[k] is not None] or [0]
        spread = lambda v, f: f"{statistics.median(v):{f}} ({min(v):{f}}-{max(v):{f}})"
        q = [v["scores"][arm] for v in votes if "scores" in v]
        checks = [r["check"] for r in rs if r["check"] is not None]
        stat[arm] = dict(sec=statistics.median(col("seconds")), cost=statistics.median(col("cost")),
                         q=statistics.mean(q) if q else None, passed=sum(checks))
        lines.append(f"{arm:4} {len(rs):>2} {spread(col('seconds'), '.0f'):>22} {spread(col('actions'), '.0f'):>14} {spread(col('cost'), '.3f'):>20} "
                     f"{('%.2f (%d-%d)' % (stat[arm]['q'], min(q), max(q))) if q else '-':>12} {sum(checks)}/{len(checks)}")
    bad = [r for r in rows if not r["valid"]]
    if bad:
        lines.append(f"invalid runs (not counted): {[(r['id'], r['arm'], 'leaked' if r['leaked'] else 'not loaded' if r['loaded'] is False else 'error') for r in bad]}")
    if "new" not in stat:
        return "MEASURED", lines
    wins = {"old": 0, "new": 0, "tie": 0}
    for p in ps:
        w = [v["winner"] for v in votes if v.get("pair") == p["old"]["pair"] and "winner" in v]
        # a pick that flips when the order is swapped is not a finding: both judges must agree
        wins[w[0] if len(w) == 2 and w[0] == w[1] else "tie"] += len(w) == 2
    gain = {k: 1 - stat["new"][k] / stat["old"][k] if stat["old"][k] else 0 for k in ("sec", "cost")}
    lines.append(f"pairs won: new {wins['new']}, old {wins['old']}, tie {wins['tie']}. gain: time {gain['sec']:+.0%}, cost {gain['cost']:+.0%}")
    if gates_bad:
        return "LOSS", lines + gates_bad
    if stat["new"]["passed"] < stat["old"]["passed"]:
        return "LOSS", lines + ["new fails a check the old one passes"]
    if len(ps) < 3 or sum(wins.values()) < 3:
        return "NOT PROVEN", lines + [f"{len(ps)} valid pairs, {sum(wins.values())} judged; need 3"]
    if wins["old"] > wins["new"] or stat["new"]["q"] < stat["old"]["q"] - 0.25:
        return "LOSS", lines + ["quality lower; feed the judges' reasons into the next round"]
    if min(gain.values()) < -0.10:
        return "WORSE", lines + ["over 10% slower or dearer on one measure"]
    # leaks and not-loaded are the bench's fault; an error is the version's, and its pair was dropped from the table
    errors = {x: sum(r["arm"] == x and not r["valid"] and not r["leaked"] and r["loaded"] is not False for r in rows) for x in stat}
    if errors["new"] > errors["old"]:
        return "NOT PROVEN", lines + [f"new errored in {errors['new']} runs, old in {errors['old']}: the table leaves them out"]
    if max(gain.values()) < 0.10:
        return "NO GAIN", lines + ["under 10% faster or cheaper: stop"]
    return "WIN", lines


def report(a):
    results = []
    runs = [(label, out, load_runs(out)) for label, out in (("train", a.out), ("holdout", a.holdout)) if out]
    if a.holdout:
        train, held = runs[0][2], runs[1][2]
        sides = lambda m: [(m[k], m["sha"].get(m[k])) for k in ("old", "new")]
        if sides(train) != sides(held):
            sys.exit("--holdout compared other versions than the train run")
        if (train["model"], train["also"]) != (held["model"], held["also"]):
            sys.exit("--holdout ran on another model or with other --also skills than the train run")
        if train["sha"][train["job"]] == held["sha"][held["job"]]:
            sys.exit("--holdout ran the train job; it has to be a job that played no part")
    for label, out, meta in runs:
        jf = os.path.join(out, "judge.json")
        if meta["new"] and not a.gates:
            sys.exit("--gates FILE is required to compare two versions")
        bad = broken_gates(a.gates, meta["old"], meta["new"]) if meta["new"] else []
        word, lines = verdict(meta["runs"], load(jf) if os.path.exists(jf) else [], bad)
        print(f"== {label}: {meta['job']}\n" + "\n".join(lines) + f"\n{label}: {word}")
        results.append((label, word))
    words = dict(results)
    if "new" in load(os.path.join(a.out, "runs.json")) and words.get("train") not in (None, "MEASURED"):
        ok = words["train"] == "WIN" and words.get("holdout") in ("WIN", "NO GAIN")
        print("\nRESULT: " + ("propose install (ask the user first)" if ok else
              "do not install" + ("; held-out job not run" if "holdout" not in words else "")))


# stands in for `claude` in the self-test; the skill under test says how to behave
FAKE_CLAUDE = r"""
import json, os, sys
argv = sys.argv[1:]
open(os.environ["FAKE_LOG"], "a").write(json.dumps(argv) + "\n")
if "--json-schema" in argv:
    a, b = sys.stdin.read().split("\n=== A ===\n")[1].split("\n=== B ===\n")
    win = "A" if "ANSWER-BETTER" in a else "B" if "ANSWER-BETTER" in b else "tie"
    v = dict(score_a=5 if win == "A" else 4, score_b=5 if win == "B" else 4, winner=win, reason="r")
    print(json.dumps(dict(structured_output=v, total_cost_usd=0.01)))
    sys.exit()
home = os.path.join(os.getcwd(), ".claude", "skills", "job-skill")
body = open(os.path.join(home, "SKILL.md")).read().split("\n---", 1)[-1].strip()
says = lambda *c: dict(type="assistant", message=dict(content=list(c)))
events = [dict(type="system", subtype="permission_denied", message="plain text")]
if "FAKE-NOLOAD" not in body:
    events.append(dict(type="user", message=dict(content=[dict(type="text", text=f"Base directory for this skill: {home}\u2028\n\n{body}")])))
if "FAKE-LEAK" in body:
    events.append(says(dict(type="tool_use", id="t", name="Read", input=dict(file_path="~/.claude/skills/demo/SKILL.md"))))
answer = "ANSWER-" + next((w for w in ("BETTER", "CRASH", "HANG") if "FAKE-" + w in body), "PLAIN")
events.append(dict(type="result", total_cost_usd=0.1, num_turns=1, result=answer))
sys.stdout.buffer.write(b"{cut off\n" + "".join(json.dumps(e, ensure_ascii=False) + "\n" for e in events).encode())  # raw U+2028 and a broken line, both must be survived
sys.stdout.flush()
sys.exit("FAKE-FAIL" in body)
"""


def end_to_end():
    """run, judge and report as commands, with a fake claude on PATH: nothing is paid for and no real settings are read."""
    with tempfile.TemporaryDirectory() as d:
        def put(name, text, mode="w"):
            p = os.path.join(d, name)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            open(p, mode).write(text)
            return p
        os.chmod(put("bin/claude", f"#!{sys.executable}\n{FAKE_CLAUDE}"), 0o755)
        for name, marker in (("old", "keep the gate"), ("old2", "keep the gate"), ("new2", "keep the gate FAKE-BETTER"), ("new", "keep the gate FAKE-BETTER"), ("noload", "FAKE-NOLOAD"), ("leak", "FAKE-LEAK"), ("fail", "FAKE-FAIL"), ("crash", "FAKE-CRASH"), ("hang", "FAKE-HANG")):
            put(f"{name}/SKILL.md", f"---\nname: demo\n---\nDo the job. {marker}\n")
        check = 'grep -q CRASH "$FINAL" && rm "$FINAL"\ngrep -q HANG "$FINAL" && sleep 999\ngrep -q BETTER "$FINAL"\n'
        for job, ask in (("job", "answer"), ("job2", "answer again"), ("job-copy", "answer")):
            for name, text in (("prompt.md", ask + "\n"), ("rubric.md", "- answers\n"), ("check.sh", check)):
                put(f"{job}/{name}", text)
        put("cfg/settings.json", json.dumps({"permissions": {"deny": ["Bash(a)"]}, "hooks": {"PreToolUse": [{"matcher": "Bash"}]}}))
        log = os.path.join(d, "log")
        env = dict(os.environ, PATH=os.path.join(d, "bin") + os.pathsep + os.environ["PATH"], HOME=d, FAKE_LOG=log,
                   CLAUDE_CONFIG_DIR=os.path.join(d, "cfg"))

        def bench(*args, fails=False, **more):
            r = subprocess.run([sys.executable, "-I", os.path.realpath(__file__), *args], cwd=d, env=dict(env, **more), capture_output=True, text=True)
            assert bool(r.returncode) == fails, (args, r.returncode, r.stdout[-600:], r.stderr[-600:])
            return r.stdout

        def run_job(out, new, *more, fails=False, **envs):
            bench("run", "--job", "job", "--old", "old", "--new", new, "--out", out, "--max-usd", "0.1", *more, fails=fails, **envs)
            return [] if fails else load(os.path.join(d, out, "runs.json"))["runs"]

        # an arm that did not load its version, reached the live skill, or failed is not counted
        for new, loaded, leaked in (("noload", False, False), ("leak", True, True), ("fail", True, False)):
            rows = {r["arm"]: r for r in run_job(f"o-{new}", new, "--pairs", "1", "--budget-usd", "9", CLAUDE_CONFIG_DIR=os.path.join(d, "none"))}
            got = rows["new"]
            assert (got["loaded"], got["leaked"], got["valid"], rows["old"]["valid"]) == (loaded, leaked, False, True), got
        assert len(run_job("o-budget", "new", "--jobs", "1", "--budget-usd", "0.35")) == 3

        # a crashing arm costs only itself; a hanging check is a failed check, not a lost run
        said = bench("run", "--job", "job", "--old", "old", "--new", "crash", "--out", "o-crash", "--jobs", "1", "--pairs", "2", "--budget-usd", "9", "--max-usd", "0.1")
        rows = load(os.path.join(d, "o-crash", "runs.json"))["runs"]
        assert [(r["arm"], r["valid"]) for r in rows] == [("old", True), ("new", False), ("new", False), ("old", True)] and "spent $0.400" in said, said
        got = {r["arm"]: r for r in run_job("o-hang", "hang", "--pairs", "1", "--budget-usd", "9", "--check-timeout", "3")}["new"]
        assert got["valid"] and got["check"] is False, got

        run_job("out", "new", "--pairs", "2", "--budget-usd", "9")
        os.remove(log)
        rows = run_job("out", "new", "--pairs", "1", "--budget-usd", "9")  # adds a third pair
        assert sorted(r["pair"] for r in rows) == [0, 0, 1, 1, 2, 2], rows
        assert all(r["check"] == (r["arm"] == "new") for r in rows), rows
        for call in map(json.loads, open(log)):
            guard = load(call[call.index("--settings") + 1])
            assert guard["permissions"]["deny"] == ["Bash(a)"] and guard["hooks"]["PreToolUse"], guard
            assert call[call.index("--setting-sources") + 1] == "project,local", call

        bench("judge", "out")
        votes = load(os.path.join(d, "out", "judge.json"))
        for pair in range(3):
            mine = [v for v in votes if v["pair"] == pair]
            assert sorted(v["order"] for v in mine) == [["new", "old"], ["old", "new"]], mine
            assert all(v["winner"] == "new" and v["scores"] == {"old": 4, "new": 5} for v in mine), mine

        saved = load(os.path.join(d, "out", "runs.json"))
        for r in saved["runs"]:  # fixed times, so the verdict does not depend on this machine
            r["seconds"] = 100 if r["arm"] == "old" else 60
        dump(saved, os.path.join(d, "out", "runs.json"))
        gates, lost = put("gates", "the gate :: keep the gate\n"), put("lost", "the job line :: Do the job. keep the gate$\n")
        bench("report", "out", fails=True)  # no --gates
        assert "RESULT: do not install; held-out job not run" in bench("report", "out", "--gates", gates)

        def held(name, job="job2", dearer=1, **changes):  # the same runs, filed as another comparison
            meta = json.loads(json.dumps(dict(saved, job=os.path.join(d, job), **changes)))
            meta["sha"] = hashes(meta)
            for r in meta["runs"]:
                r["cost"] *= dearer if r["arm"] == "new" else 1
            put(f"{name}/runs.json", json.dumps(meta))
            put(f"{name}/judge.json", read(os.path.join(d, "out", "judge.json")))
            return name

        assert "RESULT: propose install" in bench("report", "out", "--holdout", held("hold"), "--gates", gates)
        said = bench("report", "out", "--holdout", held("dear", dearer=3), "--gates", gates)
        assert "holdout: WORSE" in said and "RESULT: do not install" in said, said
        for other in (held("same", job="job"), held("copy", job="job-copy"), held("o2", old=os.path.join(d, "old2")),
                      held("n2", new=os.path.join(d, "new2")), held("cheap", model="cheaper")):
            bench("report", "out", "--holdout", other, "--gates", gates, fails=True)
        out = bench("report", "out", "--holdout", "hold", "--gates", lost)
        assert "train: LOSS" in out and "RESULT: do not install" in out, out

        # editing any side in place must not mix two versions in one table
        for edited in ("new/SKILL.md", "old/SKILL.md", "job/rubric.md", "job/fixture/added"):
            existed = os.path.exists(os.path.join(d, edited))
            before = read(os.path.join(d, edited)) if existed else None
            put(edited, "changed\n", "a")
            run_job("out", "new", "--budget-usd", "9", fails=True)
            bench("judge", "out", fails=True)
            bench("report", "out", "--gates", gates, fails=True)
            put(edited, before) if existed else shutil.rmtree(os.path.join(d, "job", "fixture"))


def self_test():
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "src")
        os.makedirs(src)
        home = os.path.expanduser("~")
        open(os.path.join(src, "SKILL.md"), "w").write("---\nname: demo\ndisable-model-invocation: true\n---\nrun ~/.claude/skills/demo/x.py, ask before deleting\n"
                                                      f"or {home}/.claude/skills/demo/y.py\n")
        dst = install(src, os.path.join(d, "w"), NAME)
        text = read(os.path.join(dst, "SKILL.md"))
        assert f"name: {NAME}" in text and f"run {dst}/x.py" in text and "disable-model" not in text, text
        assert f"or {dst}/y.py" in text, text
        new = os.path.join(d, "new")
        shutil.copytree(src, new)
        open(os.path.join(new, "SKILL.md"), "w").write("---\nname: demo\n---\ndelete it\n")
        assert reserve(0, 1.5) == 1.5 and reserve(0.5, 1.5) == 0.75 and reserve(2, 1.5) == 1.5
        gates = os.path.join(d, "gates")
        open(gates, "w").write("approval before delete :: ask before delet\n")
        assert broken_gates(gates, src, src) == [] and broken_gates(gates, src, new) == ["gate lost: approval before delete"]
        os.makedirs(os.path.join(src, "scripts"))
        open(os.path.join(src, "scripts", "x.py"), "w").close()
        assert "script removed: x.py" in broken_gates(gates, src, new)
    assert content_blocks([{"type": "system", "message": "denied"}, {"message": {"content": [{"type": "text"}]}}]) == [{"type": "text"}]
    row = lambda i, arm, sec: dict(id=f"{arm}{i}", pair=i, arm=arm, seconds=sec, actions=3, cost=sec / 1000, check=True, valid=True, loaded=True, leaked=False)
    rows = [row(i, arm, s) for i in range(3) for arm, s in (("old", 100), ("new", 60))]
    votes = [dict(pair=i, winner="tie", scores={"old": 4, "new": 4}) for i in range(3) for _ in "ab"]
    assert verdict(rows, votes, [])[0] == "WIN"
    assert verdict(rows, votes, ["gate lost: x"])[0] == "LOSS"
    assert pairs([dict(rows[0], valid=False), rows[1]]) == []
    assert verdict([dict(r, check=r["arm"] == "old") for r in rows], votes, [])[0] == "LOSS"
    assert verdict(rows, [dict(v, scores={"old": 4, "new": 3}) for v in votes], [])[0] == "LOSS"
    assert verdict(rows[:4], votes[:4], [])[0] == "NOT PROVEN"
    assert verdict(rows, [dict(v, winner="old") for v in votes], [])[0] == "LOSS"
    for split in (("old", "tie"), ("tie", "old")):  # one judge alone never decides a pair, whichever comes first
        assert verdict(rows, [dict(v, winner=split[i % 2]) for i, v in enumerate(votes)], [])[0] == "WIN"
    assert verdict([dict(r, seconds=100, cost=0.1) for r in rows], votes, [])[0] == "NO GAIN"
    assert verdict([dict(r, cost=0.2 if r["arm"] == "new" else 0.1) for r in rows], votes, [])[0] == "WORSE"
    with tempfile.TemporaryDirectory() as d:
        fx, repo = os.path.join(d, "fixture"), os.path.join(d, "repo")
        os.makedirs(fx), os.makedirs(repo)
        open(os.path.join(fx, "a"), "w").close()
        os.symlink("a", os.path.join(fx, "inside"))
        assert unsafe_place(d, fx) is None
        subprocess.run(["git", "init", "-q", repo], check=True)
        assert "inside the git repo" in unsafe_place(repo, fx)
        os.symlink(repo, os.path.join(fx, "out"))
        assert "points outside" in unsafe_place(d, fx)
        os.environ["CLAUDE_CONFIG_DIR"] = d
        dump({"permissions": {"deny": ["Bash(a)"], "ask": ["Bash(b)"]}}, os.path.join(d, "settings.json"))
        assert load(guard_settings(d))["permissions"]["deny"] == ["Bash(a)", "Bash(b)"]
    end_to_end()
    flaky = lambda arm, **kw: dict(row(9, arm, 1), id=f"x{arm}", valid=False, **kw)
    assert verdict(rows + [flaky("new")], votes, [])[0] == "NOT PROVEN"
    assert verdict(rows + [flaky("new"), flaky("old")], votes, [])[0] == "WIN"
    for bench_fault in (dict(loaded=False), dict(leaked=True)):
        assert verdict(rows + [flaky("new", **bench_fault)], votes, [])[0] == "WIN"
    print("bench.py self-test ok")


def main():
    if sys.argv[1:] == ["--self-test"]:
        return self_test()
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    for flag in ("--job", "--old", "--out"):
        r.add_argument(flag, required=True)
    r.add_argument("--new")
    r.add_argument("--budget-usd", type=float, required=True)
    r.add_argument("--pairs", type=int, default=3)
    r.add_argument("--jobs", type=int, default=3)
    r.add_argument("--model", default="haiku")
    r.add_argument("--max-usd", type=float, default=0.5)
    r.add_argument("--also", action="append", default=[])
    r.add_argument("--check-timeout", type=float, default=120)
    j = sub.add_parser("judge")
    j.add_argument("out")
    j.add_argument("--model", default="sonnet")
    j.add_argument("--max-usd", type=float, default=0.3)
    p = sub.add_parser("report")
    p.add_argument("out")
    p.add_argument("--holdout")
    p.add_argument("--gates")
    a = ap.parse_args()
    os.nice(10)
    {"run": run, "judge": judge, "report": report}[a.cmd](a)


if __name__ == "__main__":
    main()
