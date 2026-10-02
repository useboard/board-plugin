#!/bin/sh
# Tests for shared/hook.sh and install.sh. Everything runs against a fake HOME, stub apps on
# PATH and a stub board; nothing outside the test root is touched, and no real app is run.
#
#   MYBOARD_TEST_ROOT=<dir> sh test/install-test.sh     (default: a new temporary directory)
#   MYBOARD_TEST_SHELL=dash ...                          run install.sh with dash instead of sh
#
# The stub board listens on 127.0.0.1:4297; 127.0.0.1:4296 must have nothing listening.
# A passing run deletes its own files; a failing run keeps them and says where.
set -u
LC_ALL=C
export LC_ALL

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
ROOT=${MYBOARD_TEST_ROOT:-$(mktemp -d "${TMPDIR:-/tmp}/myboard-test.XXXXXX")}
RUN=$ROOT/run-$(date +%Y%m%d-%H%M%S)-$$
PORT=4297
DOWN=4296
TOKEN=mbtest_c3_$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
ORIGIN=$(cat "$REPO/ORIGIN")
INSTALL=$REPO/install.sh
HOOK=$REPO/shared/hook.sh
ISH=${MYBOARD_TEST_SHELL:-sh}
PASSED=0
FAILED=0

mkdir -p "$RUN" || exit 1

pass() { PASSED=$((PASSED + 1)); printf 'ok    %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL  %s\n' "$1"; }
check() {
  what=$1
  shift
  if "$@"; then pass "$what"; else fail "$what"; fi
}
has() { case $1 in *"$2"*) return 0 ;; esac; return 1; }
hasnt() { ! has "$1" "$2"; }
lines() { grep -c -x -F -- "$2" "$1" 2>/dev/null; }
mode() { ls -ld "$1" | cut -c1-10; }
section() { printf '\n== %s\n' "$1"; }
one_line() { [ -n "$1" ] && [ "$(printf '%s\n' "$1" | wc -l | tr -d ' ')" = 1 ]; }

# ------------------------------------------------------------------------------- stub board
cat > "$RUN/board.js" <<'EOF'
// The stub board: /json/... answers a JSON object (after leading blanks), /text/... HTML,
// /err/... HTTP 500 with a JSON body, /slow/... nothing for 8 s. Logs one line per request
// and keeps the last request body in lastbody.
const http = require('http')
const fs = require('fs')
const [port, dir] = process.argv.slice(2)
http.createServer((req, res) => {
  const chunks = []
  req.on('data', (c) => chunks.push(c))
  req.on('end', () => {
    const body = Buffer.concat(chunks)
    fs.writeFileSync(`${dir}/lastbody`, body)
    fs.appendFileSync(`${dir}/board.log`, JSON.stringify({
      method: req.method, url: req.url, auth: req.headers.authorization ?? null, type: req.headers['content-type'] ?? null,
    }) + '\n')
    const route = req.url.split('/')[1]
    if (route === 'json') {
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end(' \n {"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"stub ok"}}')
    } else if (route === 'text') {
      res.writeHead(200, { 'content-type': 'text/html' })
      res.end('<html>not json</html>')
    } else if (route === 'err') {
      res.writeHead(500, { 'content-type': 'application/json' })
      res.end('{"error":"boom"}')
    } else if (route === 'slow') {
      setTimeout(() => res.end('{"late":true}'), 8000)
    } else {
      res.writeHead(404)
      res.end()
    }
  })
}).listen(Number(port), '127.0.0.1')
EOF

BOARD_PID=
stop_board() {
  [ -n "$BOARD_PID" ] || return 0
  kill "$BOARD_PID" 2>/dev/null
  wait "$BOARD_PID" 2>/dev/null
  BOARD_PID=
}
trap stop_board EXIT

if curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$PORT/"; then
  echo "port $PORT is already in use; stop that server first" >&2
  exit 1
fi
if curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$DOWN/"; then
  echo "port $DOWN must have nothing listening" >&2
  exit 1
fi
node "$RUN/board.js" "$PORT" "$RUN" >/dev/null 2>&1 &
BOARD_PID=$!
up=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do
  if curl -s -o /dev/null "http://127.0.0.1:$PORT/"; then up=1; break; fi
  sleep 0.1
done
[ "$up" = 1 ] || { echo "the stub board did not start" >&2; exit 1; }
: > "$RUN/board.log"

# ---------------------------------------------------------------------------------- hook.sh
section "hook.sh"
HH=$RUN/hook-home
mkdir -p "$HH/.myboard"
(umask 077; printf '{"origin":"http://127.0.0.1:%s/json/","token":"%s"}\n' "$PORT" "$TOKEN" > "$HH/.myboard/credentials")
SEEN=$RUN/everything-printed

# hook SHELL HOME ORIGIN-OVERRIDE EVENT CLIENT < payload: run hook.sh in a clean environment
hook() {
  hsh=$1 hhome=$2 horigin=$3
  shift 3
  if [ -n "$horigin" ]; then
    env -i PATH=/usr/bin:/bin HOME="$hhome" MYBOARD_ORIGIN="$horigin" "$hsh" "$HOOK" "$@" > "$RUN/h.out" 2> "$RUN/h.err"
  else
    env -i PATH=/usr/bin:/bin HOME="$hhome" "$hsh" "$HOOK" "$@" > "$RUN/h.out" 2> "$RUN/h.err"
  fi
  CODE=$?
  OUT=$(cat "$RUN/h.out")
  ERR=$(cat "$RUN/h.err")
  cat "$RUN/h.out" "$RUN/h.err" >> "$SEEN"
}

printf '{"prompt":"fix the login bug","session_id":"s-1","cwd":"/work/app"}' > "$RUN/payload.json"
for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  hook "$hsh" "$HH" "" prompt cursor < "$RUN/payload.json"
  last=$(tail -n 1 "$RUN/board.log")
  check "[$hsh] a JSON answer passes through" has "$OUT" '"additionalContext":"stub ok"'
  check "[$hsh] exits 0" test "$CODE" -eq 0
  check "[$hsh] POSTs to <origin>/api/agents/hook?event=prompt&client=cursor" \
    has "$last" '"method":"POST","url":"/json/api/agents/hook?event=prompt&client=cursor"'
  check "[$hsh] sends the bearer token" has "$last" "\"auth\":\"Bearer $TOKEN\""
  check "[$hsh] sends content-type application/json" has "$last" '"type":"application/json"'
  check "[$hsh] sends the payload unchanged" cmp -s "$RUN/lastbody" "$RUN/payload.json"
  check "[$hsh] prints nothing on stderr" test -z "$ERR"
done

hook /bin/sh "$HH" "" session-start codex < /dev/null
check "an empty payload is sent as {}" test "$(cat "$RUN/lastbody")" = '{}'

hook /bin/sh "$HH" "http://127.0.0.1:$PORT/text" stop cursor < "$RUN/payload.json"
check "a non-JSON answer prints {}" test "$OUT" = '{}'
check "... exits 0, with one line on stderr" sh -c '[ "$1" -eq 0 ]' sh "$CODE"
check "... the stderr line is one line" one_line "$ERR"
check "MYBOARD_ORIGIN overrides the origin but the token still comes from the file" \
  has "$(tail -n 1 "$RUN/board.log")" "\"url\":\"/text/api/agents/hook?event=stop&client=cursor\",\"auth\":\"Bearer $TOKEN\""

hook /bin/sh "$HH" "http://127.0.0.1:$PORT/err" stop hermes < "$RUN/payload.json"
check "an HTTP 500 answer, even a JSON one, prints {}" test "$OUT" = '{}'
check "... exits 0" test "$CODE" -eq 0

hook /bin/sh "$HH" "http://127.0.0.1:$DOWN" prompt gemini < "$RUN/payload.json"
check "a board that is down prints {}" test "$OUT" = '{}'
check "... exits 0" test "$CODE" -eq 0
check "... and says so in one stderr line" one_line "$ERR"

start=$(date +%s)
hook /bin/sh "$HH" "http://127.0.0.1:$PORT/slow" prompt antigravity < "$RUN/payload.json"
took=$(($(date +%s) - start))
check "a board that does not answer prints {} after the 5 s limit (took ${took}s)" \
  sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ] && [ "$3" -le 7 ]' sh "$OUT" "$CODE" "$took"

before=$(wc -l < "$RUN/board.log")
{ printf '{"prompt":"'; head -c 300000 /dev/zero | tr '\0' 'a'; printf '"}'; } > "$RUN/big.json"
hook /bin/sh "$HH" "" prompt cursor < "$RUN/big.json"
check "a payload over 256 KB is not sent: {} and exit 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... and nothing reached the board" test "$(wc -l < "$RUN/board.log")" -eq "$before"

mkdir -p "$RUN/no-credentials"
hook /bin/sh "$RUN/no-credentials" "" prompt cursor < "$RUN/payload.json"
check "no credentials file prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... with one stderr line" one_line "$ERR"

hook /bin/sh "$HH" "" explode cursor < "$RUN/payload.json"
check "an unknown event prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
hook /bin/sh "$HH" "" prompt notepad < "$RUN/payload.json"
check "an unknown client prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"

check "the token never appeared on stdout or stderr" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$SEEN"

# ------------------------------------------------------------------------------- install.sh
section "install.sh (run with $ISH)"
STUBS=$RUN/bin
mkdir -p "$STUBS"
cat > "$STUBS/claude" <<'EOF'
#!/bin/sh
# Stub claude: logs its argv and keeps marketplaces and plugins in $STUB_STATE.
printf 'claude %s\n' "$*" >> "$STUB_LOG"
mkdir -p "$STUB_STATE"
touch "$STUB_STATE/marketplaces" "$STUB_STATE/plugins"
list() {
  printf '['
  sep=
  while IFS= read -r v; do
    [ -n "$v" ] || continue
    printf '%s\n  {\n    "%s": "%s",\n    "scope": "user"\n  }' "$sep" "$1" "$v"
    sep=,
  done < "$2"
  printf '\n]\n'
}
drop() { grep -v -x -F "$1" "$2" > "$2.tmp"; mv "$2.tmp" "$2"; }
case "$*" in
  "plugin marketplace list --json") list name "$STUB_STATE/marketplaces" ;;
  "plugin list --json") list id "$STUB_STATE/plugins" ;;
  "plugin marketplace add "*)
    grep -q -x myboard "$STUB_STATE/marketplaces" || echo myboard >> "$STUB_STATE/marketplaces"
    echo "Successfully added marketplace: myboard" ;;
  "plugin install "*" --scope user")
    grep -q -x -F "$3" "$STUB_STATE/plugins" || echo "$3" >> "$STUB_STATE/plugins"
    echo "Successfully installed plugin: $3" ;;
  "plugin uninstall "*" --scope user") drop "$3" "$STUB_STATE/plugins"; echo "Successfully uninstalled plugin: $3" ;;
  "plugin marketplace remove "*) drop "$4" "$STUB_STATE/marketplaces"; echo "Successfully removed marketplace: $4" ;;
  *) echo "stub claude: unexpected: $*" >&2; exit 2 ;;
esac
EOF
for app in codex hermes; do
  printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >> "$STUB_LOG"\n' "$app" > "$STUBS/$app"
done
chmod +x "$STUBS/claude" "$STUBS/codex" "$STUBS/hermes"

# inst HOME-NAME ARGS...: run install.sh against fake home homes/HOME-NAME, with the stubs
inst() {
  iname=$1
  shift
  mkdir -p "$RUN/homes/$iname"
  env -i PATH="$STUBS:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$RUN/homes/$iname" \
    STUB_LOG="$RUN/stub-$iname.log" STUB_STATE="$RUN/stub-$iname" ${TTY_ANSWER:+MYBOARD_TTY="$TTY_ANSWER"} \
    "$ISH" "$INSTALL" "$@" > "$RUN/i.out" 2>&1
  CODE=$?
  OUT=$(cat "$RUN/i.out")
  printf '%s\n' "$OUT" >> "$SEEN.install"
}
snapshot() { (cd "$1" && find . -print | sort | while IFS= read -r f; do [ -f "$f" ] && cksum < "$f"; echo "$f"; done); }
TTY_ANSWER=

inst cloud --yes --token "$TOKEN" --marketplace "$REPO" --only claude-code,codex,hermes
M=$RUN/homes/cloud/.myboard
printf '%s\n' "$OUT" > "$RUN/cloud-first-run.txt"
check "cloud: exits 0" test "$CODE" -eq 0
check "cloud: credentials are mode 600" test "$(mode "$M/credentials")" = "-rw-------"
check "cloud: credentials hold the stamped origin and the token" \
  test "$(cat "$M/credentials")" = "{\"origin\":\"$ORIGIN\",\"token\":\"$TOKEN\"}"
check "cloud: hook.sh installed and executable" test -x "$M/hook.sh"
check "cloud: hook.sh is shared/hook.sh" cmp -s "$M/hook.sh" "$HOOK"
check "cloud: claude got marketplace add <marketplace>" test "$(lines "$RUN/stub-cloud.log" "claude plugin marketplace add $REPO")" = 1
check "cloud: claude got plugin install myboard@myboard --scope user" \
  test "$(lines "$RUN/stub-cloud.log" "claude plugin install myboard@myboard --scope user")" = 1
check "cloud: says the next step is /mcp -> Authenticate" has "$OUT" "/mcp → plugin:myboard:myboard → Authenticate"
check "cloud: the table shows codex detected, installer coming" sh -c 'printf "%s\n" "$1" | grep -E -q "^codex +yes .*coming"' sh "$OUT"
check "cloud: the table shows hermes detected, installer coming" sh -c 'printf "%s\n" "$1" | grep -E -q "^hermes +yes .*coming"' sh "$OUT"
check "cloud: the table shows cursor not selected" sh -c 'printf "%s\n" "$1" | grep -E -q "^cursor +- "' sh "$OUT"

inst cloud --yes --token "$TOKEN" --marketplace "$REPO" --only claude-code,codex,hermes
check "again: exits 0" test "$CODE" -eq 0
check "again: no second marketplace add" test "$(lines "$RUN/stub-cloud.log" "claude plugin marketplace add $REPO")" = 1
check "again: no second plugin install" test "$(lines "$RUN/stub-cloud.log" "claude plugin install myboard@myboard --scope user")" = 1
check "again: says it is already installed" has "$OUT" "already installed"

inst local --yes --local --token "$TOKEN" --marketplace "$REPO" --only claude-code
check "local: exits 0" test "$CODE" -eq 0
check "local: claude got plugin install myboard-local@myboard --scope user" \
  test "$(lines "$RUN/stub-local.log" "claude plugin install myboard-local@myboard --scope user")" = 1
check "local: credentials hold http://127.0.0.1:4137" \
  test "$(cat "$RUN/homes/local/.myboard/credentials")" = "{\"origin\":\"http://127.0.0.1:4137\",\"token\":\"$TOKEN\"}"
check "local: says the token file is used, with no Authenticate step" has "$OUT" "no Authenticate step"

inst fresh-dry --dry-run --token "$TOKEN" --marketplace "$REPO"
check "dry run: exits 0" test "$CODE" -eq 0
check "dry run: writes nothing under HOME" test -z "$(find "$RUN/homes/fresh-dry" -mindepth 1 -print)"
check "dry run: claude got no add or install" sh -c '! grep -E -q "marketplace add|plugin install" "$1"' sh "$RUN/stub-fresh-dry.log"
check "dry run: prints what it would do" has "$OUT" "would"

before=$(snapshot "$RUN/homes/cloud")
inst cloud --dry-run --uninstall
check "dry run uninstall: exits 0" test "$CODE" -eq 0
check "dry run uninstall: changes nothing" test "$before" = "$(snapshot "$RUN/homes/cloud")"
check "dry run uninstall: claude got no uninstall" sh -c '! grep -E -q "plugin uninstall|marketplace remove" "$1"' sh "$RUN/stub-cloud.log"

inst cloud --yes --uninstall
check "uninstall: exits 0" test "$CODE" -eq 0
check "uninstall: claude got plugin uninstall myboard@myboard" \
  test "$(lines "$RUN/stub-cloud.log" "claude plugin uninstall myboard@myboard --scope user")" = 1
check "uninstall: claude got marketplace remove myboard" test "$(lines "$RUN/stub-cloud.log" "claude plugin marketplace remove myboard")" = 1
check "uninstall: ~/.myboard, which it created, is gone" test ! -e "$M"
inst cloud --yes --uninstall
check "uninstall again: exits 0 with nothing to do" sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "nothing to uninstall"' sh "$CODE" "$OUT"

R=$RUN/homes/restore/.myboard
mkdir -p "$R"
(umask 077; printf '{"origin":"http://old.example","token":"old-token"}\n' > "$R/credentials")
inst restore --yes --token "$TOKEN" --marketplace "$REPO" --only claude-code
check "restore: the credentials it replaced were backed up" \
  sh -c 'for b in "$1"/credentials.*.bak; do grep -q old-token "$b" && exit 0; done; exit 1' sh "$R"
inst restore --yes --uninstall
check "restore: uninstall puts the old credentials back" grep -q '"token":"old-token"' "$R/credentials"
check "restore: and leaves no .bak, hook.sh or record behind" test "$(ls -A "$R")" = credentials

inst refuse1 --yes --origin board.example.com --token "$TOKEN"
check "refuses an origin without a scheme" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "http:// or https://"' sh "$CODE" "$OUT"
inst refuse2 --yes --token "bad token with spaces" --marketplace "$REPO"
check "refuses a malformed token, without printing it" sh -c '[ "$1" -ne 0 ] && ! printf "%s" "$2" | grep -q "bad token"' sh "$CODE" "$OUT"
inst refuse3 --yes --only cursor,notepad
check "refuses an unknown app in --only" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q notepad' sh "$CODE" "$OUT"
TTY_ANSWER=$RUN/no-such-tty
inst refuse4 --token "$TOKEN" --marketplace "$REPO"
check "without --yes and no terminal: refuses and writes nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--yes" && [ -z "$(find "$3" -mindepth 1 -print)" ]' sh "$CODE" "$OUT" "$RUN/homes/refuse4"
printf 'y\n' > "$RUN/answer-yes"
TTY_ANSWER=$RUN/answer-yes
inst confirmed --token "$TOKEN" --marketplace "$REPO" --only claude-code
check "answering y at the prompt proceeds" sh -c '[ "$1" -eq 0 ] && [ -f "$2" ]' sh "$CODE" "$RUN/homes/confirmed/.myboard/credentials"
TTY_ANSWER=
check "the token never appeared in the installer's output" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$SEEN.install"

# ------------------------------------------------------------------------ install.sh helpers
section "install.sh helpers"
LIBBIN=$RUN/libbin
mkdir -p "$LIBBIN"
for tool in node python3; do
  if command -v "$tool" > /dev/null 2>&1; then ln -s "$(command -v "$tool")" "$LIBBIN/$tool"; fi
done

# lib SNIPPET: run SNIPPET with install.sh's functions loaded, in fake home homes/lib
lib() {
  env -i PATH="$LIBBIN:/usr/bin:/bin" HOME="$RUN/homes/lib" MYBOARD_INSTALL_LIB=1 \
    ${BACKEND:+MYBOARD_JSON_BACKEND="$BACKEND"} F="${F:-}" "$ISH" -c ". \"\$0\" && $1" "$INSTALL" > "$RUN/l.out" 2>&1
  CODE=$?
  OUT=$(cat "$RUN/l.out")
}

PATCH='{"a":{"c":"é"},"list":[1,2],"new":true}'
cat > "$RUN/merged.expected" <<'EOF'
{
  "a": {
    "b": 1,
    "c": "é"
  },
  "list": [
    1,
    2
  ],
  "keep": "yes",
  "new": true
}
EOF
for BACKEND in node python3 osascript; do
  case $BACKEND in
    node) available=$(command -v node) ;;
    python3) available=$(python3 -c 'import json' 2>/dev/null && command -v python3) ;;
    osascript) available=$([ "$(uname -s)" = Darwin ] && command -v osascript) ;;
  esac
  if [ -z "$available" ]; then
    printf 'skip  merge_json with %s: not available here\n' "$BACKEND"
    continue
  fi
  F=$RUN/merge-$BACKEND.json
  printf '{\n  "a": {\n    "b": 1\n  },\n  "list": [\n    1\n  ],\n  "keep": "yes"\n}\n' > "$F"
  lib "merge_json \"\$F\" '$PATCH' test"
  check "merge_json ($BACKEND): deep-merges objects, adds new array items once, keeps the rest" cmp -s "$F" "$RUN/merged.expected"
  check "merge_json ($BACKEND): backs up the file it edited" sh -c 'ls "$1".*.bak > /dev/null 2>&1' sh "$F"
  lib "merge_json \"\$F\" '$PATCH' test"
  check "merge_json ($BACKEND): merging again changes nothing" cmp -s "$F" "$RUN/merged.expected"
  F=$RUN/new-$BACKEND/settings.json
  lib "merge_json \"\$F\" '{\"x\":[\"y\"]}' test"
  check "merge_json ($BACKEND): creates a missing file" test "$(tr -d ' \n' < "$F")" = '{"x":["y"]}'
done
BACKEND=
F=

# The automatic choice: node, else python3 if it answers within 3 s, else osascript on macOS.
if [ -e /usr/bin/node ] || [ -e /bin/node ]; then
  printf 'skip  json_backend choice: a system node is on the base PATH\n'
else
  lib "json_backend"
  check "json_backend: node first, when it is there" test "$OUT" = node
  if [ -e "$LIBBIN/python3" ]; then
    mkdir -p "$RUN/py-only" && ln -s "$LIBBIN/python3" "$RUN/py-only/python3"
    LIBBIN_SAVED=$LIBBIN
    LIBBIN=$RUN/py-only
    lib "json_backend"
    check "json_backend: python3 when there is no node" test "$OUT" = python3
    LIBBIN=$LIBBIN_SAVED
  fi
  if [ "$(uname -s)" = Darwin ]; then
    mkdir -p "$RUN/py-hangs"
    printf '#!/bin/sh\nexec sleep 20\n' > "$RUN/py-hangs/python3"
    chmod +x "$RUN/py-hangs/python3"
    LIBBIN_SAVED=$LIBBIN
    LIBBIN=$RUN/py-hangs
    start=$(date +%s)
    lib "json_backend"
    took=$(($(date +%s) - start))
    LIBBIN=$LIBBIN_SAVED
    check "json_backend: a python3 that hangs (an install prompt) is given up after 3 s, then osascript (took ${took}s)" \
      sh -c '[ "$1" = osascript ] && [ "$2" -le 6 ]' sh "$OUT" "$took"
  fi
fi

F=$RUN/config.yaml
printf 'model: x' > "$F"
lib "marker_block \"\$F\" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp: one' test"
check "marker_block: appends a block, on a new line" \
  test "$(cat "$F")" = "$(printf 'model: x\n# >>> myboard >>>\nmcp: one\n# <<< myboard <<<')"
lib "marker_block \"\$F\" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp: two' test"
check "marker_block: replaces the block in place" \
  test "$(cat "$F")" = "$(printf 'model: x\n# >>> myboard >>>\nmcp: two\n# <<< myboard <<<')"

lib "hook_command prompt cursor"
check "hook_command: quotes the installed hook path" test "$OUT" = "'$RUN/homes/lib/.myboard/hook.sh' prompt cursor"

# ------------------------------------------------------------------------------------- done
stop_board
printf '\n%s passed, %s failed\n' "$PASSED" "$FAILED"
if [ "$FAILED" -gt 0 ]; then
  printf 'kept %s for inspection\n' "$RUN"
  exit 1
fi
rm -rf "$RUN"
