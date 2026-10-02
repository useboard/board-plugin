#!/bin/sh
# MyBoard headersHelper for the board on this Mac (http://127.0.0.1:4137).
#
# Claude Code runs this before it connects and sends what it prints as HTTP headers.
# It reads ${MYBOARD_HOME:-~/.myboard}/credentials, mode 600, which the installer writes
# (install.sh --local) or a person creates by hand:
#   {"origin":"http://127.0.0.1:4137","token":"fb_…"}
# and prints {"Authorization":"Bearer <token>"}, or {} when there is no usable token.
# Stdout carries only that JSON. A failure is explained in one line on stderr, never the token.
#
# The folder is chosen with MYBOARD_HOME, never a *_CREDENTIALS variable: Claude Code (2.1.245)
# strips every variable named like a credential (*_CREDENTIALS, *_TOKEN, *_KEY, ...) from a
# plugin headersHelper's environment.

LC_ALL=C
export LC_ALL

if [ -z "${HOME:-}${MYBOARD_HOME:-}" ]; then
  printf '%s\n' "myboard: neither HOME nor MYBOARD_HOME is set" >&2
  printf '{}\n'
  exit 0
fi
dir=${MYBOARD_HOME:-$HOME/.myboard}
case $dir in
  '~') dir=$HOME ;;
  '~/'*) dir=$HOME/${dir#'~/'} ;;
esac
file=$dir/credentials

if [ ! -f "$file" ] || [ ! -r "$file" ]; then
  printf '%s\n' "myboard: no readable credentials file at $file" >&2
  printf '{}\n'
  exit 0
fi

token=$(tr -d '\r\n' < "$file" | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')

# Only a plain token goes into the JSON: anything with quotes, backslashes or spaces is refused.
case $token in
  '' | *[!A-Za-z0-9._~+/=-]*)
    printf '%s\n' "myboard: no usable token in $file" >&2
    printf '{}\n'
    ;;
  *) printf '{"Authorization":"Bearer %s"}\n' "$token" ;;
esac
