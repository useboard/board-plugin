#!/bin/sh
# MyBoard hook client, for apps whose hooks run a command (Cursor, Hermes, Gemini CLI). Claude
# Code and Codex do not need it: their plugins call the board over MCP.
#
#   hook.sh <event> <client> < payload
#     event   prompt | stop | session-start | tool
#     client  cursor | hermes | gemini | antigravity | codex | claude-code
#
# It reads the app's hook payload from stdin, byte for byte, POSTs it to
# <origin>/api/agents/hook?event=<event>&client=<client>, and prints the board's answer when
# the board answered 2xx with a JSON object, else {}. A payload is at most 256 KB, and the board
# has 5 s to answer (2 s to connect). Hermes gets 8 MB and 9 s: it sends the whole conversation
# every turn (the board reads only its last user turn), and allows its hook 10 s. It always
# exits 0, even when stopped by TERM or HUP: a broken board must never break the app. A problem
# is reported in one line on stderr, never with the token.
#
# The origin and token come from ${MYBOARD_HOME:-~/.myboard}/credentials, which install.sh
# writes: {"origin":"https://…","token":"fb_…"}. MYBOARD_ORIGIN overrides the origin only.
# The token reaches curl in a private config file (deleted as soon as curl returns), never on
# its command line, so ps never shows it; curl -q keeps ~/.curlrc out of it.

LC_ALL=C
export LC_ALL
ANSWERED=0

reply_empty() {
  [ -z "${1:-}" ] || printf '%s\n' "myboard hook: $1" >&2
  if [ "$ANSWERED" = 0 ]; then
    ANSWERED=1
    printf '{}\n'
  fi
  exit 0
}
trap '' PIPE
trap 'reply_empty' HUP TERM

# The caps are per client: Hermes's pre_llm_call payload carries the whole conversation, and
# Hermes waits 10 s for its hook.
case ${2:-} in
  hermes) MAX_BYTES=8388608 MAX_LABEL='8 MB' MAX_TIME=9 ;;
  *) MAX_BYTES=262144 MAX_LABEL='256 KB' MAX_TIME=5 ;;
esac

# Read the whole payload first, so the app never writes into a closed pipe. The x keeps any
# trailing newlines, and one byte more than the cap is how an oversized payload is recognised.
payload=$(head -c $((MAX_BYTES + 1)); printf x; cat > /dev/null)
payload=${payload%x}

case ${1:-} in
  prompt | stop | session-start | tool) ;;
  *) reply_empty "unknown event '${1:-}'" ;;
esac
case ${2:-} in
  cursor | hermes | gemini | antigravity | codex | claude-code) ;;
  *) reply_empty "unknown client '${2:-}'" ;;
esac
[ "${#payload}" -le "$MAX_BYTES" ] || reply_empty "payload over $MAX_LABEL, not sent"
[ -n "$payload" ] || payload='{}'

[ -n "${HOME:-}${MYBOARD_HOME:-}" ] || reply_empty "neither HOME nor MYBOARD_HOME is set"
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
printf 'header = "authorization: Bearer %s"\n' "$token" > "$tmp/auth"

status=$(printf '%s' "$payload" | curl -q -sS --connect-timeout 2 --max-time "$MAX_TIME" -K "$tmp/auth" -X POST \
  -H 'content-type: application/json' --data-binary @- -o "$tmp/body" -w '%{http_code}' \
  "$origin/api/agents/hook?event=$1&client=$2" 2> "$tmp/error")
sent=$?
rm -f "$tmp/auth"
[ "$sent" -eq 0 ] || reply_empty "board not reached at $origin: $(head -n 1 "$tmp/error")"
case $status in
  2??) ;;
  *) reply_empty "board at $origin answered HTTP $status" ;;
esac

body=$(cat "$tmp/body" 2> /dev/null)
case $(printf '%s' "$body" | tr -d ' \t\r\n' | head -c 1) in
  '') reply_empty ;;
  '{')
    ANSWERED=1
    printf '%s\n' "$body"
    ;;
  *) reply_empty "board at $origin answered something other than a JSON object" ;;
esac
exit 0
