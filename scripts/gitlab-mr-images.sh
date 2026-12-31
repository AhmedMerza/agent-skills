#!/usr/bin/env bash
# Screenshots in a GitLab MR description, done the one way that renders.
#
#   gitlab-mr-images.sh upload <file>...   upload, print one markdown image line per file
#   gitlab-mr-images.sh verify <mr-iid>    check every image in the MR description; exit 1 on any bad one
#
# Run from the repo: host and project come from the `origin` remote (override: GITLAB_HOST, GITLAB_PROJECT
# = group/project path or numeric id). Self-hosted on plain http? Set GITLAB_SCHEME=http.
#
# `mr-shots` is what to use for before/after screenshots; it calls `upload` here (curl, because
# `glab api -F` sends no multipart). `verify` is `mr-shots <iid> --check`.
set -euo pipefail
REMOTE=$(git remote get-url origin 2>/dev/null || true)
# git@host:group/proj.git | ssh://git@host:port/group/proj.git | http(s)://host[:port]/group/proj.git
if [[ $REMOTE =~ ^https?://([^/]+)/(.+)$ ]]; then R_HOST=${BASH_REMATCH[1]}; R_PATH=${BASH_REMATCH[2]}; R_SCHEME=${REMOTE%%://*}
elif [[ $REMOTE =~ ^ssh://[^@]+@([^:/]+)(:[0-9]+)?/(.+)$ ]]; then R_HOST=${BASH_REMATCH[1]}; R_PATH=${BASH_REMATCH[3]}
elif [[ $REMOTE =~ ^[^@]+@([^:]+):(.+)$ ]]; then R_HOST=${BASH_REMATCH[1]}; R_PATH=${BASH_REMATCH[2]}
fi
HOST=${GITLAB_HOST:-${R_HOST:-}}
PROJ_REF=${GITLAB_PROJECT:-${R_PATH%.git}}
[ -n "$HOST" ] && [ -n "$PROJ_REF" ] || { echo "no GitLab origin remote; set GITLAB_HOST and GITLAB_PROJECT" >&2; exit 2; }
TOKEN=$(glab config get token --host "$HOST")
# Keep the token off every command line (ps shows argv to all users): curl reads the header
# from a private file, python gets it from the environment.
HDR=$(mktemp); chmod 600 "$HDR"; trap 'rm -f "$HDR"' EXIT
printf 'PRIVATE-TOKEN: %s\n' "$TOKEN" > "$HDR"
export GITLAB_IMG_HDR="$HDR"
SCHEME=${GITLAB_SCHEME:-${R_SCHEME:-https}}
ENC=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$PROJ_REF")
# The rendered HTML names the numeric id, so resolve it once.
PROJ=$(curl -s --fail -H @"$HDR" "$SCHEME://$HOST/api/v4/projects/$ENC" | python3 -c 'import sys,json; print(json.load(sys.stdin)["id"])') \
  || { echo "cannot reach project $PROJ_REF on $SCHEME://$HOST (set GITLAB_SCHEME=http for a plain-http host)" >&2; exit 2; }
API="$SCHEME://$HOST/api/v4/projects/$PROJ"

case "${1:-}" in
upload)
  shift
  [ $# -gt 0 ] || { echo "usage: $0 upload <file>..." >&2; exit 2; }
  for f in "$@"; do
    # glab api -F sends no multipart and gets HTTP 400; curl does it right.
    curl -s --fail -H @"$HDR" -F "file=@$f" "$API/uploads" \
      | python3 -c 'import sys,json; print(json.load(sys.stdin)["markdown"])'
  done
  ;;
verify)
  MR=${2:?usage: $0 verify <mr-iid>}
  exec "$(dirname -- "$(readlink -f -- "$0")")/mr-shots" "$MR" --check
  ;;
*) sed -n 2,6p "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
