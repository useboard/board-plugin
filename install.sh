#!/bin/sh
# Generated from installer/install.src.sh by scripts/build.mjs: edit that, not this.
#
# MyBoard installer: connects the AI apps on this machine to a MyBoard board.
#
#   sh install.sh [--token TOKEN] [--origin URL | --local] [--only APPS] [--marketplace SRC]
#                 [--dry-run] [--uninstall] [--yes]
#
#   --token TOKEN      write ${MYBOARD_HOME:-~/.myboard}/credentials (mode 600) with this token.
#                      Without it, an existing credentials file is kept as it is.
#   --origin URL       the board, scheme://host[:port]. Default: the board this file came from.
#   --local            the board in the MyBoard Mac app (http://127.0.0.1:4137), and the
#                      myboard-local plugin for Claude Code
#   --marketplace SRC  where Claude Code finds the plugins. Default: Founds-ai/myboard-plugin
#   --only APPS        comma-separated, from: claude-code,codex,cursor,hermes,gemini,antigravity
#   --dry-run          print every action, change nothing
#   --uninstall        undo what this installer added, restoring the .bak of every file it edited
#   --yes              do not ask for confirmation
#
# It installs the hook client as ${MYBOARD_HOME:-~/.myboard}/hook.sh, then connects every app it
# detects. Everything it adds is recorded in ${MYBOARD_HOME:-~/.myboard}/installed, which is
# what --uninstall reads. With MYBOARD_INSTALL_LIB=1 it only defines its functions (for tests).
set -uf

MYBOARD_DEFAULT_ORIGIN='https://board.founds.dev'
LOCAL_ORIGIN='http://127.0.0.1:4137'
MARKETPLACE_NAME=myboard
APPS='claude-code codex cursor hermes gemini antigravity'
TAB=$(printf '\t')
NL='
'

# ------------------------------------------------------------------------- embedded files

emit_hook_sh() {
	cat <<'MYBOARD_EMBEDDED_HOOK_SH'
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
MYBOARD_EMBEDDED_HOOK_SH
}

emit_skill_md() {
	cat <<'MYBOARD_EMBEDDED_SKILL_MD'
---
name: myboard
description: Use whenever MyBoard's board_* tools are available, or when the person asks to file a task, bug, idea or decision, track or close a request, move a card, or say what is in progress. Covers how the folder becomes the project, how requests are captured and closed, where each kind of record goes, and how to write without overwriting anyone.
---

# MyBoard

MyBoard is the project board your work is filed to. You reach it through the `board_*` tools.
Five rules cover almost everything. If no `board_*` tools are available, read "Without the tools".

Hooks can fail without telling you (the board unreachable, not yet authenticated, an expired
sign-in). Go by what is in your context, never by whether hooks are installed.

## 1. The folder you work in is the project

- A line starting `MyBoard — this folder files to` in your context means the folder is bound to
  its project, and the board tools use it.
- Without that line, call `board_open({folder: "<your working directory>"})` before any other
  board tool. It finds the folder's project, or creates one named after the folder.
  `forceNew: true` makes the folder its own project even when a parent folder already has one.
- With no folder (a chat), pass `name`: the exact project name the person gives. An unknown name
  creates a new project, so if you are not sure of the name, ask before you call.
- Every record tool (`board_tree`, `board_read`, `board_write`, ...) takes an optional `project`.
  Leave it out to use the folder's project. Pass an id from `board_open` or your context only to
  work on another project on purpose. The request tools take no `project`.

## 2. Every request is tracked until it is closed

- A `Captured rq-…` line in your context for the current prompt means a hook recorded it.
  Without one, call `board_log({text})` for it: once per request, not once per message.
- `board_requests()` lists what is still open.
- Close every request with `board_request_close({id, note, ...})`, `note` saying in one line
  what happened:
  - filed as a record: add `record: "bugs/1075"`, the section and the record's frontmatter
    `id`, not a file path;
  - done without a record (answered, done in place): the `note` alone;
  - not actionable, a duplicate of another request, or withdrawn: add `drop: true`.
- **Never re-file what is already filed.** Run `board_search` first. If a record already covers
  the request, close the request with that `record` instead of creating a second one.

## 3. Filing: what goes where

Pick by what the request **is**, not by how important it sounds:

| The request | Goes to | Starting status |
|---|---|---|
| a question, "can we", "what if" | `ideas/` | `drafts` |
| something broken | `bugs/` | `todo` |
| work to carry out | `tasks/` | `todo`, `active` once started |
| a choice being settled | `decisions/` | `todo` |

**200 words, hard cap.** Verdict in the first line, evidence as a table or bullets under it.
Keep every number, version, price and file path: those are the content. Cut the restated
question, preamble and essays. A body that only restates its title is a bookmark, not a
record. If it does not fit, the record is doing two jobs, so split it.

## 4. Read before you write

- `board_read` returns a `hash`. Pass it as `base_hash` to `board_write`.
- If the record changed after your read, the write is refused and nothing is overwritten. The
  refusal carries `current_hash` and `current_body`. Merge your change into `current_body`
  and retry with `base_hash` set to `current_hash`.
- Never skip the read to save a round trip. The refusal is what stops you overwriting a person
  in the middle of an edit.
- Moving a card is a write: `board_write` with `patch: {status: "done"}`.
- Before your first write, call `board_whoami` once: a shared workspace refuses writes until
  you have. Before writing into a container for the first time, call `board_context({path})`
  and tell the person where it will land: writes there are refused until you have.

## 5. Echo the banner

Every write returns a `banner`. Repeat it to the person in one line. If it starts with
`⚠ TEAM`, say it out loud before you carry on: everyone in that workspace sees the write.

## Without the tools

In Claude Code the tools may be listed as deferred tools named `mcp__plugin_myboard_myboard__board_*`
(`mcp__plugin_myboard-local_myboard__board_*` for myboard-local). Load them and use them: that is
not "without the tools". MyBoard is not connected in this app only when no such tool exists.

- You may **read** the files of a `board/` directory that holds `board.yaml`, to answer questions.
- Do **not** write board files. Writes go through the board tools so they are attributed and
  checked for conflicts; editing a file directly is neither.
- Tell the person MyBoard is not connected here and point them to the install steps. In Claude
  Code: `/mcp` → `plugin:myboard:myboard` → **Authenticate**. For `myboard-local`, the MyBoard
  Mac app must be running and `~/.myboard/credentials` must hold a token. Everything else is in
  the README at github.com/Founds-ai/myboard-plugin.

## Tools

| Tool | What it is for |
|---|---|
| `board_open` | Bind a folder (or a project name) to its project, when your context has no binding. |
| `board_whoami` | Which workspace, private or shared, and who you write as. |
| `board_context` | Where a write would land. Call it before the first write into a container. |
| `board_tree` | What is on the board. `path: ""` is the root. |
| `board_read` | One record, with the `hash` you need in order to write. |
| `board_search` | Search before you create. A duplicate is the commonest mistake. |
| `board_activity` | What happened, newest first, and who did it. |
| `board_create` | A new record or container. Refuses if the path exists. |
| `board_write` | Edit a record. Needs `base_hash`. |
| `board_move` | Rename, reparent, or delete via `to: ".trash/<name>"`. |
| `board_note` | Narrate what you are doing. Touches no file. |
| `board_scaffold` | Lay out a starting shape from a template. `dry_run` defaults to true. |
| `board_log` | Record a request that no hook captured. |
| `board_requests` | List requests: `status` (`open` or `all`), `scope` (`session` or `project`). |
| `board_request_close` | Close a request: `id`, `note`, and `record` or `drop`. |
MYBOARD_EMBEDDED_SKILL_MD
}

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

myboard_home() {
	mh=${MYBOARD_HOME:-$HOME/.myboard}
	case $mh in
		'~') mh=$HOME ;;
		'~/'*) mh=$HOME/${mh#'~/'} ;;
	esac
	printf '%s' "$mh"
}

MB_HOME=$(myboard_home)
CREDENTIALS=$MB_HOME/credentials
HOOK=$MB_HOME/hook.sh
MANIFEST=$MB_HOME/installed
RUN_ID=$(date +%Y%m%d-%H%M%S)

ORIGIN=
TOKEN=
LOCAL=0
MARKETPLACE=Founds-ai/myboard-plugin
ONLY=
DRY_RUN=0
UNINSTALL=0
YES=0
BACKED_UP=
ROWS=
NEXT=
FAILED=0
JSON_BACKEND=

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

# ------------------------------------------------------------------------------ the record
# One line per thing this installer added: APP KIND VALUE BAK CKSUM, tab-separated, "-" empty.
#   created  PATH  -    CKSUM   a file it created; --uninstall deletes it
#   edited   PATH  BAK  CKSUM   a file it changed; --uninstall puts BAK back
#   dir      PATH               a directory it created; --uninstall removes it once empty
#   claude-marketplace NAME, claude-plugin ID
# CKSUM is the file as the installer last wrote it: a later change by someone else is kept aside.

recorded() { # KIND VALUE: the record line for VALUE, if any
	[ -f "$MANIFEST" ] && awk -F "$TAB" -v k="$1" -v v="$2" '$2 == k && $3 == v { print; exit }' "$MANIFEST"
}

record() { # APP KIND VALUE [BAK] [CKSUM]: add or replace the line for KIND VALUE
	[ "$DRY_RUN" = 1 ] && return 0
	ensure_dir "$MB_HOME" core || return 1
	if [ -f "$MANIFEST" ]; then
		awk -F "$TAB" -v k="$2" -v v="$3" '!($2 == k && $3 == v)' "$MANIFEST" > "$MANIFEST.tmp" &&
			mv -f "$MANIFEST.tmp" "$MANIFEST" || return 1
	fi
	printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:--}" "${5:--}" >> "$MANIFEST"
}

checksum() { cksum < "$1" | awk '{ print $1 ":" $2 }'; }

# ensure_dir DIR APP: create DIR if it is missing, and record that
ensure_dir() {
	[ -d "$1" ] && return 0
	if [ "$DRY_RUN" = 1 ]; then
		say "  would create $1/"
		return 0
	fi
	mkdir -p "$1" || return 1
	record "$2" dir "$1"
}

# backup_file PATH APP: copy PATH to PATH.<run id>.bak before its first edit, once per run.
# A file an earlier run already backed up keeps that first backup, which holds the original.
backup_file() {
	case $NL$BACKED_UP$NL in *"$NL$1$NL"*) return 0 ;; esac
	BACKED_UP=$BACKED_UP$NL$1
	[ -n "$(recorded edited "$1")" ] && return 0
	bf_bak=$1.$RUN_ID.bak
	if [ "$DRY_RUN" = 1 ]; then
		say "  would back up $1 to $bf_bak"
		return 0
	fi
	cp -p "$1" "$bf_bak" || return 1
	record "$2" edited "$1" "$bf_bak"
}

# before_write PATH APP: back up a file that is not this installer's, or create its directory
before_write() {
	if [ -e "$1" ]; then
		[ -n "$(recorded created "$1")" ] || backup_file "$1" "$2"
	else
		ensure_dir "$(dirname "$1")" "$2"
	fi
}

# after_write PATH APP: record the file's checksum, and the file itself if it is new
after_write() {
	aw_edited=$(recorded edited "$1")
	if [ -n "$aw_edited" ]; then
		record "$2" edited "$1" "$(printf '%s' "$aw_edited" | cut -f 4)" "$(checksum "$1")"
	else
		record "$2" created "$1" - "$(checksum "$1")"
	fi
}

# write_file PATH MODE APP CONTENT: write CONTENT and a newline to PATH, with MODE
write_file() {
	if [ "$DRY_RUN" = 1 ]; then
		say "  would write $1 (mode $2)"
		return 0
	fi
	before_write "$1" "$3" || return 1
	wf_tmp=$1.myboard-tmp.$$
	if (umask 077 && printf '%s\n' "$4" > "$wf_tmp") && chmod "$2" "$wf_tmp" && mv -f "$wf_tmp" "$1"; then
		say "  wrote $1"
		after_write "$1" "$3"
	else
		rm -f "$wf_tmp"
		return 1
	fi
}

# ---------------------------------------------------------------------------- file helpers

# The deep merge, shared by node and osascript: objects merge key by key, an array gains the
# items it lacks, anything else is replaced.
MERGE_CORE='
var isObject = function (v) { return v !== null && typeof v === "object" && !Array.isArray(v); };
var same = function (a, b) { return JSON.stringify(a) === JSON.stringify(b); };
var merge = function (base, patch) {
  if (isObject(base) && isObject(patch)) {
    var out = {};
    Object.keys(base).forEach(function (k) { out[k] = base[k]; });
    Object.keys(patch).forEach(function (k) {
      out[k] = Object.prototype.hasOwnProperty.call(base, k) ? merge(base[k], patch[k]) : patch[k];
    });
    return out;
  }
  if (Array.isArray(base) && Array.isArray(patch)) {
    return base.concat(patch.filter(function (p) { return !base.some(function (b) { return same(b, p); }); }));
  }
  return patch;
};
'
MERGE_NODE=$MERGE_CORE'
var fs = require("fs");
var file = process.argv[1], patch = JSON.parse(process.argv[2]);
var text = fs.existsSync(file) ? fs.readFileSync(file, "utf8") : "";
var base = text.trim() ? JSON.parse(text) : {};
fs.writeFileSync(file, JSON.stringify(merge(base, patch), null, 2) + "\n");
'
MERGE_OSASCRIPT=$MERGE_CORE'
ObjC.import("Foundation");
function run(argv) {
  var file = argv[0], patch = JSON.parse(argv[1]), text = "";
  if ($.NSFileManager.defaultManager.fileExistsAtPath(file)) {
    text = ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(file, $.NSUTF8StringEncoding, null));
    if (typeof text !== "string") throw new Error("cannot read " + file);
  }
  var base = text.trim() ? JSON.parse(text) : {};
  var out = $.NSString.alloc.initWithUTF8String(JSON.stringify(merge(base, patch), null, 2) + "\n");
  if (!out.writeToFileAtomicallyEncodingError(file, false, $.NSUTF8StringEncoding, null)) throw new Error("cannot write " + file);
}
'
MERGE_PYTHON='
import json, os, sys
path, patch = sys.argv[1], json.loads(sys.argv[2])
def merge(base, p):
    if isinstance(base, dict) and isinstance(p, dict):
        out = dict(base)
        for k, v in p.items():
            out[k] = merge(base[k], v) if k in base else v
        return out
    if isinstance(base, list) and isinstance(p, list):
        return base + [x for x in p if x not in base]
    return p
text = open(path, encoding="utf-8").read() if os.path.exists(path) else ""
base = json.loads(text) if text.strip() else {}
with open(path, "w", encoding="utf-8") as f:
    f.write(json.dumps(merge(base, patch), indent=2, ensure_ascii=False) + "\n")
'

# json_backend: the JSON tool to edit with, chosen once: node, else python3 if it answers
# within 3 s (a macOS python3 stub can open an install dialog instead), else osascript on
# macOS. MYBOARD_JSON_BACKEND forces one. There is no jq dependency.
json_backend() {
	if [ -z "$JSON_BACKEND" ]; then
		case ${MYBOARD_JSON_BACKEND:-} in
			node | python3 | osascript) JSON_BACKEND=$MYBOARD_JSON_BACKEND ;;
			'')
				if have node; then
					JSON_BACKEND=node
				elif have python3 && with_timeout 3 python3 -c 'import json'; then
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

# merge_json FILE JSON APP: deep-merge the JSON object into FILE, creating FILE if missing
merge_json() {
	mj_file=$1
	mj_json=$2
	mj_app=${3:-core}
	json_backend > /dev/null || {
		warn "cannot edit $mj_file: node, python3 or osascript is needed"
		return 1
	}
	if [ "$DRY_RUN" = 1 ]; then
		say "  would merge $mj_json into $mj_file"
		return 0
	fi
	before_write "$mj_file" "$mj_app" || return 1
	case $JSON_BACKEND in
		node) node -e "$MERGE_NODE" "$mj_file" "$mj_json" < /dev/null ;;
		python3) python3 -c "$MERGE_PYTHON" "$mj_file" "$mj_json" < /dev/null ;;
		osascript) osascript -l JavaScript -e "$MERGE_OSASCRIPT" "$mj_file" "$mj_json" < /dev/null > /dev/null ;;
	esac || {
		warn "could not merge into $mj_file"
		return 1
	}
	say "  merged into $mj_file"
	after_write "$mj_file" "$mj_app"
}

# marker_block FILE START END CONTENT APP: put CONTENT between the lines START and END in FILE,
# replacing the block a previous run wrote, or appending one (for YAML, TOML and Markdown)
marker_block() {
	mb_file=$1
	mb_start=$2
	mb_end=$3
	mb_app=${5:-core}
	if [ "$DRY_RUN" = 1 ]; then
		say "  would write the block between '$mb_start' and '$mb_end' in $mb_file"
		return 0
	fi
	before_write "$mb_file" "$mb_app" || return 1
	mb_tmp=$mb_file.myboard-tmp.$$
	printf '%s\n' "$4" > "$mb_tmp.block" || return 1
	if [ -f "$mb_file" ] && grep -q -x -F -- "$mb_start" "$mb_file" && grep -q -x -F -- "$mb_end" "$mb_file"; then
		awk -v s="$mb_start" -v e="$mb_end" -v block="$mb_tmp.block" '
			$0 == s { print; while ((getline line < block) > 0) print line; inside = 1; next }
			$0 == e { inside = 0 }
			!inside { print }' "$mb_file" > "$mb_tmp"
	else
		{
			if [ -s "$mb_file" ]; then
				cat "$mb_file"
				[ -z "$(tail -c 1 "$mb_file")" ] || printf '\n'
			fi
			printf '%s\n' "$mb_start"
			cat "$mb_tmp.block"
			printf '%s\n' "$mb_end"
		} > "$mb_tmp"
	fi && cat "$mb_tmp" > "$mb_file"
	mb_status=$?
	rm -f "$mb_tmp" "$mb_tmp.block"
	[ "$mb_status" -eq 0 ] || return 1
	say "  wrote the MyBoard block in $mb_file"
	after_write "$mb_file" "$mb_app"
}

# hook_command EVENT CLIENT: the command an app's hook runs (C4/C5 write it into app configs)
hook_command() {
	if [ -n "${MYBOARD_HOME:-}" ]; then
		printf 'MYBOARD_HOME=%s %s %s %s\n' "$(sh_quote "$MB_HOME")" "$(sh_quote "$HOOK")" "$1" "$2"
	else
		printf '%s %s %s\n' "$(sh_quote "$HOOK")" "$1" "$2"
	fi
}

# install_skill DIR APP: write the MyBoard skill to DIR/SKILL.md (for C4/C5)
install_skill() { write_file "$1/SKILL.md" 644 "$2" "$(emit_skill_md)"; }

# ---------------------------------------------------------------------------------- the apps
# detect_<app> says whether the app is on this machine; install_<app> connects it and adds a
# row to the result table. Anything an installer adds goes through record, write_file,
# merge_json or marker_block, so --uninstall can take it back without app-specific code.

detect_claude_code() { have claude; }

install_claude_code() {
	cc_plugin=myboard
	cc_other=myboard-local
	if [ "$LOCAL" = 1 ]; then
		cc_plugin=myboard-local
		cc_other=myboard
	fi
	cc_id=$cc_plugin@$MARKETPLACE_NAME
	if claude plugin marketplace list --json < /dev/null 2> /dev/null | grep -q "\"name\": *\"$MARKETPLACE_NAME\""; then
		say "  marketplace $MARKETPLACE_NAME is already added"
	elif act "claude plugin marketplace add $MARKETPLACE" claude plugin marketplace add "$MARKETPLACE"; then
		record claude-code claude-marketplace "$MARKETPLACE_NAME"
	else
		row claude-code yes "plugin $cc_id" "failed to add the marketplace"
		return 1
	fi
	cc_installed=$(claude plugin list --json < /dev/null 2> /dev/null)
	if printf '%s' "$cc_installed" | grep -q "\"id\": *\"$cc_id\""; then
		cc_result="already installed"
	elif act "claude plugin install $cc_id --scope user" claude plugin install "$cc_id" --scope user; then
		record claude-code claude-plugin "$cc_id"
		cc_result=installed
		[ "$DRY_RUN" = 1 ] && cc_result="would install"
	else
		row claude-code yes "plugin $cc_id" "failed to install"
		return 1
	fi
	if printf '%s' "$cc_installed" | grep -q "\"id\": *\"$cc_other@$MARKETPLACE_NAME\""; then
		next_step "Claude Code has both myboard and myboard-local, so every prompt is captured twice: claude plugin uninstall $cc_other@$MARKETPLACE_NAME"
	fi
	if [ "$LOCAL" = 1 ]; then
		next_step "Claude Code: myboard-local reads the token in $CREDENTIALS, so there is no Authenticate step."
		[ -n "$TOKEN" ] || [ -f "$CREDENTIALS" ] || next_step "  ...but $CREDENTIALS does not exist yet: run this again with --token TOKEN."
	else
		next_step "In Claude Code: /mcp → plugin:myboard:myboard → Authenticate"
	fi
	row claude-code yes "plugin $cc_id" "$cc_result"
}

# ---- STUBS. Installers still to come: Codex in task C4; Cursor, Hermes, Gemini and Antigravity
# in task C5. Detection is provisional until then: the app's command on PATH, or its folder in HOME.
coming() {
	say "  $1: installer coming soon"
	row "$1" yes - "installer coming soon"
}
detect_codex() { have codex || [ -d "$HOME/.codex" ]; }
install_codex() { coming codex; }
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
usage: sh install.sh [--token TOKEN] [--origin URL | --local] [--only APPS] [--marketplace SRC]
                     [--dry-run] [--uninstall] [--yes]

  --token TOKEN      write ~/.myboard/credentials (mode 600) with this token
  --origin URL       the board, scheme://host[:port]
  --local            the board in the MyBoard Mac app, and the myboard-local plugin
  --marketplace SRC  where Claude Code finds the plugins (default Founds-ai/myboard-plugin)
  --only APPS        comma-separated: claude-code,codex,cursor,hermes,gemini,antigravity
  --dry-run          print every action, change nothing
  --uninstall        undo what this installer added
  --yes              do not ask for confirmation
EOF
}

parse_args() {
	while [ $# -gt 0 ]; do
		case $1 in
			--origin | --token | --marketplace | --only)
				[ $# -ge 2 ] || die "$1 needs a value"
				case $1 in
					--origin) ORIGIN=$2 ;;
					--token) TOKEN=$2 ;;
					--marketplace) MARKETPLACE=$2 ;;
					--only) ONLY=$2 ;;
				esac
				shift 2
				;;
			--origin=*) ORIGIN=${1#*=} && shift ;;
			--token=*) TOKEN=${1#*=} && shift ;;
			--marketplace=*) MARKETPLACE=${1#*=} && shift ;;
			--only=*) ONLY=${1#*=} && shift ;;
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
	if [ -z "$ORIGIN" ]; then
		ORIGIN=$MYBOARD_DEFAULT_ORIGIN
		[ "$LOCAL" = 1 ] && ORIGIN=$LOCAL_ORIGIN
	fi
	ORIGIN=${ORIGIN%/}
	case $ORIGIN in
		http://?* | https://?*) ;;
		*) die "--origin needs http:// or https://, got '$ORIGIN'" ;;
	esac
	case ${ORIGIN#*://} in
		*/* | *[!A-Za-z0-9.:_~-]*) die "--origin must be scheme://host[:port] and nothing more, got '$ORIGIN'" ;;
	esac
	[ -z "$TOKEN" ] || plain_token "$TOKEN" || die "--token has characters a MyBoard token cannot have (the value is not shown)"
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

# confirm: ask on the terminal before changing anything, unless --yes or --dry-run
confirm() {
	[ "$YES" = 1 ] || [ "$DRY_RUN" = 1 ] && return 0
	cf_tty=${MYBOARD_TTY:-/dev/tty}
	(: < "$cf_tty") 2> /dev/null || die "no terminal to confirm on; re-run with --yes (or --dry-run to see what it would do)"
	printf 'Continue? [y/N] '
	cf_answer=
	read -r cf_answer < "$cf_tty" || true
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

main_install() {
	mi_kind=cloud
	[ "$LOCAL" = 1 ] && mi_kind=local
	say "MyBoard installer$([ "$DRY_RUN" = 1 ] && printf ' (dry run: nothing will change)')"
	say "  board   $ORIGIN ($mi_kind)"
	say "  folder  $MB_HOME"
	confirm

	say "credentials"
	if [ -n "$TOKEN" ]; then
		write_file "$CREDENTIALS" 600 core "{\"origin\":\"$ORIGIN\",\"token\":\"$TOKEN\"}" || FAILED=1
	elif [ -f "$CREDENTIALS" ]; then
		say "  keeping $CREDENTIALS (no --token given)"
	else
		say "  none: without --token, apps that need a token cannot reach the board yet"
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

# undo APP KIND VALUE BAK CKSUM: take back one recorded line
undo() {
	case $2 in
		claude-plugin | claude-marketplace)
			have claude || {
				warn "claude is not on PATH, so $3 stays"
				return 1
			}
			if [ "$2" = claude-plugin ]; then
				act "claude plugin uninstall $3 --scope user" claude plugin uninstall "$3" --scope user
			else
				act "claude plugin marketplace remove $3" claude plugin marketplace remove "$3"
			fi
			;;
		created)
			[ -e "$3" ] || return 0
			if [ "$5" != - ] && [ "$(checksum "$3")" != "$5" ]; then
				warn "$3 changed after it was installed, so it stays"
				return 0
			fi
			act "remove $3" rm -f "$3"
			;;
		edited)
			[ -f "$4" ] || {
				warn "the backup $4 is gone, so $3 stays as it is"
				return 0
			}
			if [ -e "$3" ] && [ "$5" != - ] && [ "$(checksum "$3")" != "$5" ]; then
				act "keep your later changes to $3 as $3.$RUN_ID.yours" cp -p "$3" "$3.$RUN_ID.yours" || return 1
			fi
			act "restore $3 from $4" mv -f "$4" "$3"
			;;
	esac
}

main_uninstall() {
	if [ ! -f "$MANIFEST" ]; then
		say "nothing to uninstall: $MANIFEST does not exist"
		return 0
	fi
	say "MyBoard uninstaller$([ "$DRY_RUN" = 1 ] && printf ' (dry run: nothing will change)')"
	say "  folder  $MB_HOME"
	confirm
	mu_keep=
	mu_dirs=
	mu_done=
	mu_failed=
	# Newest first, so a later change is taken back before an earlier one.
	mu_lines=$(sed -n '1!G;h;$p' "$MANIFEST")
	while IFS="$TAB" read -r mu_app mu_kind mu_value mu_bak mu_sum; do
		[ -n "$mu_app" ] || continue
		mu_line=$mu_app$TAB$mu_kind$TAB$mu_value$TAB$mu_bak$TAB$mu_sum
		if [ -n "$ONLY" ] && { [ "$mu_app" = core ] || ! selected "$mu_app"; }; then
			mu_keep=$mu_line$NL$mu_keep
		elif [ "$mu_kind" = dir ]; then
			mu_dirs=$mu_dirs$mu_line$NL
		elif undo "$mu_app" "$mu_kind" "$mu_value" "$mu_bak" "$mu_sum"; then
			mu_done=$mu_done$mu_app$NL
		else
			mu_keep=$mu_line$NL$mu_keep
			mu_failed=$mu_failed$mu_app$NL
		fi
	done <<EOF
$mu_lines
EOF
	if [ "$DRY_RUN" != 1 ]; then
		if [ -n "$mu_keep" ]; then printf '%s' "$mu_keep" > "$MANIFEST"; else rm -f "$MANIFEST"; fi
	fi
	# Directories last, deepest first, and only once empty. One that is not empty stays on record,
	# which keeps the record's own folder too.
	while IFS="$TAB" read -r mu_app mu_kind mu_value mu_bak mu_sum; do
		[ -n "$mu_app" ] && [ -d "$mu_value" ] || continue
		if [ "$DRY_RUN" = 1 ]; then
			say "  would: remove $mu_value/ if it is empty"
		elif [ -z "$(ls -A "$mu_value")" ]; then
			act "remove $mu_value/" rmdir "$mu_value"
		else
			printf '%s\n' "$mu_app$TAB$mu_kind$TAB$mu_value$TAB$mu_bak$TAB$mu_sum" >> "$MANIFEST"
		fi
	done <<EOF
$mu_dirs
EOF
	mu_result=removed
	[ "$DRY_RUN" = 1 ] && mu_result="would remove"
	for mu_app in $(printf '%s' "$mu_done$mu_failed" | sort -u); do
		mu_label=$mu_app
		[ "$mu_app" = core ] && mu_label="myboard files"
		case $NL$mu_failed in
			*"$NL$mu_app$NL"*) row "$mu_label" - uninstall "failed, see above" ;;
			*) row "$mu_label" - uninstall "$mu_result" ;;
		esac
	done
	print_results
	[ -z "$mu_failed" ]
}

main() {
	parse_args "$@"
	if [ "$UNINSTALL" = 1 ]; then main_uninstall; else main_install; fi
}

[ "${MYBOARD_INSTALL_LIB:-}" = 1 ] || main "$@"
