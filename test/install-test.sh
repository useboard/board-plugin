#!/bin/sh
# Tests for shared/hook.sh and install.sh. Everything runs against fake HOMEs, stub apps on PATH
# and a stub board; nothing outside the test root is touched, and no real app is run.
#
#   BOARD_TEST_ROOT=<dir> sh test/install-test.sh     (default: a new temporary directory)
#   BOARD_TEST_SHELL=dash ...                          run install.sh with dash instead of sh
#
# The stub board listens on 127.0.0.1:4297; 127.0.0.1:4296 must have nothing listening.
# A passing run deletes its own files; a failing run keeps them and says where.
set -u
LC_ALL=C
export LC_ALL

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
ROOT=${BOARD_TEST_ROOT:-$(mktemp -d "${TMPDIR:-/tmp}/board-test.XXXXXX")}
RUN=$ROOT/run-$(date +%Y%m%d-%H%M%S)-$$
PORT=4297
DOWN=4296
TOKEN=mbtest_c3_$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
ORIGIN=$(cat "$REPO/ORIGIN")
# x-board-client: every config the installer writes sends package.json's version
VERSION=$(sed -n 's/^  "version": "\(.*\)",$/\1/p' "$REPO/package.json")
INSTALL=$REPO/install.sh
# The board marketplace in this repo, as --marketplace takes a folder
MKT=$REPO/marketplaces/board
HOOK=$REPO/shared/hook.sh
ISH=${BOARD_TEST_SHELL:-sh}
TAB=$(printf '\t')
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
# in_next OUTPUT PATTERN: a line of the installer's final "Next:" block matches the grep PATTERN
in_next() { printf '%s\n' "$1" | sed -n '/^Next:$/,$p' | grep -q -- "$2"; }
lines() { grep -c -x -F -- "$2" "$1" 2>/dev/null; }
mode() { ls -ld "$1" | cut -c1-10; }
section() { printf '\n== %s\n' "$1"; }
one_line() { [ -n "$1" ] && [ "$(printf '%s\n' "$1" | wc -l | tr -d ' ')" = 1 ]; }
# jtrue FILE EXPRESSION [ARG...]: the JavaScript EXPRESSION is true of the JSON in FILE (as d);
# the ARGs are process.argv[3...]
jtrue() { node -e 'const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); process.exit(eval(process.argv[2]) ? 0 : 1)' "$@" 2>/dev/null; }

# ------------------------------------------------------------------------------- stub board
cat > "$RUN/board.js" <<'EOF'
// The stub board: /json/ answers a JSON object (after leading blanks), /health/board the Board Mac
// app's health and /health/old an older app's, /text/ HTML, /err/
// HTTP 500 with a JSON body, /empty/ 204, /slow/ nothing for 8 s, /slow6/ a JSON object after
// 6 s, /big/ a JSON object of 100 KB. Logs one line per request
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
      client: req.headers['x-board-client'] ?? null,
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
    } else if (route === 'health') {
      // The Mac app's /api/health: a Board one (1.1.0 and later) says which product it is.
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end(req.url === '/health/board' ? '{"ok":true,"product":"board","version":"1.1.0"}' : '{"ok":true}')
    } else if (route === 'empty') {
      res.writeHead(204)
      res.end()
    } else if (route === 'big') {
      res.writeHead(200, { 'content-type': 'application/json' })
      res.end(JSON.stringify({ hookSpecificOutput: { hookEventName: 'UserPromptSubmit', additionalContext: 'b'.repeat(100000) } }))
    } else if (route === 'slow6') {
      setTimeout(() => {
        res.writeHead(200, { 'content-type': 'application/json' })
        res.end('{"late":"6s"}')
      }, 6000)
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
mkdir -p "$HH/.board"
(umask 077; printf '{"origin":"http://127.0.0.1:%s/json/","token":"%s"}\n' "$PORT" "$TOKEN" > "$HH/.board/credentials")
SEEN=$RUN/everything-printed
HOOKPATH=/usr/bin:/bin

# hook SHELL HOME ORIGIN-OVERRIDE EVENT CLIENT < payload: run hook.sh in a clean environment
hook() {
  hsh=$1 hhome=$2 horigin=$3
  shift 3
  if [ -n "$horigin" ]; then
    env -i PATH="$HOOKPATH" HOME="$hhome" BOARD_ORIGIN="$horigin" "$hsh" "$HOOK" "$@" > "$RUN/h.out" 2> "$RUN/h.err"
  else
    env -i PATH="$HOOKPATH" HOME="$hhome" "$hsh" "$HOOK" "$@" > "$RUN/h.out" 2> "$RUN/h.err"
  fi
  CODE=$?
  OUT=$(cat "$RUN/h.out")
  ERR=$(cat "$RUN/h.err")
  cat "$RUN/h.out" "$RUN/h.err" >> "$SEEN"
}

printf '{"prompt":"fix the login bug","session_id":"s-1","cwd":"/work/app"}\n\n' > "$RUN/payload.json"
for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  hook "$hsh" "$HH" "" prompt cursor < "$RUN/payload.json"
  last=$(tail -n 1 "$RUN/board.log")
  check "[$hsh] a JSON answer passes through" has "$OUT" '"additionalContext":"stub ok"'
  check "[$hsh] exits 0" test "$CODE" -eq 0
  check "[$hsh] POSTs to <origin>/api/agents/hook?event=prompt&client=cursor" \
    has "$last" '"method":"POST","url":"/json/api/agents/hook?event=prompt&client=cursor"'
  check "[$hsh] sends the bearer token" has "$last" "\"auth\":\"Bearer $TOKEN\""
  check "[$hsh] sends x-board-client: the plugin version, so the board answers in Board's words" \
    has "$last" "\"client\":\"$(node -p 'require(process.argv[1]).version' "$REPO/package.json")\""
  check "[$hsh] sends content-type application/json" has "$last" '"type":"application/json"'
  check "[$hsh] sends the payload byte for byte, trailing newlines too" cmp -s "$RUN/lastbody" "$RUN/payload.json"
  check "[$hsh] prints nothing on stderr" test -z "$ERR"
done

hook /bin/sh "$HH" "" session-start codex < /dev/null
check "an empty payload is sent as {}" test "$(cat "$RUN/lastbody")" = '{}'

hook /bin/sh "$HH" "http://127.0.0.1:$PORT/text" stop cursor < "$RUN/payload.json"
check "a non-JSON answer prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... and says why in one stderr line" one_line "$ERR"
check "BOARD_ORIGIN overrides the origin but the token still comes from the file" \
  has "$(tail -n 1 "$RUN/board.log")" "\"url\":\"/text/api/agents/hook?event=stop&client=cursor\",\"auth\":\"Bearer $TOKEN\""

hook /bin/sh "$HH" "http://127.0.0.1:$PORT/err" stop hermes < "$RUN/payload.json"
check "an HTTP 500 answer, even a JSON one, prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"

hook /bin/sh "$HH" "http://127.0.0.1:$PORT/empty" stop cursor < "$RUN/payload.json"
check "an empty 204 answer prints {} quietly" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ] && [ -z "$3" ]' sh "$OUT" "$CODE" "$ERR"

hook /bin/sh "$HH" "http://127.0.0.1:$DOWN" prompt gemini < "$RUN/payload.json"
check "a board that is down prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... and says so in one stderr line" one_line "$ERR"

start=$(date +%s)
hook /bin/sh "$HH" "http://127.0.0.1:$PORT/slow" prompt antigravity < "$RUN/payload.json"
took=$(($(date +%s) - start))
check "a board that does not answer prints {} after the 5 s limit (took ${took}s)" \
  sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ] && [ "$3" -le 7 ]' sh "$OUT" "$CODE" "$took"

# Hermes gives the board 9 s (it allows its hook 10 s); every other app 5 s. All four run side by
# side against a board that answers after 6 s.
slow_pids=
for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  for client in hermes cursor; do
    env -i PATH="$HOOKPATH" HOME="$HH" BOARD_ORIGIN="http://127.0.0.1:$PORT/slow6" "$hsh" "$HOOK" prompt "$client" \
      < "$RUN/payload.json" > "$RUN/slow6-${hsh##*/}-$client.out" 2> /dev/null &
    slow_pids="$slow_pids $!"
  done
done
for pid in $slow_pids; do wait "$pid"; done
for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  check "[$hsh] a board that answers after 6 s: hermes, with 9 s, gets the answer" \
    test "$(cat "$RUN/slow6-${hsh##*/}-hermes.out")" = '{"late":"6s"}'
  check "[$hsh] ... cursor, with 5 s, gets {\"continue\":true}" test "$(cat "$RUN/slow6-${hsh##*/}-cursor.out")" = '{"continue":true}'
done

for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  env -i PATH="$HOOKPATH" HOME="$HH" BOARD_ORIGIN="http://127.0.0.1:$PORT/slow" "$hsh" "$HOOK" prompt cursor < "$RUN/payload.json" > "$RUN/term.out" 2>/dev/null &
  term_pid=$!
  sleep 1
  term_start=$(date +%s)
  kill -TERM "$term_pid"
  wait "$term_pid"
  term_code=$?
  term_took=$(($(date +%s) - term_start))
  check "[$hsh] TERM while waiting on the board answers at once (took ${term_took}s), with cursor's {\"continue\":true}, exit 0" \
    sh -c '[ "$(cat "$1")" = "{\"continue\":true}" ] && [ "$2" -eq 0 ] && [ "$3" -le 2 ]' sh "$RUN/term.out" "$term_code" "$term_took"
  check "[$hsh] ... and leaves no curl behind" sh -c '! pgrep -f "127.0.0.1:$1/slow/api/agents/hook" > /dev/null' sh "$PORT"
done

# Cursor's beforeSubmitPrompt is not documented to take {}, so its prompt hook answers
# {"continue":true} whenever hook.sh cannot get the board's answer; every other answer is {}.
hook /bin/sh "$HH" "http://127.0.0.1:$DOWN" prompt cursor < "$RUN/payload.json"
check "a board that is down: cursor's prompt hook gets {\"continue\":true}" test "$OUT" = '{"continue":true}'
hook /bin/sh "$HH" "http://127.0.0.1:$DOWN" stop cursor < "$RUN/payload.json"
check "... its stop hook gets {}" test "$OUT" = '{}'
hook /bin/sh "$HH" "http://127.0.0.1:$DOWN" prompt gemini < "$RUN/payload.json"
check "... and another app's prompt hook gets {}" test "$OUT" = '{}'

for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  hook "$hsh" "$HH" "http://127.0.0.1:$PORT/big" prompt gemini < "$RUN/payload.json"
  check "[$hsh] a 100 KB answer passes through whole, with nothing on stderr" \
    sh -c '[ "${#1}" -gt 100000 ] && printf "%s" "$1" | grep -q "bbbb\"}}\$" && [ -z "$2" ]' sh "$OUT" "$ERR"
done

before=$(wc -l < "$RUN/board.log")
{ printf '{"prompt":"'; head -c 300000 /dev/zero | tr '\0' 'a'; printf '"}'; } > "$RUN/big.json"
hook /bin/sh "$HH" "" prompt cursor < "$RUN/big.json"
check "a cursor payload over 256 KB is not sent: {\"continue\":true} and exit 0" sh -c '[ "$1" = "{\"continue\":true}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... and nothing reached the board" test "$(wc -l < "$RUN/board.log")" -eq "$before"
check "... and says which cap it hit" has "$ERR" "over 256 KB"

# Hermes sends the whole conversation on every turn, so its cap is 8 MB.
{ printf '{"hook_event_name":"pre_llm_call","extra":{"user_message":"hi","conversation_history":[{"role":"user","content":"'; head -c 300000 /dev/zero | tr '\0' 'b'; printf '"}]}}\n'; } > "$RUN/big-hermes.json"
for hsh in /bin/sh /bin/dash; do
  [ -x "$hsh" ] || continue
  before=$(wc -l < "$RUN/board.log")
  hook "$hsh" "$HH" "" prompt hermes < "$RUN/big-hermes.json"
  check "[$hsh] a hermes payload over 256 KB is sent, byte for byte, and the answer passes through" \
    sh -c '[ "$(($(wc -l < "$1") - $2))" = 1 ] && cmp -s "$3" "$4" && printf "%s" "$5" | grep -q "stub ok" && [ "$6" -eq 0 ]' \
    sh "$RUN/board.log" "$before" "$RUN/lastbody" "$RUN/big-hermes.json" "$OUT" "$CODE"
done
{ printf '{"extra":{"conversation_history":"'; head -c 8400000 /dev/zero | tr '\0' 'c'; printf '"}}'; } > "$RUN/huge-hermes.json"
before=$(wc -l < "$RUN/board.log")
hook /bin/sh "$HH" "" prompt hermes < "$RUN/huge-hermes.json"
check "a hermes payload over 8 MB is not sent: {} and exit 0, saying so" \
  sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ] && [ "$(wc -l < "$3")" -eq "$4" ] && printf "%s" "$5" | grep -q "over 8 MB"' \
  sh "$OUT" "$CODE" "$RUN/board.log" "$before" "$ERR"
rm -f "$RUN/huge-hermes.json" "$RUN/lastbody"

mkdir -p "$RUN/no-credentials"
hook /bin/sh "$RUN/no-credentials" "" prompt cursor < "$RUN/payload.json"
check "no credentials file: cursor's prompt gets {\"continue\":true}, exit 0" sh -c '[ "$1" = "{\"continue\":true}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
env -i PATH="$HOOKPATH" sh "$HOOK" stop cursor < "$RUN/payload.json" > "$RUN/h.out" 2> "$RUN/h.err"
check "neither HOME nor BOARD_HOME: {} and exit 0, saying so" \
  sh -c '[ "$(cat "$1")" = "{}" ] && [ "$2" -eq 0 ] && grep -q "neither HOME nor BOARD_HOME" "$3"' sh "$RUN/h.out" "$?" "$RUN/h.err"

hook /bin/sh "$HH" "" explode cursor < "$RUN/payload.json"
check "an unknown event prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
hook /bin/sh "$HH" "" prompt notepad < "$RUN/payload.json"
check "an unknown client prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"

# A fake curl first on PATH: it keeps its argv and the config it is given (from stdin with -K -),
# and looks for the token in every file beside the payload it reads.
mkdir -p "$RUN/fakecurl"
cat > "$RUN/fakecurl/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$CURL_LOG/argv"
: > "$CURL_LOG/tmpscan"
prev=
out=/dev/null
stdin_used=0
for a; do
  if [ "$prev" = -K ]; then
    if [ "$a" = - ]; then cat > "$CURL_LOG/config"; stdin_used=1; else cp "$a" "$CURL_LOG/config"; fi
  fi
  if [ "$prev" = --data-binary ]; then
    case $a in
      @-) ;;
      @*) cp "${a#@}" "$CURL_LOG/payload"; grep -rl Bearer "$(dirname "${a#@}")" > "$CURL_LOG/tmpscan" 2>/dev/null ;;
    esac
  fi
  [ "$prev" = -o ] && out=$a
  prev=$a
done
[ "$stdin_used" = 1 ] || cat > "$CURL_LOG/payload"
printf '{"fake":true}' > "$out"
printf '200'
EOF
chmod +x "$RUN/fakecurl/curl"
# argv_after FILE FLAG: the argument that follows FLAG in the argv FILE
argv_after() { grep -A1 -x -F -- "$2" "$1" | tail -n 1; }
env -i PATH="$RUN/fakecurl:$HOOKPATH" HOME="$HH" CURL_LOG="$RUN/fakecurl" sh "$HOOK" prompt cursor < "$RUN/payload.json" > "$RUN/h.out" 2>&1
check "curl gets -q first, so a ~/.curlrc cannot change the request" test "$(head -n 1 "$RUN/fakecurl/argv")" = -q
check "curl gets --connect-timeout 2" sh -c 'grep -A1 -x -F -- --connect-timeout "$1" | tail -n 1 | grep -q -x 2' sh "$RUN/fakecurl/argv"
check "the token is not in curl's argv" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$RUN/fakecurl/argv"
check "... it is in the config curl reads" grep -q "Bearer $TOKEN" "$RUN/fakecurl/config"
check "... which curl reads from stdin (-K -), so no file ever holds the token" \
  sh -c '[ "$1" = - ] && [ ! -s "$2" ]' sh "$(argv_after "$RUN/fakecurl/argv" -K)" "$RUN/fakecurl/tmpscan"
check "... and the payload still arrives byte for byte" cmp -s "$RUN/fakecurl/payload" "$RUN/payload.json"
check "curl gets --max-time 5 for cursor" test "$(argv_after "$RUN/fakecurl/argv" --max-time)" = 5
env -i PATH="$RUN/fakecurl:$HOOKPATH" HOME="$HH" CURL_LOG="$RUN/fakecurl" sh "$HOOK" prompt hermes < "$RUN/payload.json" > "$RUN/h.out" 2>&1
check "curl gets --max-time 9 for hermes, and still --connect-timeout 2" \
  sh -c '[ "$1" = 9 ] && [ "$2" = 2 ]' sh "$(argv_after "$RUN/fakecurl/argv" --max-time)" "$(argv_after "$RUN/fakecurl/argv" --connect-timeout)"

check "the token never appeared on stdout or stderr" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$SEEN"
# Every answer and every complaint hook.sh printed above, for each event and app and every way a
# board can fail: none names the old product or host (scan pass 2, with an empty allowlist).
check "nothing hook.sh printed names myboard or founds" sh -c '! grep -i -E "myboard|founds" "$1"' sh "$SEEN"

# ------------------------------------------------------------------------------- install.sh
section "install.sh (run with $ISH)"
STUBS=$RUN/bin
mkdir -p "$STUBS"
cat > "$STUBS/claude" <<'EOF'
#!/bin/sh
# Stub claude: logs its argv. State in $STUB_STATE:
#   plugins       lines: id TAB scope TAB enabled
#   marketplaces  lines: name TAB source TAB repo-or-path
printf 'claude %s\n' "$*" >> "$STUB_LOG"
# With $STUB_STATE/slow holding the start of a command line, that command takes 3 s, after
# writing $STUB_STATE/slow-started: time to interrupt the installer while it runs.
if [ -f "$STUB_STATE/slow" ]; then
  case "$*" in "$(cat "$STUB_STATE/slow")"*) mkdir -p "$STUB_STATE"; printf '%s' $$ > "$STUB_STATE/slow-started"; sleep 3 ;; esac
fi
# With $STUB_STATE/fail-once holding the start of a command line, that command fails, doing
# nothing, the first time only.
if [ -f "$STUB_STATE/fail-once" ]; then
  case "$*" in "$(cat "$STUB_STATE/fail-once")"*) rm -f "$STUB_STATE/fail-once"; echo "stub: failed this once" >&2; exit 1 ;; esac
fi
S=$STUB_STATE
T=$(printf '\t')
mkdir -p "$S"
touch "$S/plugins" "$S/marketplaces"
plugins() {
  printf '['
  sep=
  while IFS="$T" read -r id scope enabled; do
    [ -n "$id" ] || continue
    # The nested decoy has the same keys, to prove the installer reads only top-level members.
    printf '%s\n  {\n    "id": "%s",\n    "scope": "%s",\n    "enabled": %s,\n    "mcpServers": {\n      "decoy": {\n        "id": "board@board",\n        "scope": "user"\n      }\n    }\n  }' "$sep" "$id" "$scope" "$enabled"
    sep=,
  done < "$S/plugins"
  printf '\n]\n'
}
markets() {
  printf '['
  sep=
  while IFS="$T" read -r name source where; do
    [ -n "$name" ] || continue
    field=repo
    [ "$source" = directory ] && field=path
    [ "$source" = url ] && field=url
    printf '%s\n  {\n    "name": "%s",\n    "source": "%s",\n    "%s": "%s"\n  }' "$sep" "$name" "$source" "$field" "$where"
    sep=,
  done < "$S/marketplaces"
  printf '\n]\n'
}
keep() { awk -F "$T" -v a="$1" -v b="$2" '!($1 == a && (b == "" || $2 == b))' "$3" > "$3.t"; mv "$3.t" "$3"; }
setenabled() { awk -F "$T" -v OFS="$T" -v a="$1" -v v="$2" '$1 == a && $2 == "user" { $3 = v } { print }' "$S/plugins" > "$S/p.t"; mv "$S/p.t" "$S/plugins"; }
case "$*" in
  "plugin marketplace list --json") markets ;;
  "plugin list --json") plugins ;;
  "plugin marketplace add "*" --scope user")
    if [ -d "$4" ]; then src=directory where=$(cd "$4" && pwd -P)
    else case $4 in *://*) src=url where=$4 ;; *) src=github where=$4 ;; esac; fi
    # The name is the marketplace's own: a folder's, or board for a served /plugin/board/ one
    if [ -d "$4" ]; then name=$(sed -n 's/^  "name": "\(.*\)",$/\1/p' "$4/.claude-plugin/marketplace.json" | head -n 1)
    else case $4 in */plugin/board/marketplace.json) name=board ;; *) name=myboard ;; esac; fi
    grep -q "^$name$T" "$S/marketplaces" || printf '%s\t%s\t%s\n' "$name" "$src" "$where" >> "$S/marketplaces"
    echo "added marketplace $name" ;;
  "plugin marketplace update "*) echo "updated marketplace $4" ;;
  "plugin marketplace remove "*" --scope user")
    keep "$4" "" "$S/marketplaces"
    # As Claude Code 2.1.245 does, the marketplace's extraKnownMarketplaces entry in the user's
    # settings goes with it (an entry on one line of its own, as the seeds write it).
    if [ -f "$HOME/.claude/settings.json" ]; then
      grep -v "^    \"$4\": {\"source\"" "$HOME/.claude/settings.json" > "$S/settings.t"
      cat "$S/settings.t" > "$HOME/.claude/settings.json"
    fi
    echo "removed marketplace $4" ;;
  "plugin install "*" --scope user") keep "$3" user "$S/plugins"; printf '%s\tuser\ttrue\n' "$3" >> "$S/plugins"; echo "installed $3" ;;
  "plugin enable "*" --scope user") setenabled "$3" true; echo "enabled $3" ;;
  "plugin disable "*" --scope user") setenabled "$3" false; echo "disabled $3" ;;
  "plugin uninstall "*" --scope user") keep "$3" user "$S/plugins"; echo "uninstalled $3" ;;
  *) echo "stub claude: unexpected: $*" >&2; exit 2 ;;
esac
# With $STUB_STATE/fail-after holding the start of a command line, that command does its work,
# then exits 1.
if [ -f "$S/fail-after" ]; then case "$*" in "$(cat "$S/fail-after")"*) echo "stub claude: failed after all" >&2; exit 1 ;; esac; fi
EOF
cat > "$STUBS/codex" <<'EOF'
#!/bin/sh
# Stub codex (the 0.160.0 CLI): logs its argv. State in $STUB_STATE:
#   codex-version   what --version reports (default 0.160.0)
#   codex-markets   lines: name TAB sourceType TAB source
#   codex-plugins   lines: pluginId TAB enabled
printf 'codex %s\n' "$*" >> "$STUB_LOG"
# With $STUB_STATE/slow holding the start of a command line, that command takes 3 s, after
# writing $STUB_STATE/slow-started: time to interrupt the installer while it runs.
if [ -f "$STUB_STATE/slow" ]; then
  case "$*" in "$(cat "$STUB_STATE/slow")"*) mkdir -p "$STUB_STATE"; printf '%s' $$ > "$STUB_STATE/slow-started"; sleep 3 ;; esac
fi
# With $STUB_STATE/fail-once holding the start of a command line, that command fails, doing
# nothing, the first time only.
if [ -f "$STUB_STATE/fail-once" ]; then
  case "$*" in "$(cat "$STUB_STATE/fail-once")"*) rm -f "$STUB_STATE/fail-once"; echo "stub: failed this once" >&2; exit 1 ;; esac
fi
S=$STUB_STATE
T=$(printf '\t')
mkdir -p "$S"
touch "$S/codex-markets" "$S/codex-plugins"
drop() { awk -F "$T" -v a="$1" '$1 != a' "$2" > "$2.t"; mv "$2.t" "$2"; }
case "$*" in
  --version) printf 'codex-cli %s\n' "$(cat "$S/codex-version" 2>/dev/null || echo 0.160.0)" ;;
  "plugin marketplace list --json")
    printf '{\n  "marketplaces": ['
    sep=
    while IFS="$T" read -r name type source; do
      [ -n "$name" ] || continue
      printf '%s\n    {\n      "name": "%s",\n      "root": "/r",\n      "marketplaceSource": {\n        "sourceType": "%s",\n        "source": "%s"\n      }\n    }' "$sep" "$name" "$type" "$source"
      sep=,
    done < "$S/codex-markets"
    printf '\n  ]\n}\n' ;;
  "plugin marketplace add "*)
    name=myboard
    if [ -d "$4" ]; then
      type=local source=$(cd "$4" && pwd -P)
      name=$(sed -n 's/^  "name": "\(.*\)",$/\1/p' "$4/.agents/plugins/marketplace.json" | head -n 1)
    else type=git source=https://github.com/${4%.git}.git; fi
    old=$(awk -F "$T" -v n="$name" '$1 == n { print $3 }' "$S/codex-markets")
    if [ -n "$old" ] && [ "$old" != "$source" ]; then echo "Error: marketplace '$name' is already added from a different source" >&2; exit 1; fi
    [ -n "$old" ] || printf '%s\t%s\t%s\n' "$name" "$type" "$source" >> "$S/codex-markets"
    echo "Added marketplace \`$name\` from $source." ;;
  "plugin marketplace upgrade "*)
    grep -q "^$4${T}git$T" "$S/codex-markets" || { echo "Error: marketplace \`$4\` is not configured as a Git marketplace" >&2; exit 1; }
    echo "Upgraded marketplace \`$4\`." ;;
  "plugin marketplace remove "*)
    grep -q "^$4$T" "$S/codex-markets" || { echo "Error: marketplace \`$4\` is not configured or installed" >&2; exit 1; }
    drop "$4" "$S/codex-markets"; echo "Removed marketplace \`$4\`." ;;
  "plugin list --json")
    printf '{\n  "installed": ['
    sep=
    while IFS="$T" read -r id enabled; do
      [ -n "$id" ] || continue
      printf '%s\n    {\n      "pluginId": "%s",\n      "installed": true,\n      "enabled": %s,\n      "source": {\n        "source": "local",\n        "path": "/p"\n      }\n    }' "$sep" "$id" "$enabled"
      sep=,
    done < "$S/codex-plugins"
    # An available, uninstalled plugin with the same id proves only "installed" is read.
    printf '\n  ],\n  "available": [\n    {\n      "pluginId": "board@board",\n      "enabled": true\n    }\n  ]\n}\n' ;;
  "plugin add "*)
    grep -q "^${3#*@}$T" "$S/codex-markets" || { echo "Error: marketplace \`${3#*@}\` is not configured" >&2; exit 1; }
    drop "$3" "$S/codex-plugins"; printf '%s\ttrue\n' "$3" >> "$S/codex-plugins"; echo "Installed $3" ;;
  "plugin remove "*) drop "$3" "$S/codex-plugins"; echo "Removed plugin $3" ;;
  "mcp get "*" --json" | "mcp remove "* | "mcp list --json")
    # The server named in the command: board, or myboard as an install from before the rename named it
    n=${3:-board}
    C=${CODEX_HOME:-$HOME/.codex}/config.toml
    # An inline mcp_servers table and a [mcp_servers.…] header cannot both be: Codex fails to load.
    if grep -q '^mcp_servers = {' "$C" 2>/dev/null && grep -q '^\[mcp_servers\.' "$C"; then
      echo "Error: failed to load config.toml: duplicate key mcp_servers" >&2; exit 1
    fi
    # Nor can a table be defined twice.
    if [ "$(grep -c -x -F "[mcp_servers.$n]" "$C" 2>/dev/null)" -gt 1 ]; then
      echo "Error: failed to load config.toml: duplicate key board" >&2; exit 1
    fi
    [ "$2" != list ] || { echo '[]'; exit 0; }
    # With codex-slow-get, the check of a table just written takes 3 s, time to interrupt it.
    if [ "$2" = get ] && [ -f "$S/codex-slow-get" ] && grep -q "^\\[mcp_servers\\.$n\\]" "$C" 2>/dev/null; then
      : > "$S/codex-slow-get-started"
      sleep 3
    fi
    url=$(awk -v t="[mcp_servers.$n]" '/^\[/ { in_t = ($0 == t) } in_t && /^url = / { sub(/^url = "/, ""); sub(/"$/, ""); print }' "$C" 2>/dev/null)
    if [ "$2" = remove ]; then
      [ -n "$url" ] || { echo "No MCP server named '$n' found."; exit 0; }
      awk -v t="[mcp_servers.$n]" '/^\[/ { skip = ($0 == t) } !skip' "$C" > "$C.t" && mv "$C.t" "$C"
      echo "Removed global MCP server '$n'."
    else
      [ -n "$url" ] || { echo "Error: No MCP server named '$n' found." >&2; exit 1; }
      printf '{\n  "name": "%s",\n  "enabled": true,\n  "transport": {\n    "type": "streamable_http",\n    "url": "%s",\n    "http_headers": null\n  }\n}\n' "$n" "$url"
    fi ;;
  *) echo "stub codex: unexpected: $*" >&2; exit 2 ;;
esac
# With $STUB_STATE/fail-after holding the start of a command line, that command does its work,
# then exits 1.
if [ -f "$S/fail-after" ]; then case "$*" in "$(cat "$S/fail-after")"*) echo "stub codex: failed after all" >&2; exit 1 ;; esac; fi
EOF
NODE_BIN=$(command -v node)
{ printf '#!%s\n' "$NODE_BIN"; cat <<'EOF'; } > "$STUBS/hermes"
// Stub hermes (0.20.4): logs its argv and answers `config path|env-path|get --json|set|unset`.
// config.yaml is kept as JSON in $STUB_STATE/hermes-config.json; it reads raw, like Hermes's set.
const fs = require('fs')
const args = process.argv.slice(2)
fs.appendFileSync(process.env.STUB_LOG, `hermes ${args.join(' ')}\n`)
// The same $STUB_STATE/slow as the shell stubs: that command takes 3 s.
const slowFile = `${process.env.STUB_STATE}/slow`
if (fs.existsSync(slowFile) && args.join(' ').startsWith(fs.readFileSync(slowFile, 'utf8').replace(/\n$/, ''))) {
  fs.mkdirSync(process.env.STUB_STATE, { recursive: true })
  fs.writeFileSync(`${process.env.STUB_STATE}/slow-started`, String(process.pid))
  require('child_process').execSync('sleep 3')
}
const home = process.env.HERMES_HOME || `${process.env.HOME}/.hermes`
const state = `${process.env.STUB_STATE}/hermes-config.json`
fs.mkdirSync(process.env.STUB_STATE, { recursive: true })
const load = () => (fs.existsSync(state) ? JSON.parse(fs.readFileSync(state, 'utf8')) : {})
const walk = (c, key) => key.split('.').reduce((o, k) => (o && typeof o === 'object' && k in o ? o[k] : undefined), c)
// Python's json.dumps: ", " and ": " separators, non-ASCII kept.
const dumps = (v) => JSON.stringify(v).replace(/("(?:[^"\\]|\\.)*")|([,:])/g, (m, s, p) => s || `${p} `)
// config.yaml, kept as Hermes 0.20.4 keeps it (measured): a read never makes it, a set makes it, a
// save rewrites it whole and drops its comments, and an unset of the last key leaves {}. The state
// above stands for what Hermes parses; the file is what a person sees. A state seeded by a test is
// a config the person had: the file is made from it first. When the file is put back to what it was
// before the stub first saved (or removed, having not been there), by anyone but the stub, the
// state goes back with it.
const cfg = `${home}/config.yaml`
const orig = `${process.env.STUB_STATE}/hermes-orig.yaml`
const seed = `${process.env.STUB_STATE}/hermes-seed.json`
const wrote = `${process.env.STUB_STATE}/hermes-wrote.yaml`
const read = (f) => (fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null)
if (!fs.existsSync(seed)) {
  if (fs.existsSync(state) && !fs.existsSync(cfg)) { fs.mkdirSync(home, { recursive: true }); fs.writeFileSync(cfg, dumps(load()) + '\n') }
  fs.writeFileSync(seed, JSON.stringify(load()))
  if (fs.existsSync(cfg)) fs.copyFileSync(cfg, orig)
}
if (fs.existsSync(wrote) && read(cfg) !== read(wrote) && (read(cfg) === null || read(cfg) === read(orig))) {
  fs.writeFileSync(state, read(seed))
  fs.rmSync(wrote)
}
const save = (c) => {
  fs.writeFileSync(state, JSON.stringify(c, null, 2))
  const kept = (read(orig) ?? '').split('\n').filter((l) => l.trim() && !l.trim().startsWith('#'))
  const body = [...kept, ...(Object.keys(c).length ? [dumps(c)] : [])]
  fs.mkdirSync(home, { recursive: true })
  fs.writeFileSync(cfg, body.length ? body.join('\n') + '\n' : '{}\n')
  fs.copyFileSync(cfg, wrote)
}
const [cmd, sub, ...rest] = args
if (cmd !== 'config') { console.error(`stub hermes: unexpected: ${args.join(' ')}`); process.exit(2) }
if (sub === 'path') console.log(`${home}/config.yaml`)
else if (sub === 'env-path') console.log(`${home}/.env`)
else if (sub === 'get' && rest[0] === '--json') {
  const v = walk(load(), rest[1])
  if (v === undefined) { console.error(`Config key not set: ${rest[1]}`); process.exit(1) }
  console.log(dumps(v))
} else if (sub === 'set') {
  const c = load(), keys = rest[0].split('.'), last = keys.pop()
  let o = c
  for (const k of keys) o = o[k] && typeof o[k] === 'object' ? o[k] : (o[k] = {})
  o[last] = JSON.parse(rest[1])
  save(c)
  console.log(`✓ Set ${rest[0]}`)
} else if (sub === 'unset') {
  const c = load(), keys = rest[0].split('.'), last = keys.pop()
  const parent = keys.length ? walk(c, keys.join('.')) : c
  if (!parent || !(last in parent)) { console.error(`Config key not set: ${rest[0]}`); process.exit(1) }
  delete parent[last]
  if (keys.length && !Object.keys(parent).length) {
    // Hermes drops a mapping left empty, as `hermes config unset mcp_servers.x` does.
    const pk = keys.pop()
    delete (keys.length ? walk(c, keys.join('.')) : c)[pk]
  }
  save(c)
  console.log(`✓ Unset ${rest[0]}`)
} else { console.error(`stub hermes: unexpected: ${args.join(' ')}`); process.exit(2) }
EOF
chmod +x "$STUBS/claude" "$STUBS/codex" "$STUBS/hermes"

# inst NAME ARGS...: run install.sh against fake home homes/NAME (or $IHOME), with the stubs on
# PATH (or $IPATH), and MYBOARD_HOME set to $IMYBOARD_HOME when that is set
inst() {
  iname=$1
  shift
  ihome=${IHOME:-$RUN/homes/$iname}
  mkdir -p "$ihome"
  env -i PATH="${IPATH:-$STUBS:/usr/bin:/bin:/usr/sbin:/sbin}" HOME="$ihome" \
    STUB_LOG="$RUN/stub-$iname.log" STUB_STATE="$RUN/stub-$iname" ${TTY_ANSWER:+BOARD_TTY="$TTY_ANSWER"} \
    ${IMYBOARD_HOME:+MYBOARD_HOME="$IMYBOARD_HOME"} \
    BOARD_LOCAL_HEALTH="${IHEALTH:-http://127.0.0.1:$PORT/health/board}" \
    "$ISH" "${IINSTALL:-$INSTALL}" "$@" > "$RUN/i.out" 2>&1
  CODE=$?
  OUT=$(cat "$RUN/i.out")
  printf '%s\n' "$OUT" >> "$SEEN.install"
}
seed() { mkdir -p "$RUN/stub-$1"; printf '%s\n' "$3" >> "$RUN/stub-$1/$2"; }
# A slow mv, first on PATH for inst_term with SLOWFILE=slow-mv: a rename onto a path holding the
# text in $STUB_STATE/slow-mv is made, then takes 3 s, so an interrupt lands between an edit and
# its record.
MVBIN=$RUN/mvbin
mkdir -p "$MVBIN"
cat > "$MVBIN/mv" <<'EOF'
#!/bin/sh
for last; do :; done
/bin/mv "$@" || exit
if [ -f "$STUB_STATE/slow-mv" ]; then
  case $last in *"$(cat "$STUB_STATE/slow-mv")"*) printf '%s' $$ > "$STUB_STATE/slow-started"; sleep 3 ;; esac
fi
exit 0
EOF
chmod +x "$MVBIN/mv"
# inst_term NAME SLOW ARGS...: inst, with the stub command that starts with SLOW taking 3 s and a
# TERM sent to the installer while it runs. With SLOWFILE=slow-mv set, it slows the mv above
# instead; with KILLTOO=1 set, the TERM goes to the slow command as well, as Ctrl-C goes to the
# whole process group. (Set them on lines of their own: sh keeps an assignment made before a
# function's name after the call.)
inst_term() {
  itname=$1
  mkdir -p "$RUN/stub-$itname"
  printf '%s' "$2" > "$RUN/stub-$itname/${SLOWFILE:-slow}"
  shift 2
  mkdir -p "$RUN/homes/$itname"
  itpath=${IPATH:-$STUBS:/usr/bin:/bin:/usr/sbin:/sbin}
  [ "${SLOWFILE:-slow}" != slow-mv ] || itpath=$MVBIN:$itpath
  env -i BOARD_LOCAL_HEALTH="http://127.0.0.1:$PORT/health/board" PATH="$itpath" HOME="$RUN/homes/$itname" \
    STUB_LOG="$RUN/stub-$itname.log" STUB_STATE="$RUN/stub-$itname" "$ISH" "${IINSTALL:-$INSTALL}" "$@" > "$RUN/i.out" 2>&1 &
  itpid=$!
  itwait=0
  while [ ! -s "$RUN/stub-$itname/slow-started" ] && [ "$itwait" -lt 100 ]; do sleep 0.1; itwait=$((itwait + 1)); done
  kill -TERM "$itpid"
  [ -z "${KILLTOO:-}" ] || kill -TERM "$(cat "$RUN/stub-$itname/slow-started")"
  wait "$itpid"
  CODE=$?
  OUT=$(cat "$RUN/i.out")
  printf '%s\n' "$OUT" >> "$SEEN.install"
  rm -f "$RUN/stub-$itname/slow" "$RUN/stub-$itname/slow-mv" "$RUN/stub-$itname/slow-started"
}
SLOWFILE=
KILLTOO=
snapshot() { (cd "$1" && find . -print | sort | while IFS= read -r f; do [ -f "$f" ] && cksum < "$f"; echo "$f"; done); }
TTY_ANSWER=
IHOME=
IPATH=
IINSTALL=
printf '%s\n' "$TOKEN" > "$RUN/token-file"

inst cloud --yes --token-file "$RUN/token-file" --marketplace "$MKT" --only claude-code
M=$RUN/homes/cloud/.board
check "cloud: exits 0" test "$CODE" -eq 0
check "cloud: the Board folder is 0700" test "$(mode "$M")" = "drwx------"
check "cloud: credentials are mode 600" test "$(mode "$M/credentials")" = "-rw-------"
check "cloud: credentials hold the stamped origin and the token from --token-file" \
  test "$(cat "$M/credentials")" = "{\"origin\":\"$ORIGIN\",\"token\":\"$TOKEN\"}"
check "cloud: the record is mode 600" test "$(mode "$M/installed")" = "-rw-------"
check "cloud: hook.sh installed and executable" test -x "$M/hook.sh"
check "cloud: hook.sh is shared/hook.sh" cmp -s "$M/hook.sh" "$HOOK"
check "cloud: claude got marketplace add <src> --scope user" \
  test "$(lines "$RUN/stub-cloud.log" "claude plugin marketplace add $MKT --scope user")" = 1
check "cloud: claude got plugin install board@board --scope user" \
  test "$(lines "$RUN/stub-cloud.log" "claude plugin install board@board --scope user")" = 1
check "cloud: says the next step is /mcp -> Authenticate" has "$OUT" "/mcp → plugin:board:board → Authenticate"
check "cloud: the table shows codex and cursor not selected" \
  sh -c 'printf "%s\n" "$1" | grep -E -q "^codex +- " && printf "%s\n" "$1" | grep -E -q "^cursor +- "' sh "$OUT"
# Claude Code leaves its to-do tools out on its default model unless CLAUDE_CODE_ENABLE_TODO_TOOLS=1,
# and the plugin's to-do hook then never runs (board bugs/1152): the installer turns them on.
check "cloud: Claude Code's to-do tools are turned on in ~/.claude/settings.json, and it says so" \
  sh -c 'printf "%s" "$1" | grep -q "to-do tools on (CLAUDE_CODE_ENABLE_TODO_TOOLS=1)"' sh "$OUT"
check "cloud: ...the env block holds CLAUDE_CODE_ENABLE_TODO_TOOLS \"1\"" \
  jtrue "$RUN/homes/cloud/.claude/settings.json" "d.env && d.env.CLAUDE_CODE_ENABLE_TODO_TOOLS === '1'"
check "cloud: ...and the edit is on record, for --uninstall" \
  sh -c 'grep -q "^claude-code$2json$2.*/.claude/settings.json$2" "$1"' sh "$M/installed" "$TAB"

mkdir -p "$RUN/homes/todo-own/.claude"
printf '{\n  "env": {\n    "CLAUDE_CODE_ENABLE_TODO_TOOLS": "0"\n  }\n}\n' > "$RUN/homes/todo-own/.claude/settings.json"
cp "$RUN/homes/todo-own/.claude/settings.json" "$RUN/todo-own.before"
inst todo-own --yes --token-file "$RUN/token-file" --marketplace "$MKT" --only claude-code
check "to-do tools: a value the person set (\"0\") stays, byte for byte, off the record, and the installer says so" \
  sh -c '[ "$1" -eq 0 ] && cmp -s "$2" "$3" && printf "%s" "$4" | grep -q "set there already" && ! grep -q "${5}json${5}" "$6"' \
  sh "$CODE" "$RUN/homes/todo-own/.claude/settings.json" "$RUN/todo-own.before" "$OUT" "$TAB" "$RUN/homes/todo-own/.board/installed"

mkdir -p "$RUN/homes/todo-keep/.claude"
printf '{\n  "model": "opus",\n  "env": {\n    "FOO": "bar"\n  }\n}\n' > "$RUN/homes/todo-keep/.claude/settings.json"
inst todo-keep --yes --token-file "$RUN/token-file" --marketplace "$MKT" --only claude-code
check "to-do tools: added beside the person's own settings and env" \
  jtrue "$RUN/homes/todo-keep/.claude/settings.json" "d.model === 'opus' && d.env.FOO === 'bar' && d.env.CLAUDE_CODE_ENABLE_TODO_TOOLS === '1'"
inst todo-keep --yes --uninstall
check "to-do tools: --uninstall takes back only that one setting" \
  jtrue "$RUN/homes/todo-keep/.claude/settings.json" "d.model === 'opus' && JSON.stringify(d.env) === JSON.stringify({ FOO: 'bar' })"
inst todo-new --yes --token-file "$RUN/token-file" --marketplace "$MKT" --only claude-code
inst todo-new --yes --uninstall
check "to-do tools: a settings file the installer made for it goes with --uninstall" \
  sh -c '[ "$1" -eq 0 ] && [ ! -e "$2/.claude/settings.json" ]' sh "$CODE" "$RUN/homes/todo-new"

inst cloud --yes --marketplace "$MKT" --only claude-code
check "again: exits 0, keeping the credentials" sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "keeping"' sh "$CODE" "$OUT"
check "again: the same marketplace is updated, not added twice" \
  sh -c '[ "$(grep -c -x -F "claude plugin marketplace update board" "$1")" = 1 ] && [ "$(grep -c "marketplace add" "$1")" = 1 ]' sh "$RUN/stub-cloud.log"
check "again: no second plugin install" test "$(lines "$RUN/stub-cloud.log" "claude plugin install board@board --scope user")" = 1
check "again: says it is already installed" has "$OUT" "already installed"

seed project plugins "board@board${TAB}project${TAB}true"
inst project --yes --marketplace "$MKT" --only claude-code
check "installed only at project scope: it still installs at user scope" \
  test "$(lines "$RUN/stub-project.log" "claude plugin install board@board --scope user")" = 1

seed disabled plugins "board@board${TAB}user${TAB}false"
seed disabled marketplaces "board${TAB}directory${TAB}$MKT"
inst disabled --yes --marketplace "$MKT" --only claude-code
check "installed at user scope but disabled: it enables it and installs nothing" \
  sh -c '[ "$(grep -c -x -F "claude plugin enable board@board --scope user" "$1")" = 1 ] && ! grep -q "plugin install" "$1"' sh "$RUN/stub-disabled.log"
check "... and says so" has "$OUT" "it was installed but disabled"
inst disabled --yes --uninstall
check "... its uninstall disables it again, and removes nothing it did not add" \
  sh -c 'grep -q -x -F "claude plugin disable board@board --scope user" "$1" && ! grep -q -E "plugin uninstall|marketplace remove" "$1"' sh "$RUN/stub-disabled.log"

seed conflict marketplaces "board${TAB}github${TAB}someone/fork"
inst conflict --yes --marketplace "$MKT" --only claude-code
check "a board marketplace from another source: it stops and says so, changing nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "someone/fork" && ! grep -q -E "marketplace add|plugin install" "$3"' sh "$CODE" "$OUT" "$RUN/stub-conflict.log"

# A git source of this repo gives the marketplace at its root, the frozen old one, not board.
inst cc-gitsrc --yes --token "$TOKEN" --marketplace someone/board-plugin --only claude-code
check "a git source with no marketplace named board: refused, saying to give marketplaces/board, the marketplace it added removed, nothing recorded" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "marketplaces/board" && [ ! -s "$3/marketplaces" ] && ! grep -q claude-marketplace "$4/.board/installed" && ! grep -q "plugin install" "$5"' \
  sh "$CODE" "$OUT" "$RUN/stub-cc-gitsrc" "$RUN/homes/cc-gitsrc" "$RUN/stub-cc-gitsrc.log"
seed cc-gitkeep marketplaces "myboard${TAB}github${TAB}someone/board-plugin"
inst cc-gitkeep --yes --token "$TOKEN" --marketplace someone/board-plugin --only claude-code
check "... and one that was there before it ran is kept" \
  sh -c '[ "$1" -ne 0 ] && grep -q "^myboard${2}github" "$3/marketplaces"' sh "$CODE" "$TAB" "$RUN/stub-cc-gitkeep"

inst local --yes --local --token "$TOKEN" --marketplace "$MKT" --only claude-code
check "local: claude got plugin install board-local@board --scope user" \
  test "$(lines "$RUN/stub-local.log" "claude plugin install board-local@board --scope user")" = 1
check "local: credentials hold http://127.0.0.1:4137" \
  test "$(cat "$RUN/homes/local/.board/credentials")" = "{\"origin\":\"http://127.0.0.1:4137\",\"token\":\"$TOKEN\"}"
check "local: says the token file is used, with no Authenticate step" has "$OUT" "no Authenticate step"
inst local --yes --origin https://other.example --only claude-code --marketplace "$MKT"
check "--origin without a token switches the stored origin, keeps the token, and says so" \
  sh -c '[ "$(cat "$1")" = "{\"origin\":\"https://other.example\",\"token\":\"$2\"}" ] && printf "%s" "$3" | grep -q "the token stays"' \
  sh "$RUN/homes/local/.board/credentials" "$TOKEN" "$OUT"

inst fresh-dry --dry-run --token "$TOKEN" --marketplace "$MKT"
check "dry run: exits 0, writes nothing under HOME, adds and installs nothing" \
  sh -c '[ "$1" -eq 0 ] && [ -z "$(find "$2" -mindepth 1 -print)" ] && ! grep -q -E "marketplace add|plugin install" "$3"' \
  sh "$CODE" "$RUN/homes/fresh-dry" "$RUN/stub-fresh-dry.log"
check "dry run: prints what it would do" has "$OUT" "would"
check "dry run: ...the to-do tools among it" has "$OUT" "would: turn Claude Code's to-do tools on"

before=$(snapshot "$RUN/homes/cloud")
inst cloud --dry-run --uninstall
check "dry run uninstall: exits 0 and changes nothing" \
  sh -c '[ "$1" -eq 0 ] && [ "$2" = "$3" ] && ! grep -q -E "plugin uninstall|marketplace remove" "$4"' \
  sh "$CODE" "$before" "$(snapshot "$RUN/homes/cloud")" "$RUN/stub-cloud.log"

printf '\n# my own line\n' >> "$M/hook.sh"
inst cloud --yes --uninstall
check "uninstall: claude got plugin uninstall and marketplace remove, both --scope user" \
  sh -c 'grep -q -x -F "claude plugin uninstall board@board --scope user" "$1" && grep -q -x -F "claude plugin marketplace remove board --scope user" "$1"' sh "$RUN/stub-cloud.log"
check "uninstall: unchanged credentials are removed" test ! -e "$M/credentials"
check "uninstall: hook.sh, changed after install, is kept aside as .yours" \
  sh -c '[ ! -e "$1/hook.sh" ] && grep -q "my own line" "$1"/hook.sh.*.yours' sh "$M"
inst cloud --yes --uninstall
check "uninstall again: exits 0 with nothing to do" sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "nothing to uninstall"' sh "$CODE" "$OUT"

R=$RUN/homes/restore/.board
mkdir -p "$R"
(umask 077; printf '{"origin":"http://old.example","token":"old-token"}\n' > "$R/credentials")
inst restore --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
check "credentials it replaced get a safety copy" sh -c 'grep -q old-token "$1"/credentials.*.bak' sh "$R"
inst restore --yes --uninstall
check "uninstall removes its credentials and never restores the safety copy" \
  sh -c '[ ! -e "$1/credentials" ] && grep -q old-token "$1"/credentials.*.bak' sh "$R"
check "... and says the safety copy stays" has "$OUT" "safety copy"

inst refuse1 --yes --origin board.example.com --token "$TOKEN"
check "refuses an origin without a scheme" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "http:// or https://"' sh "$CODE" "$OUT"
inst refuse2 --yes --token "bad token with spaces" --marketplace "$MKT"
check "refuses a malformed token, without printing it" sh -c '[ "$1" -ne 0 ] && ! printf "%s" "$2" | grep -q "bad token"' sh "$CODE" "$OUT"
inst refuse3 --yes --only cursor,notepad
check "refuses an unknown app in --only" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q notepad' sh "$CODE" "$OUT"
inst refuse5 --yes --origin https://a.example --local
check "refuses --origin with --local" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--origin and --local"' sh "$CODE" "$OUT"
inst refuse6 --yes --origin --token "$TOKEN"
check "refuses a flag value that is another flag" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "needs a value"' sh "$CODE" "$OUT"
env -i PATH="$STUBS:/usr/bin:/bin" "$ISH" "$INSTALL" --yes --dry-run > "$RUN/i.out" 2>&1
check "refuses to run with neither HOME nor BOARD_HOME" sh -c '[ "$1" -ne 0 ] && grep -q "neither HOME nor BOARD_HOME" "$2"' sh "$?" "$RUN/i.out"
TTY_ANSWER=$RUN/no-such-tty
inst refuse4 --token "$TOKEN" --marketplace "$MKT"
check "without --yes and no terminal: refuses and writes nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--yes" && [ -z "$(find "$3" -mindepth 1 -print)" ]' sh "$CODE" "$OUT" "$RUN/homes/refuse4"
printf '%s\ny\n' "$TOKEN" > "$RUN/answers"
TTY_ANSWER=$RUN/answers
inst prompted --marketplace "$MKT" --only claude-code
check "with no token given, it asks on the terminal for one, then for confirmation" \
  sh -c '[ "$1" -eq 0 ] && grep -q "$2" "$3"' sh "$CODE" "$TOKEN" "$RUN/homes/prompted/.board/credentials"
TTY_ANSWER=

IHOME="$RUN/homes/we ird \"dq\" 'sq' back\\slash \$(touch PWNED) \`touch PWNED2\`"
inst weird --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
check "a HOME with spaces, quotes and a backslash: installs" \
  sh -c '[ "$1" -eq 0 ] && [ -x "$2/.board/hook.sh" ] && grep -q "$3" "$2/.board/credentials"' sh "$CODE" "$IHOME" "$TOKEN"
inst weird --yes --uninstall
check "... and uninstalls, leaving nothing" sh -c '[ "$1" -eq 0 ] && [ ! -e "$2/.board" ]' sh "$CODE" "$IHOME"
check "... and nothing in the path was ever run" sh -c '[ -z "$(find "$1" -name "PWNED*" -print)" ] && [ ! -e PWNED ] && [ ! -e PWNED2 ]' sh "$RUN"
IHOME=

# ------------------------------------------------------------------------------------ Codex
section "install.sh: Codex (run with $ISH)"
inst codex --yes --token-file "$RUN/token-file" --marketplace "$MKT" --only codex
check "codex: exits 0" test "$CODE" -eq 0
check "codex: marketplace add <src>" test "$(lines "$RUN/stub-codex.log" "codex plugin marketplace add $MKT")" = 1
check "codex: plugin add board@board" test "$(lines "$RUN/stub-codex.log" "codex plugin add board@board")" = 1
check "codex: the table says installed" sh -c 'printf "%s\n" "$1" | grep -E -q "^codex +yes +plugin board@board +installed"' sh "$OUT"
check "codex: next steps are codex mcp login board and trusting the hooks once" \
  sh -c 'printf "%s" "$1" | grep -q "codex mcp login board" && printf "%s" "$1" | grep -q "Trust all and continue"' sh "$OUT"
check "codex: the final message tells the person to approve Board's hooks once, at Codex's prompt" \
  in_next "$OUT" "^Approve Board's hooks once in Codex: .*\"Trust all and continue\" .*\"Hooks need review\""
inst codex --yes --marketplace "$MKT" --only codex
check "codex again: exits 0, adds nothing twice, and never upgrades a local marketplace" \
  sh -c '[ "$1" -eq 0 ] && [ "$(grep -c "plugin marketplace add" "$2")" = 1 ] && [ "$(grep -c "plugin add" "$2")" = 1 ] && ! grep -q upgrade "$2"' \
  sh "$CODE" "$RUN/stub-codex.log"
check "codex again: says it is already installed" has "$OUT" "already installed"
inst codex --yes --dry-run --uninstall
check "codex dry run uninstall: removes nothing" sh -c '! grep -q "remove" "$1"' sh "$RUN/stub-codex.log"
inst codex --yes --uninstall
check "codex uninstall: plugin remove, then marketplace remove" \
  sh -c 'grep -n -x -F "codex plugin remove board@board" "$1" | cut -d: -f1 > "$1.a" && grep -n -x -F "codex plugin marketplace remove board" "$1" | cut -d: -f1 > "$1.b" && [ "$(cat "$1.a")" -lt "$(cat "$1.b")" ]' \
  sh "$RUN/stub-codex.log"
check "codex uninstall: Codex is back as it was" sh -c '[ ! -s "$1/codex-plugins" ] && [ ! -s "$1/codex-markets" ]' sh "$RUN/stub-codex"

# A repo whose root holds Board's marketplace (this repo's root holds the old one: see below)
seed codex-git codex-markets "board${TAB}git${TAB}https://github.com/someone/board-at-root.git"
inst codex-git --yes --token "$TOKEN" --marketplace someone/board-at-root --only codex
check "codex: the same marketplace from GitHub is upgraded, not added again" \
  sh -c '[ "$(grep -c -x -F "codex plugin marketplace upgrade board" "$1")" = 1 ] && ! grep -q "marketplace add" "$1" && grep -q -x -F "codex plugin add board@board" "$1"' \
  sh "$RUN/stub-codex-git.log"
inst codex-git --yes --uninstall
check "... and its uninstall removes the plugin but keeps the marketplace it did not add" \
  sh -c 'grep -q -x -F "codex plugin remove board@board" "$1" && ! grep -q "marketplace remove" "$1"' sh "$RUN/stub-codex-git.log"

seed codex-fork codex-markets "board${TAB}git${TAB}https://github.com/someone/fork.git"
inst codex-fork --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex: a board marketplace from another source: stops, names it, adds nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "someone/fork" && ! grep -q -E "marketplace add|plugin add" "$3"' sh "$CODE" "$OUT" "$RUN/stub-codex-fork.log"

# A git source of this repo gives the marketplace at its root, the frozen old one, not board.
inst cx-gitsrc --yes --token "$TOKEN" --marketplace someone/board-plugin --only codex
check "codex: a git source with no marketplace named board: refused, saying to give marketplaces/board, the marketplace it added removed, nothing recorded" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "marketplaces/board" && [ ! -s "$3/codex-markets" ] && ! grep -q codex-marketplace "$4/.board/installed" && ! grep -q "plugin add" "$5"' \
  sh "$CODE" "$OUT" "$RUN/stub-cx-gitsrc" "$RUN/homes/cx-gitsrc" "$RUN/stub-cx-gitsrc.log"
seed cx-gitkeep codex-markets "myboard${TAB}git${TAB}https://github.com/someone/board-plugin.git"
inst cx-gitkeep --yes --token "$TOKEN" --marketplace someone/board-plugin --only codex
check "... and one that was there before it ran is kept" \
  sh -c '[ "$1" -ne 0 ] && grep -q "^myboard${2}git" "$3/codex-markets"' sh "$CODE" "$TAB" "$RUN/stub-cx-gitkeep"

seed codex-old codex-version "0.148.2"
inst codex-old --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex: a Codex older than 0.149.0 is refused, saying how to update, adding nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "0.149.0" && printf "%s" "$2" | grep -q "npm i -g @openai/codex" && ! grep -q -E "marketplace|plugin" "$3"' \
  sh "$CODE" "$OUT" "$RUN/stub-codex-old.log"

seed codex-pre codex-version "0.149.0-alpha.1"
inst codex-pre --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex: a pre-release of 0.149.0 is older than 0.149.0, and refused" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "plugin add" "$2"' sh "$CODE" "$RUN/stub-codex-pre.log"
seed codex-next codex-version "0.150.0-beta.2"
inst codex-next --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex: a pre-release of a later version is accepted" test "$(lines "$RUN/stub-codex-next.log" "codex plugin add board@board")" = 1

inst codex-local --yes --local --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex local: plugin add board-local@board" test "$(lines "$RUN/stub-codex-local.log" "codex plugin add board-local@board")" = 1
check "codex local: the final message asks for the approval too" in_next "$OUT" "^Approve Board's hooks once in Codex: "
check "codex local: no sign-in step, the token comes from the credentials" \
  sh -c '! printf "%s" "$1" | grep -q "codex mcp login" && printf "%s" "$1" | grep -q "credentials"' sh "$OUT"

seed codex-both codex-markets "board${TAB}local${TAB}$MKT"
seed codex-both codex-plugins "board-local@board${TAB}true"
inst codex-both --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex: warns when the other variant is installed too" has "$OUT" "codex plugin remove board-local@board"

seed codex-off codex-markets "board${TAB}local${TAB}$MKT"
seed codex-off codex-plugins "board@board${TAB}false"
inst codex-off --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex: installed but turned off: left as it is, saying how to turn it on" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q "plugin add" "$2" && printf "%s" "$3" | grep -q "turned off"' sh "$CODE" "$RUN/stub-codex-off.log" "$OUT"

inst codex-dry --dry-run --token "$TOKEN" --marketplace "$MKT" --only codex
check "codex dry run: adds nothing and says what it would do" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q -E "marketplace add|plugin add" "$2" && printf "%s" "$3" | grep -q "would: codex plugin add board@board"' \
  sh "$CODE" "$RUN/stub-codex-dry.log" "$OUT"

inst codex-gone --yes --token "$TOKEN" --marketplace "$MKT" --only codex
mkdir -p "$RUN/no-codex"
ln -s "$STUBS/claude" "$RUN/no-codex/claude"
IPATH="$RUN/no-codex:/usr/bin:/bin:/usr/sbin:/sbin"
inst codex-gone --yes --uninstall
IPATH=
check "codex uninstall without codex on PATH: says so and keeps the record" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "codex is not on PATH" && grep -q codex-plugin "$3"' \
  sh "$CODE" "$OUT" "$RUN/homes/codex-gone/.board/installed"

# ----------------------------------------------------------------------------------- Hermes
section "install.sh: Hermes (run with $ISH)"
HH2=$RUN/homes/hermes
HCMD="'$HH2/.board/hook.sh' prompt hermes"
HTCMD="'$HH2/.board/hook.sh' tool hermes"
mkdir -p "$HH2/.hermes"
printf '# my own config\nmodel:\n  default: x\n' > "$HH2/.hermes/config.yaml"
printf 'OPENROUTER_API_KEY=keep-me\n' > "$HH2/.hermes/.env"
chmod 600 "$HH2/.hermes/.env"
inst hermes --yes --token-file "$RUN/token-file" --only hermes
HS=$RUN/stub-hermes/hermes-config.json
check "hermes: exits 0" test "$CODE" -eq 0
check "hermes: mcp_servers.board is the board, its token by reference, the folder by \${workspaceFolder}" \
  jtrue "$HS" "JSON.stringify(d.mcp_servers.board) === JSON.stringify({url: '$ORIGIN/api/mcp', headers: {Authorization: 'Bearer \${MCP_BOARD_API_KEY}', 'x-board-folder': '\${workspaceFolder}', 'x-board-client': '$VERSION'}})"
check "hermes: hooks.pre_llm_call runs hook.sh prompt hermes, through shlex" \
  jtrue "$HS" "JSON.stringify(d.hooks.pre_llm_call) === JSON.stringify([{command: process.argv[3], timeout: 10}])" "$HCMD"
check "hermes, a hosted board: hooks.post_tool_call runs hook.sh tool hermes after todo alone, no edit tool (plans/0059 P4)" \
  jtrue "$HS" "JSON.stringify(d.hooks.post_tool_call) === JSON.stringify([{matcher: 'todo', command: process.argv[3], timeout: 10}])" "$HTCMD"
check "hermes: the token is in .env as MCP_BOARD_API_KEY, between Board's markers, mode 600 kept" \
  sh -c '[ "$(cat "$1")" = "$(printf "OPENROUTER_API_KEY=keep-me\n# >>> board >>>\nMCP_BOARD_API_KEY=%s\n# <<< board <<<" "$2")" ] && [ "$(ls -l "$1" | cut -c1-10)" = "-rw-------" ]' \
  sh "$HH2/.hermes/.env" "$TOKEN"
check "hermes: the skill is in ~/.hermes/skills/board" cmp -s "$HH2/.hermes/skills/board/SKILL.md" "$REPO/shared/skills/board/SKILL.md"
check "hermes: config.yaml gets a safety copy before Hermes rewrites it" \
  sh -c 'set -- "$1"/config.yaml.*.bak; [ $# -eq 1 ] && grep -q "my own config" "$1"' sh "$HH2/.hermes"
check "hermes: says Hermes asks once before it runs the hook" has "$OUT" "Allow this hook to run?"
check "hermes: the final message tells the person to approve Board's hooks once each, at Hermes's question" \
  in_next "$OUT" "^Approve Board's hooks once in Hermes: .*answer y .*\"Allow this hook to run?\", once for each"
inst hermes --yes --only hermes
check "hermes again: exits 0 and sets nothing twice" \
  sh -c '[ "$1" -eq 0 ] && [ "$(grep -c "config set mcp_servers.board" "$2")" = 1 ] && [ "$(grep -c "config set hooks.pre_llm_call" "$2")" = 1 ] && [ "$(grep -c "config set hooks.post_tool_call" "$2")" = 1 ]' sh "$CODE" "$RUN/stub-hermes.log"
inst hermes --yes --dry-run --uninstall
check "hermes dry run uninstall: unsets nothing" sh -c '! grep -q "config unset" "$1"' sh "$RUN/stub-hermes.log"
inst hermes --yes --uninstall
check "hermes uninstall: exits 0" test "$CODE" -eq 0
check "hermes uninstall: config.yaml is back byte for byte, its comment too (Hermes drops comments when it saves)" \
  sh -c 'printf "# my own config\nmodel:\n  default: x\n" | cmp -s - "$1"' sh "$HH2/.hermes/config.yaml"
check "hermes uninstall: Hermes's config is back as it was, none of Board's settings left in it" jtrue "$HS" "Object.keys(d).length === 0"
check "hermes uninstall: .env keeps only the person's lines" test "$(cat "$HH2/.hermes/.env")" = "OPENROUTER_API_KEY=keep-me"
check "hermes uninstall: the skill is gone" test ! -e "$HH2/.hermes/skills/board"

HN=$RUN/homes/hermes-new
mkdir -p "$HN/.hermes"
inst hermes-new --yes --token "$TOKEN" --only hermes
check "hermes, no config.yaml yet: Hermes makes it for Board's settings" sh -c '[ "$1" -eq 0 ] && [ -f "$2" ]' sh "$CODE" "$HN/.hermes/config.yaml"
inst hermes-new --yes --uninstall
check "... and uninstall removes it, never leaving {} in a file the person never had" \
  sh -c '[ "$1" -eq 0 ] && [ ! -e "$2" ]' sh "$CODE" "$HN/.hermes/config.yaml"

mkdir -p "$RUN/stub-hermes-theirs"
printf '{"mcp_servers":{"board":{"url":"https://someone.else/mcp"}}}' > "$RUN/stub-hermes-theirs/hermes-config.json"
inst hermes-theirs --yes --token "$TOKEN" --only hermes
check "hermes: an MCP server named board that is not Board's: stops, says so, changes nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "hermes mcp remove board" && ! grep -q "config set" "$3" && [ ! -e "$4" ]' \
  sh "$CODE" "$OUT" "$RUN/stub-hermes-theirs.log" "$RUN/homes/hermes-theirs/.hermes/.env"

mkdir -p "$RUN/stub-hermes-stdio"
printf '{"mcp_servers":{"board":{"command":"npx","args":["mcp-remote","https://x.example/mcp"]}}}' > "$RUN/stub-hermes-stdio/hermes-config.json"
inst hermes-stdio --yes --token "$TOKEN" --only hermes
check "hermes: a stdio MCP server named board (no url) is not Board's either: stops, changes nothing" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "config set" "$2"' sh "$CODE" "$RUN/stub-hermes-stdio.log"
check "... and that server is untouched" jtrue "$RUN/stub-hermes-stdio/hermes-config.json" "d.mcp_servers.board.command === 'npx' && !d.mcp_servers.board.url"

mkdir -p "$RUN/stub-hermes-hooks"
printf '{"hooks":{"pre_llm_call":[{"command":"/usr/local/bin/their-hook.sh"}]}}' > "$RUN/stub-hermes-hooks/hermes-config.json"
inst hermes-hooks --yes --token "$TOKEN" --only hermes
check "hermes: pre_llm_call hooks already there are never rewritten: the hook is left to add by hand" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "config set hooks.pre_llm_call" "$2" && grep -q "config set mcp_servers.board" "$2" && printf "%s" "$3" | grep -q "by hand"' \
  sh "$CODE" "$RUN/stub-hermes-hooks.log" "$OUT"
check "... while the tool hook, whose list was empty, is set" grep -q "config set hooks.post_tool_call" "$RUN/stub-hermes-hooks.log"
check "... and its other hook is untouched" jtrue "$RUN/stub-hermes-hooks/hermes-config.json" "d.hooks.pre_llm_call.length === 1 && d.hooks.pre_llm_call[0].command === '/usr/local/bin/their-hook.sh'"

inst hermes-notoken --yes --only hermes
check "hermes without a token: refuses, saying how to give one, changing nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--token-file" && ! grep -q "config set" "$3" 2>/dev/null' sh "$CODE" "$OUT" "$RUN/stub-hermes-notoken.log"

inst hermes-local --yes --local --token "$TOKEN" --only hermes
check "hermes local: the server is the Mac app's" \
  jtrue "$RUN/stub-hermes-local/hermes-config.json" "d.mcp_servers.board.url === 'http://127.0.0.1:4137/api/mcp'"
check "hermes local: post_tool_call runs after write_file, patch and todo: the Mac app's board reads the files" \
  jtrue "$RUN/stub-hermes-local/hermes-config.json" "d.hooks.post_tool_call.length === 1 && d.hooks.post_tool_call[0].matcher === 'write_file|patch|todo'"
inst hermes-local --yes --origin "$ORIGIN" --only hermes
check "... a switch to the hosted board narrows Board's own hook to todo, once" \
  sh -c '[ "$1" -eq 0 ] && node -e "const d=JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\")); process.exit(d.hooks.post_tool_call.length === 1 && d.hooks.post_tool_call[0].matcher === \"todo\" ? 0 : 1)" "$2" && [ "$(grep -c "config set hooks.post_tool_call" "$3")" = 2 ]' \
  sh "$CODE" "$RUN/stub-hermes-local/hermes-config.json" "$RUN/stub-hermes-local.log"
inst hermes-local --yes --uninstall
check "... and uninstall still takes it all back: no config.yaml, Hermes's config empty" \
  sh -c '[ "$1" -eq 0 ] && [ ! -e "$2" ] && node -e "process.exit(Object.keys(JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\"))).length ? 1 : 0)" "$3"' \
  sh "$CODE" "$RUN/homes/hermes-local/.hermes/config.yaml" "$RUN/stub-hermes-local/hermes-config.json"

# Board's post_tool_call hook as the person changed it is theirs: no install puts back the
# matcher or the timeout Board wrote (the P4 review). hset NAME VALUE: set it as the person
# would, through Hermes; htool NAME: the hook as Hermes now holds it.
hset() {
  env -i BOARD_LOCAL_HEALTH="http://127.0.0.1:$PORT/health/board" PATH="$STUBS:/usr/bin:/bin" HOME="$RUN/homes/$1" STUB_LOG="$RUN/stub-$1.log" STUB_STATE="$RUN/stub-$1" \
    "$STUBS/hermes" config set hooks.post_tool_call "$2" > /dev/null
}
htool() { node -e 'const h=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).hooks.post_tool_call; process.stdout.write(h.map((x) => x.matcher + "/" + x.timeout).join(","))' "$RUN/stub-$1/hermes-config.json"; }
for hcase in widened:local narrowed:local timeout:hosted; do
  hname=hermes-mine-${hcase%%:*}
  mkdir -p "$RUN/homes/$hname/.hermes"
  if [ "${hcase#*:}" = local ]; then hfirst=--local hthen=--origin; else hfirst=--origin hthen=--local; fi
  if [ "$hfirst" = --local ]; then inst "$hname" --yes --local --token "$TOKEN" --only hermes; else inst "$hname" --yes --origin "$ORIGIN" --token "$TOKEN" --only hermes; fi
  hcmd="'$RUN/homes/$hname/.board/hook.sh' tool hermes"
  case ${hcase%%:*} in
    widened) hmine="write_file|patch|todo|terminal/30" hjson="[{\"matcher\": \"write_file|patch|todo|terminal\", \"command\": $(node -e 'process.stdout.write(JSON.stringify(process.argv[1]))' "$hcmd"), \"timeout\": 30}]" ;;
    narrowed) hmine="todo/10" hjson="[{\"matcher\": \"todo\", \"command\": $(node -e 'process.stdout.write(JSON.stringify(process.argv[1]))' "$hcmd"), \"timeout\": 10}]" ;;
    timeout) hmine="todo/30" hjson="[{\"matcher\": \"todo\", \"command\": $(node -e 'process.stdout.write(JSON.stringify(process.argv[1]))' "$hcmd"), \"timeout\": 30}]" ;;
  esac
  hset "$hname" "$hjson"
  inst "$hname" --yes --only hermes
  check "hermes, Board's tool hook ${hcase%%:*} by the person (${hcase#*:} board): a re-install leaves it as they made it, and says so" \
    sh -c '[ "$1" -eq 0 ] && [ "$2" = "$3" ] && printf "%s" "$4" | grep -q "post_tool_call.*as you changed it"' sh "$CODE" "$(htool "$hname")" "$hmine" "$OUT"
  if [ "$hthen" = --local ]; then inst "$hname" --yes --local --only hermes; else inst "$hname" --yes --origin "$ORIGIN" --only hermes; fi
  check "... and so does a switch to the other board" sh -c '[ "$1" -eq 0 ] && [ "$2" = "$3" ]' sh "$CODE" "$(htool "$hname")" "$hmine"
done

inst hermes-dry --dry-run --token "$TOKEN" --only hermes
check "hermes dry run: never runs hermes (a first run would make its home), writes nothing, says what it would set" \
  sh -c '[ "$1" -eq 0 ] && [ ! -s "$2" ] && [ -z "$(find "$3" -mindepth 1 -print)" ] && printf "%s" "$4" | grep -q "would: hermes config set mcp_servers.board"' \
  sh "$CODE" "$RUN/stub-hermes-dry.log" "$RUN/homes/hermes-dry" "$OUT"

inst hermes-changed --yes --token "$TOKEN" --only hermes
node -e 'const f=process.argv[1],fs=require("fs"),d=JSON.parse(fs.readFileSync(f,"utf8")); d.mcp_servers.board.url="https://mine.example/mcp"; d.hooks.pre_llm_call.push({command:"/mine.sh"}); fs.writeFileSync(f,JSON.stringify(d))' "$RUN/stub-hermes-changed/hermes-config.json"
# ... as the person would make them, through Hermes, which saves config.yaml whole.
env -i BOARD_LOCAL_HEALTH="http://127.0.0.1:$PORT/health/board" PATH="$STUBS:/usr/bin:/bin" HOME="$RUN/homes/hermes-changed" STUB_LOG="$RUN/stub-hermes-changed.log" STUB_STATE="$RUN/stub-hermes-changed" \
  "$STUBS/hermes" config set model.default '"mine"' > /dev/null
inst hermes-changed --yes --uninstall
check "hermes uninstall after the person changed things: keeps them, says so, and keeps the record" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "mcp_servers.board" && printf "%s" "$2" | grep -q "by hand" && grep -q hermes-hook "$3"' \
  sh "$CODE" "$OUT" "$RUN/homes/hermes-changed/.board/installed"
check "... and both of the person's entries are still there" \
  jtrue "$RUN/stub-hermes-changed/hermes-config.json" "d.mcp_servers.board.url === 'https://mine.example/mcp' && d.hooks.pre_llm_call.length === 2"
check "... while Board's tool hook, which they left alone, is taken back" \
  jtrue "$RUN/stub-hermes-changed/hermes-config.json" "d.hooks.post_tool_call === undefined"

mkdir -p "$RUN/stub-hermes-toolhooks"
printf '{"hooks":{"post_tool_call":[{"matcher":"terminal","command":"/usr/local/bin/their-audit.sh"}]}}' > "$RUN/stub-hermes-toolhooks/hermes-config.json"
inst hermes-toolhooks --yes --token "$TOKEN" --only hermes
check "hermes: post_tool_call hooks already there are never rewritten either: the tool hook is left to add by hand" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "config set hooks.post_tool_call" "$2" && grep -q "config set hooks.pre_llm_call" "$2" && printf "%s" "$3" | grep -q "under hooks.post_tool_call"' \
  sh "$CODE" "$RUN/stub-hermes-toolhooks.log" "$OUT"
check "... and theirs is untouched" jtrue "$RUN/stub-hermes-toolhooks/hermes-config.json" "d.hooks.post_tool_call.length === 1 && d.hooks.post_tool_call[0].command === '/usr/local/bin/their-audit.sh'"
inst hermes-toolhooks --yes --uninstall
check "... and uninstall takes back only Board's prompt hook and server, theirs kept" \
  jtrue "$RUN/stub-hermes-toolhooks/hermes-config.json" "JSON.stringify(d) === JSON.stringify({hooks: {post_tool_call: [{matcher: 'terminal', command: '/usr/local/bin/their-audit.sh'}]}})"

# ------------------------------------------------------------- upgrade from the installer before A4
section "install.sh: over an install made before the tool hooks (run with $ISH)"
if git -C "$REPO" show c9a1758:install.sh > "$RUN/install-c9a1758.sh" 2> /dev/null; then
  UH=$RUN/homes/upgrade
  mkdir -p "$UH/.cursor" "$UH/.gemini"
  printf '{\n  "version": 1,\n  "hooks": {\n    "stop": [\n      {\n        "command": "./their-stop.sh"\n      }\n    ]\n  }\n}\n' > "$UH/.cursor/hooks.json"
  printf '{}\n' > "$UH/.gemini/settings.json"
  cp "$UH/.cursor/hooks.json" "$RUN/upgrade-cursor.before"
  IINSTALL=$RUN/install-c9a1758.sh
  inst upgrade --yes --token "$TOKEN" --only cursor,gemini,hermes
  check "before: the c9a1758 installer installs Cursor, Gemini and Hermes with no tool hook" \
    sh -c '[ "$1" -eq 0 ] && node -e "const fs=require(\"fs\"), c=JSON.parse(fs.readFileSync(process.argv[1],\"utf8\")), g=JSON.parse(fs.readFileSync(process.argv[2],\"utf8\")), h=JSON.parse(fs.readFileSync(process.argv[3],\"utf8\")); process.exit(!c.hooks.afterFileEdit && !g.hooks.AfterTool && !(h.hooks||{}).post_tool_call ? 0 : 1)" "$2/.cursor/hooks.json" "$2/.gemini/extensions/myboard/hooks/hooks.json" "$3"' \
    sh "$CODE" "$UH" "$RUN/stub-upgrade/hermes-config.json"
  IINSTALL=
  inst upgrade --yes --only cursor,gemini,hermes
  check "this installer over it adds the to-do hooks, AfterTool and post_tool_call, once each, and no edit hook: the board is hosted" \
    sh -c '[ "$1" -eq 0 ] && node -e "const fs=require(\"fs\"), c=JSON.parse(fs.readFileSync(process.argv[1],\"utf8\")), g=JSON.parse(fs.readFileSync(process.argv[2],\"utf8\")), h=JSON.parse(fs.readFileSync(process.argv[3],\"utf8\")); process.exit(!c.hooks.afterFileEdit && c.hooks.stop.length === 2 && g.hooks.AfterTool.length === 1 && g.hooks.AfterTool[0].matcher === \"write_todos\" && h.hooks.post_tool_call.length === 1 && h.hooks.post_tool_call[0].matcher === \"todo\" && h.hooks.pre_llm_call.length === 1 ? 0 : 1)" "$2/.cursor/hooks.json" "$2/.gemini/extensions/board/hooks/hooks.json" "$3"' \
    sh "$CODE" "$UH" "$RUN/stub-upgrade/hermes-config.json"
  inst upgrade --yes --uninstall
  check "... and uninstall takes all of it back: Cursor's hooks.json as it was, no extension, Hermes's config empty" \
    sh -c '[ "$1" -eq 0 ] && cmp -s "$2/.cursor/hooks.json" "$3" && [ ! -e "$2/.gemini/extensions/board" ] && node -e "process.exit(Object.keys(JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\"))).length === 0 ? 0 : 1)" "$4"' \
    sh "$CODE" "$UH" "$RUN/upgrade-cursor.before" "$RUN/stub-upgrade/hermes-config.json"
  # c9a1758 kept no record of a config.yaml Hermes made for it (hermes-left came later), so across
  # the rename that file stays, holding nothing of Board's.
  check "... and the config.yaml Hermes made for the old install holds nothing of Board's" \
    sh -c '[ ! -e "$1/config.yaml" ] || [ "$(tr -d " \n" < "$1/config.yaml")" = "{}" ]' sh "$UH/.hermes"

  XU=$RUN/homes/upgrade-cx/.codex
  mkdir -p "$XU"
  printf 'model = "x"\n' > "$XU/config.toml"
  # As a board at https://self.example serves each: only the default-origin line differs.
  for u in "$INSTALL:served-upgrade-https" "$RUN/install-c9a1758.sh:served-c9a1758"; do
    # (the old installer names the line MYBOARD_DEFAULT_ORIGIN)
    sed "s|^\(MY\)*BOARD_DEFAULT_ORIGIN='[^']*'\$|\1BOARD_DEFAULT_ORIGIN='https://self.example'|" "${u%:*}" > "$RUN/${u##*:}.sh"
  done
  IINSTALL=$RUN/served-c9a1758.sh
  inst upgrade-cx --yes --token "$TOKEN" --only codex
  check "before: the c9a1758 installer connects Codex without the plugin, two hooks" \
    jtrue "$XU/hooks.json" "Object.keys(d.hooks).sort().join() === 'Stop,UserPromptSubmit'"
  IINSTALL=$RUN/served-upgrade-https.sh
  inst upgrade-cx --yes --only codex
  check "this installer over it keeps the two hooks, once each: a hosted board gets no tool hook" \
    jtrue "$XU/hooks.json" "Object.keys(d.hooks).sort().join() === 'Stop,UserPromptSubmit' && d.hooks.Stop.length === 1 && d.hooks.UserPromptSubmit.length === 1"
  inst upgrade-cx --yes --uninstall
  IINSTALL=
  check "... and uninstall takes both back: no hooks.json, config.toml as it was" \
    sh -c '[ "$1" -eq 0 ] && [ ! -e "$2/hooks.json" ] && [ "$(cat "$2/config.toml")" = "model = \"x\"" ]' sh "$CODE" "$XU"
else
  printf 'SKIP  no git history with c9a1758 here, so the upgrade from it is not tested\n'
fi

# ---------------------------------------------------------- upgrade from 1e9ce18, the edit hooks hosted
section "install.sh: over 1e9ce18, which gave a hosted board the edit hooks (run with $ISH)"
if git -C "$REPO" show 1e9ce18:install.sh > "$RUN/install-1e9ce18.sh" 2> /dev/null; then
  EH=$RUN/homes/up-1e9
  mkdir -p "$EH/.cursor" "$EH/.gemini" "$EH/.hermes"
  printf '{"mcpServers": {"theirs": {"url": "https://t.example/mcp"}}}\n' > "$EH/.cursor/mcp.json"
  printf '{\n    "version": 1,\n    "hooks": {\n        "stop": [{"command": "./their-stop.sh"}]\n    }\n}\n' > "$EH/.cursor/hooks.json"
  printf '{}\n' > "$EH/.gemini/settings.json"
  printf '# mine\nmodel:\n  default: x\n' > "$EH/.hermes/config.yaml"
  for f in .cursor/mcp.json .cursor/hooks.json .hermes/config.yaml; do cp -p "$EH/$f" "$RUN/up-1e9.$(basename "$f").before"; done
  IINSTALL=$RUN/install-1e9ce18.sh
  inst up-1e9 --yes --token "$TOKEN" --only cursor,gemini,hermes
  check "before: 1e9ce18 gives a hosted board afterFileEdit, AfterTool on the edit tools and post_tool_call on them" \
    sh -c '[ "$1" -eq 0 ] && node -e "const fs=require(\"fs\"), c=JSON.parse(fs.readFileSync(process.argv[1],\"utf8\")), g=JSON.parse(fs.readFileSync(process.argv[2],\"utf8\")), h=JSON.parse(fs.readFileSync(process.argv[3],\"utf8\")); process.exit(c.hooks.afterFileEdit.length === 1 && g.hooks.AfterTool[0].matcher === \"write_file|replace|write_todos\" && h.hooks.post_tool_call[0].matcher === \"write_file|patch|todo\" ? 0 : 1)" "$2/.cursor/hooks.json" "$2/.gemini/extensions/myboard/hooks/hooks.json" "$3"' \
    sh "$CODE" "$EH" "$RUN/stub-up-1e9/hermes-config.json"
  IINSTALL=
  inst up-1e9 --yes --only cursor,gemini,hermes
  check "this installer over it takes the edit hooks back: no afterFileEdit, AfterTool on write_todos, post_tool_call on todo" \
    sh -c '[ "$1" -eq 0 ] && node -e "const fs=require(\"fs\"), c=JSON.parse(fs.readFileSync(process.argv[1],\"utf8\")), g=JSON.parse(fs.readFileSync(process.argv[2],\"utf8\")), h=JSON.parse(fs.readFileSync(process.argv[3],\"utf8\")); process.exit(!(\"afterFileEdit\" in c.hooks) && c.hooks.stop.length === 2 && c.hooks.sessionStart.length === 1 && g.hooks.AfterTool[0].matcher === \"write_todos\" && h.hooks.post_tool_call.length === 1 && h.hooks.post_tool_call[0].matcher === \"todo\" ? 0 : 1)" "$2/.cursor/hooks.json" "$2/.gemini/extensions/board/hooks/hooks.json" "$3"' \
    sh "$CODE" "$EH" "$RUN/stub-up-1e9/hermes-config.json"
  inst up-1e9 --yes --only cursor,gemini,hermes
  check "... a second run changes nothing" sh -c '[ "$1" -eq 0 ] && [ "$(grep -c "config set hooks.post_tool_call" "$2")" = 2 ]' sh "$CODE" "$RUN/stub-up-1e9.log"
  inst up-1e9 --yes --uninstall
  check "... and uninstall leaves Cursor's mcp.json and hooks.json and Hermes's config.yaml byte for byte as before 1e9ce18, and no extension" \
    sh -c '[ "$1" -eq 0 ] && cmp -s "$2/.cursor/mcp.json" "$3/up-1e9.mcp.json.before" && cmp -s "$2/.cursor/hooks.json" "$3/up-1e9.hooks.json.before" && cmp -s "$2/.hermes/config.yaml" "$3/up-1e9.config.yaml.before" && [ ! -e "$2/.gemini/extensions/board" ]' \
    sh "$CODE" "$EH" "$RUN"

  # TERM between the edit that takes afterFileEdit out of hooks.json and its record.
  TH=$RUN/homes/up-1e9-term
  mkdir -p "$TH/.cursor"
  printf '{\n    "version": 1,\n    "hooks": {}\n}\n' > "$TH/.cursor/hooks.json"
  cp -p "$TH/.cursor/hooks.json" "$RUN/up-1e9-term.before"
  IINSTALL=$RUN/install-1e9ce18.sh
  inst up-1e9-term --yes --token "$TOKEN" --only cursor
  IINSTALL=
  cp -p "$TH/.cursor/hooks.json" "$RUN/up-1e9-term.mid"
  # The old install's record: the new one is not written yet when TERM comes
  grep -F "/.cursor/hooks.json" "$TH/.myboard/installed" > "$RUN/up-1e9-term.record"
  SLOWFILE=slow-mv
  inst_term up-1e9-term "/.cursor/hooks.json" --yes --only cursor
  SLOWFILE=
  # Across the rename the first edit is the old install's hooks coming out: a TERM there leaves
  # hooks.json whole, the old record still listing them for the next run, and none of Board's yet.
  check "TERM while the old install's hooks come out of Cursor's hooks.json: valid JSON, still on the old record, nothing of Board's" \
    sh -c '[ "$1" = 130 ] && node -e "JSON.parse(require(\"fs\").readFileSync(process.argv[1], \"utf8\"))" "$2" && ! grep -q "/.board/hook.sh" "$2" && grep -F "/.cursor/hooks.json" "$3" | cmp -s - "$4"' \
    sh "$CODE" "$TH/.cursor/hooks.json" "$TH/.myboard/installed" "$RUN/up-1e9-term.record"
  inst up-1e9-term --yes --only cursor
  check "... the next run takes it out" jtrue "$TH/.cursor/hooks.json" "!('afterFileEdit' in d.hooks) && d.hooks.stop.length === 1"
  inst up-1e9-term --yes --uninstall
  check "... and uninstall leaves the file as it was before 1e9ce18" cmp -s "$TH/.cursor/hooks.json" "$RUN/up-1e9-term.before"
else
  printf 'SKIP  no git history with 1e9ce18 here, so the upgrade from it is not tested\n'
fi

# ----------------------------------------------------------------------------------- Cursor
section "install.sh: Cursor (run with $ISH)"
CH2=$RUN/homes/cursor
mkdir -p "$CH2/.cursor"
printf '{"mcpServers": {"theirs": {"url": "https://t.example/mcp"}}}\n' > "$CH2/.cursor/mcp.json"
chmod 644 "$CH2/.cursor/mcp.json"
printf '{\n    "version": 1,\n    "hooks": {\n        "stop": [{"command": "./their-stop.sh"}]\n    }\n}\n' > "$CH2/.cursor/hooks.json"
cp "$CH2/.cursor/mcp.json" "$RUN/cursor-mcp.before"
cp "$CH2/.cursor/hooks.json" "$RUN/cursor-hooks.before"
inst cursor --yes --token-file "$RUN/token-file" --only cursor
CQ="'$CH2/.board/hook.sh'"
check "cursor: exits 0" test "$CODE" -eq 0
check "cursor: mcp.json gets board with the bearer and \${workspaceFolder}, beside their server" \
  jtrue "$CH2/.cursor/mcp.json" "d.mcpServers.theirs.url === 'https://t.example/mcp' && JSON.stringify(d.mcpServers.board) === JSON.stringify({url: '$ORIGIN/api/mcp', headers: {Authorization: 'Bearer $TOKEN', 'x-board-folder': '\${workspaceFolder}', 'x-board-client': '$VERSION'}})"
check "cursor: hooks.json runs hook.sh on sessionStart, beforeSubmitPrompt and stop, after their hook" \
  jtrue "$CH2/.cursor/hooks.json" "d.version === 1 && d.hooks.sessionStart[0].command === process.argv[3] + ' session-start cursor' && d.hooks.beforeSubmitPrompt[0].command === process.argv[3] + ' prompt cursor' && d.hooks.stop.length === 2 && d.hooks.stop[0].command === './their-stop.sh' && d.hooks.stop[1].command === process.argv[3] + ' stop cursor'" "$CQ"
check "cursor, a hosted board: no afterFileEdit, which it could do nothing with (plans/0059 P4)" \
  jtrue "$CH2/.cursor/hooks.json" "!('afterFileEdit' in d.hooks)"
check "cursor: the skill and an always-applied rule" \
  sh -c 'cmp -s "$1/skills/board/SKILL.md" "$2" && grep -q "alwaysApply: true" "$1/rules/board.mdc"' sh "$CH2/.cursor" "$REPO/shared/skills/board/SKILL.md"
check "cursor: notes that Cursor can also load the Claude Code plugin" has "$OUT" "Third-Party"
inst cursor --yes --only cursor
check "cursor again: changes nothing" sh -c '[ "$1" -eq 0 ] && [ "$(printf "%s" "$2" | grep -c "already has")" = 2 ]' sh "$CODE" "$OUT"
inst cursor --yes --uninstall
# jsame A B: the two files hold the same JSON
jsame() { node -e 'const r = (f) => JSON.stringify(JSON.parse(require("fs").readFileSync(f, "utf8"))); process.exit(r(process.argv[1]) === r(process.argv[2]) ? 0 : 1)' "$1" "$2"; }
cursor_back() { cmp -s "$CH2/.cursor/mcp.json" "$RUN/cursor-mcp.before" && cmp -s "$CH2/.cursor/hooks.json" "$RUN/cursor-hooks.before" && [ "$(mode "$CH2/.cursor/mcp.json")" = "-rw-r--r--" ]; }
check "cursor uninstall: mcp.json and hooks.json are back byte for byte, in their own formatting, and mcp.json's mode too" cursor_back
check "cursor uninstall: the skill and rule are gone" sh -c '[ ! -e "$1/skills/board" ] && [ ! -e "$1/rules/board.mdc" ]' sh "$CH2/.cursor"

CL=$RUN/homes/cursor-local
mkdir -p "$CL/.cursor"
printf '{\n    "version": 1,\n    "hooks": {\n        "stop": [{"command": "./their-stop.sh"}]\n    }\n}\n' > "$CL/.cursor/hooks.json"
cp "$CL/.cursor/hooks.json" "$RUN/cursor-local.before"
inst cursor-local --yes --local --token "$TOKEN" --only cursor
check "cursor, the Mac app's board: afterFileEdit runs hook.sh tool cursor, so an edit inside a board reaches it" \
  jtrue "$CL/.cursor/hooks.json" "d.hooks.afterFileEdit.length === 1 && d.hooks.afterFileEdit[0].command === process.argv[3] + ' tool cursor'" "'$CL/.board/hook.sh'"
inst cursor-local --yes --origin "$ORIGIN" --only cursor
check "... a switch to the hosted board takes Board's afterFileEdit back out, the rest kept" \
  jtrue "$CL/.cursor/hooks.json" "!('afterFileEdit' in d.hooks) && d.hooks.sessionStart.length === 1 && d.hooks.stop.length === 2"
check "... and that is on record: nothing of afterFileEdit left in it" sh -c '! grep -q afterFileEdit "$1"' sh "$CL/.board/installed"
inst cursor-local --yes --local --only cursor
check "... and back to the Mac app's board puts it in again, once" jtrue "$CL/.cursor/hooks.json" "d.hooks.afterFileEdit.length === 1"
inst cursor-local --yes --uninstall
check "... and uninstall leaves hooks.json byte for byte as it was" cmp -s "$CL/.cursor/hooks.json" "$RUN/cursor-local.before"

CM=$RUN/homes/cursor-mine
mkdir -p "$CM/.cursor"
inst cursor-mine --yes --local --token "$TOKEN" --only cursor
node -e 'const fs=require("fs"),f=process.argv[1],d=JSON.parse(fs.readFileSync(f,"utf8")); d.hooks.afterFileEdit[0].timeout=30; fs.writeFileSync(f, JSON.stringify(d,null,2)+"\n")' "$CM/.cursor/hooks.json"
inst cursor-mine --yes --origin "$ORIGIN" --only cursor
check "cursor: an afterFileEdit entry the person changed is theirs: a switch to the hosted board keeps it, and says so" \
  sh -c '[ "$1" -eq 0 ] && node -e "const d=JSON.parse(require(\"fs\").readFileSync(process.argv[1],\"utf8\")); process.exit(d.hooks.afterFileEdit.length === 1 && d.hooks.afterFileEdit[0].timeout === 30 ? 0 : 1)" "$2" && printf "%s" "$3" | grep -q "kept hooks.afterFileEdit"' \
  sh "$CODE" "$CM/.cursor/hooks.json" "$OUT"

mkdir -p "$RUN/homes/cursor-new/.cursor"
inst cursor-new --yes --local --token "$TOKEN" --only cursor
check "cursor, no config yet: new files, hooks.json with version 1, mcp.json mode 600 (it holds the token)" \
  sh -c 'node -e "const d=require(process.argv[1]); process.exit(d.version===1?0:1)" "$1/hooks.json" && [ "$(ls -l "$1/mcp.json" | cut -c1-10)" = "-rw-------" ]' sh "$RUN/homes/cursor-new/.cursor"
check "cursor local: the Mac app's board" jtrue "$RUN/homes/cursor-new/.cursor/mcp.json" "d.mcpServers.board.url === 'http://127.0.0.1:4137/api/mcp'"
inst cursor-new --yes --uninstall
check "cursor uninstall: files Board created are removed" sh -c '[ -z "$(find "$1" -type f -print)" ]' sh "$RUN/homes/cursor-new/.cursor"

mkdir -p "$RUN/homes/cursor-v2/.cursor"
printf '{"version": 2, "hooks": {}}\n' > "$RUN/homes/cursor-v2/.cursor/hooks.json"
inst cursor-v2 --yes --token "$TOKEN" --only cursor
check "cursor: a hooks.json version of theirs is never changed" jtrue "$RUN/homes/cursor-v2/.cursor/hooks.json" "d.version === 2 && d.hooks.stop.length === 1"
mkdir -p "$RUN/homes/cursor-empty/.cursor"
: > "$RUN/homes/cursor-empty/.cursor/hooks.json"
inst cursor-empty --yes --token "$TOKEN" --only cursor
check "cursor: an empty hooks.json is no config yet, and gets version 1" jtrue "$RUN/homes/cursor-empty/.cursor/hooks.json" "d.version === 1"

mkdir -p "$RUN/homes/cursor-theirs/.cursor"
printf '{"mcpServers":{"board":{"url":"https://my.own.example/mcp"}}}\n' > "$RUN/homes/cursor-theirs/.cursor/mcp.json"
cp "$RUN/homes/cursor-theirs/.cursor/mcp.json" "$RUN/cursor-theirs.before"
inst cursor-theirs --yes --token "$TOKEN" --only cursor
check "cursor: an MCP server named board that is not Board's: stops before changing anything" \
  sh -c '[ "$1" -ne 0 ] && cmp -s "$2/mcp.json" "$3" && [ ! -e "$2/hooks.json" ] && printf "%s" "$4" | grep -q "board"' \
  sh "$CODE" "$RUN/homes/cursor-theirs/.cursor" "$RUN/cursor-theirs.before" "$OUT"

# A node first on PATH that logs its argv, so the token can be looked for in the JSON tool's.
mkdir -p "$RUN/argv-bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> "%s"\nexec "%s" "$@"\n' "$RUN/argv.log" "$NODE_BIN" > "$RUN/argv-bin/node"
chmod +x "$RUN/argv-bin/node"
mkdir -p "$RUN/homes/cursor-argv/.cursor"
printf '{"mcpServers":{}}\n' > "$RUN/homes/cursor-argv/.cursor/mcp.json"
chmod 644 "$RUN/homes/cursor-argv/.cursor/mcp.json"
IPATH="$RUN/argv-bin:$STUBS:/usr/bin:/bin:/usr/sbin:/sbin"
inst cursor-argv --yes --token-file "$RUN/token-file" --only cursor
inst cursor-argv --yes --only cursor
inst cursor-argv --yes --uninstall
IPATH=
check "cursor: the token never reaches the JSON tool's argv (ps), on install, re-run or uninstall" \
  sh -c 'grep -q "mcpServers" "$1" && ! grep -q "$2" "$1"' sh "$RUN/argv.log" "$TOKEN"
inst cursor-mode --yes --token "$TOKEN" --only cursor
mkdir -p "$RUN/homes/cursor-mode/.cursor"
printf '{"mcpServers":{}}\n' > "$RUN/homes/cursor-mode/.cursor/mcp.json"
chmod 644 "$RUN/homes/cursor-mode/.cursor/mcp.json"
inst cursor-mode --yes --token "$TOKEN" --only cursor
check "cursor: an mcp.json others could read is made private once it holds the token, and says so" \
  sh -c '[ "$(ls -l "$1" | cut -c1-10)" = "-rw-------" ] && printf "%s" "$2" | grep -q "mode 600"' sh "$RUN/homes/cursor-mode/.cursor/mcp.json" "$OUT"

mkdir -p "$RUN/homes/cursor-notoken/.cursor"
inst cursor-notoken --yes --only cursor
check "cursor without a token: refuses and writes nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--token-file" && [ -z "$(find "$3" -type f -print)" ]' sh "$CODE" "$OUT" "$RUN/homes/cursor-notoken/.cursor"

mkdir -p "$RUN/homes/cursor-dry/.cursor"
inst cursor-dry --dry-run --token "$TOKEN" --only cursor
check "cursor dry run: writes nothing" sh -c '[ "$1" -eq 0 ] && [ -z "$(find "$2" -mindepth 1 -print)" ]' sh "$CODE" "$RUN/homes/cursor-dry/.cursor"

# ----------------------------------------------------------------------------------- Gemini
section "install.sh: Gemini CLI and Antigravity (run with $ISH)"
GH=$RUN/homes/gemini
mkdir -p "$GH/.gemini"
printf '{}\n' > "$GH/.gemini/settings.json"
inst gemini --yes --token-file "$RUN/token-file" --only gemini,antigravity
GE=$GH/.gemini/extensions/board
check "gemini: exits 0" test "$CODE" -eq 0
check "gemini: the extension declares board over streamable HTTP, with the bearer and \${workspacePath}" \
  jtrue "$GE/gemini-extension.json" "d.name === 'board' && d.version && d.contextFileName === 'GEMINI.md' && JSON.stringify(d.mcpServers.board) === JSON.stringify({httpUrl: '$ORIGIN/api/mcp', headers: {Authorization: 'Bearer $TOKEN', 'x-board-folder': '\${workspacePath}', 'x-board-client': '$VERSION'}, timeout: 30000})"
check "gemini: the manifest is mode 600 (it holds the token)" test "$(mode "$GE/gemini-extension.json")" = "-rw-------"
check "gemini: hooks: SessionStart, BeforeAgent and AfterAgent run hook.sh for gemini" \
  jtrue "$GE/hooks/hooks.json" "const c = (e) => d.hooks[e][0].hooks[0]; c('SessionStart').command === process.argv[3] + ' session-start gemini' && c('BeforeAgent').command === process.argv[3] + ' prompt gemini' && c('AfterAgent').command === process.argv[3] + ' stop gemini' && c('BeforeAgent').type === 'command' && c('BeforeAgent').timeout === 10000" "'$GH/.board/hook.sh'"
check "gemini, a hosted board: AfterTool runs hook.sh tool gemini after write_todos alone (plans/0059 P4)" \
  jtrue "$GE/hooks/hooks.json" "const g = d.hooks.AfterTool[0]; d.hooks.AfterTool.length === 1 && g.matcher === 'write_todos' && g.hooks[0].command === process.argv[3] + ' tool gemini' && g.hooks[0].type === 'command' && g.hooks[0].timeout === 10000" "'$GH/.board/hook.sh'"
check "gemini: GEMINI.md and the skill" sh -c 'cmp -s "$1/GEMINI.md" "$2/gemini/GEMINI.md" && cmp -s "$1/skills/board/SKILL.md" "$2/shared/skills/board/SKILL.md"' sh "$GE" "$REPO"
check "antigravity: not detected without its folders" sh -c 'printf "%s\n" "$1" | grep -E -q "^antigravity +no "' sh "$OUT"
GL=$RUN/homes/gemini-local
mkdir -p "$GL/.gemini"
printf '{}\n' > "$GL/.gemini/settings.json"
inst gemini-local --yes --local --token "$TOKEN" --only gemini
check "gemini, the Mac app's board: AfterTool after write_file, replace and write_todos" \
  jtrue "$GL/.gemini/extensions/board/hooks/hooks.json" "d.hooks.AfterTool.length === 1 && d.hooks.AfterTool[0].matcher === 'write_file|replace|write_todos'"
inst gemini-local --yes --origin "$ORIGIN" --only gemini
check "... and a switch to the hosted board narrows it to write_todos" \
  jtrue "$GL/.gemini/extensions/board/hooks/hooks.json" "d.hooks.AfterTool[0].matcher === 'write_todos'"
inst gemini-local --yes --uninstall
check "... and uninstall removes the extension" test ! -e "$GL/.gemini/extensions/board"

GA=$RUN/homes/agy
mkdir -p "$GA/.gemini/config"
inst agy --yes --token "$TOKEN" --only antigravity
AP=$GA/.gemini/config/plugins/board
check "antigravity: the plugin manifest" jtrue "$AP/plugin.json" "d.name === 'board' && d['\$schema'] === 'https://antigravity.google/schemas/v1/plugin.json'"
check "antigravity: mcp_config.json with serverUrl and the bearer, mode 600" \
  sh -c 'node -e "const d=require(process.argv[1]); process.exit(JSON.stringify(d.mcpServers.board)===JSON.stringify({serverUrl:process.argv[2],headers:{Authorization:\"Bearer \"+process.argv[3],\"x-board-client\":process.argv[4]}})?0:1)" "$1/mcp_config.json" "$2" "$3" "$4" && [ "$(ls -l "$1/mcp_config.json" | cut -c1-10)" = "-rw-------" ]' \
  sh "$AP" "$ORIGIN/api/mcp" "$TOKEN" "$VERSION"
check "antigravity: the skill, an always-on rule, and no hooks (no hook sees the prompt)" \
  sh -c 'cmp -s "$1/skills/board/SKILL.md" "$2" && grep -q "^trigger: always_on" "$1/rules/board.md" && [ ! -e "$1/hooks.json" ]' sh "$AP" "$REPO/shared/skills/board/SKILL.md"
check "antigravity: says the agent logs requests itself" has "$OUT" "board_log"
inst agy --yes --uninstall
check "antigravity uninstall: the plugin folder is gone, the config folder stays" sh -c '[ ! -e "$1/plugins" ] && [ -d "$1" ]' sh "$GA/.gemini/config"
inst gemini --yes --uninstall
check "gemini uninstall: the extension folder is gone, settings.json stays" sh -c '[ ! -e "$1/extensions" ] && [ -f "$1/settings.json" ]' sh "$GH/.gemini"

GT=$RUN/homes/gemini-theirs
mkdir -p "$GT/.gemini/extensions/board"
printf '{"name":"board","version":"9.9.9"}\n' > "$GT/.gemini/extensions/board/gemini-extension.json"
inst gemini-theirs --yes --token "$TOKEN" --only gemini
check "gemini: an extension named board that is not Board's: stops and leaves it" \
  sh -c '[ "$1" -ne 0 ] && grep -q 9.9.9 "$2/gemini-extension.json" && [ ! -e "$2/hooks" ]' sh "$CODE" "$GT/.gemini/extensions/board"

GN=$RUN/homes/gemini-notoken
mkdir -p "$GN/.gemini/config"
printf '{}\n' > "$GN/.gemini/settings.json"
inst gemini-notoken --yes --only gemini,antigravity
check "gemini and antigravity without a token: refuse and write nothing" \
  sh -c '[ "$1" -ne 0 ] && [ ! -e "$2/extensions" ] && [ ! -e "$2/config/plugins" ]' sh "$CODE" "$GN/.gemini"

IHOME="$RUN/homes/we ird \"dq\" 'sq' back\\slash \$(touch PWNED3)"
mkdir -p "$IHOME/.cursor" "$IHOME/.gemini/config"
printf '{}\n' > "$IHOME/.gemini/settings.json"
inst weird2 --yes --token "$TOKEN" --only cursor,gemini,antigravity,hermes
# weird_hooks: every hook command written runs the installed hook.sh, read back through a shell
weird_hooks() {
  node -e '
    const fs = require("fs"), h = process.argv[1]
    const cmds = [
      ...Object.values(JSON.parse(fs.readFileSync(h + "/.cursor/hooks.json", "utf8")).hooks).map((g) => g[0].command),
      ...Object.values(JSON.parse(fs.readFileSync(h + "/.gemini/extensions/board/hooks/hooks.json", "utf8")).hooks).map((g) => g[0].hooks[0].command),
      ...JSON.parse(fs.readFileSync(process.argv[2], "utf8")).hooks.pre_llm_call.map((x) => x.command),
      ...JSON.parse(fs.readFileSync(process.argv[2], "utf8")).hooks.post_tool_call.map((x) => x.command),
    ]
    process.stdout.write(cmds.join("\n") + "\n")' "$IHOME" "$RUN/stub-weird2/hermes-config.json" > "$RUN/weird-cmds" || return 1
  [ "$(wc -l < "$RUN/weird-cmds" | tr -d ' ')" = 9 ] || return 1
  while IFS= read -r c; do
    # The first word, as a shell reads it, is the hook path; nothing else may run.
    first=$(sh -c "set -- $c; printf '%s' \"\$1\"") || return 1
    [ "$first" = "$IHOME/.board/hook.sh" ] || return 1
  done < "$RUN/weird-cmds"
}
check "a HOME with spaces, quotes, a backslash and \$(...): Cursor, Gemini, Antigravity and Hermes install" \
  sh -c '[ "$1" -eq 0 ] && node -e "JSON.parse(require(\"fs\").readFileSync(process.argv[1], \"utf8\"))" "$2/.gemini/config/plugins/board/mcp_config.json"' sh "$CODE" "$IHOME"
check "... and every hook command written names the hook path exactly" weird_hooks
inst weird2 --yes --only cursor
check "... and a second run finds its Cursor hooks again instead of adding them twice" \
  jtrue "$IHOME/.cursor/hooks.json" "d.hooks.sessionStart.length === 1 && d.hooks.beforeSubmitPrompt.length === 1 && !d.hooks.afterFileEdit && d.hooks.stop.length === 1"
inst weird2 --yes --uninstall
check "... and uninstalls, leaving their folders as they were" \
  sh -c '[ "$1" -eq 0 ] && [ ! -e "$2/.board" ] && [ -z "$(find "$2/.cursor" "$2/.gemini" -type f ! -name settings.json -print)" ]' sh "$CODE" "$IHOME"
check "... and nothing in the path was ever run" sh -c '[ -z "$(find "$1" -name "PWNED*" -print)" ] && [ ! -e PWNED3 ]' sh "$RUN"
IHOME=

# ------------------------------------------------------------------- a board of another origin
section "install.sh: a board other than the one its plugins name (run with $ISH)"
# A board serves install.sh with BOARD_DEFAULT_ORIGIN rewritten to itself, and nothing else
# (board lib/plugin/stamp.ts); these copies are made the same way.
served() { sed "s|^BOARD_DEFAULT_ORIGIN='[^']*'\$|BOARD_DEFAULT_ORIGIN='$1'|" "$INSTALL" > "$2"; }
served https://self.example "$RUN/served-https.sh"
served http://127.0.0.1:4137 "$RUN/served-mac.sh"
check "served copies: only the default-origin line differs" \
  sh -c '[ "$(diff "$1" "$2" | grep -c "^[<>]")" = 2 ] && grep -q "^BOARD_DEFAULT_ORIGIN=.https://self.example.$" "$2"' sh "$INSTALL" "$RUN/served-https.sh"

IINSTALL=$RUN/served-https.sh
inst self-cc --yes --token "$TOKEN" --only claude-code
check "self-hosted https: Claude Code adds the board's own marketplace, by URL" \
  test "$(lines "$RUN/stub-self-cc.log" "claude plugin marketplace add https://self.example/plugin/board/marketplace.json --scope user")" = 1
check "... installs board@board from it, and still says /mcp → Authenticate" \
  sh -c '[ "$(grep -c -x -F "claude plugin install board@board --scope user" "$1")" = 1 ] && printf "%s" "$2" | grep -q "Authenticate"' sh "$RUN/stub-self-cc.log" "$OUT"
inst self-cc --yes --only claude-code
check "... a second run updates that marketplace instead of adding it again" \
  sh -c '[ "$(grep -c -x -F "claude plugin marketplace update board" "$1")" = 1 ] && [ "$(grep -c "marketplace add" "$1")" = 1 ]' sh "$RUN/stub-self-cc.log"
inst self-cc --yes --uninstall
check "... and uninstall removes the plugin and the marketplace" \
  sh -c 'grep -q -x -F "claude plugin uninstall board@board --scope user" "$1" && grep -q -x -F "claude plugin marketplace remove board --scope user" "$1"' sh "$RUN/stub-self-cc.log"

XH=$RUN/homes/self-cx/.codex
mkdir -p "$XH"
printf 'model = "x"\n' > "$XH/config.toml"
inst self-cx --yes --token "$TOKEN" --only codex
check "self-hosted https: Codex gets no plugin, since it adds marketplaces only from git or a folder" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q -E "plugin (marketplace add|add)" "$2"' sh "$CODE" "$RUN/stub-self-cx.log"
# CXTABLE ORIGIN: the [mcp_servers.board] table the installer writes for the board at ORIGIN
CXTABLE() { printf '[mcp_servers.board]\nurl = "%s/api/mcp"\nhttp_headers.x-board-client = "%s"\ntools.board_write.approval_mode = "approve"\n' "$1" "$VERSION"; }
check "... config.toml gains [mcp_servers.board] at the board, with board_write approved (bugs/1088), the person's lines kept" \
  sh -c '[ "$(cat "$1")" = "$(printf "model = \"x\"\n\n%s" "$2")" ]' sh "$XH/config.toml" "$(CXTABLE https://self.example)"
check "... hooks.json gets the two mcp_tool hooks on that server" \
  jtrue "$XH/hooks.json" "const h = (e) => d.hooks[e][0].hooks[0]; h('UserPromptSubmit').type === 'mcp_tool' && h('UserPromptSubmit').server === 'board' && h('UserPromptSubmit').tool === 'board_capture' && h('UserPromptSubmit').input.client === 'codex' && h('Stop').tool === 'board_stop' && h('Stop').input.stop_hook_active === '\${stop_hook_active}' && h('Stop').timeout === 15"
check "... and no PostToolUse: the board is hosted, a local file is nothing to it — the cloud plugin's hooks exactly" \
  jtrue "$XH/hooks.json" "!d.hooks.PostToolUse && JSON.stringify(d.hooks) === JSON.stringify(JSON.parse(require('fs').readFileSync(process.argv[3], 'utf8')).hooks)" "$MKT/codex/board/hooks/hooks.json"
check "... the skill goes to ~/.agents/skills/board" cmp -s "$RUN/homes/self-cx/.agents/skills/board/SKILL.md" "$REPO/shared/skills/board/SKILL.md"
check "... and it says so, then asks for the sign-in and the approval" \
  sh -c 'printf "%s" "$1" | grep -q "with no plugin" && printf "%s" "$1" | grep -q "codex mcp login board" && printf "%s\n" "$1" | sed -n "/^Next:\$/,\$p" | grep -q "^Approve Board.s hooks once in Codex"' sh "$OUT"
cp "$XH/config.toml" "$RUN/self-cx-config.after"
cp "$XH/hooks.json" "$RUN/self-cx-hooks.after"
inst self-cx --yes --only codex
check "... a second run changes nothing" sh -c 'cmp -s "$1" "$2" && cmp -s "$3" "$4"' sh "$XH/config.toml" "$RUN/self-cx-config.after" "$XH/hooks.json" "$RUN/self-cx-hooks.after"
inst self-cx --yes --uninstall
check "... uninstall: config.toml is the person's again, byte for byte, without codex mcp remove (it reformats the file)" \
  sh -c '! grep -q "codex mcp remove" "$1" && [ "$(od -c < "$2")" = "$(printf "model = \"x\"\n" | od -c)" ]' sh "$RUN/stub-self-cx.log" "$XH/config.toml"
check "... the hooks.json and the skill Board made are gone" sh -c '[ ! -e "$1/hooks.json" ] && [ ! -e "$2/.agents" ]' sh "$XH" "$RUN/homes/self-cx"

XT=$RUN/homes/self-theirs/.codex
mkdir -p "$XT"
printf '[mcp_servers.board]\nurl = "https://mine.example/mcp"\n' > "$XT/config.toml"
cp "$XT/config.toml" "$RUN/self-theirs.before"
inst self-theirs --yes --token "$TOKEN" --only codex
check "self-hosted, Codex: an MCP server named board that is not Board's: stops, changes nothing" \
  sh -c '[ "$1" -ne 0 ] && cmp -s "$2" "$3" && [ ! -e "$4/hooks.json" ] && printf "%s" "$5" | grep -q "codex mcp remove board"' \
  sh "$CODE" "$XT/config.toml" "$RUN/self-theirs.before" "$XT" "$OUT"

seed self-plugin codex-plugins "board@board${TAB}true"
inst self-plugin --yes --token "$TOKEN" --only codex
check "self-hosted, Codex: Board's plugin for the other board is installed: stops, naming it" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "codex plugin remove board@board" && [ ! -e "$3" ]' sh "$CODE" "$OUT" "$RUN/homes/self-plugin/.codex/config.toml"

XB=$RUN/homes/self-bad/.codex
mkdir -p "$XB"
printf 'mcp_servers = { other = { url = "https://o.example/mcp" } }\n' > "$XB/config.toml"
cp "$XB/config.toml" "$RUN/self-bad.before"
inst self-bad --yes --token "$TOKEN" --only codex
check "self-hosted, Codex: a config.toml Codex cannot load after the edit is put back as it was" \
  sh -c '[ "$1" -ne 0 ] && cmp -s "$2" "$3" && ! grep -q codex-mcp "$4" 2>/dev/null' sh "$CODE" "$XB/config.toml" "$RUN/self-bad.before" "$RUN/homes/self-bad/.board/installed"

# Uninstall takes out only the lines it added: the person's comments stay, wherever they are, and
# so does a file's missing last line end or its CRLFs. (Codex counts the comments before a table
# as the table's, so `codex mcp remove` took them: the C3-C5 review, I1.)
for cx_case in tail lastcomment nonl crlf; do
  XC=$RUN/homes/cx-$cx_case/.codex
  mkdir -p "$XC"
  case $cx_case in
    tail) printf 'model = "x"\n\n# trailing comment\n' ;;
    lastcomment) printf 'model = "gpt-5"\n\n[tui]\nnotifications = true\n# theme = "dark"   (try later)\n' ;;
    nonl) printf 'model = "x"' ;;
    crlf) printf 'model = "x"\r\n# c\r\n' ;;
  esac > "$XC/config.toml"
  cp "$XC/config.toml" "$RUN/cx-$cx_case.before"
  inst "cx-$cx_case" --yes --token "$TOKEN" --only codex
  installed_ok=$CODE
  inst "cx-$cx_case" --yes --uninstall
  check "self-hosted, Codex ($cx_case): install, then uninstall, leaves config.toml byte for byte as it was" \
    sh -c '[ "$1" -eq 0 ] && [ "$2" -eq 0 ] && cmp -s "$3" "$4"' sh "$installed_ok" "$CODE" "$XC/config.toml" "$RUN/cx-$cx_case.before"
done

XA=$RUN/homes/cx-after/.codex
mkdir -p "$XA"
printf 'model = "x"\n' > "$XA/config.toml"
inst cx-after --yes --token "$TOKEN" --only codex
# What Codex appends when the person trusts the hooks, and a note of theirs under Board's table.
printf '# my note, after it\n\n[hooks.state."x"]\ntrusted_hash = "h"\n' >> "$XA/config.toml"
inst cx-after --yes --uninstall
check "... a note of the person's under Board's table, and a table Codex added after it, stay; only Board's lines go" \
  sh -c '[ "$1" -eq 0 ] && [ "$(cat "$2")" = "$(printf "model = \"x\"\n# my note, after it\n\n[hooks.state.\"x\"]\ntrusted_hash = \"h\"")" ]' sh "$CODE" "$XA/config.toml"

XO=$RUN/homes/cx-old/.codex
mkdir -p "$XO"
printf 'model = "x"\n# mine\n' > "$XO/config.toml"
inst cx-old --yes --token "$TOKEN" --only codex
# The table as the installer wrote it before bugs/1088: the url alone, recorded with no <US>GAP.
awk '!/^tools\./' "$XO/config.toml" > "$XO/t" && mv "$XO/t" "$XO/config.toml"
XOM=$RUN/homes/cx-old/.board/installed
awk -F "$TAB" -v OFS="$TAB" '$2 == "codex-mcp" { sub(/\037.*/, "", $5) } { print }' "$XOM" > "$XOM.t" && mv "$XOM.t" "$XOM"
inst cx-old --yes --only codex
check "... Board's table written another way (the url alone, before bugs/1088) is written again, approvals and all, in its place" \
  sh -c '[ "$1" -eq 0 ] && [ "$(cat "$2")" = "$(printf "model = \"x\"\n# mine\n\n%s" "$3")" ]' sh "$CODE" "$XO/config.toml" "$(CXTABLE https://self.example)"

# Switching boards leaves one board connected (the C3-C5 review, I2). From a board connected
# without the plugin to another such board: one [mcp_servers.board], at the new board.
served https://two.example "$RUN/served-two.sh"
XS=$RUN/homes/cx-switch/.codex
mkdir -p "$XS"
printf 'model = "gpt-5"\n\n[tui]\nnotifications = true\n# theme = "dark"   (try later)\n' > "$XS/config.toml"
cp "$XS/config.toml" "$RUN/cx-switch.before"
inst cx-switch --yes --token "$TOKEN" --only codex
IINSTALL=$RUN/served-two.sh
inst cx-switch --yes --token "$TOKEN" --only codex
check "self-hosted to another self-hosted board: one [mcp_servers.board], at the new board, the person's comment kept" \
  sh -c '[ "$1" -eq 0 ] && [ "$(cat "$2")" = "$(printf "model = \"gpt-5\"\n\n[tui]\nnotifications = true\n# theme = \"dark\"   (try later)\n\n%s" "$3")" ]' \
  sh "$CODE" "$XS/config.toml" "$(CXTABLE https://two.example)"
check "... and hooks.json still has Board's two hooks once each" \
  jtrue "$XS/hooks.json" "d.hooks.UserPromptSubmit.length === 1 && d.hooks.Stop.length === 1"
inst cx-switch --yes --uninstall
check "... then uninstall leaves config.toml byte for byte as it was before either board" \
  sh -c '[ "$1" -eq 0 ] && cmp -s "$2" "$3" && [ ! -e "$4/hooks.json" ]' sh "$CODE" "$XS/config.toml" "$RUN/cx-switch.before" "$XS"
IINSTALL=$RUN/served-https.sh

# From a board connected without the plugin to the board the plugin names: the plugin goes in,
# and the server, hooks and skill Board added for the board before come out. Left in, the
# config.toml server would take the plugin server's place, and four hooks would fire.
XP=$RUN/homes/cx-toplugin/.codex
mkdir -p "$XP"
printf 'model = "x"\n\n# trailing comment\n' > "$XP/config.toml"
cp "$XP/config.toml" "$RUN/cx-toplugin.before"
inst cx-toplugin --yes --token "$TOKEN" --only codex
IINSTALL=
inst cx-toplugin --yes --dry-run --token "$TOKEN" --marketplace "$MKT" --only codex
check "self-hosted to the plugin's board, dry run: says it would take the board before back, changes nothing" \
  sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "would: take back what Board added to connect Codex to https://self.example/api/mcp" && ! grep -q "plugin add" "$3" && grep -q -x -F "[mcp_servers.board]" "$4"' \
  sh "$CODE" "$OUT" "$RUN/stub-cx-toplugin.log" "$XP/config.toml"
inst cx-toplugin --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "self-hosted to the plugin's board: the plugin is added" \
  sh -c '[ "$1" -eq 0 ] && grep -q -x -F "codex plugin add board@board" "$2"' sh "$CODE" "$RUN/stub-cx-toplugin.log"
check "... after the board before is taken back, and before Codex writes config.toml for the plugin's marketplace" \
  sh -c 'b=$(printf "%s\n" "$1" | grep -n "taking back what Board added" | cut -d: -f1); m=$(printf "%s\n" "$1" | grep -n "+ codex plugin marketplace add" | cut -d: -f1); [ -n "$b" ] && [ -n "$m" ] && [ "$b" -lt "$m" ]' sh "$OUT"
check "... config.toml is the person's again, byte for byte, so no server there takes the plugin's place" \
  cmp -s "$XP/config.toml" "$RUN/cx-toplugin.before"
check "... the two hooks and the skill Board added for the board before are gone" \
  sh -c '[ ! -e "$1/hooks.json" ] && [ ! -e "$2/.agents/skills/board/SKILL.md" ]' sh "$XP" "$RUN/homes/cx-toplugin"
check "... and the record no longer holds them" \
  sh -c '! grep -q -E "$2(codex-mcp|json)$2" "$1" && ! grep -q "skills/board/SKILL.md" "$1"' sh "$RUN/homes/cx-toplugin/.board/installed" "$TAB"
inst cx-toplugin --yes --uninstall
check "... and uninstall then takes back the plugin, leaving config.toml as it was" \
  sh -c '[ "$1" -eq 0 ] && grep -q -x -F "codex plugin remove board@board" "$2" && cmp -s "$3" "$4"' \
  sh "$CODE" "$RUN/stub-cx-toplugin.log" "$XP/config.toml" "$RUN/cx-toplugin.before"

XF=$RUN/homes/cx-stuck/.codex
mkdir -p "$XF"
printf 'model = "x"\n' > "$XF/config.toml"
IINSTALL=$RUN/served-https.sh
inst cx-stuck --yes --token "$TOKEN" --only codex
# Codex can no longer read config.toml, so Board's server cannot be checked out of it.
{ printf 'mcp_servers = { other = { url = "https://o.example/mcp" } }\n'; cat "$XF/config.toml"; } > "$XF/t" && mv "$XF/t" "$XF/config.toml"
cp "$XF/config.toml" "$RUN/cx-stuck.before"
IINSTALL=
inst cx-stuck --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "... when the board before cannot be taken back: stops before the plugin, changing nothing, and says so" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "plugin add" "$2" && cmp -s "$3" "$4" && printf "%s" "$5" | grep -q "not all taken back" && grep -q codex-mcp "$6"' \
  sh "$CODE" "$RUN/stub-cx-stuck.log" "$XF/config.toml" "$RUN/cx-stuck.before" "$OUT" "$RUN/homes/cx-stuck/.board/installed"

# A takeback that stops half way (the A1 review, finding 2): hooks.json holds a number the JSON
# editor will not rewrite (1e5 would come back as 100000), so Board's hooks cannot come out of it.
XQ="$RUN/homes/cx half way/.codex"
mkdir -p "$XQ"
printf 'model = "x"\n' > "$XQ/config.toml"
IINSTALL=$RUN/served-https.sh
inst "cx half way" --yes --token "$TOKEN" --only codex
node -e 'const fs = require("fs"), f = process.argv[1]; fs.writeFileSync(f, fs.readFileSync(f, "utf8").replace(/^\{/, "{\n  \"x\": 1e5,"))' "$XQ/hooks.json"
IINSTALL=
inst "cx half way" --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "a takeback that stops half way: no plugin, the server's line still on record, and it says what is left" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "plugin add" "$2" && grep -q codex-mcp "$3" && printf "%s" "$4" | grep -q "not all taken back"' \
  sh "$CODE" "$RUN/stub-cx half way.log" "$RUN/homes/cx half way/.board/installed" "$OUT"
inst "cx half way" --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "... run again, as it says: still no plugin beside Board's two hooks and its skill" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q "plugin add" "$2" && grep -q board_capture "$3" && [ -e "$4" ]' \
  sh "$CODE" "$RUN/stub-cx half way.log" "$XQ/hooks.json" "$RUN/homes/cx half way/.agents/skills/board/SKILL.md"
node -e 'const fs = require("fs"), f = process.argv[1]; fs.writeFileSync(f, fs.readFileSync(f, "utf8").replace(/^\{\n  "x": 1e5,/, "{"))' "$XQ/hooks.json"
inst "cx half way" --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "... once hooks.json can be taken back: the plugin goes in, and nothing of the board before is left or on record" \
  sh -c '[ "$1" -eq 0 ] && grep -q -x -F "codex plugin add board@board" "$2" && [ ! -e "$3/hooks.json" ] && [ ! -e "$4" ] && ! grep -q -E "$6(codex-mcp|json)$6" "$5" && ! grep -q "skills/board/SKILL.md" "$5" && [ "$(cat "$3/config.toml")" = "model = \"x\"" ]' \
  sh "$CODE" "$RUN/stub-cx half way.log" "$XQ" "$RUN/homes/cx half way/.agents/skills/board/SKILL.md" "$RUN/homes/cx half way/.board/installed" "$TAB"

# The person's changes to Board's table are theirs (the A1 review, findings 1 and 3): a run
# again leaves them, and uninstall takes out no line it cannot tell is Board's.
IINSTALL=$RUN/served-https.sh
XE="$RUN/homes/cx edited/.codex"
mkdir -p "$XE"
printf 'model = "x"\n' > "$XE/config.toml"
inst "cx edited" --yes --token "$TOKEN" --only codex
sed 's/^tools.board_write.approval_mode = "approve"$/tools.board_write.approval_mode = "prompt"/' "$XE/config.toml" > "$XE/t" && mv "$XE/t" "$XE/config.toml"
printf 'startup_timeout_sec = 30\n' >> "$XE/config.toml"
cp "$XE/config.toml" "$RUN/cx-edited.edited"
inst "cx edited" --yes --only codex
check "Codex, run again: Board's table as the person changed it (an approval narrowed, a setting added) is left as it is, saying so in one line" \
  sh -c '[ "$1" -eq 0 ] && grep -q "prompt" "$2" && cmp -s "$2" "$3" && [ "$(printf "%s\n" "$4" | grep -c "is not as Board wrote it")" = 1 ]' \
  sh "$CODE" "$XE/config.toml" "$RUN/cx-edited.edited" "$OUT"
inst "cx edited" --yes --uninstall
check "... and uninstall leaves that table whole, saying so, and keeps it on record" \
  sh -c '[ "$1" -ne 0 ] && cmp -s "$2" "$3" && printf "%s" "$4" | grep -q "settings Board did not write" && grep -q codex-mcp "$5"' \
  sh "$CODE" "$XE/config.toml" "$RUN/cx-edited.edited" "$OUT" "$RUN/homes/cx edited/.board/installed"

XD="$RUN/homes/cx off/.codex"
mkdir -p "$XD"
printf 'model = "x"\n' > "$XD/config.toml"
inst "cx off" --yes --token "$TOKEN" --only codex
printf 'enabled = false\n' >> "$XD/config.toml"
cp "$XD/config.toml" "$RUN/cx-off.edited"
inst "cx off" --yes --only codex
check "... a server the person turned off (enabled = false) stays off" sh -c '[ "$1" -eq 0 ] && cmp -s "$2" "$3"' sh "$CODE" "$XD/config.toml" "$RUN/cx-off.edited"

XW="$RUN/homes/cx edited switch/.codex"
mkdir -p "$XW"
printf 'model = "x"\n' > "$XW/config.toml"
inst "cx edited switch" --yes --token "$TOKEN" --only codex
printf 'startup_timeout_sec = 30\n' >> "$XW/config.toml"
cp "$XW/config.toml" "$RUN/cx-edited-switch.edited"
IINSTALL=$RUN/served-two.sh
inst "cx edited switch" --yes --token "$TOKEN" --only codex
check "... and another board's installer does not replace it: it stops before changing anything, the credentials included, and says how to go on" \
  sh -c '[ "$1" -ne 0 ] && cmp -s "$2" "$3" && printf "%s" "$4" | grep -q "by hand" && grep -q "https://self.example" "$5"' \
  sh "$CODE" "$XW/config.toml" "$RUN/cx-edited-switch.edited" "$OUT" "$RUN/homes/cx edited switch/.board/credentials"
IINSTALL=$RUN/served-https.sh

# The person takes Board's approval line out, to be asked again (the A1 review, round 2): that
# is not the url-only table of an installer from before bugs/1088, so a run again leaves it.
XL="$RUN/homes/cx no approval/.codex"
mkdir -p "$XL"
printf 'model = "x"\n' > "$XL/config.toml"
inst "cx no approval" --yes --token "$TOKEN" --only codex
grep -v '^tools.board_write' "$XL/config.toml" > "$XL/t" && mv "$XL/t" "$XL/config.toml"
cp "$XL/config.toml" "$RUN/cx-no-approval.edited"
inst "cx no approval" --yes --only codex
check "Codex: the approval line the person took out stays out on a run again" \
  sh -c '[ "$1" -eq 0 ] && cmp -s "$2" "$3" && ! grep -q "^tools" "$2"' sh "$CODE" "$XL/config.toml" "$RUN/cx-no-approval.edited"
inst "cx no approval" --yes --uninstall
check "... and uninstall still takes out the rest, all of it Board's" \
  sh -c '[ "$1" -eq 0 ] && [ "$(cat "$2")" = "model = \"x\"" ]' sh "$CODE" "$XL/config.toml"

# An interrupt while Codex checks the table just written (the A1 review, round 2): the file goes
# back as it was, with no safety copy, and nothing is on record.
XK="$RUN/homes/cx interrupted/.codex"
mkdir -p "$XK"
printf 'model = "x"\n# mine\n' > "$XK/config.toml"
cp "$XK/config.toml" "$RUN/cx-interrupted.before"
seed "cx interrupted" codex-slow-get ""
env -i BOARD_LOCAL_HEALTH="http://127.0.0.1:$PORT/health/board" PATH="$STUBS:/usr/bin:/bin:/usr/sbin:/sbin" HOME="$RUN/homes/cx interrupted" STUB_LOG="$RUN/stub-cx interrupted.log" \
  STUB_STATE="$RUN/stub-cx interrupted" "$ISH" "$IINSTALL" --yes --token "$TOKEN" --only codex > "$RUN/interrupted.out" 2>&1 &
kill_pid=$!
waited=0
while [ ! -e "$RUN/stub-cx interrupted/codex-slow-get-started" ] && [ "$waited" -lt 100 ]; do sleep 0.1; waited=$((waited + 1)); done
kill -TERM "$kill_pid"
wait "$kill_pid"
kill_code=$?
check "Codex: TERM while Codex checks the table just written puts config.toml back byte for byte, with no record and no file left beside it" \
  sh -c '[ "$1" = 130 ] && [ -e "$6" ] && cmp -s "$2" "$3" && ! grep -q codex-mcp "$4" 2>/dev/null && [ -z "$(find "$5" -name "config.toml.*" -print)" ] && grep -q "interrupted" "$7"' \
  sh "$kill_code" "$XK/config.toml" "$RUN/cx-interrupted.before" "$RUN/homes/cx interrupted/.board/installed" "$XK" \
  "$RUN/stub-cx interrupted/codex-slow-get-started" "$RUN/interrupted.out"
rm -f "$RUN/stub-cx interrupted/codex-slow-get"
inst "cx interrupted" --yes --token "$TOKEN" --only codex
check "... so a run again puts the table in and records it" \
  sh -c '[ "$1" -eq 0 ] && grep -q -x -F "[mcp_servers.board]" "$2" && grep -q codex-mcp "$3"' sh "$CODE" "$XK/config.toml" "$RUN/homes/cx interrupted/.board/installed"
inst "cx interrupted" --yes --uninstall
check "... and uninstall takes it out again" sh -c '[ "$1" -eq 0 ] && cmp -s "$2" "$3"' sh "$CODE" "$XK/config.toml" "$RUN/cx-interrupted.before"

# As Codex writes Board's table back after `codex mcp add` or `remove` of another server
# (core/src/config/edit.rs, replace_mcp_servers): the same settings, as a sub-table.
XR="$RUN/homes/cx-rewritten/.codex"
mkdir -p "$XR"
printf 'model = "x"\n' > "$XR/config.toml"
inst cx-rewritten --yes --token "$TOKEN" --only codex
printf 'model = "x"\n\n[mcp_servers.board]\nurl = "https://self.example/api/mcp"\n\n[mcp_servers.board.tools.board_write]\napproval_mode = "approve"\n' > "$XR/config.toml"
cp "$XR/config.toml" "$RUN/cx-rewritten.mid"
inst cx-rewritten --yes --only codex
check "Codex: Board's table as Codex writes it back is still Board's: a run again leaves it" \
  sh -c '[ "$1" -eq 0 ] && cmp -s "$2" "$3" && printf "%s" "$4" | grep -q "already connected"' sh "$CODE" "$XR/config.toml" "$RUN/cx-rewritten.mid" "$OUT"
inst cx-rewritten --yes --uninstall
check "... and uninstall takes it out" sh -c '[ "$1" -eq 0 ] && [ "$(cat "$2")" = "model = \"x\"" ]' sh "$CODE" "$XR/config.toml"
IINSTALL=

# A board server of the person's own in config.toml would answer in place of the plugin's
# (the A1 review, finding 7): records to another board, and none of the plugin's approvals.
XY="$RUN/homes/cx theirs plugin/.codex"
mkdir -p "$XY"
printf '[mcp_servers.board]\nurl = "https://mine.example/mcp"\n' > "$XY/config.toml"
cp "$XY/config.toml" "$RUN/cx-theirs-plugin.before"
inst "cx theirs plugin" --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "Codex: a board MCP server of the person's own, which would answer in place of the plugin's: stops, adding nothing" \
  sh -c '[ "$1" -ne 0 ] && ! grep -q -E "plugin (marketplace )?add" "$2" && cmp -s "$3" "$4" && printf "%s" "$5" | grep -q "in place of the plugin"' \
  sh "$CODE" "$RUN/stub-cx theirs plugin.log" "$XY/config.toml" "$RUN/cx-theirs-plugin.before" "$OUT"

# Switching between the cloud plugin and board-local (the A1 review, finding 6): the variant
# Board installed makes way, in Claude Code and in Codex, so a prompt is captured once.
inst variants --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code,codex
inst variants --yes --local --marketplace "$MKT" --only claude-code,codex
check "switching to --local: the cloud plugins Board installed are taken back, in Claude Code and in Codex" \
  sh -c '[ "$1" -eq 0 ] && grep -q -x -F "claude plugin install board-local@board --scope user" "$2" && grep -q -x -F "claude plugin uninstall board@board --scope user" "$2" && grep -q -x -F "codex plugin add board-local@board" "$2" && grep -q -x -F "codex plugin remove board@board" "$2" && ! printf "%s" "$3" | grep -q "captured twice"' \
  sh "$CODE" "$RUN/stub-variants.log" "$OUT"
check "... and the record names only the local ones" \
  sh -c '[ -z "$(awk -F "$2" "\$3 == \"board@board\"" "$1")" ] && grep -q "board-local@board" "$1"' sh "$RUN/homes/variants/.board/installed" "$TAB"
inst variants --yes --uninstall
check "... and uninstall leaves neither app with a Board plugin" \
  sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/plugins" ] && [ ! -s "$2/codex-plugins" ]' sh "$CODE" "$RUN/stub-variants"
IINSTALL=

inst self-flag --yes --token "$TOKEN" --origin https://other.example --only claude-code
check "--origin https://… other than the stamp: the same, the marketplace at that board" \
  test "$(lines "$RUN/stub-self-flag.log" "claude plugin marketplace add https://other.example/plugin/board/marketplace.json --scope user")" = 1
inst self-given --yes --token "$TOKEN" --origin https://other.example --marketplace "$MKT" --only claude-code,codex
check "... but a --marketplace given is used as it is, by Claude Code and by Codex's plugin" \
  sh -c '[ "$(grep -c -x -F "claude plugin marketplace add $2 --scope user" "$1")" = 1 ] && grep -q -x -F "codex plugin add board@board" "$1"' sh "$RUN/stub-self-given.log" "$MKT"

inst http1 --yes --token "$TOKEN" --origin http://board.lan:8080
check "an http board without --local: refused, pointing at --local, nothing written" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--local" && [ -z "$(find "$3" -mindepth 1 -print)" ] && [ ! -s "$4" ]' \
  sh "$CODE" "$OUT" "$RUN/homes/http1" "$RUN/stub-http1.log"
IINSTALL=$RUN/served-mac.sh
inst http-mac --yes --token "$TOKEN"
check "the Mac app's installer run without --local: refused, pointing at --local" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--local" && [ -z "$(find "$3" -mindepth 1 -print)" ]' sh "$CODE" "$OUT" "$RUN/homes/http-mac"
inst http-mac --yes --local --token "$TOKEN" --marketplace "$MKT" --only claude-code
check "... and with --local it installs board-local" test "$(lines "$RUN/stub-http-mac.log" "claude plugin install board-local@board --scope user")" = 1
IINSTALL=
mkdir -p "$RUN/homes/http-hooks/.cursor"
inst http-hooks --yes --token "$TOKEN" --origin http://board.lan:8080 --only cursor,hermes
check "an http board for apps with no plugin (--only cursor,hermes): installs" \
  jtrue "$RUN/homes/http-hooks/.cursor/mcp.json" "d.mcpServers.board.url === 'http://board.lan:8080/api/mcp'"

check "the token never appeared in the installer's output" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$SEEN.install"

# ------------------------------------------------------- an interrupt while an app's command runs
section "install.sh: TERM while an app's own command runs (run with $ISH)"
# The shell runs its trap only once the command has ended, and the command may well finish, so
# what it does is recorded before it runs (A1b): uninstall then takes it back.
inst_term cc-term "plugin install" --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
check "Claude Code: TERM during plugin install: exit 130, the plugin installed and on record" \
  sh -c '[ "$1" = 130 ] && grep -q "^board@board" "$2/plugins" && grep -q "claude-plugin.board@board" "$3"' \
  sh "$CODE" "$RUN/stub-cc-term" "$RUN/homes/cc-term/.board/installed"
inst cc-term --yes --uninstall
check "... so uninstall leaves no plugin and no marketplace" \
  sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/plugins" ] && [ ! -s "$2/marketplaces" ]' sh "$CODE" "$RUN/stub-cc-term"

inst_term cc-term2 "plugin install" --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
inst cc-term2 --yes --marketplace "$MKT" --only claude-code
check "... a run again after the interrupt finds it installed, and it stays on record" \
  sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "already installed" && grep -q "claude-plugin.board@board" "$3"' \
  sh "$CODE" "$OUT" "$RUN/homes/cc-term2/.board/installed"

inst_term cc-term3 "plugin marketplace add" --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
check "TERM during marketplace add: the marketplace is on record, and the plugin, never started, is not" \
  sh -c '[ "$1" = 130 ] && grep -q "claude-marketplace.board" "$2" && ! grep -q "claude-plugin" "$2" && [ ! -s "$3/plugins" ]' \
  sh "$CODE" "$RUN/homes/cc-term3/.board/installed" "$RUN/stub-cc-term3"
inst cc-term3 --yes --uninstall
check "... and uninstall removes the marketplace" sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/marketplaces" ]' sh "$CODE" "$RUN/stub-cc-term3"

inst_term cx-term "plugin add" --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "Codex: TERM during plugin add: exit 130, the plugin added and on record" \
  sh -c '[ "$1" = 130 ] && grep -q "^board@board" "$2/codex-plugins" && grep -q "codex-plugin.board@board" "$3"' \
  sh "$CODE" "$RUN/stub-cx-term" "$RUN/homes/cx-term/.board/installed"
inst cx-term --yes --uninstall
check "... so uninstall leaves no plugin, so no hooks, and no marketplace" \
  sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/codex-plugins" ] && [ ! -s "$2/codex-markets" ]' sh "$CODE" "$RUN/stub-cx-term"

mkdir -p "$RUN/homes/hm-term/.hermes"
inst_term hm-term "config set mcp_servers.board" --yes --token "$TOKEN" --only hermes
check "Hermes: TERM during config set mcp_servers.board: exit 130, the server set and on record" \
  sh -c '[ "$1" = 130 ] && [ "$2" = yes ] && grep -q "hermes-mcp" "$3"' \
  sh "$CODE" "$(jtrue "$RUN/stub-hm-term/hermes-config.json" "d.mcp_servers && d.mcp_servers.board" && echo yes)" "$RUN/homes/hm-term/.board/installed"
inst hm-term --yes --uninstall
check "... so uninstall leaves no server and no hook" \
  sh -c '[ "$1" -eq 0 ] && [ "$2" = yes ]' sh "$CODE" "$(jtrue "$RUN/stub-hm-term/hermes-config.json" "!d.mcp_servers && !d.hooks" && echo yes)"

mkdir -p "$RUN/homes/hmt-term/.hermes"
inst_term hmt-term "config set hooks.post_tool_call" --yes --token "$TOKEN" --only hermes
check "Hermes: TERM during config set hooks.post_tool_call: exit 130, the tool hook set and on record" \
  sh -c '[ "$1" = 130 ] && [ "$2" = yes ] && grep -q "hermes-tool-hook" "$3"' \
  sh "$CODE" "$(jtrue "$RUN/stub-hmt-term/hermes-config.json" "d.hooks && d.hooks.post_tool_call && d.hooks.post_tool_call.length === 1" && echo yes)" "$RUN/homes/hmt-term/.board/installed"
inst hmt-term --yes --uninstall
check "... so uninstall leaves no server and no hook of either kind" \
  sh -c '[ "$1" -eq 0 ] && [ "$2" = yes ]' sh "$CODE" "$(jtrue "$RUN/stub-hmt-term/hermes-config.json" "!d.mcp_servers && !d.hooks" && echo yes)"

# A record whose command never finished is taken back as a no-op, not an error.
inst cc-gone --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code,codex
: > "$RUN/stub-cc-gone/plugins"
: > "$RUN/stub-cc-gone/codex-plugins"
inst cc-gone --yes --uninstall
check "uninstall: a plugin on record that is not installed is a no-op, and says so" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q "plugin uninstall\|codex plugin remove" "$2" && printf "%s" "$3" | grep -q "was not installed"' \
  sh "$CODE" "$RUN/stub-cc-gone.log" "$OUT"

# Installed by an installer from before A1b that was interrupted: the plugin is there, from the
# marketplace Board added (on record), but the plugin is not on record. A run again records it.
inst cc-old --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code,codex
awk -F "$TAB" '$2 != "claude-plugin" && $2 != "codex-plugin"' "$RUN/homes/cc-old/.board/installed" > "$RUN/cc-old.t" && mv "$RUN/cc-old.t" "$RUN/homes/cc-old/.board/installed"
inst cc-old --yes --marketplace "$MKT" --only claude-code,codex
check "a plugin installed but not on record, from the marketplace Board added: a run again records it" \
  sh -c '[ "$1" -eq 0 ] && grep -q "claude-plugin.board@board" "$2" && grep -q "codex-plugin.board@board" "$2"' sh "$CODE" "$RUN/homes/cc-old/.board/installed"
inst cc-old --yes --uninstall
check "... and uninstall then removes it" sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/plugins" ] && [ ! -s "$2/codex-plugins" ]' sh "$CODE" "$RUN/stub-cc-old"

seed cc-theirs marketplaces "board${TAB}directory${TAB}$MKT"
seed cc-theirs plugins "board@board${TAB}user${TAB}true"
inst cc-theirs --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
inst cc-theirs --yes --uninstall
check "... but one the person installed from a marketplace they added stays theirs: uninstall leaves both" \
  sh -c 'grep -q "^board@board" "$1/plugins" && grep -q "^board" "$1/marketplaces" && ! grep -q "plugin uninstall" "$2"' sh "$RUN/stub-cc-theirs" "$RUN/stub-cc-theirs.log"

# An edit that lands with no record would be beyond --uninstall: hooks left naming the hook.sh it
# deletes (the A1b review, item 1). An interrupt between an edit and its record puts it back.
mkdir -p "$RUN/homes/cu-term/.cursor"
printf '{\n  "version": 1,\n  "hooks": {}\n}\n' > "$RUN/homes/cu-term/.cursor/hooks.json"
cp "$RUN/homes/cu-term/.cursor/hooks.json" "$RUN/cu-term.hooks"
SLOWFILE=slow-mv
inst_term cu-term "/.cursor/hooks.json" --yes --token "$TOKEN" --only cursor
SLOWFILE=
check "merge_json: TERM between the edit of Cursor's hooks.json and its record: the file is back as it was, with no safety copy, and nothing of it on record" \
  sh -c '[ "$1" = 130 ] && cmp -s "$2" "$3" && ! grep -q "hooks.json" "$4" && [ -z "$(find "$5" -name "hooks.json.*" -print)" ]' \
  sh "$CODE" "$RUN/homes/cu-term/.cursor/hooks.json" "$RUN/cu-term.hooks" "$RUN/homes/cu-term/.board/installed" "$RUN/homes/cu-term/.cursor"
inst cu-term --yes --uninstall
check "... and uninstall leaves no hook naming the hook.sh it deletes" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q "hook.sh" "$2" && [ ! -e "$3" ]' sh "$CODE" "$RUN/homes/cu-term/.cursor/hooks.json" "$RUN/homes/cu-term/.board/hook.sh"

mkdir -p "$RUN/homes/wf-term/.cursor"
SLOWFILE=slow-mv
inst_term wf-term "/.cursor/rules/board.mdc" --yes --token "$TOKEN" --only cursor
SLOWFILE=
check "write_file: TERM between writing Cursor's rule and its record: the rule is gone again, and not on record" \
  sh -c '[ "$1" = 130 ] && [ ! -e "$2" ] && ! grep -q "board.mdc" "$3"' sh "$CODE" "$RUN/homes/wf-term/.cursor/rules/board.mdc" "$RUN/homes/wf-term/.board/installed"

mkdir -p "$RUN/homes/mb-term/.hermes"
printf 'OTHER=1\n' > "$RUN/homes/mb-term/.hermes/.env"
cp "$RUN/homes/mb-term/.hermes/.env" "$RUN/mb-term.env"
SLOWFILE=slow-mv
inst_term mb-term "/.hermes/.env" --yes --token "$TOKEN" --only hermes
SLOWFILE=
check "marker_block: TERM between the block in Hermes's .env and its record: .env is back as it was, with no safety copy, and nothing on record" \
  sh -c '[ "$1" = 130 ] && cmp -s "$2" "$3" && ! grep -q "block" "$4" && [ -z "$(find "$5" -name ".env.*" -print)" ]' \
  sh "$CODE" "$RUN/homes/mb-term/.hermes/.env" "$RUN/mb-term.env" "$RUN/homes/mb-term/.board/installed" "$RUN/homes/mb-term/.hermes"
inst mb-term --yes --token "$TOKEN" --only hermes
check "... and a run again writes it, on record" sh -c '[ "$1" -eq 0 ] && grep -q "block" "$2"' sh "$CODE" "$RUN/homes/mb-term/.board/installed"

# Ctrl-C reaches the whole process group, so the app's command can die before it does anything
# (the A1b review, item 2): its line goes, and a plugin the person installs later is theirs.
KILLTOO=1
inst_term cx-killed "plugin add" --yes --token "$TOKEN" --marketplace "$MKT" --only codex
KILLTOO=
check "Codex: TERM to the installer and to plugin add, before it added anything: the plugin is not on record" \
  sh -c '[ "$1" = 130 ] && [ ! -s "$2/codex-plugins" ] && ! grep -q "codex-plugin" "$3"' sh "$CODE" "$RUN/stub-cx-killed" "$RUN/homes/cx-killed/.board/installed"
seed cx-killed codex-plugins "board@board${TAB}true"
inst cx-killed --yes --uninstall
check "... so the plugin the person then installs is theirs: uninstall leaves it, and the marketplace it came from" \
  sh -c 'grep -q "^board@board" "$1/codex-plugins" && grep -q "^board" "$1/codex-markets" && ! grep -q "codex plugin remove\|marketplace remove" "$2"' sh "$RUN/stub-cx-killed" "$RUN/stub-cx-killed.log"

# A command that does its work and then exits 1 (the A1b review, item 3): its line stays.
seed cx-fails fail-after "plugin add"
inst cx-fails --yes --token "$TOKEN" --marketplace "$MKT" --only codex
check "Codex: plugin add that adds the plugin, then exits 1: reported, and the plugin stays on record" \
  sh -c '[ "$1" -ne 0 ] && grep -q "^board@board" "$2/codex-plugins" && grep -q "codex-plugin" "$3"' sh "$CODE" "$RUN/stub-cx-fails" "$RUN/homes/cx-fails/.board/installed"
rm -f "$RUN/stub-cx-fails/fail-after"
inst cx-fails --yes --uninstall
check "... so uninstall removes it" sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/codex-plugins" ]' sh "$CODE" "$RUN/stub-cx-fails"
seed cc-fails fail-after "plugin install"
inst cc-fails --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
rm -f "$RUN/stub-cc-fails/fail-after"
inst cc-fails --yes --uninstall
check "Claude Code: the same for plugin install" sh -c '[ ! -s "$1/plugins" ]' sh "$RUN/stub-cc-fails"

# A plugin remove that fails during uninstall leaves Board's own plugin installed (the A1c
# review): the marketplace it came from stays on record with it, so the next uninstall finishes.
inst cx-rmfail --yes --token "$TOKEN" --marketplace "$MKT" --only codex
seed cx-rmfail fail-once "plugin remove"
inst cx-rmfail --yes --uninstall
check "Codex: plugin remove fails during uninstall: it says so, and the plugin and its marketplace stay, both on record" \
  sh -c '[ "$1" -ne 0 ] && grep -q "^board@board" "$2/codex-plugins" && grep -q "^board" "$2/codex-markets" && grep -q "codex-plugin" "$3" && grep -q "codex-marketplace" "$3"' \
  sh "$CODE" "$RUN/stub-cx-rmfail" "$RUN/homes/cx-rmfail/.board/installed"
inst cx-rmfail --yes --uninstall
check "... and a second uninstall leaves no plugin, no marketplace and no record" \
  sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/codex-plugins" ] && [ ! -s "$2/codex-markets" ] && [ ! -e "$3" ]' \
  sh "$CODE" "$RUN/stub-cx-rmfail" "$RUN/homes/cx-rmfail/.board/installed"
inst cc-rmfail --yes --token "$TOKEN" --marketplace "$MKT" --only claude-code
seed cc-rmfail fail-once "plugin uninstall"
inst cc-rmfail --yes --uninstall
inst cc-rmfail --yes --uninstall
check "Claude Code: the same, after a plugin uninstall that failed once" \
  sh -c '[ "$1" -eq 0 ] && [ ! -s "$2/plugins" ] && [ ! -s "$2/marketplaces" ] && [ ! -e "$3" ]' \
  sh "$CODE" "$RUN/stub-cc-rmfail" "$RUN/homes/cc-rmfail/.board/installed"

# ------------------------------------------------------------------------ install.sh helpers
section "install.sh: over an install from before the rename (run with $ISH)"
# The installer as it was at 990ae6e, the last one that wrote myboard everywhere, sets up every
# app; then this one runs over it, with no token and no origin, as the nudge tells a person to.
check "the frozen myboard marketplace is byte-identical to 990ae6e" sh "$REPO/test/legacy-frozen.sh" "$REPO"
VERSION=$(node -p 'require(process.argv[1]).version' "$REPO/package.json")
OLDINST=$RUN/install-990ae6e.sh
if git -C "$REPO" show 990ae6e:install.sh > "$OLDINST" 2> /dev/null; then
  MH=$RUN/homes/migrate
  mkdir -p "$MH/.cursor" "$MH/.gemini/extensions" "$MH/.gemini/config" "$MH/.claude"
  # Sheriff's real settings know the old marketplace by name, and allow the old tools.
  printf '{\n  "permissions": {\n    "allow": ["mcp__plugin_myboard_myboard__board_write", "mcp__plugin_myboard-local_myboard__board_move", "Bash(ls)"]\n  },\n  "extraKnownMarketplaces": {\n    "myboard": {"source": {"source": "github", "repo": "Founds-ai/myboard-plugin"}}\n  }\n}\n' > "$MH/.claude/settings.json"
  # (assigned apart: an assignment before a function call may outlast it in sh)
  IINSTALL=$OLDINST
  inst migrate --yes --token "$TOKEN"
  IINSTALL=
  check "the 990ae6e installer sets up every app the old way (the seed)" \
    sh -c '[ "$1" -eq 0 ] && [ -f "$2/.myboard/installed" ] && grep -q "board.founds.dev" "$2/.myboard/credentials" && grep -q -x -F "myboard@myboard${3}user${3}true" "$4/plugins" && grep -q -x -F "myboard@myboard${3}true" "$4/codex-plugins"' \
    sh "$CODE" "$MH" "$TAB" "$RUN/stub-migrate"
  : > "$RUN/stub-migrate.log"
  inst migrate --yes
  MOUT=$OUT
  check "over it: exits 0" test "$CODE" -eq 0
  check "... the credentials move to ~/.board, naming the board by its new host, the token kept" \
    jtrue "$MH/.board/credentials" "d.origin === 'https://app.useboard.dev' && d.token === process.argv[3]" "$TOKEN"
  check "... and ~/.myboard is gone, nothing of the old install being left" test ! -e "$MH/.myboard"
  check "... Claude Code: board@board from the served marketplace, the old plugin and its marketplace taken back" \
    sh -c 'grep -q -x -F "claude plugin marketplace add https://app.useboard.dev/plugin/board/marketplace.json --scope user" "$1" && grep -q -x -F "board@board${3}user${3}true" "$2/plugins" && ! grep -q "^myboard" "$2/plugins" && ! grep -q "^myboard" "$2/marketplaces"' \
    sh "$RUN/stub-migrate.log" "$RUN/stub-migrate" "$TAB"
  check "... no old and new Claude Code plugin both enabled" sh -c '[ "$(grep -c "${2}user${2}true$" "$1/plugins")" = 1 ]' sh "$RUN/stub-migrate" "$TAB"
  check "... the allow rules name the new tools, and settings.json still parses once Claude Code drops the old marketplace's entry" \
    jtrue "$MH/.claude/settings.json" "JSON.stringify(d.permissions.allow) === JSON.stringify(['mcp__plugin_board_board__board_write', 'mcp__plugin_board-local_board__board_move', 'Bash(ls)']) && !('myboard' in d.extraKnownMarketplaces)"
  check "... Codex: through its config by default, [mcp_servers.board] sending x-board-client; the old plugin, marketplace and table gone" \
    sh -c 'grep -q -x -F "[mcp_servers.board]" "$1/.codex/config.toml" && grep -q -x -F "http_headers.x-board-client = \"$4\"" "$1/.codex/config.toml" && ! grep -q myboard "$1/.codex/config.toml" && ! grep -q "^myboard" "$2/codex-plugins" "$2/codex-markets" && ! grep -q "codex plugin marketplace add" "$3"' \
    sh "$MH" "$RUN/stub-migrate" "$RUN/stub-migrate.log" "$VERSION"
  check "... Codex hooks name the board server and the skill is ~/.agents/skills/board" \
    sh -c 'grep -q "\"server\": *\"board\"" "$1/.codex/hooks.json" && ! grep -q myboard "$1/.codex/hooks.json" && [ -f "$1/.agents/skills/board/SKILL.md" ] && [ ! -e "$1/.agents/skills/myboard" ]' sh "$MH"
  check "... Cursor: the board server with x-board-folder and x-board-client, the old one, its hooks and rule gone" \
    sh -c 'jq_ok=$(node -e "const d = require(process.argv[1]); const s = d.mcpServers; process.exit(s.board && !s.myboard && s.board.headers[\"x-board-client\"] === process.argv[2] && s.board.headers[\"x-board-folder\"] ? 0 : 1)" "$1/.cursor/mcp.json" "$2" && echo y); [ "$jq_ok" = y ] && ! grep -q myboard "$1/.cursor/hooks.json" && [ -f "$1/.cursor/rules/board.mdc" ] && [ ! -e "$1/.cursor/rules/myboard.mdc" ]' \
    sh "$MH" "$VERSION"
  check "... Gemini CLI: extensions/board sending x-board-client, extensions/myboard gone" \
    sh -c 'grep -q "\"x-board-client\": \"$2\"" "$1/.gemini/extensions/board/gemini-extension.json" && [ ! -e "$1/.gemini/extensions/myboard" ]' sh "$MH" "$VERSION"
  check "... Antigravity: plugins/board sending x-board-client, plugins/myboard gone" \
    sh -c 'grep -q "\"x-board-client\": \"$2\"" "$1/.gemini/config/plugins/board/mcp_config.json" && [ ! -e "$1/.gemini/config/plugins/myboard" ]' sh "$MH" "$VERSION"
  check "... Hermes: mcp_servers.board sending x-board-client, mcp_servers.myboard gone, the hook on ~/.board" \
    jtrue "$RUN/stub-migrate/hermes-config.json" "const s = d.mcp_servers; s.board && !s.myboard && s.board.headers['x-board-client'] === process.argv[3] && !JSON.stringify(d.hooks).includes('.myboard')" "$VERSION"
  check "... and the Hermes .env holds the board block only" \
    sh -c 'grep -q -x -F "# >>> board >>>" "$1/.hermes/.env" && ! grep -q myboard "$1/.hermes/.env"' sh "$MH"
  check "... nothing it prints names the old product, the old host or its plugins" \
    sh -c '! printf "%s\n" "$1" | grep -i -E "myboard|founds"' sh "$MOUT"
  # Uninstall takes back the new install alone, allow rules included.
  inst migrate --yes --uninstall
  check "uninstall after the migration: exits 0, renames the allow rules back, leaves no Board config" \
    sh -c '[ "$1" -eq 0 ] && grep -q "mcp__plugin_myboard_myboard__board_write" "$2/.claude/settings.json" && [ ! -e "$2/.board/installed" ] && [ ! -e "$2/.gemini/extensions/board" ] && ! grep -q "board" "$2/.cursor/mcp.json"' sh "$CODE" "$MH"

  # An old plugin installed by hand is on no record: it is named in its one line, and ~/.myboard
  # stays, its hook handing over to Board's, its credentials a link to Board's.
  UH=$RUN/homes/migrate-hand
  mkdir -p "$UH/.cursor"
  IINSTALL=$OLDINST
  inst migrate-hand --yes --token "$TOKEN" --only cursor
  IINSTALL=
  seed migrate-hand plugins "myboard@myboard${TAB}user${TAB}true"
  inst migrate-hand --yes --only claude-code,cursor
  check "an old Claude Code plugin on no record: the exact command to remove it, and it is not removed" \
    sh -c 'printf "%s\n" "$1" | sed -n "/^Next:$/,\$p" | grep -q -x -F "claude plugin uninstall myboard@myboard --scope user" && grep -q "^myboard@myboard" "$2/plugins"' sh "$OUT" "$RUN/stub-migrate-hand"
  check "... every other printed line names no old name" \
    sh -c '! printf "%s\n" "$1" | grep -v -x -F "claude plugin uninstall myboard@myboard --scope user" | grep -i -E "myboard|founds"' sh "$OUT"
  check "... ~/.myboard/hook.sh hands over to ~/.board/hook.sh, and its credentials link to Board's" \
    sh -c 'grep -q "exec /bin/sh .*/.board/hook.sh" "$1/.myboard/hook.sh" && [ -x "$1/.myboard/hook.sh" ] && [ "$(readlink "$1/.myboard/credentials")" = "$1/.board/credentials" ]' sh "$UH"
  check "... and the old Cursor hooks are taken back by the old record" sh -c '! grep -q myboard "$1/.cursor/hooks.json"' sh "$UH"

  # With MYBOARD_HOME the old record is in Board's own folder, set aside by the first run. A run
  # for one app at a time must still find it there, or the other app keeps the old setup beside
  # Board's and every prompt is captured twice.
  for mbo in cursor,gemini gemini,cursor; do
    MBN=mbhome-$(printf '%s' "$mbo" | tr , -)
    MBH=$RUN/homes/$MBN
    mkdir -p "$MBH/.cursor" "$MBH/.gemini/extensions"
    IMYBOARD_HOME=$MBH/mb
    IINSTALL=$OLDINST
    inst "$MBN" --yes --token "$TOKEN" --only cursor,gemini
    IINSTALL=
    inst "$MBN" --yes --only "${mbo%,*}"
    inst "$MBN" --yes --only "${mbo#*,}"
    IMYBOARD_HOME=
    check "MYBOARD_HOME, one app a run ($mbo): no old Gemini extension or Cursor setup beside Board's, and the old record is used up" \
      sh -c '[ "$2" -eq 0 ] && [ -d "$1/.gemini/extensions/board" ] && [ ! -e "$1/.gemini/extensions/myboard" ] && ! grep -q myboard "$1/.cursor/mcp.json" "$1/.cursor/hooks.json" && [ ! -e "$1/.cursor/rules/myboard.mdc" ] && [ ! -e "$1/.cursor/skills/myboard" ] && [ ! -e "$1/mb/installed.old" ]' \
      sh "$MBH" "$CODE"
  done

  # A takeback that fails leaves that app on the old install: Board is not connected beside it.
  IINSTALL=$OLDINST
  inst takeback-fails --yes --token "$TOKEN" --only claude-code,codex
  IINSTALL=
  seed takeback-fails fail-once "plugin uninstall myboard@myboard"
  inst takeback-fails --yes --only claude-code
  check "the old Claude Code plugin cannot be taken back: the run fails, and board@board is not installed beside it" \
    sh -c '[ "$1" -ne 0 ] && grep -q "^myboard@myboard${3}user${3}true" "$2/plugins" && ! grep -q "^board@board" "$2/plugins"' sh "$CODE" "$RUN/stub-takeback-fails" "$TAB"
  inst takeback-fails --yes --only claude-code
  check "... the next run takes it back, then installs board@board" \
    sh -c '[ "$1" -eq 0 ] && ! grep -q "^myboard" "$2/plugins" && grep -q "^board@board${3}user${3}true" "$2/plugins"' sh "$CODE" "$RUN/stub-takeback-fails" "$TAB"
  seed takeback-fails fail-once "plugin remove myboard@myboard"
  inst takeback-fails --yes --only codex
  check "the old Codex plugin cannot be taken back: the run fails, and Board's server is not added beside it" \
    sh -c '[ "$1" -ne 0 ] && grep -q "^myboard@myboard" "$2/codex-plugins" && ! grep -q -s -x -F "[mcp_servers.board]" "$3/.codex/config.toml"' \
    sh "$CODE" "$RUN/stub-takeback-fails" "$RUN/homes/takeback-fails"
  inst takeback-fails --yes --only codex
  check "... the next run takes it back, then connects Codex" \
    sh -c '[ "$1" -eq 0 ] && ! grep -q "^myboard" "$2/codex-plugins" && grep -q -x -F "[mcp_servers.board]" "$3/.codex/config.toml"' \
    sh "$CODE" "$RUN/stub-takeback-fails" "$RUN/homes/takeback-fails"
else
  fail "git show 990ae6e:install.sh (needs the repo's history)"
fi

# A Board folder this installer did not make is refused, naming BOARD_HOME, before any change.
FH=$RUN/homes/foreign-board
mkdir -p "$FH/.board" "$FH/.cursor"
printf 'mine\n' > "$FH/.board/notes.txt"
inst foreign-board --yes --token "$TOKEN" --only cursor
check "a ~/.board with no record: refused, naming BOARD_HOME, nothing written" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q BOARD_HOME && [ "$(ls -A "$3/.board")" = notes.txt ] && [ -z "$(ls -A "$3/.cursor")" ]' sh "$CODE" "$OUT" "$FH"

# --local needs a Board Mac app: an older one's health has no "product", and nothing is written.
IHEALTH=http://127.0.0.1:$PORT/health/old
inst local-old --yes --local --token "$TOKEN" --only cursor
check "--local against a Mac app older than Board: refused before anything is written" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -F "Update the Board Mac app first (Board menu → Check for Updates), then run this again." && [ -z "$(find "$3" -mindepth 1 -print)" ]' \
  sh "$CODE" "$OUT" "$RUN/homes/local-old"
IHEALTH=http://127.0.0.1:$DOWN/api/health
inst local-down --yes --local --token "$TOKEN" --only cursor
IHEALTH=
check "--local with no Mac app answering: refused the same way" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "Update the Board Mac app first" && [ -z "$(find "$3" -mindepth 1 -print)" ]' sh "$CODE" "$OUT" "$RUN/homes/local-down"

# Credentials naming the old host take the hosted route, rewritten to the new host.
OH=$RUN/homes/old-host
mkdir -p "$OH/.board"
(umask 077; printf '{"origin":"https://board.founds.dev","token":"%s"}\n' "$TOKEN" > "$OH/.board/credentials")
inst old-host --yes --only claude-code,codex
check "credentials naming board.founds.dev: the hosted route (the served marketplace, no refusal)" \
  sh -c '[ "$1" -eq 0 ] && grep -q -x -F "claude plugin marketplace add https://app.useboard.dev/plugin/board/marketplace.json --scope user" "$2"' sh "$CODE" "$RUN/stub-old-host.log"
check "... the credentials are rewritten to https://app.useboard.dev, the token kept" \
  jtrue "$OH/.board/credentials" "d.origin === 'https://app.useboard.dev' && d.token === process.argv[3]" "$TOKEN"
check "... Codex's server is at https://app.useboard.dev" grep -q -x -F 'url = "https://app.useboard.dev/api/mcp"' "$OH/.codex/config.toml"

section "install.sh helpers"
LIBBIN=$RUN/libbin
mkdir -p "$LIBBIN"
for tool in node python3; do
  if command -v "$tool" > /dev/null 2>&1; then ln -s "$(command -v "$tool")" "$LIBBIN/$tool"; fi
done
LIBPATH=$LIBBIN:/usr/bin:/bin
BACKEND=
F=
V=

# lib NAME < SNIPPET: run SNIPPET with install.sh's functions loaded, HOME=homes/NAME
lib() {
  cat > "$RUN/snippet.sh"
  mkdir -p "$RUN/homes/$1"
  env -i PATH="$LIBPATH" HOME="$RUN/homes/$1" BOARD_INSTALL_LIB=1 ${BACKEND:+BOARD_JSON_BACKEND="$BACKEND"} \
    F="$F" V="$V" "$ISH" -c '. "$0" && . "$1"' "$INSTALL" "$RUN/snippet.sh" > "$RUN/l.out" 2>&1
  CODE=$?
  OUT=$(cat "$RUN/l.out")
}

V='said "hi" \ back
two lines {{NOT_A_PLACEHOLDER}}'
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
  H=json-$BACKEND
  D=$RUN/$H
  mkdir -p "$D"
  F=$D/settings.json
  printf '{\n  "keep": "me",\n  "hooks": {\n    "stop": [\n      {"command": "user-hook.sh"},\n      {"command": "/old/.board/hook.sh stop cursor"}\n    ]\n  }\n}\n' > "$F"
  chmod 640 "$F"
  cp "$F" "$D/original"
  lib "$H" <<'EOF'
merge_json "$F" '{"mcpServers":{"board":{"url":"{{URL}}","note":"{{V}}"}},"hooks":{"stop":[{"$match":"command~/.board/hook.sh","command":"{{CMD}}"}]}}' test URL=https://x.example/api/mcp V="$V" CMD="/h/.board/hook.sh stop cursor"
EOF
  check "merge_json ($BACKEND): exits 0" test "$CODE" -eq 0
  check "merge_json ($BACKEND): a value goes in as data: quotes, backslash, newline and braces kept" \
    node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); process.exit(d.mcpServers.board.note===process.argv[2]?0:1)' "$F" "$V"
  check "merge_json ($BACKEND): \$match replaces the old Board hook in place, the user's hook untouched" \
    jtrue "$F" 'd.keep === "me" && d.hooks.stop.length === 2 && d.hooks.stop[0].command === "user-hook.sh" && d.hooks.stop[1].command === "/h/.board/hook.sh stop cursor" && !("$match" in d.hooks.stop[1])'
  check "merge_json ($BACKEND): keeps the file's mode" test "$(mode "$F")" = "-rw-r-----"
  check "merge_json ($BACKEND): keeps one safety copy of the original" \
    sh -c 'set -- "$1".*.bak "$2"; [ $# -eq 2 ] && cmp -s "$1" "$2"' sh "$F" "$D/original"
  lib "$H" <<'EOF'
merge_json "$F" '{"mcpServers":{"board":{"url":"{{URL}}","note":"{{V}}"}},"hooks":{"stop":[{"$match":"command~/.board/hook.sh","command":"{{CMD}}"}]}}' test URL=https://x.example/api/mcp V="$V" CMD="/h/.board/hook.sh stop cursor"
EOF
  check "merge_json ($BACKEND): merging again changes nothing and copies nothing" \
    sh -c 'printf "%s" "$1" | grep -q "already has" && set -- "$2".*.bak && [ $# -eq 1 ]' sh "$OUT" "$F"
  node -e 'const fs=require("fs"),p=process.argv[1],d=JSON.parse(fs.readFileSync(p,"utf8")); d.mine=1; d.mcpServers.theirs={url:"t"}; d.mcpServers.board.url="https://changed.example"; fs.writeFileSync(p, JSON.stringify(d,null,2)+"\n")' "$F"
  lib "$H" <<'EOF'
YES=1; main_uninstall
EOF
  check "uninstall ($BACKEND): reports the value the user changed, and keeps it" has "$OUT" "kept mcpServers.board.url"
  check "uninstall ($BACKEND): takes out only what Board added; the user's keys stay" \
    jtrue "$F" 'd.keep === "me" && d.mine === 1 && d.mcpServers.theirs.url === "t" && d.mcpServers.board.url === "https://changed.example" && !("note" in d.mcpServers.board)'
  check "uninstall ($BACKEND): puts back the hook item Board had replaced" \
    jtrue "$F" 'd.hooks.stop.length === 2 && d.hooks.stop[1].command === "/old/.board/hook.sh stop cursor"'
  check "uninstall ($BACKEND): never restores the safety copy" sh -c '! cmp -s "$1" "$2" && set -- "$1".*.bak && [ -e "$1" ]' sh "$F" "$D/original"

  F=$D/untouched.json
  printf '{ "keep":"me",\t"list": [1,2] }\n' > "$F"
  chmod 604 "$F"
  cp -p "$F" "$D/untouched.original"
  lib "$H" <<'EOF'
merge_json "$F" '{"mcpServers":{"board":{"url":"{{URL}}"}}}' test URL=https://x.example/api/mcp
EOF
  lib "$H" <<'EOF'
YES=1; main_uninstall
EOF
  check "uninstall ($BACKEND): with nothing but Board's settings changed, the file's own bytes and mode come back" \
    sh -c 'cmp -s "$1" "$2" && [ "$(ls -l "$1" | cut -c1-10)" = "-rw----r--" ]' sh "$F" "$D/untouched.original"

  F=$D/new/created.json
  lib "$H" <<'EOF'
merge_json "$F" '{"x":["y"]}' test
EOF
  check "merge_json ($BACKEND): creates a missing file, mode 600" \
    sh -c '[ "$(tr -d " \n" < "$1")" = "{\"x\":[\"y\"]}" ] && [ "$(ls -l "$1" | cut -c1-10)" = "-rw-------" ]' sh "$F"
  lib "$H" <<'EOF'
YES=1; main_uninstall
EOF
  check "uninstall ($BACKEND): a file Board created, empty again, is removed" test ! -e "$F"

  mkdir -p "$D/dotfiles" "$D/app"
  printf '{"user":1}\n' > "$D/dotfiles/real.json"
  ln -s "$D/dotfiles/real.json" "$D/app/settings.json"
  F=$D/app/settings.json
  lib "$H" <<'EOF'
merge_json "$F" '{"mcp":{"on":true}}' test
EOF
  check "merge_json ($BACKEND): through a symlink, the link stays a link and its target is edited" \
    sh -c '[ -L "$1" ] && grep -q "\"on\": true" "$2"' sh "$F" "$D/dotfiles/real.json"
  lib "$H" <<'EOF'
YES=1; main_uninstall
EOF
  check "uninstall ($BACKEND): through the symlink too, which stays a link" \
    sh -c '[ -L "$1" ] && [ "$(tr -d " \n" < "$2")" = "{\"user\":1}" ]' sh "$F" "$D/dotfiles/real.json"

  for bad in jsonc toparray lossy dupkeys notobject; do
    F=$D/$bad.json
    case $bad in
      jsonc) printf '{\n  // a comment\n  "a": 1,\n}\n' > "$F"; why="not plain JSON" ;;
      toparray) printf '[1, 2, 3]\n' > "$F"; why="top level is an array" ;;
      lossy) printf '{"a": 1e5}\n' > "$F"; why="1e5 would be rewritten" ;;
      dupkeys) printf '{"a": 1, "a": 2}\n' > "$F"; why="appears twice" ;;
      notobject) printf '{"mcp": "user string"}\n' > "$F"; why="mcp is a string" ;;
    esac
    cp "$F" "$D/$bad.before"
    lib "$H" <<'EOF'
merge_json "$F" '{"mcp":{"on":true}}' test
EOF
    check "merge_json ($BACKEND) refuses a file it cannot rewrite safely: $bad" \
      sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "$3" && [ "$(printf "%s\n" "$2" | wc -l | tr -d " ")" = 1 ] && cmp -s "$4" "$5" && ! ls "$4".*.bak > /dev/null 2>&1' \
      sh "$CODE" "$OUT" "$why" "$F" "$D/$bad.before"
  done
  check "merge_json ($BACKEND): a refused file leaves no record" \
    sh -c '! grep -q -E "(jsonc|toparray|lossy|dupkeys|notobject)\.json" "$1" 2>/dev/null' sh "$RUN/homes/$H/.board/installed"
  if [ "$BACKEND" != python3 ]; then
    F=$D/bigint.json
    printf '{"id": 12345678901234567890}\n' > "$F"
    lib "$H" <<'EOF'
merge_json "$F" '{"mcp":{"on":true}}' test
EOF
    check "merge_json ($BACKEND) refuses an integer past 2^53" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "would be rewritten"' sh "$CODE" "$OUT"
  fi
done
BACKEND=

# The automatic choice: node, else python3 if it answers within 3 s, else osascript on macOS.
if [ -e /usr/bin/node ] || [ -e /bin/node ]; then
  printf 'skip  json_backend choice: a system node is on the base PATH\n'
else
  lib choice <<'EOF'
json_backend
EOF
  check "json_backend: node first, when it is there and runs" test "$OUT" = node
  if [ -e "$LIBBIN/python3" ]; then
    mkdir -p "$RUN/py-only" && ln -s "$LIBBIN/python3" "$RUN/py-only/python3"
    LIBPATH=$RUN/py-only:/usr/bin:/bin
    lib choice <<'EOF'
json_backend
EOF
    check "json_backend: python3 when there is no node" test "$OUT" = python3
  fi
  if [ "$(uname -s)" = Darwin ]; then
    mkdir -p "$RUN/py-hangs"
    printf '#!/bin/sh\nexec sleep 20\n' > "$RUN/py-hangs/python3"
    printf '#!/bin/sh\nexit 1\n' > "$RUN/py-hangs/node"
    chmod +x "$RUN/py-hangs/python3" "$RUN/py-hangs/node"
    LIBPATH=$RUN/py-hangs:/usr/bin:/bin
    start=$(date +%s)
    lib choice <<'EOF'
json_backend
EOF
    took=$(($(date +%s) - start))
    check "json_backend: a node that fails and a python3 that hangs are passed over for osascript (took ${took}s)" \
      sh -c '[ "$1" = osascript ] && [ "$2" -le 6 ]' sh "$OUT" "$took"
  fi
  LIBPATH=$LIBBIN:/usr/bin:/bin
fi

D=$RUN/blocks
mkdir -p "$D/dotfiles"
F=$D/config.yaml
printf 'model: x' > "$F"
lib blocks <<'EOF'
marker_block "$F" '# >>> board >>>' '# <<< board <<<' 'mcp: one' test
EOF
check "marker_block: appends a block, on a new line" \
  test "$(cat "$F")" = "$(printf 'model: x\n# >>> board >>>\nmcp: one\n# <<< board <<<')"
lib blocks <<'EOF'
marker_block "$F" '# >>> board >>>' '# <<< board <<<' 'mcp: two' test
EOF
check "marker_block: replaces the block in place" \
  test "$(cat "$F")" = "$(printf 'model: x\n# >>> board >>>\nmcp: two\n# <<< board <<<')"
printf 'user: after\n' >> "$F"
for bad in twostarts endfirst nostop; do
  F=$D/$bad.toml
  case $bad in
    twostarts) printf 'a = 1\n# >>> board >>>\nold = 1\n[user_table]\nkeep = 1\n# >>> board >>>\nb = 2\n# <<< board <<<\n' > "$F" ;;
    endfirst) printf 'a = 1\n# <<< board <<<\nuser = "precious"\n# >>> board >>>\nb = 2\n' > "$F" ;;
    nostop) printf 'a = 1\n# >>> board >>>\nb = 2\n' > "$F" ;;
  esac
  cp "$F" "$D/$bad.before"
  lib blocks <<'EOF'
marker_block "$F" '# >>> board >>>' '# <<< board <<<' 'mcp = 3' test
EOF
  check "marker_block refuses unbalanced markers ($bad), changing nothing" \
    sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "not one pair" && cmp -s "$3" "$4"' sh "$CODE" "$OUT" "$F" "$D/$bad.before"
done
printf 'host: a\n' > "$D/dotfiles/real.yaml"
ln -s "$D/dotfiles/real.yaml" "$D/link.yaml"
F=$D/link.yaml
lib blocks <<'EOF'
marker_block "$F" '# >>> board >>>' '# <<< board <<<' 'mcp: linked' test
EOF
check "marker_block: through a symlink, the link stays a link and its target gets the block" \
  sh -c '[ -L "$1" ] && grep -q "mcp: linked" "$2"' sh "$F" "$D/dotfiles/real.yaml"
F=$D/new.yaml
lib blocks <<'EOF'
marker_block "$F" '# >>> board >>>' '# <<< board <<<' 'mcp: new' test
EOF
lib blocks <<'EOF'
YES=1; main_uninstall
EOF
check "uninstall: deletes Board's block and keeps the user's lines" \
  test "$(cat "$D/config.yaml")" = "$(printf 'model: x\nuser: after')"
check "uninstall: through the symlink, which stays a link" \
  sh -c '[ -L "$1" ] && [ "$(cat "$2")" = "host: a" ]' sh "$D/link.yaml" "$D/dotfiles/real.yaml"
check "uninstall: a file Board created for a block is removed once empty" test ! -e "$D/new.yaml"

D=$RUN/files
mkdir -p "$D"
F=$D/note.txt
lib files <<'EOF'
write_file "$F" 644 test "Board wrote this"
EOF
awk -F "$TAB" -v OFS="$TAB" '$2 == "file" { $5 = "-" } { print }' "$RUN/homes/files/.board/installed" > "$D/m" && mv "$D/m" "$RUN/homes/files/.board/installed"
lib files <<'EOF'
YES=1; main_uninstall
EOF
check "uninstall: a file with an unknown checksum is kept aside as .yours, never deleted" \
  sh -c '[ ! -e "$1" ] && grep -q "Board wrote this" "$1".*.yours' sh "$F"

mkdir -p "$RUN/failbin" "$D/failhere"
cat > "$RUN/failbin/mv" <<'EOF'
#!/bin/sh
for last; do :; done
case $last in */failhere/*) echo "mv: simulated failure" >&2; exit 1 ;; esac
exec /bin/mv "$@"
EOF
chmod +x "$RUN/failbin/mv"
LIBPATH=$RUN/failbin:$LIBBIN:/usr/bin:/bin
F=$D/failhere/settings.json
printf '{"user": 1}\n' > "$F"
cp "$F" "$D/settings.before"
lib failed <<'EOF'
merge_json "$F" '{"mcp":{"on":true}}' test
EOF
check "a write that fails leaves the file as it was, and no safety copy and no record behind" \
  sh -c '[ "$1" -ne 0 ] && cmp -s "$2" "$3" && [ "$(ls "$(dirname "$2")")" = settings.json ] && ! grep -q failhere "$4" 2>/dev/null' \
  sh "$CODE" "$F" "$D/settings.before" "$RUN/homes/failed/.board/installed"
F=$D/failhere/owned.txt
printf 'someone else\n' > "$F"
lib failed <<'EOF'
write_file "$F" 644 test "Board"
EOF
check "... the same for write_file" \
  sh -c '[ "$1" -ne 0 ] && [ "$(cat "$2")" = "someone else" ] && ! ls "$2".*.bak > /dev/null 2>&1 && ! grep -q owned.txt "$3" 2>/dev/null' \
  sh "$CODE" "$F" "$RUN/homes/failed/.board/installed"
LIBPATH=$LIBBIN:/usr/bin:/bin

J='{"marketplaces":[{"name":"a","tags":[{"name":"decoy"}],"marketplaceSource":{"sourceType":"git","source":"https://x/y.git"}},{"name":"b","root":"/r b"}],"other":[{"name":"c"}]}'
lib rows <<EOF
printf '%s' '$J' | json_rows marketplaces name marketplaceSource.source root
EOF
check "json_rows: the named array's objects, nested fields by a.b, other arrays and nested arrays ignored" \
  test "$OUT" = "$(printf 'a\thttps://x/y.git\t\nb\t\t/r b')"
lib rows <<'EOF'
printf '%s' '[{"id":"x@m","enabled":false,"scope":"user"},{"id":"y@m","enabled":true}]' | json_rows '' id enabled
EOF
check "json_rows: '' reads a top-level array" test "$OUT" = "$(printf 'x@m\tfalse\ny@m\ttrue')"
lib rows <<'EOF'
printf '%s' '{"installed":[],"available":[{"pluginId":"z"}]}' | json_rows installed pluginId
EOF
check "json_rows: an empty named array gives no lines" test -z "$OUT"

lib hooks <<'EOF'
hook_command prompt cursor
EOF
check "hook_command: quotes the installed hook path" test "$OUT" = "'$RUN/homes/hooks/.board/hook.sh' prompt cursor"
lib hooks <<'EOF'
BOARD_HOME='/x/my board'; MB_HOME=$BOARD_HOME; HOOK=$MB_HOME/hook.sh; hook_command prompt hermes
EOF
check "hook_command with BOARD_HOME: env first, so a shell and a plain exec (Hermes) both run it" \
  test "$OUT" = "env BOARD_HOME='/x/my board' /bin/sh '/x/my board/hook.sh' prompt hermes"
mkdir -p "$RUN/eq=home"
printf '#!/bin/sh\nprintf "ran %%s %%s\\n" "$1" "$2"\n' > "$RUN/eq=home/hook.sh"
chmod +x "$RUN/eq=home/hook.sh"
F=$RUN/eq=home
lib hooks <<'EOF'
BOARD_HOME=$F; MB_HOME=$F; HOOK=$MB_HOME/hook.sh; hook_command prompt hermes
EOF
EQCMD=$OUT
check "hook_command: a BOARD_HOME with = in it still runs the hook, through a shell and through shlex" \
  sh -c '[ "$(sh -c "$1")" = "ran prompt hermes" ] && [ "$(python3 -c "import shlex, subprocess, sys; subprocess.run(shlex.split(sys.argv[1]))" "$1")" = "ran prompt hermes" ]' sh "$EQCMD"
lib rows <<'EOF'
printf '%s' '[{"p":"/a \"b\" c\\d\/e \u0041\u00e9"}]' | json_rows '' p
EOF
check "json_rows: decodes the escapes JSON puts in a path (quote, backslash, slash, ASCII \\u)" test "$OUT" = '/a "b" c\d/e A\u00e9'
F=$RUN/safety.yaml
printf 'a: 1\n' > "$F"
lib safety <<'EOF'
hermes_safety "$F" && case $NL$PENDING in *"$NL$SAFETY$NL"*) echo pending ;; *) echo kept ;; esac
EOF
check "hermes_safety: a safety copy once taken is not pending, so an interrupt never deletes it" test "$OUT" = "$(printf '  kept a safety copy of %s as %s: Hermes drops its comments when it saves\nkept' "$F" "$(ls "$F".*.bak)")"

lib hooks <<'EOF'
hook_argv prompt codex
EOF
check "hook_argv: a JSON array template with the hook as a placeholder" test "$OUT" = '["{{HOOK}}","prompt","codex"]'
F=$RUN/argv.json
V="/odd \"path\"/with \\ back/hook.sh"
lib hooks <<'EOF'
merge_json "$F" "{\"hooks\":{\"x\":[{\"command\":$(hook_argv prompt codex)}]}}" codex HOOK="$V"
EOF
check "hook_argv + merge_json: the hook path goes in as data" \
  node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); const c=d.hooks.x[0].command; process.exit(c.length===3 && c[0]===process.argv[2] && c[1]==="prompt" && c[2]==="codex" ? 0 : 1)' "$F" "$V"

# ------------------------------------------------------------------------------------- done
stop_board
printf '\n%s passed, %s failed\n' "$PASSED" "$FAILED"
if [ "$FAILED" -gt 0 ]; then
  printf 'kept %s for inspection\n' "$RUN"
  exit 1
fi
rm -rf "$RUN"
