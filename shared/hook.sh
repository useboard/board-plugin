#!/bin/sh
# MyBoard hook client, for apps whose hooks run a command (Cursor, Hermes, Gemini, Antigravity,
# Codex). Claude Code does not need it: its plugin calls the board over MCP.
#
#   hook.sh <event> <client> < payload
#     event   prompt | stop | session-start | tool
#     client  cursor | hermes | gemini | antigravity | codex | claude-code
#
# It reads the app's hook payload from stdin (at most 256 KB), POSTs it to
# <origin>/api/agents/hook?event=<event>&client=<client>, and prints the board's answer when
# the board answered 2xx with a JSON object, else {}. It always exits 0: a broken board must
# never break the app. A problem is reported in one line on stderr, never with the token.
#
# The origin and token come from ${MYBOARD_HOME:-~/.myboard}/credentials, which install.sh
# writes: {"origin":"https://…","token":"fb_…"}. MYBOARD_ORIGIN overrides the origin only.
# The token is handed to curl in a private config file, so it never shows in `ps`.

LC_ALL=C
export LC_ALL
MAX_BYTES=262144

reply_empty() {
  [ -z "${1:-}" ] || printf '%s\n' "myboard hook: $1" >&2
  printf '{}\n'
  exit 0
}

# Read the whole payload first, so the app never writes into a closed pipe, then keep at most
# MAX_BYTES + 1 of it: one byte more than the cap is how an oversized payload is recognised.
payload=$(head -c $((MAX_BYTES + 1)); cat > /dev/null)

case ${1:-} in
  prompt | stop | session-start | tool) ;;
  *) reply_empty "unknown event '${1:-}'" ;;
esac
case ${2:-} in
  cursor | hermes | gemini | antigravity | codex | claude-code) ;;
  *) reply_empty "unknown client '${2:-}'" ;;
esac
[ "${#payload}" -le "$MAX_BYTES" ] || reply_empty "payload over 256 KB, not sent"
[ -n "$payload" ] || payload='{}'

dir=${MYBOARD_HOME:-$HOME/.myboard}
case $dir in
  '~') dir=$HOME ;;
  '~/'*) dir=$HOME/${dir#'~/'} ;;
esac
file=$dir/credentials
[ -f "$file" ] && [ -r "$file" ] || reply_empty "no readable credentials file at $file"

credentials=$(tr -d '\r\n' < "$file")
field() {
  printf '%s' "$credentials" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"
}
token=$(field token)
case $token in
  '' | *[!A-Za-z0-9._~+/=-]*) reply_empty "no usable token in $file" ;;
esac
origin=${MYBOARD_ORIGIN:-$(field origin)}
origin=${origin%/}
case $origin in
  http://?* | https://?*) ;;
  *) reply_empty "no usable origin (need http:// or https://, got '$origin')" ;;
esac
case $origin in
  *[!A-Za-z0-9._~:/-]*) reply_empty "the origin has characters a URL cannot: $origin" ;;
esac
command -v curl > /dev/null 2>&1 || reply_empty "curl is not installed"

umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/myboard-hook.XXXXXX" 2> /dev/null) || reply_empty "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT
trap 'exit 0' HUP INT TERM
printf 'header = "authorization: Bearer %s"\n' "$token" > "$tmp/auth"

status=$(printf '%s' "$payload" | curl -sS --max-time 5 -K "$tmp/auth" -X POST \
  -H 'content-type: application/json' --data-binary @- -o "$tmp/body" -w '%{http_code}' \
  "$origin/api/agents/hook?event=$1&client=$2" 2> "$tmp/error")
[ $? -eq 0 ] || reply_empty "board not reached at $origin: $(head -n 1 "$tmp/error")"
case $status in
  2??) ;;
  *) reply_empty "board at $origin answered HTTP $status" ;;
esac

body=$(cat "$tmp/body")
case $(printf '%s' "$body" | tr -d ' \t\r\n' | head -c 1) in
  '{') printf '%s\n' "$body" ;;
  *) reply_empty "board at $origin answered something other than a JSON object" ;;
esac
exit 0
