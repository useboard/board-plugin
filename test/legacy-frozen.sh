#!/bin/sh
# The legacy myboard marketplace stays byte-identical to 990ae6e: people who installed
# myboard@myboard or myboard-local@myboard update from it, and a changed byte there could drop
# or rewire their plugin. Fails on a changed file, a missing one, a file added under a frozen
# folder, or token.sh losing its executable bit.
#
#   sh test/legacy-frozen.sh [REPO]      (default: this repo)
set -u
LC_ALL=C
export LC_ALL

REPO=${1:-$(cd "$(dirname "$0")/.." && pwd -P)}
LIST=$(cd "$(dirname "$0")" && pwd -P)/legacy-frozen.sha256
FROZEN_DIRS='plugins/myboard plugins/myboard-local codex/myboard codex/myboard-local shared/skills/myboard'
failed=0

want=$(grep -v '^#' "$LIST" | sed 's/^[0-9a-f]*  //' | sort)
changed=$(cd "$REPO" && grep -v '^#' "$LIST" | shasum -a 256 -c - 2>&1 | grep -v ': OK$')
if [ -n "$changed" ]; then
	printf 'FAIL  a frozen legacy file differs from 990ae6e:\n%s\n' "$changed"
	failed=1
fi
# shellcheck disable=SC2086 # the folder list splits on spaces on purpose
have=$(cd "$REPO" && find $FROZEN_DIRS -type f ! -name .DS_Store 2> /dev/null | sort)
extra=$(printf '%s\n' "$have" | grep -v -x -F -e "$want" | grep -v '^$')
if [ -n "$extra" ]; then
	printf 'FAIL  a file was added under a frozen legacy folder:\n%s\n' "$extra"
	failed=1
fi
if [ ! -x "$REPO/plugins/myboard-local/scripts/token.sh" ]; then
	printf 'FAIL  plugins/myboard-local/scripts/token.sh lost its executable bit\n'
	failed=1
fi
[ "$failed" = 0 ] && printf 'ok    the legacy myboard surface is byte-identical to 990ae6e (%s files)\n' "$(printf '%s\n' "$want" | wc -l | tr -d ' ')"
exit "$failed"
