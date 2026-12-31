#!/usr/bin/env python3
"""Claude Code PreToolUse hook (Bash): stop a PR/MR being opened with buried warnings.

Reads the hook JSON on stdin. Exit 2 blocks and tells the agent what to fix; exit 0 lets it through.
Only commands that OPEN a PR/MR are checked. If the description can't be read, it lets the command
through: a check that guesses would block good work. Test: scripts/mr-body-check-test.py
"""
import json
import os
import re
import sys

LIMIT = 250   # what the rule asks for
BLOCK = 300   # what is refused, so a rough count never blocks a description that is close

START = r"(?:^|[\n;&|(]|\bthen|\bdo)\s*(?:[A-Za-z_]\w*=\S*\s+)*(?:(?:command|builtin|env(?:\s+-C\s+\S+)?|timeout \S+)\s+)*"
CLI = re.compile(START + r"(?:glab\s+mr\s+(?:create|new)|gh\s+pr\s+(?:create|new))\b")
API = re.compile(START + r"(?:glab\s+api|curl)\b[^\n;|]*")
RUNS_SCRIPT = re.compile(r"(?:^|[\n;&|])\s*(?:ba|z)?sh\s+(?:<<|[^\s-]\S*)")
HEREDOC = re.compile(r"<<-?\s*(['\"]?)(\w+)\1[^\n]*\n.*?\n[ \t]*\2(?=\W|$)", re.S)
FILES = re.compile(
    r"(?:(?:description|body)=?@|--body-file[ =]|--data(?:-binary|-raw)?[ =][\"']?@|--input[ =]|\$\(\s*(?:cat\s+|<\s*))[\"']?([^\s\"'()<>]+)"
    r"|gh\s+pr\s+(?:create|new)\b[^;&|]*?\s-F[ =]?[\"']?([^\s\"'()<>]+)")
HEADING = re.compile(r"^\s*#{1,4}\s*\W*read this first\b", re.I | re.M)

HELP = f"""PR/MR not opened: {{why}}
Write the description in this order, in plain words:
1. First line: what changes for people, in one sentence.
2. "## Read this first": 🔴 stops something, 🟠 someone must act, 🟡 good to know. Start each with when it
   matters (before merge, after deploy, before go-live). Include known bugs, skipped checks, manual steps
   and what was not tested. Write "Nothing needs your attention." if there are none.
3. "## What changes" (small table or up to 5 bullets, then screenshots), "## Deploy", "## Tested".
4. Class names and internals inside <details>.
Keep it to {LIMIT} visible words; images, <details> and persona sections don't count.
Move warnings up, never delete them to fit. After opening, repeat the 🔴 and 🟠 items to the user.
Only for a project the user doesn't own, whose own template must be followed: put MR_BODY_CHECK=off before the command."""


def opens_mr(command):
    # Text in a heredoc is usually a file being written; it counts only when the same command runs a script.
    bare = (command if RUNS_SCRIPT.search(command) else HEREDOC.sub(" ", command)).replace("\\\n", " ")
    if CLI.search(bare):
        return not re.search(r"\s--help\b", bare)
    for m in API.finditer(bare):
        call = m.group(0)
        if re.search(r"(?:(?:-X|--method|--request)[ =]?POST|--data\S*)\b", call) and re.search(r"/merge_requests[\"']?(?:\s|\?|$)", call):
            return True
    return False


def read(path, cwd):
    path = os.path.expanduser(os.path.expandvars(path))
    with open(os.path.join(cwd, path), encoding="utf-8", errors="replace") as f:
        text = f.read(200_000)
    try:
        data = json.loads(text)
        return str(data.get("description") or data.get("body") or "") if isinstance(data, dict) else text
    except ValueError:
        return text


def fill_variables(path, command):
    """S=/tmp/x; ... @$S/mr.md  ->  /tmp/x/mr.md, for variables set in the same command."""
    values = dict(re.findall(r"(?:^|[\s;&])([A-Za-z_]\w*)=[\"']?([^\s\"';&]+)", command))
    for _ in range(3):
        path = re.sub(r"\$\{?(\w+)\}?", lambda m: values.get(m.group(1), m.group(0)), path)
    return path


def visible_words(text):
    text = re.sub(r"<!--.*?-->|<details.*?</details>|!\[[^\]]*\]\([^)]*\)|<img[^>]*>", " ", text, flags=re.S)
    text = re.sub(r"^#+[^\n]*(?:persona|first-time user)[^\n]*\n.*?(?=^#|\Z)", " ", text, flags=re.S | re.M | re.I)
    return sum(1 for w in text.split() if re.search(r"\w", w))


def check(command, cwd):
    """Return why the command must be stopped, or None."""
    if not opens_mr(command) or re.search(r"\bMR_BODY_CHECK=off\b", command):
        return None
    texts, unreadable = [], False
    for groups in FILES.findall(command):
        path = next(filter(None, groups))
        try:
            texts.append(read(fill_variables(path, command), cwd))
        except OSError:
            unreadable = True   # written by this same command, or built from a variable
    body = next((t for t in texts if HEADING.search(t)), None)
    if body is None:
        inline = HEADING.search(command.replace("\\n", "\n"))
        if inline:
            text = command.replace("\\n", "\n")
            end = re.search(r"\n[ \t]*(?:EOF|EOT|MD|E|BODY)\b", text[inline.start():])
            body = text[inline.start():inline.start() + end.start()] if end else text[inline.start():]
        elif unreadable or (not texts and re.search(r"(?:description|body|-d|-b)[ =]+[\"']?\$\{?\w", command)):
            return None
        else:
            return 'the description has no "Read this first" section.'
    words = visible_words(body)
    return f"the description has about {words} visible words." if words > BLOCK else None


def main():
    try:
        data = json.load(sys.stdin)
        why = check(data["tool_input"]["command"], data.get("cwd") or os.getcwd())
    except Exception:   # never break the shell because of this check
        return 0
    if why:
        print(HELP.format(why=why), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
