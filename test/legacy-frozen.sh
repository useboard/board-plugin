#!/bin/sh
# The legacy myboard marketplace stays byte-identical to 990ae6e: people who installed
# myboard@myboard or myboard-local@myboard update from it, and a changed byte there could drop
# or rewire their plugin. Fails on a changed file, a missing one, a frozen file turned into a
# symlink, anything added under a frozen folder (a symlink too: it ships like a file), or an
# executable bit that is not as it was (only token.sh has one). Where the repo's history is there,
# the list itself is checked against 990ae6e too, so a commit that edits a frozen file and the
# list together still fails.
#
#   sh test/legacy-frozen.sh [REPO]      (default: this repo)
set -u
LC_ALL=C
export LC_ALL

REPO=${1:-$(cd "$(dirname "$0")/.." && pwd -P)}
LIST=$(cd "$(dirname "$0")" && pwd -P)/legacy-frozen.sha256
BASE=990ae6e
FROZEN_DIRS='.claude-plugin .agents/plugins plugins/myboard plugins/myboard-local codex/myboard codex/myboard-local shared/skills/myboard'
EXECUTABLE=plugins/myboard-local/scripts/token.sh
failed=0

want=$(grep -v '^#' "$LIST" | sed 's/^[0-9a-f]*  //' | sort)
changed=$(cd "$REPO" && grep -v '^#' "$LIST" | shasum -a 256 -c - 2>&1 | grep -v ': OK$')
if [ -n "$changed" ]; then
	printf 'FAIL  a frozen legacy file differs from %s:\n%s\n' "$BASE" "$changed"
	failed=1
fi
# shellcheck disable=SC2086 # the folder list splits on spaces on purpose
have=$(cd "$REPO" && find $FROZEN_DIRS ! -type d ! -name .DS_Store 2> /dev/null | sort)
extra=$(printf '%s\n' "$have" | grep -v -x -F -e "$want" | grep -v '^$')
if [ -n "$extra" ]; then
	printf 'FAIL  something was added under a frozen legacy folder:\n%s\n' "$extra"
	failed=1
fi
for path in $want; do
	if [ -L "$REPO/$path" ]; then
		printf 'FAIL  %s is a symlink now, not the file it was\n' "$path"
		failed=1
	elif [ "$path" = "$EXECUTABLE" ] && [ ! -x "$REPO/$path" ]; then
		printf 'FAIL  %s lost its executable bit\n' "$path"
		failed=1
	elif [ "$path" != "$EXECUTABLE" ] && [ -x "$REPO/$path" ]; then
		printf 'FAIL  %s gained an executable bit\n' "$path"
		failed=1
	fi
done
if [ -e "$REPO/.git" ] && git -C "$REPO" cat-file -e "$BASE^{commit}" 2> /dev/null; then
	# shellcheck disable=SC2086
	at_base=$(git -C "$REPO" ls-tree -r "$BASE" -- $FROZEN_DIRS | while read -r _ _ blob path; do
		printf '%s  %s\n' "$(git -C "$REPO" cat-file blob "$blob" | shasum -a 256 | cut -d ' ' -f 1)" "$path"
	done | sort -k 2)
	if [ "$at_base" != "$(grep -v '^#' "$LIST" | sort -k 2)" ]; then
		printf 'FAIL  test/legacy-frozen.sha256 is not what %s holds under the frozen folders\n' "$BASE"
		failed=1
	fi
fi
[ "$failed" = 0 ] && printf 'ok    the legacy myboard surface is byte-identical to 990ae6e (%s files)\n' "$(printf '%s\n' "$want" | wc -l | tr -d ' ')"
exit "$failed"
