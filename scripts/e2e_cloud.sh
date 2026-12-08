#!/usr/bin/env bash
# End-to-end test of the cloud service, as the Mac app and an agent use it:
# a "Mac" database syncs to a running server, then an MCP client reads it over
# HTTP, and share links are created, viewed and turned off.
#
#   scripts/e2e_cloud.sh <oatctl> <python-with-mcp> [server-url]
#
# Without server-url it starts Cloud/.build/debug/oat-cloud itself. With one
# (e.g. a Docker container) OAT_CLOUD_TOKEN must be that server's token.
set -euo pipefail

OATCTL=$1
PY=$2
SERVER=${3:-}
WORK=$(mktemp -d)
cleanup() { [[ -n ${PID:-} ]] && kill "$PID" 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; [[ -f $WORK/server.log ]] && cat "$WORK/server.log" >&2; exit 1; }
ok() { echo "  ok   $*"; }

if [[ -z $SERVER ]]; then
  OAT_CLOUD_TOKEN=$("$PY" -c "import secrets; print(secrets.token_urlsafe(24))")
  export OAT_CLOUD_TOKEN
  PORT=$("$PY" -c "import socket; s=socket.socket(); s.bind(('127.0.0.1',0)); print(s.getsockname()[1])")
  SERVER=http://127.0.0.1:$PORT
  OAT_DATA=$WORK/server PORT=$PORT HOST=127.0.0.1 OAT_PUBLIC_URL=$SERVER \
    "$(dirname "$0")/../Cloud/.build/debug/oat-cloud" > "$WORK/server.log" 2>&1 &
  PID=$!
fi
: "${OAT_CLOUD_TOKEN:?set OAT_CLOUD_TOKEN to the token of the server}"

for _ in $(seq 1 30); do curl -sf "$SERVER/health" > /dev/null && break; sleep 1; done
curl -sf "$SERVER/health" > /dev/null || fail "server never became healthy"
ok "server healthy at $SERVER"

export OAT_HOME=$WORK/mac
"$OATCTL" seed-demo > /dev/null

out=$(OAT_CLOUD_TOKEN=wrong-token-000000000000 "$OATCTL" sync --server "$SERVER" || true)
[[ $out == *"HTTP 401"* ]] || fail "wrong token should be refused: $out"
ok "wrong token refused"

out=$("$OATCTL" sync --server "$SERVER")
[[ $out == "Uploaded 4 meeting(s)" ]] || fail "first sync: $out"
out=$("$OATCTL" sync --server "$SERVER")
[[ $out == "Uploaded 0 meeting(s)" ]] || fail "second sync should upload nothing: $out"
ok "sync uploads 4, then nothing"

"$PY" "$(dirname "$0")/e2e_mcp.py" --http "$SERVER/mcp" --token "$OAT_CLOUD_TOKEN" --no-recordings > "$WORK/mcp.log" \
  || { cat "$WORK/mcp.log"; fail "MCP over HTTP"; }
ok "MCP over HTTP: $(grep -c '^  ok' "$WORK/mcp.log") checks"

uid=$("$OATCTL" export 1 | "$PY" -c "import sys, json; print(json.load(sys.stdin)['uid'])")
auth=(-H "Authorization: Bearer $OAT_CLOUD_TOKEN")
url=$(curl -sf -X POST "${auth[@]}" "$SERVER/v1/meetings/$uid/share" | "$PY" -c "import sys, json; print(json.load(sys.stdin)['url'])")
path=${url#*://*/}
page=$(curl -sf "$SERVER/$path") || fail "share page"
[[ $page == *"Acme discovery call"* ]] || fail "share page content"
ok "share link serves the meeting"

code() { curl -s -o /dev/null -w "%{http_code}" "$@"; }
[[ $(code -X DELETE "$SERVER/v1/meetings/$uid") == 401 ]] || fail "API without token"
[[ $(code -X DELETE "${auth[@]}" "$SERVER/v1/meetings/$uid/share") == 204 ]] || fail "unshare"
[[ $(code "$SERVER/$path") == 404 ]] || fail "unshared link still works"
[[ $(code "$SERVER/s/AAAAAAAAAAAAAAAAAAAAAA") == 404 ]] || fail "guessed link"
ok "unshare turns the link off; API needs the token"

echo "cloud e2e passed"
