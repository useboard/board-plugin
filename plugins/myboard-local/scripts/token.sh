#!/bin/sh
# MyBoard headersHelper for the board on this Mac (http://127.0.0.1:4137).
#
# Claude Code runs this before it connects and sends what it prints as HTTP headers.
# It reads a credentials file, mode 600, that the installer writes (install.sh --local)
# or a person creates by hand:
#   {"origin":"http://127.0.0.1:4137","token":"fb_…"}
# from $MYBOARD_CREDENTIALS, else ${MYBOARD_HOME:-~/.myboard}/credentials, and prints
# {"Authorization":"Bearer <token>"}, or {} when there is no usable token.
#
# Claude Code (2.1.245) strips every variable named like a credential (*_CREDENTIALS,
# *_TOKEN, *_KEY, *_SECRET, ...) from a plugin headersHelper's environment, so
# MYBOARD_CREDENTIALS only reaches this script when something else runs it. To point
# Claude Code at another credentials file, set MYBOARD_HOME to the folder holding it.

file=${MYBOARD_CREDENTIALS:-${MYBOARD_HOME:-$HOME/.myboard}/credentials}

token=
if [ -f "$file" ] && [ -r "$file" ]; then
  token=$(tr -d '\r\n' < "$file" | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
fi

# Only a plain token goes into the JSON: anything with quotes, backslashes or spaces is refused.
case $token in
  '' | *[!A-Za-z0-9._~+/=-]*) printf '{}\n' ;;
  *) printf '{"Authorization":"Bearer %s"}\n' "$token" ;;
esac
