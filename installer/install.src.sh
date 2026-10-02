#!/bin/sh
# @@GENERATED@@
#
# MyBoard installer: connects the AI apps on this machine to a MyBoard board.
#
#   sh install.sh [--token-file PATH | --token TOKEN] [--origin URL | --local] [--only APPS]
#                 [--marketplace SRC] [--dry-run] [--uninstall] [--yes]
#
#   --token-file PATH  read the token from PATH and write ${MYBOARD_HOME:-~/.myboard}/credentials
#   --token TOKEN      the same, from the command line, where shell history and ps can see it.
#                      With neither, on a terminal, it asks for the token without echoing it.
#   --origin URL       the board, scheme://host[:port]. Default: the board this file came from.
#   --local            the board in the MyBoard Mac app (http://127.0.0.1:4137), and the
#                      myboard-local plugin for Claude Code and Codex
#   --marketplace SRC  where Claude Code and Codex find the plugins. Default: Founds-ai/myboard-plugin
#   --only APPS        comma-separated, from: claude-code,codex,cursor,hermes,gemini,antigravity
#   --dry-run          print every action, change nothing
#   --uninstall        take back what this installer added (see below)
#   --yes              do not ask anything
#
# It installs the hook client as ${MYBOARD_HOME:-~/.myboard}/hook.sh, then connects every app it
# detects. What it adds is recorded in ${MYBOARD_HOME:-~/.myboard}/installed, and --uninstall
# takes back exactly that: the keys and array items it added to a JSON file (unless you changed
# them since), the blocks it wrote between its marker lines, and the files it wrote (deleted if
# unchanged, else kept aside as <file>.<time>.yours). Before its first edit of a file it keeps a
# safety copy, <file>.<time>.bak, which it never restores by itself.
# With MYBOARD_INSTALL_LIB=1 it only defines its functions (for tests).
set -uf

MYBOARD_DEFAULT_ORIGIN='@@ORIGIN@@'
LOCAL_ORIGIN='http://127.0.0.1:4137'
MARKETPLACE_NAME=myboard
APPS='claude-code codex cursor hermes gemini antigravity'
TAB=$(printf '\t')
US=$(printf '\037')
NL='
'

# ------------------------------------------------------------------------- embedded files

emit_hook_sh() {
	cat <<'MYBOARD_EMBEDDED_HOOK_SH'
@@HOOK_SH@@
MYBOARD_EMBEDDED_HOOK_SH
}

emit_skill_md() {
	cat <<'MYBOARD_EMBEDDED_SKILL_MD'
@@SKILL_MD@@
MYBOARD_EMBEDDED_SKILL_MD
}

# The JSON editor (installer/json/): one program in JavaScript for node and osascript, and the
# same in Python. It reads a template and NAME=VALUE pairs, and answers in lines (see core.js).
JSON_NODE='@@JSON_NODE@@'
JSON_JXA='@@JSON_JXA@@'
JSON_PYTHON='@@JSON_PYTHON@@'

# ---------------------------------------------------------------------------------- basics

say() { printf '%s\n' "$*"; }
warn() { printf 'myboard: %s\n' "$*" >&2; }
die() {
	printf 'myboard: %s\n' "$*" >&2
	exit 1
}
have() { command -v "$1" > /dev/null 2>&1; }

# A token is plain: letters, digits and . _ ~ + / = - (checked in the C locale).
plain_token() { (LC_ALL=C && case $1 in '' | *[!A-Za-z0-9._~+/=-]*) exit 1 ;; esac); }

# sh_quote STRING: STRING in single quotes, safe to paste into a shell command
sh_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

[ -n "${HOME:-}${MYBOARD_HOME:-}" ] || die "neither HOME nor MYBOARD_HOME is set, so there is nowhere to install"

myboard_home() {
	mh=${MYBOARD_HOME:-$HOME/.myboard}
	case $mh in
		'~') mh=$HOME ;;
		'~/'*) mh=$HOME/${mh#'~/'} ;;
	esac
	printf '%s' "$mh"
}

MB_HOME=$(myboard_home)
case $MB_HOME in
	*"$TAB"* | *"$NL"*) die "the MyBoard folder $MB_HOME holds a tab or a newline, which its record cannot hold" ;;
esac
CREDENTIALS=$MB_HOME/credentials
HOOK=$MB_HOME/hook.sh
MANIFEST=$MB_HOME/installed
RUN_ID=$(date +%Y%m%d-%H%M%S)

ORIGIN=
ORIGIN_GIVEN=0
TOKEN=
TOKEN_FILE=
LOCAL=0
MARKETPLACE=Founds-ai/myboard-plugin
ONLY=
DRY_RUN=0
UNINSTALL=0
YES=0
ROWS=
NEXT=
FAILED=0
JSON_BACKEND=
SAFETY=-
PENDING=
TTY_OPEN=0
ECHO_OFF=

# with_timeout SECONDS CMD...: run CMD with no input or output, killed after SECONDS
with_timeout() {
	wt_seconds=$1
	shift
	"$@" < /dev/null > /dev/null 2>&1 &
	wt_pid=$!
	(sleep "$wt_seconds" && kill "$wt_pid") > /dev/null 2>&1 &
	wt_watch=$!
	wait "$wt_pid" 2> /dev/null # without 2> the shell reports the kill: "Terminated: 15"
	wt_status=$?
	kill "$wt_watch" 2> /dev/null
	wait "$wt_watch" 2> /dev/null
	return "$wt_status"
}

# act DESCRIPTION CMD...: run a command that changes something; under --dry-run only say so
act() {
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: $1"
		return 0
	fi
	say "  + $1"
	shift
	"$@" < /dev/null
}

row() { ROWS=$ROWS$1'|'$2'|'$3'|'$4$NL; }
next_step() { NEXT=$NEXT$1$NL; }

# A temporary file or an unrecorded safety copy is "pending" until the step that made it is
# done; an interrupted run removes whatever is still pending.
pending_add() { PENDING=$PENDING$1$NL; }
pending_done() {
	PENDING=$(printf '%s' "$PENDING" | grep -v -x -F -- "$1")
	[ -z "$PENDING" ] || PENDING=$PENDING$NL
}
on_signal() {
	[ -z "$ECHO_OFF" ] || stty echo <&4 2> /dev/null
	printf '%s' "$PENDING" | while IFS= read -r op_path; do
		[ -z "$op_path" ] || rm -f "$op_path"
	done
	rm -f "$MANIFEST.tmp"
	printf '\nmyboard: interrupted; nothing half-done was kept\n' >&2
	exit 130
}

# resolve_path PATH: PATH with its symbolic links followed, so that a file is edited where it
# really lives and a link stays a link. PATH need not exist.
resolve_path() {
	rp_path=$1
	rp_hops=0
	while [ -L "$rp_path" ]; do
		rp_hops=$((rp_hops + 1))
		[ "$rp_hops" -le 40 ] || return 1
		rp_to=$(readlink "$rp_path") || return 1
		case $rp_to in
			/*) rp_path=$rp_to ;;
			*) rp_path=$(dirname "$rp_path")/$rp_to ;;
		esac
	done
	printf '%s\n' "$rp_path"
}

checksum() { cksum < "$1" | awk '{ print $1 ":" $2 }'; }

# ------------------------------------------------------------------------------ the record
# One line per thing this installer added: APP KIND TARGET SAFETY DATA, tab-separated, "-" for
# empty. TARGET is a real path (links followed). SAFETY is the safety copy kept of TARGET.
#   file     PATH  SAFETY  CKSUM          a file written whole; CKSUM is how it was written
#   json     PATH  SAFETY  {"ops":[...]}  the edits made to a JSON file (installer/json/core.js)
#   block    PATH  SAFETY  START<US>END   the block written between those two lines
#   newfile  PATH                         a file that did not exist before (deleted once empty)
#   dir      PATH                         a directory it created (removed once empty)
#   claude-marketplace NAME, claude-plugin ID, claude-enabled ID   what it did in Claude Code
#   codex-marketplace NAME, codex-plugin ID                         what it did in Codex

record_get() { # KIND TARGET FIELD: that field of the line for KIND and TARGET
	[ -f "$MANIFEST" ] || return 0
	K=$1 V=$2 F=$3 awk -F "$TAB" '$2 == ENVIRON["K"] && $3 == ENVIRON["V"] { print $(ENVIRON["F"] + 0); exit }' "$MANIFEST"
}

safety_of() { # TARGET: the safety copy recorded for TARGET, or "-"
	so_copy=
	[ ! -f "$MANIFEST" ] || so_copy=$(V=$1 awk -F "$TAB" '$3 == ENVIRON["V"] && $4 != "-" { print $4; exit }' "$MANIFEST")
	printf '%s\n' "${so_copy:--}"
}

record() { # APP KIND TARGET [SAFETY] [DATA]: add the line, replacing one for the same KIND and TARGET
	[ "$DRY_RUN" = 1 ] && return 0
	case $3${4:-}${5:-} in
		*"$TAB"* | *"$NL"*) warn "cannot record $3: it holds a tab or a newline" && return 1 ;;
	esac
	ensure_dir "$MB_HOME" core || return 1
	pending_add "$MANIFEST.tmp"
	(umask 077 && {
		[ ! -f "$MANIFEST" ] || K=$2 V=$3 awk -F "$TAB" '!($2 == ENVIRON["K"] && $3 == ENVIRON["V"])' "$MANIFEST"
		printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:--}" "${5:--}"
	} > "$MANIFEST.tmp") && mv -f "$MANIFEST.tmp" "$MANIFEST"
	rc_status=$?
	pending_done "$MANIFEST.tmp"
	return "$rc_status"
}

# ensure_dir DIR APP: create DIR if it is missing, and record that. The MyBoard folder is 0700.
ensure_dir() {
	[ -d "$1" ] && return 0
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: create $1/"
		return 0
	fi
	mkdir -p "$1" || return 1
	[ "$1" != "$MB_HOME" ] || chmod 700 "$1"
	record "$2" dir "$1"
}

# commit_file TMP TARGET COPY: rename TMP over TARGET (beside it, so the rename is atomic). A
# TARGET already there gets a safety copy first: COPY is always, first (only if it has none
# yet) or never. SAFETY is then the copy kept for TARGET. On failure nothing of this run is
# left behind: not TMP and not the copy, and the caller records nothing.
commit_file() {
	SAFETY=$(safety_of "$2")
	cf_copy=
	if [ -e "$2" ] && { [ "$3" = always ] || { [ "$3" = first ] && [ "$SAFETY" = - ]; }; }; then
		cf_copy=$2.$RUN_ID.bak
		pending_add "$cf_copy"
		if ! cp -p "$2" "$cf_copy"; then
			rm -f "$1" "$cf_copy"
			pending_done "$1"
			pending_done "$cf_copy"
			return 1
		fi
	fi
	if mv -f "$1" "$2"; then
		pending_done "$1"
		if [ -n "$cf_copy" ]; then
			pending_done "$cf_copy"
			SAFETY=$cf_copy
			say "  kept a safety copy of $2 as $cf_copy"
		fi
		return 0
	fi
	rm -f "$1"
	pending_done "$1"
	if [ -n "$cf_copy" ]; then
		rm -f "$cf_copy"
		pending_done "$cf_copy"
	fi
	return 1
}

# ---------------------------------------------------------------------------- file helpers

# write_file PATH MODE APP CONTENT: write CONTENT and a newline as the whole of PATH, a file
# MyBoard owns. A file there that is not exactly what MyBoard last wrote gets a safety copy.
write_file() {
	wf_target=$(resolve_path "$1") || {
		warn "cannot follow the link $1"
		return 1
	}
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: write $1 (mode $2)"
		return 0
	fi
	ensure_dir "$(dirname "$wf_target")" "$3" || return 1
	wf_tmp=$wf_target.myboard-tmp.$$
	pending_add "$wf_tmp"
	if ! { (umask 077 && printf '%s\n' "$4" > "$wf_tmp") && chmod "$2" "$wf_tmp"; }; then
		rm -f "$wf_tmp"
		pending_done "$wf_tmp"
		warn "could not write $1"
		return 1
	fi
	wf_copy=always
	wf_sum=$(record_get file "$wf_target" 5)
	if [ -e "$wf_target" ] && [ -n "$wf_sum" ] && [ "$wf_sum" != - ] && [ "$(checksum "$wf_target")" = "$wf_sum" ]; then
		wf_copy=never
	fi
	commit_file "$wf_tmp" "$wf_target" "$wf_copy" || {
		warn "could not write $1"
		return 1
	}
	record "$3" file "$wf_target" "$SAFETY" "$(checksum "$wf_target")" && say "  wrote $1"
}

node_works() { have node && with_timeout 10 node -e 0; }

# A macOS python3 that is only the /usr/bin stub opens an install dialog: try it only when the
# developer tools are there, and give any python3 3 s.
python_works() {
	have python3 || return 1
	if [ "$(uname -s)" = Darwin ] && [ "$(command -v python3)" = /usr/bin/python3 ]; then
		xcode-select -p > /dev/null 2>&1 || return 1
	fi
	with_timeout 3 python3 -c 'import json'
}

# json_backend: the JSON tool, chosen once: node, else python3, else osascript on macOS.
# MYBOARD_JSON_BACKEND forces one. There is no jq dependency.
json_backend() {
	if [ -z "$JSON_BACKEND" ]; then
		case ${MYBOARD_JSON_BACKEND:-} in
			node | python3 | osascript) JSON_BACKEND=$MYBOARD_JSON_BACKEND ;;
			'')
				if node_works; then
					JSON_BACKEND=node
				elif python_works; then
					JSON_BACKEND=python3
				elif [ "$(uname -s)" = Darwin ] && have osascript; then
					JSON_BACKEND=osascript
				else
					return 1
				fi
				;;
			*) die "MYBOARD_JSON_BACKEND must be node, python3 or osascript" ;;
		esac
	fi
	printf '%s\n' "$JSON_BACKEND"
}

json_engine() { # MODE FILE OUT ...: the JSON editor's answer, one status line last
	case $JSON_BACKEND in
		node) node -e "$JSON_NODE" "$@" < /dev/null 2> /dev/null ;;
		python3) python3 -c "$JSON_PYTHON" "$@" < /dev/null 2> /dev/null ;;
		osascript) osascript -l JavaScript -e "$JSON_JXA" "$@" < /dev/null 2> /dev/null ;;
	esac
}

engine_error() { # ANSWER: the reason in one line
	case $1 in
		"error "*) printf '%s\n' "${1#error }" ;;
		*) printf 'the %s JSON tool failed\n' "$JSON_BACKEND" ;;
	esac
}

# merge_json FILE TEMPLATE APP [NAME=VALUE...]: merge the JSON TEMPLATE into FILE. {{NAME}} in
# the template's strings becomes VALUE after the template is parsed, so values go in as data.
# An array item with "$match": "field=value" or "field~text" replaces the item it matches.
# A file whose rewrite would lose anything is refused and left as it is.
merge_json() {
	mj_file=$1
	mj_template=$2
	mj_app=$3
	shift 3
	json_backend > /dev/null || {
		warn "cannot edit $mj_file: node, python3 or osascript is needed"
		return 1
	}
	mj_target=$(resolve_path "$mj_file") || {
		warn "cannot follow the link $mj_file"
		return 1
	}
	mj_record=$(record_get json "$mj_target" 5)
	mj_new=0
	[ -e "$mj_target" ] || mj_new=1
	if [ "$DRY_RUN" = 1 ]; then
		mj_answer=$(json_engine merge "$mj_target" - "$mj_template" "${mj_record:--}" "$@")
		case $mj_answer in
			"changed "*) say "  would: merge MyBoard's settings into $mj_file" ;;
			"same "*) say "  $mj_file already has MyBoard's settings" ;;
			*) warn "cannot edit $mj_file: $(engine_error "$mj_answer")" && return 1 ;;
		esac
		return 0
	fi
	[ "$mj_new" = 0 ] || ensure_dir "$(dirname "$mj_target")" "$mj_app" || return 1
	mj_tmp=$mj_target.myboard-tmp.$$
	pending_add "$mj_tmp"
	mj_answer=$(json_engine merge "$mj_target" "$mj_tmp" "$mj_template" "${mj_record:--}" "$@")
	case $mj_answer in
		"changed "*) ;;
		"same "*)
			rm -f "$mj_tmp"
			pending_done "$mj_tmp"
			say "  $mj_file already has MyBoard's settings"
			return 0
			;;
		*)
			rm -f "$mj_tmp"
			pending_done "$mj_tmp"
			warn "cannot edit $mj_file: $(engine_error "$mj_answer")"
			return 1
			;;
	esac
	commit_file "$mj_tmp" "$mj_target" first || {
		warn "could not write $mj_file"
		return 1
	}
	[ "$mj_new" = 0 ] || record "$mj_app" newfile "$mj_target" || return 1
	record "$mj_app" json "$mj_target" "$SAFETY" "${mj_answer#changed }" && say "  merged MyBoard's settings into $mj_file"
}

# block_state FILE START END: none, one (one START line before one END line) or bad
block_state() {
	if [ ! -f "$1" ]; then
		echo none
		return 0
	fi
	S=$2 E=$3 awk '
		$0 == ENVIRON["S"] { s++; if (!sl) sl = NR }
		$0 == ENVIRON["E"] { e++; if (!el) el = NR }
		END { if (!s && !e) print "none"; else if (s == 1 && e == 1 && sl < el) print "one"; else print "bad" }' "$1"
}

# marker_block FILE START END CONTENT APP: put CONTENT between the lines START and END in FILE,
# replacing the block a previous run wrote, or appending one (for YAML, TOML and Markdown).
# A FILE whose START and END lines are not exactly one pair, in order, is refused.
marker_block() {
	mb_file=$1
	mb_start=$2
	mb_end=$3
	mb_app=${5:-core}
	case $mb_start$mb_end in
		*"$TAB"* | *"$NL"*) warn "marker lines cannot hold a tab or a newline" && return 1 ;;
	esac
	mb_target=$(resolve_path "$mb_file") || {
		warn "cannot follow the link $mb_file"
		return 1
	}
	mb_state=$(block_state "$mb_target" "$mb_start" "$mb_end")
	if [ "$mb_state" = bad ]; then
		warn "cannot edit $mb_file: its '$mb_start' and '$mb_end' lines are not one pair in that order; fix it by hand"
		return 1
	fi
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: write the MyBoard block in $mb_file"
		return 0
	fi
	mb_new=0
	[ -e "$mb_target" ] || mb_new=1
	[ "$mb_new" = 0 ] || ensure_dir "$(dirname "$mb_target")" "$mb_app" || return 1
	mb_tmp=$mb_target.myboard-tmp.$$
	pending_add "$mb_tmp"
	pending_add "$mb_tmp.block"
	{
		printf '%s\n' "$4" > "$mb_tmp.block" &&
			if [ "$mb_new" = 1 ]; then (umask 077 && : > "$mb_tmp"); else cp -p "$mb_target" "$mb_tmp"; fi &&
			if [ "$mb_state" = one ]; then
				S=$mb_start E=$mb_end B=$mb_tmp.block awk '
					$0 == ENVIRON["S"] { print; while ((getline line < ENVIRON["B"]) > 0) print line; inside = 1; next }
					$0 == ENVIRON["E"] { inside = 0 }
					!inside { print }' "$mb_target" > "$mb_tmp"
			else
				{
					if [ -s "$mb_target" ]; then
						cat "$mb_target"
						[ -z "$(tail -c 1 "$mb_target")" ] || printf '\n'
					fi
					printf '%s\n' "$mb_start"
					cat "$mb_tmp.block"
					printf '%s\n' "$mb_end"
				} > "$mb_tmp"
			fi
	}
	mb_status=$?
	rm -f "$mb_tmp.block"
	pending_done "$mb_tmp.block"
	if [ "$mb_status" -ne 0 ]; then
		rm -f "$mb_tmp"
		pending_done "$mb_tmp"
		warn "could not write $mb_file"
		return 1
	fi
	if [ "$mb_new" = 0 ] && cmp -s "$mb_tmp" "$mb_target"; then
		rm -f "$mb_tmp"
		pending_done "$mb_tmp"
		say "  $mb_file already has the MyBoard block"
		return 0
	fi
	commit_file "$mb_tmp" "$mb_target" first || {
		warn "could not write $mb_file"
		return 1
	}
	[ "$mb_new" = 0 ] || record "$mb_app" newfile "$mb_target" || return 1
	record "$mb_app" block "$mb_target" "$SAFETY" "$mb_start$US$mb_end" && say "  wrote the MyBoard block in $mb_file"
}

# hook_command EVENT CLIENT: the hook as one shell command line, for configs that take a
# string. Pass it to merge_json as a NAME=VALUE value, never inside the template's text.
hook_command() {
	if [ -n "${MYBOARD_HOME:-}" ]; then
		printf 'MYBOARD_HOME=%s %s %s %s\n' "$(sh_quote "$MB_HOME")" "$(sh_quote "$HOOK")" "$1" "$2"
	else
		printf '%s %s %s\n' "$(sh_quote "$HOOK")" "$1" "$2"
	fi
}

# hook_argv EVENT CLIENT: the hook as a JSON array template, for configs that take an argv
# (Codex). Give merge_json HOOK="$HOOK" and MYBOARD_HOME="$MB_HOME" for its placeholders.
hook_argv() {
	if [ -n "${MYBOARD_HOME:-}" ]; then
		printf '["env","MYBOARD_HOME={{MYBOARD_HOME}}","{{HOOK}}","%s","%s"]\n' "$1" "$2"
	else
		printf '["{{HOOK}}","%s","%s"]\n' "$1" "$2"
	fi
}

# install_skill DIR APP: write the MyBoard skill to DIR/SKILL.md
install_skill() { write_file "$1/SKILL.md" 644 "$2" "$(emit_skill_md)"; }

# json_rows ARRAY FIELD...: one line per object of a JSON array on stdin, with those FIELDs of
# it, tab-separated. ARRAY is "" for an array at the top level, else the member of the top-level
# object that holds it. A FIELD names a scalar member, or a nested one as a.b; anything inside a
# nested array is skipped. String values keep their JSON escapes.
json_rows() {
	jr_array=$1
	shift
	ARRAY=$jr_array FIELDS=$* awk '
		function value(v,   k, p) {
			if (adepth <= 0 || d <= adepth || type[adepth + 1] != "{") return
			p = ""
			for (k = adepth + 1; k <= d; k++) {
				if (type[k] != "{") return
				p = p (k > adepth + 1 ? "." : "") key[k]
			}
			got[elem, p] = v
		}
		BEGIN { RS = "\001"; wanted = split(ENVIRON["FIELDS"], want, " "); target = ENVIRON["ARRAY"] }
		{
			s = $0; n = length(s); i = 1; d = 0; adepth = 0
			while (i <= n) {
				c = substr(s, i, 1)
				if (c == "\"") {
					j = i + 1; v = ""
					while (j <= n) {
						ch = substr(s, j, 1)
						if (ch == "\\") { v = v substr(s, j, 2); j += 2; continue }
						if (ch == "\"") break
						v = v ch; j++
					}
					i = j + 1; k = i
					while (k <= n && index(" \t\r\n", substr(s, k, 1))) k++
					if (substr(s, k, 1) == ":" && type[d] == "{") { key[d] = v; i = k + 1; continue }
					value(v)
					continue
				}
				if (c == "{" || c == "[") {
					if (c == "[" && adepth == 0 && ((d == 0 && target == "") || (d == 1 && type[1] == "{" && key[1] == target && target != ""))) adepth = d + 1
					if (c == "{" && adepth > 0 && d == adepth) elem++
					d++; type[d] = c; key[d] = ""
					i++; continue
				}
				if (c == "}" || c == "]") {
					if (adepth > 0 && d == adepth) adepth = -1
					d--; i++; continue
				}
				if (index("-0123456789tfn", c)) {
					j = i
					while (j <= n && index("+-.0123456789eEtruefalsn", substr(s, j, 1))) j++
					value(substr(s, i, j - i))
					i = j; continue
				}
				i++
			}
		}
		END {
			for (e = 1; e <= elem; e++) {
				line = ""
				for (f = 1; f <= wanted; f++) line = line (f > 1 ? "\t" : "") got[e, want[f]]
				print line
			}
		}'
}

# ---------------------------------------------------------------------------------- the apps
# detect_<app> says whether the app is on this machine; install_<app> connects it and adds a
# row to the result table. What an installer adds goes through write_file, merge_json,
# marker_block or record, so --uninstall can take it back without app-specific code.

detect_claude_code() { have claude; }

# claude_cli ARGS...: claude, run from / with no input. The CLI reads project and local
# settings from its working directory, so from / it sees only the user scope: a project's
# committed settings can never be read as the user's, or rewritten.
claude_cli() { (cd / && claude "$@" < /dev/null); }

# same_marketplace SRC ROW: does the marketplace ROW (name source repo path url) come from SRC?
same_marketplace() {
	sm_repo=$(printf '%s' "$2" | cut -f 3)
	sm_path=$(printf '%s' "$2" | cut -f 4)
	sm_url=$(printf '%s' "$2" | cut -f 5)
	if [ -d "$1" ]; then
		[ -n "$sm_path" ] && [ -d "$sm_path" ] && [ "$(cd "$1" && pwd -P)" = "$(cd "$sm_path" && pwd -P)" ]
		return
	fi
	case $1 in
		https://github.com/*) sm_repo_wanted=${1#https://github.com/} ;;
		git@github.com:*) sm_repo_wanted=${1#git@github.com:} ;;
		*://* | git@*)
			[ "$1" = "$sm_url" ]
			return
			;;
		*) sm_repo_wanted=$1 ;;
	esac
	sm_repo_wanted=${sm_repo_wanted%/}
	sm_repo_wanted=${sm_repo_wanted%.git}
	[ -n "$sm_repo" ] && [ "$(lower "$sm_repo_wanted")" = "$(lower "$sm_repo")" ]
}

install_claude_code() {
	cc_plugin=myboard
	cc_other=myboard-local
	if [ "$LOCAL" = 1 ]; then
		cc_plugin=myboard-local
		cc_other=myboard
	fi
	cc_id=$cc_plugin@$MARKETPLACE_NAME
	cc_market=$(claude_cli plugin marketplace list --json 2> /dev/null | json_rows '' name source repo path url |
		N=$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["N"] { print; exit }')
	if [ -z "$cc_market" ]; then
		if act "claude plugin marketplace add $MARKETPLACE --scope user" claude_cli plugin marketplace add "$MARKETPLACE" --scope user; then
			record claude-code claude-marketplace "$MARKETPLACE_NAME"
		else
			row claude-code yes "plugin $cc_id" "failed to add the marketplace"
			return 1
		fi
	elif same_marketplace "$MARKETPLACE" "$cc_market"; then
		act "claude plugin marketplace update $MARKETPLACE_NAME" claude_cli plugin marketplace update "$MARKETPLACE_NAME" ||
			warn "could not update the $MARKETPLACE_NAME marketplace; installing from what it has"
	else
		cc_from=$(printf '%s' "$cc_market" | awk -F "$TAB" '{ print ($3 != "" ? $3 : ($4 != "" ? $4 : $5)) }')
		row claude-code yes "plugin $cc_id" "stopped: another myboard marketplace"
		next_step "Claude Code already has a marketplace named $MARKETPLACE_NAME, from ${cc_from:-elsewhere}, not $MARKETPLACE. Use --marketplace ${cc_from:-<its source>}, or remove it: claude plugin marketplace remove $MARKETPLACE_NAME --scope user"
		return 1
	fi
	cc_plugins=$(claude_cli plugin list --json 2> /dev/null | json_rows '' id scope enabled)
	cc_state=$(printf '%s\n' "$cc_plugins" | ID=$cc_id awk -F "$TAB" '$1 == ENVIRON["ID"] && $2 == "user" { print ($3 == "false" ? "disabled" : "enabled"); exit }')
	case $cc_state in
		enabled) cc_result="already installed" ;;
		disabled)
			act "claude plugin enable $cc_id --scope user" claude_cli plugin enable "$cc_id" --scope user || {
				row claude-code yes "plugin $cc_id" "failed to enable"
				return 1
			}
			record claude-code claude-enabled "$cc_id"
			cc_result="enabled: it was installed but disabled"
			[ "$DRY_RUN" = 0 ] || cc_result="would enable: it is disabled"
			;;
		*)
			act "claude plugin install $cc_id --scope user" claude_cli plugin install "$cc_id" --scope user || {
				row claude-code yes "plugin $cc_id" "failed to install"
				return 1
			}
			record claude-code claude-plugin "$cc_id"
			cc_result=installed
			[ "$DRY_RUN" = 0 ] || cc_result="would install"
			;;
	esac
	if printf '%s\n' "$cc_plugins" | ID=$cc_other@$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["ID"] && $3 != "false" { found = 1 } END { exit !found }'; then
		next_step "Claude Code also has $cc_other, so every prompt would be captured twice: claude plugin uninstall $cc_other@$MARKETPLACE_NAME --scope user"
	fi
	if [ "$LOCAL" = 1 ]; then
		next_step "Claude Code: myboard-local reads the token in $CREDENTIALS, so there is no Authenticate step."
		[ -n "$TOKEN" ] || [ -f "$CREDENTIALS" ] || next_step "  ...but $CREDENTIALS does not exist yet: run this again with --token-file PATH."
	else
		next_step "In Claude Code: /mcp → plugin:myboard:myboard → Authenticate"
	fi
	row claude-code yes "plugin $cc_id" "$cc_result"
}

# ------------------------------------------------------------------------------------ Codex
# The Codex plugins in codex/, from the marketplace in .agents/plugins/marketplace.json (Codex
# prefers it to .claude-plugin/marketplace.json, which lists the Claude plugins). Each carries the
# skill, the myboard MCP server and two mcp_tool hooks. Proven on 0.160.0 (docs/clients.md):
#   0.149.0  the first release that runs mcp_tool hooks (0.148.0 parses and skips them)
#   0.148.0  http_headers_helper, which myboard-local reads its token with
#   0.131.0  codex plugin add/list/remove; plugin hooks on by default
CODEX_MIN=0.149.0

detect_codex() { have codex; }

# codex_cli ARGS...: codex, run from / with no input, so a project's .codex/ is never read
codex_cli() { (cd / && codex "$@" < /dev/null); }

# version_lt A B: is the version A (x.y.z) older than B?
version_lt() {
	awk -v a="$1" -v b="$2" 'BEGIN {
		split(a, x, "."); split(b, y, ".")
		for (i = 1; i <= 3; i++) { if (x[i] + 0 < y[i] + 0) exit 0; if (x[i] + 0 > y[i] + 0) exit 1 }
		exit 1 }'
}

# github_repo SOURCE: owner/repo, lower-cased, for a GitHub source in any of its spellings
github_repo() {
	gr_repo=$1
	case $gr_repo in
		https://github.com/*) gr_repo=${gr_repo#https://github.com/} ;;
		git@github.com:*) gr_repo=${gr_repo#git@github.com:} ;;
		*://* | git@*) return 1 ;;
	esac
	gr_repo=${gr_repo%%@*}
	gr_repo=${gr_repo%/}
	lower "${gr_repo%.git}"
}

# codex_same_marketplace SRC ROW: does the Codex marketplace ROW (name type source) come from SRC?
codex_same_marketplace() {
	cs_type=$(printf '%s' "$2" | cut -f 2)
	cs_source=$(printf '%s' "$2" | cut -f 3)
	if [ -d "$1" ]; then
		[ "$cs_type" = local ] && [ -d "$cs_source" ] && [ "$(cd "$1" && pwd -P)" = "$(cd "$cs_source" && pwd -P)" ]
		return
	fi
	if cs_want=$(github_repo "$1"); then
		[ "$cs_want" = "$(github_repo "$cs_source")" ]
	else
		[ "${1%.git}" = "${cs_source%.git}" ]
	fi
}

install_codex() {
	cx_plugin=myboard
	cx_other=myboard-local
	if [ "$LOCAL" = 1 ]; then
		cx_plugin=myboard-local
		cx_other=myboard
	fi
	cx_id=$cx_plugin@$MARKETPLACE_NAME
	cx_version=$(codex_cli --version 2> /dev/null | awk 'NR == 1 { print $NF }')
	case $cx_version in
		[0-9]*.[0-9]*) ;;
		*) cx_version= ;;
	esac
	if [ -z "$cx_version" ] || version_lt "$cx_version" "$CODEX_MIN"; then
		row codex yes "plugin $cx_id" "needs Codex $CODEX_MIN+ (has ${cx_version:-an unknown version})"
		next_step "Codex ${cx_version:-(unknown version)} cannot run MyBoard's plugin, which needs $CODEX_MIN or later: update it (npm i -g @openai/codex@latest, or brew upgrade codex), then run this again."
		return 1
	fi
	cx_market=$(codex_cli plugin marketplace list --json 2> /dev/null |
		json_rows marketplaces name marketplaceSource.sourceType marketplaceSource.source |
		N=$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["N"] { print; exit }')
	if [ -z "$cx_market" ]; then
		if act "codex plugin marketplace add $MARKETPLACE" codex_cli plugin marketplace add "$MARKETPLACE"; then
			record codex codex-marketplace "$MARKETPLACE_NAME"
		else
			row codex yes "plugin $cx_id" "failed to add the marketplace"
			return 1
		fi
	elif codex_same_marketplace "$MARKETPLACE" "$cx_market"; then
		# A local marketplace is read where it is; only a Git one has a snapshot to refresh.
		if [ "$(printf '%s' "$cx_market" | cut -f 2)" = git ]; then
			act "codex plugin marketplace upgrade $MARKETPLACE_NAME" codex_cli plugin marketplace upgrade "$MARKETPLACE_NAME" ||
				warn "could not upgrade the $MARKETPLACE_NAME marketplace; installing from what it has"
		fi
	else
		cx_from=$(printf '%s' "$cx_market" | cut -f 3)
		row codex yes "plugin $cx_id" "stopped: another myboard marketplace"
		next_step "Codex already has a marketplace named $MARKETPLACE_NAME, from ${cx_from:-elsewhere}, not $MARKETPLACE. Use --marketplace ${cx_from:-<its source>}, or remove it: codex plugin marketplace remove $MARKETPLACE_NAME"
		return 1
	fi
	cx_plugins=$(codex_cli plugin list --json 2> /dev/null | json_rows installed pluginId enabled)
	cx_state=$(printf '%s\n' "$cx_plugins" | ID=$cx_id awk -F "$TAB" '$1 == ENVIRON["ID"] { print ($2 == "false" ? "off" : "on"); exit }')
	case $cx_state in
		on) cx_result="already installed" ;;
		off)
			# Turning it back on (codex plugin add does) could not be undone: Codex has no
			# disable command. The person turned it off, so it stays off.
			cx_result="installed but turned off: left so"
			next_step "Codex has $cx_id turned off; to turn it on: codex plugin add $cx_id"
			;;
		*)
			act "codex plugin add $cx_id" codex_cli plugin add "$cx_id" || {
				row codex yes "plugin $cx_id" "failed to install"
				return 1
			}
			record codex codex-plugin "$cx_id"
			cx_result=installed
			[ "$DRY_RUN" = 0 ] || cx_result="would install"
			;;
	esac
	if printf '%s\n' "$cx_plugins" | ID=$cx_other@$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["ID"] && $2 != "false" { found = 1 } END { exit !found }'; then
		next_step "Codex also has $cx_other, so every prompt would be captured twice: codex plugin remove $cx_other@$MARKETPLACE_NAME"
	fi
	if [ "$LOCAL" = 1 ]; then
		next_step "Codex: myboard-local reads the token in ~/.myboard/credentials, so there is no sign-in step."
		[ "$MB_HOME" = "$HOME/.myboard" ] ||
			next_step "  ...but Codex gives its MCP helper no MYBOARD_HOME, so it reads ~/.myboard/credentials, not $CREDENTIALS."
	else
		next_step "Codex: sign in to the board once: codex mcp login myboard"
	fi
	next_step "Codex runs a new hook only after you trust it: start codex once and choose \"Trust all and continue\" at \"Hooks need review\" (or use /hooks). Until then MyBoard captures nothing in Codex, and codex exec never asks."
	row codex yes "plugin $cx_id" "$cx_result"
}

need_codex() { have codex || warn "codex is not on PATH, so $1 stays"; }

# ---- STUBS. Installers still to come: Cursor, Hermes, Gemini and Antigravity in task C5.
# Detection is provisional until then: the app's command on PATH, or its folder in HOME.
coming() {
	say "  $1: installer coming soon"
	row "$1" yes - "installer coming soon"
}
detect_cursor() { have cursor || [ -d "$HOME/.cursor" ]; }
install_cursor() { coming cursor; }
detect_hermes() { have hermes || [ -d "$HOME/.hermes" ]; }
install_hermes() { coming hermes; }
detect_gemini() { have gemini || [ -d "$HOME/.gemini" ]; }
install_gemini() { coming gemini; }
detect_antigravity() { have agy || [ -d "$HOME/.antigravity" ]; }
install_antigravity() { coming antigravity; }

# ------------------------------------------------------------------------------- the flows

usage() {
	cat <<'EOF'
usage: sh install.sh [--token-file PATH | --token TOKEN] [--origin URL | --local] [--only APPS]
                     [--marketplace SRC] [--dry-run] [--uninstall] [--yes]

  --token-file PATH  read the token from PATH (it lands in ~/.myboard/credentials, mode 600)
  --token TOKEN      the same from the command line, where shell history and ps can see it;
                     with neither, on a terminal, it asks for the token without echoing it
  --origin URL       the board, scheme://host[:port]
  --local            the board in the MyBoard Mac app, and the myboard-local plugins
  --marketplace SRC  where Claude Code and Codex find the plugins (default Founds-ai/myboard-plugin)
  --only APPS        comma-separated: claude-code,codex,cursor,hermes,gemini,antigravity
  --dry-run          print every action, change nothing
  --uninstall        take back exactly what this installer added
  --yes              do not ask anything
EOF
}

parse_args() {
	while [ $# -gt 0 ]; do
		case $1 in
			--origin | --token | --token-file | --marketplace | --only)
				[ $# -ge 2 ] || die "$1 needs a value"
				case $2 in
					'' | -*) die "$1 needs a value, not an option or nothing" ;;
				esac
				case $1 in
					--origin) ORIGIN=$2 && ORIGIN_GIVEN=1 ;;
					--token) TOKEN=$2 ;;
					--token-file) TOKEN_FILE=$2 ;;
					--marketplace) MARKETPLACE=$2 ;;
					--only) ONLY=$2 ;;
				esac
				shift 2
				;;
			--local) LOCAL=1 && shift ;;
			--dry-run) DRY_RUN=1 && shift ;;
			--uninstall) UNINSTALL=1 && shift ;;
			--yes | -y) YES=1 && shift ;;
			-h | --help)
				usage
				exit 0
				;;
			*) die "unknown argument '$1' (see --help)" ;;
		esac
	done
	[ "$ORIGIN_GIVEN" = 0 ] || [ "$LOCAL" = 0 ] || die "--origin and --local name two different boards; give one"
	[ ! -d "$MARKETPLACE" ] || MARKETPLACE=$(cd "$MARKETPLACE" && pwd -P)
	[ -z "$TOKEN" ] || [ -z "$TOKEN_FILE" ] || die "give --token or --token-file, not both"
	if [ "$ORIGIN_GIVEN" = 0 ]; then
		ORIGIN=$MYBOARD_DEFAULT_ORIGIN
		[ "$LOCAL" = 0 ] || ORIGIN=$LOCAL_ORIGIN
	fi
	ORIGIN=${ORIGIN%/}
	case $ORIGIN in
		http://?* | https://?*) ;;
		*) die "--origin needs http:// or https://, got '$ORIGIN'" ;;
	esac
	case ${ORIGIN#*://} in
		*/* | *[!A-Za-z0-9.:_~-]*) die "--origin must be scheme://host[:port] and nothing more, got '$ORIGIN'" ;;
	esac
	if [ -n "$TOKEN_FILE" ]; then
		[ -f "$TOKEN_FILE" ] && [ -r "$TOKEN_FILE" ] || die "cannot read the token file $TOKEN_FILE"
		TOKEN=$(tr -d ' \t\r\n' < "$TOKEN_FILE")
		[ -n "$TOKEN" ] || die "the token file $TOKEN_FILE is empty"
	fi
	[ -z "$TOKEN" ] || plain_token "$TOKEN" || die "the token has characters a MyBoard token cannot have (it is not shown)"
	for oa in $(printf '%s' "$ONLY" | tr ',' ' '); do
		case " $APPS " in
			*" $oa "*) ;;
			*) die "--only: unknown app '$oa' (known: $APPS)" ;;
		esac
	done
}

selected() {
	[ -z "$ONLY" ] && return 0
	case ,$ONLY, in *",$1,"*) return 0 ;; esac
	return 1
}

# open_tty: the terminal (or MYBOARD_TTY, for tests) on file descriptor 4, opened once
open_tty() {
	[ "$TTY_OPEN" = 1 ] && return 0
	ot_tty=${MYBOARD_TTY:-/dev/tty}
	(: < "$ot_tty") 2> /dev/null || return 1
	exec 4< "$ot_tty"
	TTY_OPEN=1
}

ask_token() {
	printf 'MyBoard token (Enter to skip): '
	! stty -echo <&4 2> /dev/null || ECHO_OFF=1
	at_token=
	IFS= read -r at_token <&4 || at_token=
	if [ -n "$ECHO_OFF" ]; then
		stty echo <&4 2> /dev/null
		ECHO_OFF=
	fi
	printf '\n'
	TOKEN=$(printf '%s' "$at_token" | tr -d ' \t\r')
	[ -z "$TOKEN" ] || plain_token "$TOKEN" || die "that token has characters a MyBoard token cannot have (it is not shown)"
}

# confirm: ask on the terminal before changing anything, unless --yes or --dry-run
confirm() {
	[ "$YES" = 1 ] || [ "$DRY_RUN" = 1 ] && return 0
	open_tty || die "no terminal to confirm on; re-run with --yes (or --dry-run to see what it would do)"
	printf 'Continue? [y/N] '
	cf_answer=
	read -r cf_answer <&4 || true
	case $cf_answer in
		y | Y | yes | YES) ;;
		*) die "stopped; nothing was changed" ;;
	esac
}

print_results() {
	printf '\n%-14s %-9s %-30s %s\n' app detected action result
	printf '%s' "$ROWS" | while IFS='|' read -r pr_app pr_detected pr_action pr_result; do
		printf '%-14s %-9s %-30s %s\n' "$pr_app" "$pr_detected" "$pr_action" "$pr_result"
	done
	[ -z "$NEXT" ] || printf '\nNext:\n%s' "$NEXT"
}

credential_field() { # FIELD: that field of the credentials file
	tr -d '\r\n' < "$CREDENTIALS" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"
}

main_install() {
	mi_kind=cloud
	[ "$LOCAL" = 0 ] || mi_kind=local
	say "MyBoard installer$([ "$DRY_RUN" = 0 ] || printf ' (dry run: nothing will change)')"
	say "  board   $ORIGIN ($mi_kind)"
	say "  folder  $MB_HOME"
	if [ -z "$TOKEN" ] && [ "$YES" = 0 ] && [ "$DRY_RUN" = 0 ] && [ ! -f "$CREDENTIALS" ] && open_tty; then
		ask_token
	fi
	confirm

	# The origin and token are checked to hold no quote or backslash, so they can go into the
	# credentials JSON as they are.
	say "credentials"
	if [ -n "$TOKEN" ]; then
		write_file "$CREDENTIALS" 600 core "{\"origin\":\"$ORIGIN\",\"token\":\"$TOKEN\"}" || FAILED=1
	elif [ -f "$CREDENTIALS" ]; then
		mi_was=$(credential_field origin)
		if [ "$ORIGIN_GIVEN" = 1 ] || [ "$LOCAL" = 1 ] && [ "$mi_was" != "$ORIGIN" ]; then
			mi_token=$(credential_field token)
			if plain_token "$mi_token"; then
				write_file "$CREDENTIALS" 600 core "{\"origin\":\"$ORIGIN\",\"token\":\"$mi_token\"}" &&
					say "  the board is now $ORIGIN (it was ${mi_was:-not set}); the token stays" || FAILED=1
			else
				warn "cannot switch $CREDENTIALS to $ORIGIN: it holds no usable token; run again with --token-file PATH"
				FAILED=1
			fi
		else
			say "  keeping $CREDENTIALS"
		fi
	else
		say "  none: without a token, apps that need one cannot reach the board yet"
	fi
	say "hook client"
	write_file "$HOOK" 755 core "$(emit_hook_sh)" || FAILED=1

	for mi_app in $APPS; do
		mi_fn=$(printf '%s' "$mi_app" | sed 's/-/_/g')
		if ! selected "$mi_app"; then
			row "$mi_app" - - "not selected"
		elif "detect_$mi_fn"; then
			say "$mi_app"
			"install_$mi_fn" || FAILED=1
		else
			row "$mi_app" no - "not found"
		fi
	done
	print_results
	return "$FAILED"
}

need_claude() { have claude || warn "claude is not on PATH, so $1 stays"; }

report_safety() { # SAFETY: say that the safety copy stays, if there is one
	[ "$1" = - ] || [ ! -e "$1" ] || say "  the safety copy $1 stays: MyBoard never restores it by itself"
}

undo_json() { # TARGET SAFETY RECORD
	uj_target=$(resolve_path "$1") || return 1
	[ -e "$uj_target" ] || return 0
	json_backend > /dev/null || {
		warn "cannot take MyBoard's settings out of $1: node, python3 or osascript is needed"
		return 1
	}
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take MyBoard's settings out of $1"
		return 0
	fi
	uj_tmp=$uj_target.myboard-tmp.$$
	pending_add "$uj_tmp"
	uj_answer=$(json_engine unmerge "$uj_target" "$uj_tmp" "$3")
	printf '%s\n' "$uj_answer" | while IFS= read -r uj_line; do
		case $uj_line in "kept "*) say "  kept ${uj_line#kept } in $1: it changed after install" ;; esac
	done
	uj_status=$(printf '%s\n' "$uj_answer" | tail -n 1)
	case $uj_status in
		changed)
			if mv -f "$uj_tmp" "$uj_target"; then
				say "  took MyBoard's settings out of $1"
			else
				uj_status=failed
			fi
			;;
		same) say "  MyBoard's settings were already gone from $1" ;;
	esac
	rm -f "$uj_tmp"
	pending_done "$uj_tmp"
	case $uj_status in
		changed | same) report_safety "$2" ;;
		*)
			warn "cannot take MyBoard's settings out of $1: $(engine_error "$uj_status")"
			return 1
			;;
	esac
}

undo_block() { # TARGET SAFETY START<US>END
	ub_target=$(resolve_path "$1") || return 1
	ub_start=${3%%"$US"*}
	ub_end=${3#*"$US"}
	[ -f "$ub_target" ] || return 0
	case $(block_state "$ub_target" "$ub_start" "$ub_end") in
		none) return 0 ;;
		bad)
			warn "cannot take the MyBoard block out of $1: its marker lines are no longer one pair; fix it by hand"
			return 1
			;;
	esac
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take the MyBoard block out of $1"
		return 0
	fi
	ub_tmp=$ub_target.myboard-tmp.$$
	pending_add "$ub_tmp"
	if cp -p "$ub_target" "$ub_tmp" && S=$ub_start E=$ub_end awk '
		$0 == ENVIRON["S"] { inside = 1; next }
		inside && $0 == ENVIRON["E"] { inside = 0; next }
		!inside { print }' "$ub_target" > "$ub_tmp" && mv -f "$ub_tmp" "$ub_target"; then
		pending_done "$ub_tmp"
		say "  took the MyBoard block out of $1"
		report_safety "$2"
		return 0
	fi
	rm -f "$ub_tmp"
	pending_done "$ub_tmp"
	return 1
}

undo_file() { # TARGET SAFETY CKSUM: a file MyBoard wrote whole
	uf_target=$(resolve_path "$1") || return 1
	[ -e "$uf_target" ] || return 0
	if [ "$3" != - ] && [ "$(checksum "$uf_target")" = "$3" ]; then
		act "remove $1" rm -f "$uf_target" || return 1
	else
		act "keep $1 aside as $1.$RUN_ID.yours: it changed after install" mv -f "$uf_target" "$uf_target.$RUN_ID.yours" || return 1
	fi
	report_safety "$2"
}

undo_newfile() { # TARGET: a file MyBoard created; removed once nothing is left in it
	un_target=$(resolve_path "$1") || return 1
	[ -f "$un_target" ] || return 0
	case $(tr -d ' \t\r\n' < "$un_target") in
		'' | '{}') act "remove $1: MyBoard created it, and it is empty now" rm -f "$un_target" ;;
		*) say "  left $1: it holds settings that are not MyBoard's" ;;
	esac
}

undo_line() { # APP KIND TARGET SAFETY DATA: take back one recorded line; 1 keeps it on record
	case $2 in
		claude-plugin) need_claude "$3" && act "claude plugin uninstall $3 --scope user" claude_cli plugin uninstall "$3" --scope user ;;
		claude-enabled) need_claude "$3" && act "claude plugin disable $3 --scope user" claude_cli plugin disable "$3" --scope user ;;
		claude-marketplace) need_claude "$3" && act "claude plugin marketplace remove $3 --scope user" claude_cli plugin marketplace remove "$3" --scope user ;;
		codex-plugin) need_codex "$3" && act "codex plugin remove $3" codex_cli plugin remove "$3" ;;
		codex-marketplace) need_codex "$3" && act "codex plugin marketplace remove $3" codex_cli plugin marketplace remove "$3" ;;
		json) undo_json "$3" "$4" "$5" ;;
		block) undo_block "$3" "$4" "$5" ;;
		file) undo_file "$3" "$4" "$5" ;;
		newfile) undo_newfile "$3" ;;
		*)
			warn "the record has a line of an unknown kind ($2, $3), so it stays"
			return 1
			;;
	esac
}

main_uninstall() {
	if [ ! -f "$MANIFEST" ]; then
		say "nothing to uninstall: $MANIFEST does not exist"
		return 0
	fi
	say "MyBoard uninstaller$([ "$DRY_RUN" = 0 ] || printf ' (dry run: nothing will change)')"
	say "  folder  $MB_HOME"
	confirm
	mu_keep=
	mu_done=
	mu_failed=
	# Newest first; edits before the files they are in, and files before their directories.
	mu_lines=$(sed -n '1!G;h;$p' "$MANIFEST")
	for mu_phase in edits files dirs; do
		if [ "$mu_phase" = dirs ] && [ "$DRY_RUN" = 0 ]; then
			if [ -n "$mu_keep" ]; then
				(umask 077 && printf '%s' "$mu_keep" > "$MANIFEST")
			else
				rm -f "$MANIFEST"
			fi
		fi
		while IFS="$TAB" read -r mu_app mu_kind mu_target mu_safety mu_data; do
			[ -n "$mu_app" ] || continue
			case $mu_kind in
				file | newfile) mu_in=files ;;
				dir) mu_in=dirs ;;
				*) mu_in=edits ;;
			esac
			[ "$mu_in" = "$mu_phase" ] || continue
			mu_line=$mu_app$TAB$mu_kind$TAB$mu_target$TAB$mu_safety$TAB$mu_data
			if [ -n "$ONLY" ] && { [ "$mu_app" = core ] || ! selected "$mu_app"; }; then
				if [ "$mu_phase" = dirs ]; then
					[ "$DRY_RUN" = 1 ] || printf '%s\n' "$mu_line" >> "$MANIFEST"
				else
					mu_keep=$mu_line$NL$mu_keep
				fi
			elif [ "$mu_phase" = dirs ]; then
				if [ ! -d "$mu_target" ]; then
					:
				elif [ "$DRY_RUN" = 1 ]; then
					say "  would: remove $mu_target/ if it is empty"
				elif [ -z "$(ls -A "$mu_target")" ]; then
					act "remove $mu_target/" rmdir "$mu_target"
				else
					say "  left $mu_target/: it is not empty"
				fi
			elif undo_line "$mu_app" "$mu_kind" "$mu_target" "$mu_safety" "$mu_data"; then
				mu_done=$mu_done$mu_app$NL
			else
				mu_keep=$mu_line$NL$mu_keep
				mu_failed=$mu_failed$mu_app$NL
			fi
		done <<EOF
$mu_lines
EOF
	done
	mu_result=removed
	[ "$DRY_RUN" = 0 ] || mu_result="would remove"
	for mu_app in $(printf '%s' "$mu_done$mu_failed" | sort -u); do
		mu_label=$mu_app
		[ "$mu_app" != core ] || mu_label="myboard files"
		case $NL$mu_failed in
			*"$NL$mu_app$NL"*) row "$mu_label" - uninstall "partly: see above" ;;
			*) row "$mu_label" - uninstall "$mu_result" ;;
		esac
	done
	print_results
	[ -z "$mu_failed" ]
}

main() {
	parse_args "$@"
	trap on_signal INT TERM HUP
	if [ "$UNINSTALL" = 1 ]; then main_uninstall; else main_install; fi
}

[ "${MYBOARD_INSTALL_LIB:-}" = 1 ] || main "$@"
