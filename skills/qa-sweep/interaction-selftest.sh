#!/usr/bin/env bash
# Proves interaction-probe.js fails the bad pages and passes the good one. Needs agent-browser and python3.
set -euo pipefail
DIR=$(cd "$(dirname "$0")" && pwd); S=ia-selftest-$$; LOG=$(mktemp)
python3 -I -u -m http.server 0 --bind 127.0.0.1 --directory "$DIR" >"$LOG" 2>&1 & SRV=$!
trap 'kill $SRV; agent-browser --session "$S" close >/dev/null 2>&1 || true; rm -f "$LOG"' EXIT
for _ in $(seq 50); do PORT=$(sed -nE 's/.*port ([0-9]+).*/\1/p' "$LOG"); [[ -n $PORT ]] && break; sleep 0.1; done
ab() { agent-browser --session "$S" "$@"; }
fail=0
expect() { # name, JSON, python condition on d
  if python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(not eval(sys.argv[2]))' "$2" "$3"
  then echo "ok   $1"; else echo "FAIL $1: $2"; fail=1; fi; }
page() { ab open "http://127.0.0.1:$PORT/interaction-selftest.html?mode=$1" >/dev/null; ab eval "$(cat "$DIR/interaction-probe.js")" >/dev/null; }
list() { page "$1"; ab eval "__ia.start('#rows', '?rows')" >/dev/null; ab click '#search' >/dev/null; ab keyboard type a >/dev/null; ab eval '__ia.stop()'; }
form() { page "$1"; ab eval "document.querySelector('#save').click(); __ia.form('form')"; }
expect 'good list passes'            "$(list good)"    'd["pass"] and d["requests"] == 1'
expect 'frozen list fails'           "$(list freeze)"  'not d["pass"] and d["worstFreezeMs"] > 800'
expect 'late rows fail, no freeze'   "$(list slow)"    'not d["pass"] and d["worstFreezeMs"] <= 200 and d["firstRowsMs"] > 1000'
expect 'good form passes'            "$(form good)"    'd["pass"] and d["firstWrong"] == "name"'
expect 'form without focus fails'    "$(form nofocus)" 'not d["pass"] and not d["focused"]'
expect 'field under a header fails'  "$(form covered)" 'not d["pass"] and d["focused"] and not d["onScreen"]'
exit $fail
