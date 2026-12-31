#!/usr/bin/env python3
"""Runs mr-body-check.py as the hook does: JSON on stdin, exit 2 = stopped."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

HOOK = Path(__file__).with_name("mr-body-check.py")
GOOD = "People can export.\n\n## Read this first\n- 🔴 **Before go-live:** x\n\n## Tested\nYes.\n"
LONG = GOOD + "word " * 400
FOLDED = GOOD + "<details>\n" + "word " * 400 + "\n</details>\n## Persona findings addressed\n" + "word " * 400
d = Path(tempfile.mkdtemp())
for name, text in {"good.md": GOOD, "bad.md": "## What\nStuff\n", "long.md": LONG, "folded.md": FOLDED,
                   "good.json": json.dumps({"description": GOOD}), "bad.json": json.dumps({"description": "x"})}.items():
    (d / name).write_text(text)

API = "glab api --method POST projects/1/merge_requests -F title=x "
CASES = [
    # (stopped?, command)
    (True, "glab mr create --fill"),
    (True, 'glab mr create -t x -d "## What\nstuff"'),
    (True, 'cd /x && gh pr create --title x --body "stuff"'),
    (True, "gh pr create --title x --body-file bad.md"),
    (True, "gh pr create --title x -F bad.md"),
    (True, API + "-F description=@bad.md"),
    (True, "glab api projects/1/merge_requests -X POST --input bad.json"),
    (True, API + "\\\n  -F description=@long.md"),
    (True, 'glab mr create -d "$(cat bad.md)"'),
    (True, "glab mr create -d \"$(cat <<'EOF'\n## What\nstuff\nEOF\n)\""),
    (True, f"S={d}; " + API + "-F description=@$S/bad.md"),
    (False, f"D={d}\nS=$D\n" + API + "-F \"description=@${S}/good.md\""),
    (True, "env -C /x glab mr create --fill"),
    (True, "curl -s -X POST http://h/api/v4/projects/1/merge_requests -H 'A: b' --data-binary @bad.json"),
    (True, "cat > mr.sh <<'E'\nglab mr create --fill\nE\nbash mr.sh"),
    (False, "curl -s -X POST http://h/api/v4/projects/1/merge_requests -H 'A: b' --data-binary @good.json"),
    (False, "curl -s http://h/api/v4/projects/1/merge_requests?state=opened"),
    (False, "curl -s -X POST http://h/api/v4/projects/1/merge_requests/5/notes --data body=hi"),
    (False, "gh pr create --title x --body-file good.md"),
    (False, API + "-F description=@good.md"),
    (False, "glab api projects/1/merge_requests -X POST --input good.json"),
    (False, 'glab mr create -d "$(cat good.md)"'),
    (False, 'glab mr create -d "$(cat folded.md)"'),
    (False, f"glab mr create -d \"$(cat <<'EOF'\n{GOOD}\nEOF\n)\""),
    (False, "glab mr create -d \"$(cat not-there-yet.md)\""),   # can't read it: let through
    (False, 'glab mr create -d "$BODY"'),
    (False, "MR_BODY_CHECK=off gh pr create --body x"),
    (False, "glab mr list"),
    (False, "glab mr create --help"),
    (False, "glab api projects/1/merge_requests?state=opened"),
    (False, "glab api --method POST projects/1/merge_requests/5/notes -F body=hi"),
    (False, "grep -rn 'glab mr create' ."),
    (False, "cat > doc.md <<'EOF'\nglab mr create --fill\nEOF"),
]
bad = 0
for stopped, command in CASES:
    p = subprocess.run([sys.executable, HOOK], input=json.dumps(
        {"tool_name": "Bash", "cwd": str(d), "tool_input": {"command": command}}), capture_output=True, text=True)
    if p.returncode != (2 if stopped else 0):
        bad += 1
        print(f"FAIL exit {p.returncode}, expected {'stop' if stopped else 'pass'}: {command[:90]!r} {p.stderr[:120]}")
if subprocess.run([sys.executable, HOOK], input="not json", capture_output=True, text=True).returncode:
    bad += 1
    print("FAIL: broken input must not block")
print(f"{len(CASES) + 1 - bad}/{len(CASES) + 1} passed")
sys.exit(bool(bad))
