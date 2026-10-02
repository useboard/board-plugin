#!/bin/sh
# Tests for shared/hook.sh and install.sh. Everything runs against fake HOMEs, stub apps on PATH
# and a stub board; nothing outside the test root is touched, and no real app is run.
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
lines() { grep -c -x -F -- "$2" "$1" 2>/dev/null; }
mode() { ls -ld "$1" | cut -c1-10; }
section() { printf '\n== %s\n' "$1"; }
one_line() { [ -n "$1" ] && [ "$(printf '%s\n' "$1" | wc -l | tr -d ' ')" = 1 ]; }
# jtrue FILE EXPRESSION: the JavaScript EXPRESSION is true of the JSON in FILE (as d)
jtrue() { node -e 'const d = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); process.exit(eval(process.argv[2]) ? 0 : 1)' "$1" "$2" 2>/dev/null; }

# ------------------------------------------------------------------------------- stub board
cat > "$RUN/board.js" <<'EOF'
// The stub board: /json/ answers a JSON object (after leading blanks), /text/ HTML, /err/
// HTTP 500 with a JSON body, /empty/ 204, /slow/ nothing for 8 s. Logs one line per request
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
    } else if (route === 'empty') {
      res.writeHead(204)
      res.end()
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
HOOKPATH=/usr/bin:/bin

# hook SHELL HOME ORIGIN-OVERRIDE EVENT CLIENT < payload: run hook.sh in a clean environment
hook() {
  hsh=$1 hhome=$2 horigin=$3
  shift 3
  if [ -n "$horigin" ]; then
    env -i PATH="$HOOKPATH" HOME="$hhome" MYBOARD_ORIGIN="$horigin" "$hsh" "$HOOK" "$@" > "$RUN/h.out" 2> "$RUN/h.err"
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
  check "[$hsh] sends content-type application/json" has "$last" '"type":"application/json"'
  check "[$hsh] sends the payload byte for byte, trailing newlines too" cmp -s "$RUN/lastbody" "$RUN/payload.json"
  check "[$hsh] prints nothing on stderr" test -z "$ERR"
done

hook /bin/sh "$HH" "" session-start codex < /dev/null
check "an empty payload is sent as {}" test "$(cat "$RUN/lastbody")" = '{}'

hook /bin/sh "$HH" "http://127.0.0.1:$PORT/text" stop cursor < "$RUN/payload.json"
check "a non-JSON answer prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... and says why in one stderr line" one_line "$ERR"
check "MYBOARD_ORIGIN overrides the origin but the token still comes from the file" \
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

env -i PATH="$HOOKPATH" HOME="$HH" MYBOARD_ORIGIN="http://127.0.0.1:$PORT/slow" sh "$HOOK" prompt cursor < "$RUN/payload.json" > "$RUN/term.out" 2>/dev/null &
term_pid=$!
sleep 1
kill -TERM "$term_pid"
wait "$term_pid"
term_code=$?
check "TERM while waiting on the board still prints {} and exits 0" \
  sh -c '[ "$(cat "$1")" = "{}" ] && [ "$2" -eq 0 ]' sh "$RUN/term.out" "$term_code"

before=$(wc -l < "$RUN/board.log")
{ printf '{"prompt":"'; head -c 300000 /dev/zero | tr '\0' 'a'; printf '"}'; } > "$RUN/big.json"
hook /bin/sh "$HH" "" prompt cursor < "$RUN/big.json"
check "a payload over 256 KB is not sent: {} and exit 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
check "... and nothing reached the board" test "$(wc -l < "$RUN/board.log")" -eq "$before"

mkdir -p "$RUN/no-credentials"
hook /bin/sh "$RUN/no-credentials" "" prompt cursor < "$RUN/payload.json"
check "no credentials file prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
env -i PATH="$HOOKPATH" sh "$HOOK" prompt cursor < "$RUN/payload.json" > "$RUN/h.out" 2> "$RUN/h.err"
check "neither HOME nor MYBOARD_HOME: {} and exit 0, saying so" \
  sh -c '[ "$(cat "$1")" = "{}" ] && [ "$2" -eq 0 ] && grep -q "neither HOME nor MYBOARD_HOME" "$3"' sh "$RUN/h.out" "$?" "$RUN/h.err"

hook /bin/sh "$HH" "" explode cursor < "$RUN/payload.json"
check "an unknown event prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"
hook /bin/sh "$HH" "" prompt notepad < "$RUN/payload.json"
check "an unknown client prints {} and exits 0" sh -c '[ "$1" = "{}" ] && [ "$2" -eq 0 ]' sh "$OUT" "$CODE"

# A fake curl first on PATH: it keeps its argv, and a copy of the config file it is given.
mkdir -p "$RUN/fakecurl"
cat > "$RUN/fakecurl/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$CURL_LOG/argv"
prev=
out=/dev/null
for a; do
  [ "$prev" = -K ] && cp "$a" "$CURL_LOG/config"
  [ "$prev" = -o ] && out=$a
  prev=$a
done
cat > /dev/null
printf '{"fake":true}' > "$out"
printf '200'
EOF
chmod +x "$RUN/fakecurl/curl"
env -i PATH="$RUN/fakecurl:$HOOKPATH" HOME="$HH" CURL_LOG="$RUN/fakecurl" sh "$HOOK" prompt cursor < "$RUN/payload.json" > "$RUN/h.out" 2>&1
check "curl gets -q first, so a ~/.curlrc cannot change the request" test "$(head -n 1 "$RUN/fakecurl/argv")" = -q
check "curl gets --connect-timeout 2" sh -c 'grep -A1 -x -F -- --connect-timeout "$1" | tail -n 1 | grep -q -x 2' sh "$RUN/fakecurl/argv"
check "the token is not in curl's argv" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$RUN/fakecurl/argv"
check "... it is in the config file curl reads" grep -q "Bearer $TOKEN" "$RUN/fakecurl/config"

check "the token never appeared on stdout or stderr" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$SEEN"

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
    printf '%s\n  {\n    "id": "%s",\n    "scope": "%s",\n    "enabled": %s,\n    "mcpServers": {\n      "decoy": {\n        "id": "myboard@myboard",\n        "scope": "user"\n      }\n    }\n  }' "$sep" "$id" "$scope" "$enabled"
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
    if [ -d "$4" ]; then src=directory where=$(cd "$4" && pwd -P); else src=github where=$4; fi
    grep -q "^myboard$T" "$S/marketplaces" || printf 'myboard\t%s\t%s\n' "$src" "$where" >> "$S/marketplaces"
    echo "added marketplace myboard" ;;
  "plugin marketplace update "*) echo "updated marketplace $4" ;;
  "plugin marketplace remove "*" --scope user") keep "$4" "" "$S/marketplaces"; echo "removed marketplace $4" ;;
  "plugin install "*" --scope user") keep "$3" user "$S/plugins"; printf '%s\tuser\ttrue\n' "$3" >> "$S/plugins"; echo "installed $3" ;;
  "plugin enable "*" --scope user") setenabled "$3" true; echo "enabled $3" ;;
  "plugin disable "*" --scope user") setenabled "$3" false; echo "disabled $3" ;;
  "plugin uninstall "*" --scope user") keep "$3" user "$S/plugins"; echo "uninstalled $3" ;;
  *) echo "stub claude: unexpected: $*" >&2; exit 2 ;;
esac
EOF
cat > "$STUBS/codex" <<'EOF'
#!/bin/sh
# Stub codex (the 0.160.0 CLI): logs its argv. State in $STUB_STATE:
#   codex-version   what --version reports (default 0.160.0)
#   codex-markets   lines: name TAB sourceType TAB source
#   codex-plugins   lines: pluginId TAB enabled
printf 'codex %s\n' "$*" >> "$STUB_LOG"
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
    if [ -d "$4" ]; then type=local source=$(cd "$4" && pwd -P); else type=git source=https://github.com/${4%.git}.git; fi
    old=$(awk -F "$T" '$1 == "myboard" { print $3 }' "$S/codex-markets")
    if [ -n "$old" ] && [ "$old" != "$source" ]; then echo "Error: marketplace 'myboard' is already added from a different source" >&2; exit 1; fi
    [ -n "$old" ] || printf 'myboard\t%s\t%s\n' "$type" "$source" >> "$S/codex-markets"
    echo "Added marketplace \`myboard\` from $source." ;;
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
    printf '\n  ],\n  "available": [\n    {\n      "pluginId": "myboard@myboard",\n      "enabled": true\n    }\n  ]\n}\n' ;;
  "plugin add "*)
    grep -q "^myboard$T" "$S/codex-markets" || { echo "Error: marketplace \`myboard\` is not configured" >&2; exit 1; }
    drop "$3" "$S/codex-plugins"; printf '%s\ttrue\n' "$3" >> "$S/codex-plugins"; echo "Installed $3" ;;
  "plugin remove "*) drop "$3" "$S/codex-plugins"; echo "Removed plugin $3" ;;
  *) echo "stub codex: unexpected: $*" >&2; exit 2 ;;
esac
EOF
printf '#!/bin/sh\nprintf "hermes %%s\\n" "$*" >> "$STUB_LOG"\n' > "$STUBS/hermes"
chmod +x "$STUBS/claude" "$STUBS/codex" "$STUBS/hermes"

# inst NAME ARGS...: run install.sh against fake home homes/NAME (or $IHOME), with the stubs on
# PATH (or $IPATH)
inst() {
  iname=$1
  shift
  ihome=${IHOME:-$RUN/homes/$iname}
  mkdir -p "$ihome"
  env -i PATH="${IPATH:-$STUBS:/usr/bin:/bin:/usr/sbin:/sbin}" HOME="$ihome" \
    STUB_LOG="$RUN/stub-$iname.log" STUB_STATE="$RUN/stub-$iname" ${TTY_ANSWER:+MYBOARD_TTY="$TTY_ANSWER"} \
    "$ISH" "$INSTALL" "$@" > "$RUN/i.out" 2>&1
  CODE=$?
  OUT=$(cat "$RUN/i.out")
  printf '%s\n' "$OUT" >> "$SEEN.install"
}
seed() { mkdir -p "$RUN/stub-$1"; printf '%s\n' "$3" >> "$RUN/stub-$1/$2"; }
snapshot() { (cd "$1" && find . -print | sort | while IFS= read -r f; do [ -f "$f" ] && cksum < "$f"; echo "$f"; done); }
TTY_ANSWER=
IHOME=
IPATH=
printf '%s\n' "$TOKEN" > "$RUN/token-file"

inst cloud --yes --token-file "$RUN/token-file" --marketplace "$REPO" --only claude-code
M=$RUN/homes/cloud/.myboard
check "cloud: exits 0" test "$CODE" -eq 0
check "cloud: the MyBoard folder is 0700" test "$(mode "$M")" = "drwx------"
check "cloud: credentials are mode 600" test "$(mode "$M/credentials")" = "-rw-------"
check "cloud: credentials hold the stamped origin and the token from --token-file" \
  test "$(cat "$M/credentials")" = "{\"origin\":\"$ORIGIN\",\"token\":\"$TOKEN\"}"
check "cloud: the record is mode 600" test "$(mode "$M/installed")" = "-rw-------"
check "cloud: hook.sh installed and executable" test -x "$M/hook.sh"
check "cloud: hook.sh is shared/hook.sh" cmp -s "$M/hook.sh" "$HOOK"
check "cloud: claude got marketplace add <src> --scope user" \
  test "$(lines "$RUN/stub-cloud.log" "claude plugin marketplace add $REPO --scope user")" = 1
check "cloud: claude got plugin install myboard@myboard --scope user" \
  test "$(lines "$RUN/stub-cloud.log" "claude plugin install myboard@myboard --scope user")" = 1
check "cloud: says the next step is /mcp -> Authenticate" has "$OUT" "/mcp → plugin:myboard:myboard → Authenticate"
check "cloud: the table shows codex and cursor not selected" \
  sh -c 'printf "%s\n" "$1" | grep -E -q "^codex +- " && printf "%s\n" "$1" | grep -E -q "^cursor +- "' sh "$OUT"

inst cloud --yes --marketplace "$REPO" --only claude-code
check "again: exits 0, keeping the credentials" sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "keeping"' sh "$CODE" "$OUT"
check "again: the same marketplace is updated, not added twice" \
  sh -c '[ "$(grep -c -x -F "claude plugin marketplace update myboard" "$1")" = 1 ] && [ "$(grep -c "marketplace add" "$1")" = 1 ]' sh "$RUN/stub-cloud.log"
check "again: no second plugin install" test "$(lines "$RUN/stub-cloud.log" "claude plugin install myboard@myboard --scope user")" = 1
check "again: says it is already installed" has "$OUT" "already installed"

seed project plugins "myboard@myboard${TAB}project${TAB}true"
inst project --yes --marketplace "$REPO" --only claude-code
check "installed only at project scope: it still installs at user scope" \
  test "$(lines "$RUN/stub-project.log" "claude plugin install myboard@myboard --scope user")" = 1

seed disabled plugins "myboard@myboard${TAB}user${TAB}false"
seed disabled marketplaces "myboard${TAB}directory${TAB}$REPO"
inst disabled --yes --marketplace "$REPO" --only claude-code
check "installed at user scope but disabled: it enables it and installs nothing" \
  sh -c '[ "$(grep -c -x -F "claude plugin enable myboard@myboard --scope user" "$1")" = 1 ] && ! grep -q "plugin install" "$1"' sh "$RUN/stub-disabled.log"
check "... and says so" has "$OUT" "it was installed but disabled"
inst disabled --yes --uninstall
check "... its uninstall disables it again, and removes nothing it did not add" \
  sh -c 'grep -q -x -F "claude plugin disable myboard@myboard --scope user" "$1" && ! grep -q -E "plugin uninstall|marketplace remove" "$1"' sh "$RUN/stub-disabled.log"

seed conflict marketplaces "myboard${TAB}github${TAB}someone/fork"
inst conflict --yes --marketplace "$REPO" --only claude-code
check "a myboard marketplace from another source: it stops and says so, changing nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "someone/fork" && ! grep -q -E "marketplace add|plugin install" "$3"' sh "$CODE" "$OUT" "$RUN/stub-conflict.log"

inst local --yes --local --token "$TOKEN" --marketplace "$REPO" --only claude-code
check "local: claude got plugin install myboard-local@myboard --scope user" \
  test "$(lines "$RUN/stub-local.log" "claude plugin install myboard-local@myboard --scope user")" = 1
check "local: credentials hold http://127.0.0.1:4137" \
  test "$(cat "$RUN/homes/local/.myboard/credentials")" = "{\"origin\":\"http://127.0.0.1:4137\",\"token\":\"$TOKEN\"}"
check "local: says the token file is used, with no Authenticate step" has "$OUT" "no Authenticate step"
inst local --yes --origin https://other.example --only claude-code --marketplace "$REPO"
check "--origin without a token switches the stored origin, keeps the token, and says so" \
  sh -c '[ "$(cat "$1")" = "{\"origin\":\"https://other.example\",\"token\":\"$2\"}" ] && printf "%s" "$3" | grep -q "the token stays"' \
  sh "$RUN/homes/local/.myboard/credentials" "$TOKEN" "$OUT"

inst fresh-dry --dry-run --token "$TOKEN" --marketplace "$REPO"
check "dry run: exits 0, writes nothing under HOME, adds and installs nothing" \
  sh -c '[ "$1" -eq 0 ] && [ -z "$(find "$2" -mindepth 1 -print)" ] && ! grep -q -E "marketplace add|plugin install" "$3"' \
  sh "$CODE" "$RUN/homes/fresh-dry" "$RUN/stub-fresh-dry.log"
check "dry run: prints what it would do" has "$OUT" "would"

before=$(snapshot "$RUN/homes/cloud")
inst cloud --dry-run --uninstall
check "dry run uninstall: exits 0 and changes nothing" \
  sh -c '[ "$1" -eq 0 ] && [ "$2" = "$3" ] && ! grep -q -E "plugin uninstall|marketplace remove" "$4"' \
  sh "$CODE" "$before" "$(snapshot "$RUN/homes/cloud")" "$RUN/stub-cloud.log"

printf '\n# my own line\n' >> "$M/hook.sh"
inst cloud --yes --uninstall
check "uninstall: claude got plugin uninstall and marketplace remove, both --scope user" \
  sh -c 'grep -q -x -F "claude plugin uninstall myboard@myboard --scope user" "$1" && grep -q -x -F "claude plugin marketplace remove myboard --scope user" "$1"' sh "$RUN/stub-cloud.log"
check "uninstall: unchanged credentials are removed" test ! -e "$M/credentials"
check "uninstall: hook.sh, changed after install, is kept aside as .yours" \
  sh -c '[ ! -e "$1/hook.sh" ] && grep -q "my own line" "$1"/hook.sh.*.yours' sh "$M"
inst cloud --yes --uninstall
check "uninstall again: exits 0 with nothing to do" sh -c '[ "$1" -eq 0 ] && printf "%s" "$2" | grep -q "nothing to uninstall"' sh "$CODE" "$OUT"

R=$RUN/homes/restore/.myboard
mkdir -p "$R"
(umask 077; printf '{"origin":"http://old.example","token":"old-token"}\n' > "$R/credentials")
inst restore --yes --token "$TOKEN" --marketplace "$REPO" --only claude-code
check "credentials it replaced get a safety copy" sh -c 'grep -q old-token "$1"/credentials.*.bak' sh "$R"
inst restore --yes --uninstall
check "uninstall removes its credentials and never restores the safety copy" \
  sh -c '[ ! -e "$1/credentials" ] && grep -q old-token "$1"/credentials.*.bak' sh "$R"
check "... and says the safety copy stays" has "$OUT" "safety copy"

inst refuse1 --yes --origin board.example.com --token "$TOKEN"
check "refuses an origin without a scheme" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "http:// or https://"' sh "$CODE" "$OUT"
inst refuse2 --yes --token "bad token with spaces" --marketplace "$REPO"
check "refuses a malformed token, without printing it" sh -c '[ "$1" -ne 0 ] && ! printf "%s" "$2" | grep -q "bad token"' sh "$CODE" "$OUT"
inst refuse3 --yes --only cursor,notepad
check "refuses an unknown app in --only" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q notepad' sh "$CODE" "$OUT"
inst refuse5 --yes --origin https://a.example --local
check "refuses --origin with --local" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--origin and --local"' sh "$CODE" "$OUT"
inst refuse6 --yes --origin --token "$TOKEN"
check "refuses a flag value that is another flag" sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "needs a value"' sh "$CODE" "$OUT"
env -i PATH="$STUBS:/usr/bin:/bin" "$ISH" "$INSTALL" --yes --dry-run > "$RUN/i.out" 2>&1
check "refuses to run with neither HOME nor MYBOARD_HOME" sh -c '[ "$1" -ne 0 ] && grep -q "neither HOME nor MYBOARD_HOME" "$2"' sh "$?" "$RUN/i.out"
TTY_ANSWER=$RUN/no-such-tty
inst refuse4 --token "$TOKEN" --marketplace "$REPO"
check "without --yes and no terminal: refuses and writes nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q -- "--yes" && [ -z "$(find "$3" -mindepth 1 -print)" ]' sh "$CODE" "$OUT" "$RUN/homes/refuse4"
printf '%s\ny\n' "$TOKEN" > "$RUN/answers"
TTY_ANSWER=$RUN/answers
inst prompted --marketplace "$REPO" --only claude-code
check "with no token given, it asks on the terminal for one, then for confirmation" \
  sh -c '[ "$1" -eq 0 ] && grep -q "$2" "$3"' sh "$CODE" "$TOKEN" "$RUN/homes/prompted/.myboard/credentials"
TTY_ANSWER=

IHOME="$RUN/homes/we ird \"dq\" 'sq' back\\slash \$(touch PWNED) \`touch PWNED2\`"
inst weird --yes --token "$TOKEN" --marketplace "$REPO" --only claude-code
check "a HOME with spaces, quotes and a backslash: installs" \
  sh -c '[ "$1" -eq 0 ] && [ -x "$2/.myboard/hook.sh" ] && grep -q "$3" "$2/.myboard/credentials"' sh "$CODE" "$IHOME" "$TOKEN"
inst weird --yes --uninstall
check "... and uninstalls, leaving nothing" sh -c '[ "$1" -eq 0 ] && [ ! -e "$2/.myboard" ]' sh "$CODE" "$IHOME"
check "... and nothing in the path was ever run" sh -c '[ -z "$(find "$1" -name "PWNED*" -print)" ] && [ ! -e PWNED ] && [ ! -e PWNED2 ]' sh "$RUN"
IHOME=

# ------------------------------------------------------------------------------------ Codex
section "install.sh: Codex (run with $ISH)"
inst codex --yes --token-file "$RUN/token-file" --marketplace "$REPO" --only codex
check "codex: exits 0" test "$CODE" -eq 0
check "codex: marketplace add <src>" test "$(lines "$RUN/stub-codex.log" "codex plugin marketplace add $REPO")" = 1
check "codex: plugin add myboard@myboard" test "$(lines "$RUN/stub-codex.log" "codex plugin add myboard@myboard")" = 1
check "codex: the table says installed" sh -c 'printf "%s\n" "$1" | grep -E -q "^codex +yes +plugin myboard@myboard +installed"' sh "$OUT"
check "codex: next steps are codex mcp login myboard and trusting the hooks once" \
  sh -c 'printf "%s" "$1" | grep -q "codex mcp login myboard" && printf "%s" "$1" | grep -q "Trust all and continue"' sh "$OUT"
inst codex --yes --marketplace "$REPO" --only codex
check "codex again: exits 0, adds nothing twice, and never upgrades a local marketplace" \
  sh -c '[ "$1" -eq 0 ] && [ "$(grep -c "plugin marketplace add" "$2")" = 1 ] && [ "$(grep -c "plugin add" "$2")" = 1 ] && ! grep -q upgrade "$2"' \
  sh "$CODE" "$RUN/stub-codex.log"
check "codex again: says it is already installed" has "$OUT" "already installed"
inst codex --yes --dry-run --uninstall
check "codex dry run uninstall: removes nothing" sh -c '! grep -q "remove" "$1"' sh "$RUN/stub-codex.log"
inst codex --yes --uninstall
check "codex uninstall: plugin remove, then marketplace remove" \
  sh -c 'grep -n -x -F "codex plugin remove myboard@myboard" "$1" | cut -d: -f1 > "$1.a" && grep -n -x -F "codex plugin marketplace remove myboard" "$1" | cut -d: -f1 > "$1.b" && [ "$(cat "$1.a")" -lt "$(cat "$1.b")" ]' \
  sh "$RUN/stub-codex.log"
check "codex uninstall: Codex is back as it was" sh -c '[ ! -s "$1/codex-plugins" ] && [ ! -s "$1/codex-markets" ]' sh "$RUN/stub-codex"

seed codex-git codex-markets "myboard${TAB}git${TAB}https://github.com/Founds-ai/myboard-plugin.git"
inst codex-git --yes --token "$TOKEN" --marketplace Founds-ai/myboard-plugin --only codex
check "codex: the same marketplace from GitHub is upgraded, not added again" \
  sh -c '[ "$(grep -c -x -F "codex plugin marketplace upgrade myboard" "$1")" = 1 ] && ! grep -q "marketplace add" "$1" && grep -q -x -F "codex plugin add myboard@myboard" "$1"' \
  sh "$RUN/stub-codex-git.log"
inst codex-git --yes --uninstall
check "... and its uninstall removes the plugin but keeps the marketplace it did not add" \
  sh -c 'grep -q -x -F "codex plugin remove myboard@myboard" "$1" && ! grep -q "marketplace remove" "$1"' sh "$RUN/stub-codex-git.log"

seed codex-fork codex-markets "myboard${TAB}git${TAB}https://github.com/someone/fork.git"
inst codex-fork --yes --token "$TOKEN" --marketplace "$REPO" --only codex
check "codex: a myboard marketplace from another source: stops, names it, adds nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "someone/fork" && ! grep -q -E "marketplace add|plugin add" "$3"' sh "$CODE" "$OUT" "$RUN/stub-codex-fork.log"

seed codex-old codex-version "0.148.2"
inst codex-old --yes --token "$TOKEN" --marketplace "$REPO" --only codex
check "codex: a Codex older than 0.149.0 is refused, saying how to update, adding nothing" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "0.149.0" && printf "%s" "$2" | grep -q "npm i -g @openai/codex" && ! grep -q -E "marketplace|plugin" "$3"' \
  sh "$CODE" "$OUT" "$RUN/stub-codex-old.log"

inst codex-local --yes --local --token "$TOKEN" --marketplace "$REPO" --only codex
check "codex local: plugin add myboard-local@myboard" test "$(lines "$RUN/stub-codex-local.log" "codex plugin add myboard-local@myboard")" = 1
check "codex local: no sign-in step, the token comes from the credentials" \
  sh -c '! printf "%s" "$1" | grep -q "codex mcp login" && printf "%s" "$1" | grep -q "credentials"' sh "$OUT"

seed codex-both codex-markets "myboard${TAB}local${TAB}$REPO"
seed codex-both codex-plugins "myboard-local@myboard${TAB}true"
inst codex-both --yes --token "$TOKEN" --marketplace "$REPO" --only codex
check "codex: warns when the other variant is installed too" has "$OUT" "codex plugin remove myboard-local@myboard"

seed codex-off codex-markets "myboard${TAB}local${TAB}$REPO"
seed codex-off codex-plugins "myboard@myboard${TAB}false"
inst codex-off --yes --token "$TOKEN" --marketplace "$REPO" --only codex
check "codex: installed but turned off: left as it is, saying how to turn it on" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q "plugin add" "$2" && printf "%s" "$3" | grep -q "turned off"' sh "$CODE" "$RUN/stub-codex-off.log" "$OUT"

inst codex-dry --dry-run --token "$TOKEN" --marketplace "$REPO" --only codex
check "codex dry run: adds nothing and says what it would do" \
  sh -c '[ "$1" -eq 0 ] && ! grep -q -E "marketplace add|plugin add" "$2" && printf "%s" "$3" | grep -q "would: codex plugin add myboard@myboard"' \
  sh "$CODE" "$RUN/stub-codex-dry.log" "$OUT"

inst codex-gone --yes --token "$TOKEN" --marketplace "$REPO" --only codex
mkdir -p "$RUN/no-codex"
ln -s "$STUBS/claude" "$RUN/no-codex/claude"
IPATH="$RUN/no-codex:/usr/bin:/bin:/usr/sbin:/sbin"
inst codex-gone --yes --uninstall
IPATH=
check "codex uninstall without codex on PATH: says so and keeps the record" \
  sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "codex is not on PATH" && grep -q codex-plugin "$3"' \
  sh "$CODE" "$OUT" "$RUN/homes/codex-gone/.myboard/installed"

check "the token never appeared in the installer's output" sh -c '! grep -q "$1" "$2"' sh "$TOKEN" "$SEEN.install"

# ------------------------------------------------------------------------ install.sh helpers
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
  env -i PATH="$LIBPATH" HOME="$RUN/homes/$1" MYBOARD_INSTALL_LIB=1 ${BACKEND:+MYBOARD_JSON_BACKEND="$BACKEND"} \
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
  printf '{\n  "keep": "me",\n  "hooks": {\n    "stop": [\n      {"command": "user-hook.sh"},\n      {"command": "/old/.myboard/hook.sh stop cursor"}\n    ]\n  }\n}\n' > "$F"
  chmod 640 "$F"
  cp "$F" "$D/original"
  lib "$H" <<'EOF'
merge_json "$F" '{"mcpServers":{"myboard":{"url":"{{URL}}","note":"{{V}}"}},"hooks":{"stop":[{"$match":"command~/.myboard/hook.sh","command":"{{CMD}}"}]}}' test URL=https://x.example/api/mcp V="$V" CMD="/h/.myboard/hook.sh stop cursor"
EOF
  check "merge_json ($BACKEND): exits 0" test "$CODE" -eq 0
  check "merge_json ($BACKEND): a value goes in as data: quotes, backslash, newline and braces kept" \
    node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); process.exit(d.mcpServers.myboard.note===process.argv[2]?0:1)' "$F" "$V"
  check "merge_json ($BACKEND): \$match replaces the old MyBoard hook in place, the user's hook untouched" \
    jtrue "$F" 'd.keep === "me" && d.hooks.stop.length === 2 && d.hooks.stop[0].command === "user-hook.sh" && d.hooks.stop[1].command === "/h/.myboard/hook.sh stop cursor" && !("$match" in d.hooks.stop[1])'
  check "merge_json ($BACKEND): keeps the file's mode" test "$(mode "$F")" = "-rw-r-----"
  check "merge_json ($BACKEND): keeps one safety copy of the original" \
    sh -c 'set -- "$1".*.bak "$2"; [ $# -eq 2 ] && cmp -s "$1" "$2"' sh "$F" "$D/original"
  lib "$H" <<'EOF'
merge_json "$F" '{"mcpServers":{"myboard":{"url":"{{URL}}","note":"{{V}}"}},"hooks":{"stop":[{"$match":"command~/.myboard/hook.sh","command":"{{CMD}}"}]}}' test URL=https://x.example/api/mcp V="$V" CMD="/h/.myboard/hook.sh stop cursor"
EOF
  check "merge_json ($BACKEND): merging again changes nothing and copies nothing" \
    sh -c 'printf "%s" "$1" | grep -q "already has" && set -- "$2".*.bak && [ $# -eq 1 ]' sh "$OUT" "$F"
  node -e 'const fs=require("fs"),p=process.argv[1],d=JSON.parse(fs.readFileSync(p,"utf8")); d.mine=1; d.mcpServers.theirs={url:"t"}; d.mcpServers.myboard.url="https://changed.example"; fs.writeFileSync(p, JSON.stringify(d,null,2)+"\n")' "$F"
  lib "$H" <<'EOF'
YES=1; main_uninstall
EOF
  check "uninstall ($BACKEND): reports the value the user changed, and keeps it" has "$OUT" "kept mcpServers.myboard.url"
  check "uninstall ($BACKEND): takes out only what MyBoard added; the user's keys stay" \
    jtrue "$F" 'd.keep === "me" && d.mine === 1 && d.mcpServers.theirs.url === "t" && d.mcpServers.myboard.url === "https://changed.example" && !("note" in d.mcpServers.myboard)'
  check "uninstall ($BACKEND): puts back the hook item MyBoard had replaced" \
    jtrue "$F" 'd.hooks.stop.length === 2 && d.hooks.stop[1].command === "/old/.myboard/hook.sh stop cursor"'
  check "uninstall ($BACKEND): never restores the safety copy" sh -c '! cmp -s "$1" "$2" && set -- "$1".*.bak && [ -e "$1" ]' sh "$F" "$D/original"

  F=$D/new/created.json
  lib "$H" <<'EOF'
merge_json "$F" '{"x":["y"]}' test
EOF
  check "merge_json ($BACKEND): creates a missing file, mode 600" \
    sh -c '[ "$(tr -d " \n" < "$1")" = "{\"x\":[\"y\"]}" ] && [ "$(ls -l "$1" | cut -c1-10)" = "-rw-------" ]' sh "$F"
  lib "$H" <<'EOF'
YES=1; main_uninstall
EOF
  check "uninstall ($BACKEND): a file MyBoard created, empty again, is removed" test ! -e "$F"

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
    sh -c '! grep -q -E "(jsonc|toparray|lossy|dupkeys|notobject)\.json" "$1" 2>/dev/null' sh "$RUN/homes/$H/.myboard/installed"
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
marker_block "$F" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp: one' test
EOF
check "marker_block: appends a block, on a new line" \
  test "$(cat "$F")" = "$(printf 'model: x\n# >>> myboard >>>\nmcp: one\n# <<< myboard <<<')"
lib blocks <<'EOF'
marker_block "$F" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp: two' test
EOF
check "marker_block: replaces the block in place" \
  test "$(cat "$F")" = "$(printf 'model: x\n# >>> myboard >>>\nmcp: two\n# <<< myboard <<<')"
printf 'user: after\n' >> "$F"
for bad in twostarts endfirst nostop; do
  F=$D/$bad.toml
  case $bad in
    twostarts) printf 'a = 1\n# >>> myboard >>>\nold = 1\n[user_table]\nkeep = 1\n# >>> myboard >>>\nb = 2\n# <<< myboard <<<\n' > "$F" ;;
    endfirst) printf 'a = 1\n# <<< myboard <<<\nuser = "precious"\n# >>> myboard >>>\nb = 2\n' > "$F" ;;
    nostop) printf 'a = 1\n# >>> myboard >>>\nb = 2\n' > "$F" ;;
  esac
  cp "$F" "$D/$bad.before"
  lib blocks <<'EOF'
marker_block "$F" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp = 3' test
EOF
  check "marker_block refuses unbalanced markers ($bad), changing nothing" \
    sh -c '[ "$1" -ne 0 ] && printf "%s" "$2" | grep -q "not one pair" && cmp -s "$3" "$4"' sh "$CODE" "$OUT" "$F" "$D/$bad.before"
done
printf 'host: a\n' > "$D/dotfiles/real.yaml"
ln -s "$D/dotfiles/real.yaml" "$D/link.yaml"
F=$D/link.yaml
lib blocks <<'EOF'
marker_block "$F" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp: linked' test
EOF
check "marker_block: through a symlink, the link stays a link and its target gets the block" \
  sh -c '[ -L "$1" ] && grep -q "mcp: linked" "$2"' sh "$F" "$D/dotfiles/real.yaml"
F=$D/new.yaml
lib blocks <<'EOF'
marker_block "$F" '# >>> myboard >>>' '# <<< myboard <<<' 'mcp: new' test
EOF
lib blocks <<'EOF'
YES=1; main_uninstall
EOF
check "uninstall: deletes MyBoard's block and keeps the user's lines" \
  test "$(cat "$D/config.yaml")" = "$(printf 'model: x\nuser: after')"
check "uninstall: through the symlink, which stays a link" \
  sh -c '[ -L "$1" ] && [ "$(cat "$2")" = "host: a" ]' sh "$D/link.yaml" "$D/dotfiles/real.yaml"
check "uninstall: a file MyBoard created for a block is removed once empty" test ! -e "$D/new.yaml"

D=$RUN/files
mkdir -p "$D"
F=$D/note.txt
lib files <<'EOF'
write_file "$F" 644 test "MyBoard wrote this"
EOF
awk -F "$TAB" -v OFS="$TAB" '$2 == "file" { $5 = "-" } { print }' "$RUN/homes/files/.myboard/installed" > "$D/m" && mv "$D/m" "$RUN/homes/files/.myboard/installed"
lib files <<'EOF'
YES=1; main_uninstall
EOF
check "uninstall: a file with an unknown checksum is kept aside as .yours, never deleted" \
  sh -c '[ ! -e "$1" ] && grep -q "MyBoard wrote this" "$1".*.yours' sh "$F"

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
  sh "$CODE" "$F" "$D/settings.before" "$RUN/homes/failed/.myboard/installed"
F=$D/failhere/owned.txt
printf 'someone else\n' > "$F"
lib failed <<'EOF'
write_file "$F" 644 test "MyBoard"
EOF
check "... the same for write_file" \
  sh -c '[ "$1" -ne 0 ] && [ "$(cat "$2")" = "someone else" ] && ! ls "$2".*.bak > /dev/null 2>&1 && ! grep -q owned.txt "$3" 2>/dev/null' \
  sh "$CODE" "$F" "$RUN/homes/failed/.myboard/installed"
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
check "hook_command: quotes the installed hook path" test "$OUT" = "'$RUN/homes/hooks/.myboard/hook.sh' prompt cursor"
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
