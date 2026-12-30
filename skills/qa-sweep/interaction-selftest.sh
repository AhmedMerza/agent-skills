#!/usr/bin/env bash
# Proves interaction-probe.js fails the bad pages and passes the good one. Needs agent-browser and python3.
set -euo pipefail
DIR=$(cd "$(dirname "$0")" && pwd); ID=ia-selftest-$$; S=$ID; LOG=$(mktemp)
python3 -I -u - "$DIR" >"$LOG" 2>/dev/null <<'PY' & SRV=$!
import functools, sys, time
from http.server import SimpleHTTPRequestHandler as H, ThreadingHTTPServer
class Slow(H):
    def do_GET(self):
        if self.path.endswith('&wait'): time.sleep(2)
        super().do_GET()
s = ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Slow, directory=sys.argv[1]))
print('port', s.server_port); s.serve_forever()
PY
trap 'kill $SRV; for g in fast late form; do agent-browser --session "$ID-$g" close >/dev/null 2>&1 || true; done; rm -f "$LOG"' EXIT
for _ in $(seq 50); do PORT=$(sed -nE 's/.*port ([0-9]+).*/\1/p' "$LOG"); [[ -n $PORT ]] && break; sleep 0.1; done
ab() { agent-browser --session "$S" "$@"; }
fail=0
expect() { # name, JSON, python condition on d
  if python3 -I -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(not eval(sys.argv[2]))' "$2" "$3"
  then echo "ok   $1"; else echo "FAIL $1: $2"; fail=1; fi; }
page() { ab open "http://127.0.0.1:$PORT/interaction-selftest.html?mode=$1" >/dev/null; ab eval "$(cat "$DIR/interaction-probe.js")" >/dev/null; }
list() { page "$1"; ab eval "__ia.start('#rows', '${2-?rows}')" >/dev/null; ab click '#search' >/dev/null; ab keyboard type a >/dev/null; ab eval '__ia.stop()'; }
form() { page "$1"; ab eval "document.querySelector('#save').click(); __ia.form('form')"; }
# Three browsers side by side: few enough not to disturb each other's timings
fast() { S=$ID-fast
  expect 'good list passes'            "$(list good)"        'd["pass"] and d["requests"] == 1'
  expect 'frozen list fails'           "$(list freeze)"      'not d["pass"] and d["worstFreezeMs"] > 800'; return $fail; }
late() { S=$ID-late
  expect 'late rows fail, no freeze'   "$(list slow)"        'not d["pass"] and d["worstFreezeMs"] <= 200 and d["firstRowsMs"] > 1000'
  expect 'skeleton is not rows'        "$(list skeleton '')" 'not d["pass"] and d["requests"] == 1 and d["firstRowsMs"] > 1000'; return $fail; }
forms() { S=$ID-form
  expect 'good form passes'            "$(form good)"        'd["pass"] and d["firstWrong"] == "name"'
  expect 'form without focus fails'    "$(form nofocus)"     'not d["pass"] and not d["focused"]'
  expect 'field under a header fails'  "$(form covered)"     'not d["pass"] and d["focused"] and not d["onScreen"]'; return $fail; }
fast & A=$!; late & B=$!; forms & C=$!
wait $A || fail=1; wait $B || fail=1; wait $C || fail=1
exit $fail
