#!/bin/sh
# Board hook client, for apps whose hooks run a command (Cursor, Hermes, Gemini CLI). Claude
# Code and Codex do not need it: their plugins call the board over MCP.
#
#   hook.sh <event> <client> < payload
#     event   prompt | stop | session-start | tool
#     client  cursor | hermes | gemini | antigravity | codex | claude-code
#
# It reads the app's hook payload from stdin, byte for byte, POSTs it to
# <origin>/api/agents/hook?event=<event>&client=<client>, and prints the board's answer when
# the board answered 2xx with a JSON object. Otherwise it prints {}, except to Cursor's prompt
# hook (beforeSubmitPrompt), which gets {"continue":true}: Cursor documents no {} answer there.
# A payload is at most 256 KB, and the board has 5 s to answer (2 s to connect). Hermes gets
# 8 MB and 9 s: it sends the whole conversation every turn (the board reads only its last user
# turn), and allows its hook 10 s. It always exits 0, and answers at once when stopped by TERM or
# HUP, stopping curl first: a broken board must never break the app. A problem is reported in one
# line on stderr, never with the token.
#
# The origin and token come from ${BOARD_HOME:-~/.board}/credentials, which install.sh
# writes: {"origin":"https://…","token":"fb_…"}. BOARD_ORIGIN overrides the origin only. A
# MYBOARD_HOME still set in an app's hook command from an older install is honoured when
# BOARD_HOME is not.
#
# Every POST carries x-board-client: CLIENT_VERSION, which tells the board this hook is the Board
# one, so it answers in Board's words. validate.mjs keeps CLIENT_VERSION equal to package.json's.
# The token reaches curl on its stdin, as a config line (-K -), so it is never on curl's command
# line, where ps would show it, and never in a file; curl -q keeps ~/.curlrc out of it.

LC_ALL=C
export LC_ALL
CLIENT_VERSION='1.1.0'
ANSWERED=0
CURL_PID=
case ${1:-}:${2:-} in
  prompt:cursor) FALLBACK='{"continue":true}' ;;
  *) FALLBACK='{}' ;;
esac

# reply_empty [WHY]: answer FALLBACK, unless an answer was printed already, and exit 0. A curl
# still running is stopped first, so a TERM never leaves one behind.
reply_empty() {
  [ -z "${1:-}" ] || printf '%s\n' "board hook: $1" >&2
  if [ -n "$CURL_PID" ]; then
    kill "$CURL_PID" 2> /dev/null
    wait "$CURL_PID" 2> /dev/null # without 2> dash reports the kill: "Terminated: 15"
    CURL_PID=
  fi
  if [ "$ANSWERED" = 0 ]; then
    ANSWERED=1
    printf '%s\n' "$FALLBACK"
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

[ -n "${HOME:-}${BOARD_HOME:-}${MYBOARD_HOME:-}" ] || reply_empty "neither HOME nor BOARD_HOME is set"
dir=${BOARD_HOME:-${MYBOARD_HOME:-$HOME/.board}}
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
origin=${BOARD_ORIGIN:-$(field origin)}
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
tmp=$(mktemp -d "${TMPDIR:-/tmp}/board-hook.XXXXXX" 2> /dev/null) || reply_empty "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT
printf '%s' "$payload" > "$tmp/payload" || reply_empty "cannot write the payload to $tmp"

# curl runs in the background and the shell waits for it: a shell runs a trap only once the
# command in the foreground has ended, but `wait` gives way to it at once.
printf 'header = "authorization: Bearer %s"\n' "$token" |
  curl -q -sS --connect-timeout 2 --max-time "$MAX_TIME" -K - -X POST \
    -H 'content-type: application/json' -H "x-board-client: $CLIENT_VERSION" --data-binary @"$tmp/payload" -o "$tmp/body" -w '%{http_code}' \
    "$origin/api/agents/hook?event=$1&client=$2" > "$tmp/status" 2> "$tmp/error" &
CURL_PID=$!
wait "$CURL_PID"
sent=$?
CURL_PID=
[ "$sent" -eq 0 ] || reply_empty "board not reached at $origin: $(head -n 1 "$tmp/error")"
status=$(cat "$tmp/status" 2> /dev/null)
case $status in
  2??) ;;
  *) reply_empty "board at $origin answered HTTP $status" ;;
esac

# The answer is printed whole when it starts, after blanks, with {. The blanks are cut with
# parameter expansion, not a pipe that stops reading early: with SIGPIPE ignored (above), the
# command writing into such a pipe would complain on stderr.
body=$(cat "$tmp/body" 2> /dev/null)
blanks=$(printf ' \t\r\nx')
blanks=${blanks%x}
lead=${body%%[!$blanks]*}
case ${body#"$lead"} in
  '') reply_empty ;;
  '{'*)
    ANSWERED=1
    printf '%s\n' "$body"
    ;;
  *) reply_empty "board at $origin answered something other than a JSON object" ;;
esac
exit 0
