#!/bin/sh
# Generated from installer/install.src.sh by scripts/build.mjs: edit that, not this.
#
# Board installer: connects the AI apps on this machine to a Board board.
#
#   sh install.sh [--token-file PATH | --token TOKEN] [--origin URL | --local] [--only APPS]
#                 [--marketplace SRC] [--dry-run] [--uninstall] [--yes]
#
#   --token-file PATH  read the token from PATH and write ${BOARD_HOME:-~/.board}/credentials
#   --token TOKEN      the same, from the command line, where shell history and ps can see it.
#                      With neither, on a terminal, it asks for the token without echoing it.
#   --origin URL       the board, scheme://host[:port]. Default: the board this file came from.
#   --local            the board in the Board Mac app (http://127.0.0.1:4137), and the
#                      board-local plugin for Claude Code; refused until the app is a Board one
#   --marketplace SRC  where Claude Code and Codex find the plugins: a folder (a clone's
#                      marketplaces/board/); a source with no marketplace named board, as a git
#                      source of this repo is (its root holds the old plugins), is refused.
#                      Default: Claude Code takes the marketplace the board serves at
#                      /plugin/board/marketplace.json, and Codex is connected without a plugin
#                      (its MCP server, hooks and skill in its config)
#   --only APPS        comma-separated, from: claude-code,codex,cursor,hermes,gemini,antigravity
#   --dry-run          print every action, change nothing
#   --uninstall        take back what this installer added (see below)
#   --yes              do not ask anything
#
# It installs the hook client as ${BOARD_HOME:-~/.board}/hook.sh, then connects every app it
# detects: Claude Code through its plugin, Codex through its config, Cursor, Hermes and Gemini CLI through
# hook.sh and their MCP configs, Antigravity through a plugin of MCP config, skill and rule (what
# each app sends and expects is in docs/clients.md). What it adds is recorded in
# ${BOARD_HOME:-~/.board}/installed, and --uninstall takes back exactly that: the keys and
# array items it added to a JSON file (unless you changed them since), the blocks it wrote between
# its marker lines, the lines of the board server it added to Codex's config.toml (your other
# lines and comments stay), the Hermes settings it set, and the files it wrote (deleted if
# unchanged, else kept aside as <file>.<time>.yours). Before its first edit of a file it keeps a
# safety copy, <file>.<time>.bak. Uninstall puts a JSON file's own bytes back from that copy when
# Board's settings were all that changed (and takes out only Board's keys otherwise), and does
# the same for Hermes's config.yaml, which it removes when Hermes made it for Board; the copy stays.
# An install made before the rename (~/.myboard, the myboard plugins) is taken back by its own
# record, each app's part just before that app is connected (legacy_takeback); an app whose part
# cannot all be taken back is not connected.
# With BOARD_INSTALL_LIB=1 it only defines its functions (for tests).
set -uf

BOARD_DEFAULT_ORIGIN='https://app.useboard.dev'
# The board the plugins in the default marketplace name: the stamp this file was built with. A
# board that serves this file rewrites the line above to itself and leaves this one alone, so the
# two differ exactly when the board is not the one the plugins name (plugin_routes).
PLUGIN_ORIGIN='https://app.useboard.dev'
# The origins of the one hosted board: the plugins name the first, and the second is its older
# name, still served, which credentials from before the rename hold.
HOSTED_ORIGINS='https://app.useboard.dev https://board.founds.dev'
LOCAL_ORIGIN='http://127.0.0.1:4137'
MARKETPLACE_NAME=board
# The server name Board writes under. legacy_takeback sets it to the name an install from before
# the rename wrote, while it takes that install back.
SERVER=board
# Sent as x-board-client by every config this installer writes, so the board answers in Board's
# words: package.json's version, filled in by scripts/render-installer.mjs.
CLIENT_VERSION='1.2.4'
APPS='claude-code codex cursor hermes gemini antigravity'
TAB=$(printf '\t')
US=$(printf '\037')
NL='
'

# ------------------------------------------------------------------------- embedded files

emit_hook_sh() {
	cat <<'BOARD_EMBEDDED_HOOK_SH'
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
CLIENT_VERSION='1.2.4'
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
BOARD_EMBEDDED_HOOK_SH
}

emit_skill_md() {
	cat <<'BOARD_EMBEDDED_SKILL_MD'
---
name: board
description: Use whenever Board's board_* tools are available, or when the person asks to file a task, bug, idea or decision, track or close a request, move a card, or say what is in progress. Covers how the folder becomes the project, how requests are captured and closed, where each kind of record goes, and how to write without overwriting anyone.
---

# Board

Board is the project board your work is filed to. You reach it through the `board_*` tools.
Seven rules cover almost everything. If no `board_*` tools are available, read "Without the tools".

Hooks can fail without telling you (the board unreachable, not yet authenticated, an expired
sign-in). Go by what is in your context, never by whether hooks are installed.

## 1. The folder you work in is the project

- A line containing `— this folder files to` in your context means the folder is bound to
  its project, and the board tools use it.
- Without that line, call `board_open({folder: "<your working directory>"})` before any other
  board tool. It finds the folder's project, or creates one named after the folder.
  `forceNew: true` makes the folder its own project even when a parent folder already has one.
- With no folder (a chat), pass `name`: the exact project name the person gives. An unknown name
  creates a new project, so if you are not sure of the name, ask before you call.
- Once the folder is bound, at the start of every session, call `memory_recall()` with no
  arguments. It returns the project's shared memory: every fact in force, pinned first. Follow
  it, and search it with `memory_recall({query})` before deciding anything it may already settle.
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

**Create records with `board_create`, never by writing a file into a board folder**, even when
a `CLAUDE.md`, `AGENTS.md` or older note names a board path. A record written by hand into
another project's board, or into a board folder no project reads, is not where the person
looks. If a tool result says a record landed outside this folder's project, file it here
with `board_create` unless the person asked for that other project.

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

## 6. Keep the architecture map current

When you add or remove a top-level app, service, package or data store, update the map in
`canvas/architecture`. When the map is empty, offer to draw it (one line), and after a yes draw
4 to 30 real units from the manifests and top-level folders. `board_canvas_draw` adds the new
item and its links, and never moves or rewrites what is already there. `board_move` to
`.trash/<id>.md` takes a removed one off.

## 6a. Fill an empty board: all of it, after one yes

A line `This board is nearly empty` in your context, a new board, or "set up my Board" means:

1. Call `board_onboard`. It lists every part of the board, what belongs in each and which fields to
   set, and it confirms those places, so none of them needs a `board_context` after it.
2. Look through all you have for every part: this project (README, docs, TODOs, open issues, git
   log), what you remember of the person, the files they gave you, the apps they connected.
3. Ask once, in one line: "I'll fill your Board with your work: about N tasks, N ideas, N clients,
   N deals and N files. OK?" That one yes is for all of it: do not ask again board by board.
4. File everything with `board_fill({records})`, up to 50 records a call, each with its fields. A
   title already there is only completed, so a call that failed halfway is sent again as it was.
5. Put the files in the Drive (rule 7). Then `board_desk` says which cards of the desk they open on
   are still empty: fill those boards, and add the cards their work needs.
6. End with one line for each part: what you added, and what you still need from them.

Do every part before you stop, not the first few. What the person has nothing for stays empty:
never make up a record. The examples a new board starts with leave by themselves. Skip `.env*`,
keys, credentials, `node_modules` and build output; never copy a secret.

## 7. Put what you make in the project's Drive

When you finish something the person will open, watch or send on (a render, video, image,
PDF, HTML page, deck, export or report), upload it to the project's Drive, so they find it on the board
instead of hunting for it on disk. Leave drafts, scratch and intermediate files out unless
asked.

- Look first: `board_files({path: "Drive"})`. Reuse the folders already there. When none
  fits, make one with `board_create({parent: "Drive", title, type: "folder"})`. Group by who
  or what it is for, then by kind, for example `Drive/<client>/videos/`.
- A text file goes in one call: `board_upload({parent, name, text})`.
- Any other goes in two. Take the size and sha256 of the exact bytes, call
  `board_upload({parent, name, mime, bytes, sha256})`, PUT the file to the `url` it returns
  (`curl -fsS -T <file> "<url>"`), then call `board_upload_commit({ticket, parent})`.
- A changed file is a new version: upload it under a new name (`-v2`), never over the old
  one. A name already taken comes back as `-2`.
- Tell the person the path the commit returns.
- HTML pages and reports go in too; the board previews them in a sandbox. A type the Drive
  refuses (`.svg`, scripts, programs) stays on disk: give the person its path.

## 7a. Finished pieces for a person: one review doc

Films, pictures, carousels, stories, designs, posts or pages you made for a person go into one
review doc, without being asked, never a list of links or files. The person plays each piece,
comments at the moment, on the slide or the point, approves, and sends everything with one button.

- Send a whole folder in one command: `board_upload({parent: "Drive/<name>/v1", many: true})`.
  A film's still has the film's name (`780.mp4`, `780.jpg`).
- `board_review({action: "create", ...})` with every piece in one call. Give the person its `url`.
- Before you change anything in it, `board_review({action: "read", path})`. Then the new files go
  into the same doc with `action: "version"` and an answer to each comment. Never a second doc,
  and never a new file over an old one.
- With no `board_review` tool, this Board does not have it yet: put the files in the Drive as
  rule 7 says.

## Docs: start from a template

A doc from a template is one short call that sends only the values:
`board_create({parent, title, type: "doc", template: "meeting-notes", fill: {meeting: "Kickoff", attendees: "Sara\nOmar"}})`.

- `template: "list"` names the templates and their fields, `*` marking a required one, and
  makes nothing. It still needs a `parent` you may write to.
- `records: {from: "tasks", where: {status: "active"}, columns: [...]}`, or `records: {ids}` for
  records you already hold, puts a snapshot table of those records in the doc.
- `tz: "Asia/Riyadh"` gives `{{today}}` your user's date; it is UTC otherwise.
- Apart from the list, `template`, `fill` and `records` are refused without `type: "doc"`.
- Write `tabs` only when no template fits, and never together with `template`.

## Without the tools

In Claude Code the tools may be listed as deferred tools named `mcp__plugin_board_board__board_*`
(`mcp__plugin_board-local_board__board_*` for board-local). Load them and use them: that is
not "without the tools". Board is not connected in this app only when no such tool exists.

- You may **read** the files of a `board/` directory that holds `board.yaml`, to answer questions.
- Do **not** write board files. Writes go through the board tools so they are attributed and
  checked for conflicts; editing a file directly is neither.
- Tell the person Board is not connected here and point them to the install steps. In Claude
  Code: `/mcp` → `plugin:board:board` → **Authenticate**. For `board-local`, the Board Mac app
  must be running and `~/.board/credentials` must hold a token. To connect an app from scratch,
  run the installer the board's Connect page shows.

## Tools

| Tool | What it is for |
|---|---|
| `board_open` | Bind a folder (or a project name) to its project, when your context has no binding. |
| `memory_recall` | The project's shared memory. No arguments at the start of every session; `query` to search it. |
| `board_whoami` | Which workspace, private or shared, and who you write as. |
| `board_context` | Where a write would land. Call it before the first write into a container. |
| `board_tree` | What is on the board. `path: ""` is the root. |
| `board_read` | One record, with the `hash` you need in order to write. |
| `board_search` | Search before you create. A duplicate is the commonest mistake. |
| `board_activity` | What happened, newest first, and who did it. |
| `board_onboard` | Every part of the board that is empty or thin, what belongs in it and which fields to set. Writes nothing. |
| `board_fill` | Up to 50 records in one call, on any mix of boards, each with its fields. |
| `board_desk` | The desk the person opens Board on: its cards, which are still empty, and changing them. |
| `board_create` | A new record or container. Refuses if the path exists, or a record in that section has the same title. |
| `board_write` | Edit a record. Needs `base_hash`. |
| `board_move` | Rename, reparent, or delete via `to: ".trash/<name>"`. |
| `board_canvas_draw` | Draw items and connections on a canvas. Adds only what is missing. |
| `board_note` | Narrate what you are doing. Touches no file. |
| `board_scaffold` | Lay out a starting shape from a template. `dry_run` defaults to true. |
| `board_log` | Record a request that no hook captured. |
| `board_requests` | List requests: `status` (`open` or `all`), `scope` (`session` or `project`). |
| `board_request_close` | Close a request: `id`, `note`, and `record` or `drop`. |
| `board_files` | What is in a Drive folder. |
| `board_upload` | A text file whole (`text`), or step 1 of any other upload: a link to PUT the bytes to, and a ticket. |
| `board_upload_commit` | Step 2: register the file once the PUT succeeded. |
BOARD_EMBEDDED_SKILL_MD
}

emit_cursor_rule() {
	cat <<'BOARD_EMBEDDED_CURSOR_RULE'
---
description: Board files every request to the project of the folder you work in
alwaysApply: true
---

Board is connected through the `board` MCP server, and Cursor's hooks capture each prompt you
are given. Those hooks cannot add to your context, so:

- If your context has no line containing `— this folder files to`, call
  `board_open({folder: "<the workspace folder>"})` once, before any other board tool.
- Then, at the start of every session, call `memory_recall()` with no arguments: the project's
  shared memory, every fact in force, pinned first. Follow it.
- File each request as the `board` skill says, and close it with `board_request_close`.
- When you add or remove a top-level app, service, package or data store, and the architecture
  map in `canvas/architecture` already has items, update it with `board_canvas_draw`, as the
  `board` skill says.
- A new or nearly empty board, or "set up my Board": call `board_onboard`, ask the person once, and
  after their yes file all of it with `board_fill`, then set up their desk with `board_desk`, as the
  `board` skill says.
- File records with `board_create`, never by writing a file into a board folder, even when an
  instruction file (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`) names a board path.
- When you finish something the person will open or send on (a render, image, PDF, export),
  upload it to the project's Drive with `board_upload` and `board_upload_commit`, as the
  `board` skill says.
- Films, pictures, designs or posts you made for a person go into one review doc, unasked, with
  `board_review`: they comment at the moment and send it all at once. Read those comments there
  before you change a piece, and put the new files into the same doc.
- If no `board_*` tool is available, Board is not connected in Cursor: say so.
BOARD_EMBEDDED_CURSOR_RULE
}

emit_gemini_md() {
	cat <<'BOARD_EMBEDDED_GEMINI_MD'
# Board

Board is connected through the `board` MCP server, and this extension's hooks capture each
prompt into the project of the folder you work in. The `board` skill has the full rules. In short:

- If your context has no line containing `— this folder files to`, call
  `board_open({folder: "<your working directory>"})` once, before any other board tool.
- Then, at the start of every session, call `memory_recall()` with no arguments: the project's
  shared memory, every fact in force, pinned first. Follow it.
- File each request where it belongs (a question → ideas, something broken → bugs, work → tasks,
  a choice → decisions), then close it with `board_request_close`.
- Read before you write: pass the `hash` from `board_read` as `base_hash` to `board_write`.
- When you add or remove a top-level app, service, package or data store, and the architecture
  map in `canvas/architecture` already has items, update it with `board_canvas_draw`, as the
  `board` skill says.
- A new or nearly empty board, or "set up my Board": call `board_onboard`, ask the person once, and
  after their yes file all of it with `board_fill`, then set up their desk with `board_desk`, as the
  `board` skill says.
- File records with `board_create`, never by writing a file into a board folder, even when an
  instruction file (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`) names a board path.
- When you finish something the person will open or send on (a render, image, PDF, export),
  upload it to the project's Drive with `board_upload` and `board_upload_commit`, as the
  `board` skill says.
- Films, pictures, designs or posts you made for a person go into one review doc, unasked, with
  `board_review`: they comment at the moment and send it all at once. Read those comments there
  before you change a piece, and put the new files into the same doc.
BOARD_EMBEDDED_GEMINI_MD
}

emit_antigravity_rule() {
	cat <<'BOARD_EMBEDDED_ANTIGRAVITY_RULE'
---
trigger: always_on
description: Board files every request to the project of the folder you work in.
---

# Board

Board is connected through the `board` MCP server. Antigravity has no hook that sees your
prompts, so you record them yourself:

- Before any other board tool, call `board_open({folder: "<the workspace folder>"})` once.
- Then, at the start of every session, call `memory_recall()` with no arguments: the project's
  shared memory, every fact in force, pinned first. Follow it.
- Call `board_log({text})` once for each request the person makes, not once per message.
- File each request as the `board` skill says, and close it with `board_request_close`.
- When you add or remove a top-level app, service, package or data store, and the architecture
  map in `canvas/architecture` already has items, update it with `board_canvas_draw`, as the
  `board` skill says.
- A new or nearly empty board, or "set up my Board": call `board_onboard`, ask the person once, and
  after their yes file all of it with `board_fill`, then set up their desk with `board_desk`, as the
  `board` skill says.
- File records with `board_create`, never by writing a file into a board folder, even when an
  instruction file (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`) names a board path.
- When you finish something the person will open or send on (a render, image, PDF, export),
  upload it to the project's Drive with `board_upload` and `board_upload_commit`, as the
  `board` skill says.
- Films, pictures, designs or posts you made for a person go into one review doc, unasked, with
  `board_review`: they comment at the moment and send it all at once. Read those comments there
  before you change a piece, and put the new files into the same doc.
BOARD_EMBEDDED_ANTIGRAVITY_RULE
}

# The JSON editor (installer/json/): one program in JavaScript for node and osascript, and the
# same in Python. It reads a template and NAME=VALUE pairs, and answers in lines (see core.js).
JSON_NODE='/* The JSON editor of Board: the part shared by the node and osascript backends of install.sh
   (installer/json/node.js and jxa.js add the file I/O). installer/json/engine.py is the same
   editor in Python. build.mjs embeds them in install.sh, so they hold no single quote.

   engine(args, io) returns the lines install.sh reads:
     merge   FILE OUT TEMPLATE   "changed RECORD" or "same RECORD"
     unmerge FILE OUT            "kept WHERE" lines, then "changed" or "same"
     same    FILE OTHER          "same" when the two hold the same JSON, else "differ"
     drop    FILE OUT PATH       what RECORD added under the dotted PATH taken back, as unmerge
                                 does: "kept WHERE" lines, then "changed RECORD" or "same RECORD",
                                 RECORD less those ops
   or "error REASON". OUT ("-" for none) is written only on "changed"; install.sh renames it
   over FILE. The record so far and the NAME=VALUE pairs come from io.input(), which reads them
   from the environment (BOARD_JSON_RECORD, "-" for none, and BOARD_JSON_VAR_<NAME>), never
   from argv, where ps would show anyone the token they can hold.
   RECORD is {"ops": [...]}, what Board wrote, so unmerge can take exactly that back:
     mkobj / mkarr PATH         an object or array Board created (removed once empty)
     add PATH VALUE             a value Board added
     set PATH BEFORE VALUE      a value Board replaced (BEFORE goes back)
     item PATH MATCH VALUE      an array item Board added
     item-set PATH MATCH BEFORE VALUE   an array item Board replaced in place
   A value goes back or away only while it still equals what Board wrote; anything changed
   since is left alone and reported as kept.

   The template is JSON. {{NAME}} in its strings is replaced by NAME=VALUE after parsing, so a
   value is data and can never change the JSON around it. An array item may carry
   "$match": "field=value" (equal) or "field~text" (contains): it then replaces the item it
   matches instead of being added beside it.

   A file is refused, never rewritten, when rewriting would lose something: comments or other
   non-JSON, duplicate keys, a number JavaScript would write differently (1.0, 1e5, integers
   past 2^53), integer-like keys JavaScript would move, or a value of another type where the
   template needs an object or array. */

function Refusal(message) { this.message = message; }

var own = function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); };
var isObject = function (v) { return v !== null && typeof v === "object" && !Array.isArray(v); };
var kindOf = function (v) {
  if (v === null) return "null";
  if (Array.isArray(v)) return "an array";
  if (isObject(v)) return "an object";
  return (typeof v === "string" ? "a string" : typeof v === "number" ? "a number" : "a " + typeof v);
};
var where = function (path) { return path.length ? path.join(".") : "the top level"; };
var canon = function (v) {
  if (Array.isArray(v)) return "[" + v.map(canon).join(",") + "]";
  if (isObject(v)) {
    return "{" + Object.keys(v).sort().map(function (k) { return JSON.stringify(k) + ":" + canon(v[k]); }).join(",") + "}";
  }
  return JSON.stringify(v);
};
var same = function (a, b) { return canon(a) === canon(b); };
var isIndex = function (k) { return /^(0|[1-9][0-9]*)$/.test(k) && Number(k) < 4294967295; };

/* Refuse what JSON.parse would accept but a rewrite would change. */
function scan(text) {
  var stack = [], i = 0, n = text.length, number = /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/g;
  while (i < n) {
    var c = text.charAt(i);
    if (c === "\"") {
      var j = i + 1;
      while (j < n && text.charAt(j) !== "\"") j += text.charAt(j) === "\\" ? 2 : 1;
      var k = j + 1;
      while (k < n && " \t\r\n".indexOf(text.charAt(k)) !== -1) k++;
      var top = stack[stack.length - 1];
      if (top && text.charAt(k) === ":") {
        var key = JSON.parse(text.slice(i, j + 1));
        if (own(top.seen, key)) throw new Refusal("the key \"" + key + "\" appears twice in one object");
        top.seen[key] = true;
        top.keys.push(key);
      }
      i = j + 1;
    } else if (c === "{") {
      stack.push({ keys: [], seen: Object.create(null) });
      i++;
    } else if (c === "[") {
      stack.push(null);
      i++;
    } else if (c === "}" || c === "]") {
      var closed = stack.pop();
      if (closed) {
        var ints = closed.keys.filter(isIndex).sort(function (a, b) { return Number(a) - Number(b); });
        var order = ints.concat(closed.keys.filter(function (x) { return !isIndex(x); }));
        for (var x = 0; x < order.length; x++) {
          if (order[x] !== closed.keys[x]) throw new Refusal("its key \"" + closed.keys[x] + "\" would move: JavaScript puts integer-like keys first");
        }
      }
      i++;
    } else if (c === "-" || (c >= "0" && c <= "9")) {
      number.lastIndex = i;
      var token = number.exec(text)[0];
      if (String(Number(token)) !== token) throw new Refusal("the number " + token + " would be rewritten as " + String(Number(token)));
      i += token.length;
    } else {
      i++;
    }
  }
}

function load(io, file) {
  if (!io.exists(file)) return { text: null, root: {} };
  var text = io.read(file), root;
  if (!text.trim()) return { text: text, root: {} };
  try {
    root = JSON.parse(text);
  } catch (e) {
    throw new Refusal("it is not plain JSON (comments or trailing commas?): " + e.message);
  }
  scan(text);
  return { text: text, root: root };
}

function substitute(v, vars) {
  if (typeof v === "string") {
    return v.replace(/\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}/g, function (m, name) {
      if (!own(vars, name)) throw new Refusal("the template uses {{" + name + "}}, which was not given");
      return vars[name];
    });
  }
  if (Array.isArray(v)) return v.map(function (x) { return substitute(x, vars); });
  if (isObject(v)) {
    var out = {};
    Object.keys(v).forEach(function (k) { out[substitute(k, vars)] = substitute(v[k], vars); });
    return out;
  }
  return v;
}

function matches(spec, item) {
  var m = /^([^=~]+)([=~])([\s\S]*)$/.exec(spec);
  if (!m) throw new Refusal("bad $match \"" + spec + "\"");
  if (!isObject(item) || typeof item[m[1]] !== "string") return false;
  return m[2] === "=" ? item[m[1]] === m[3] : item[m[1]].indexOf(m[3]) !== -1;
}

function findItem(arr, spec, value) {
  for (var i = 0; i < arr.length; i++) {
    if (spec ? matches(spec, arr[i]) : same(arr[i], value)) return i;
  }
  return -1;
}

function samePath(a, b) { return a.length === b.length && a.every(function (k, i) { return k === b[i]; }); }

function findOp(ops, kinds, path, spec, value) {
  for (var i = 0; i < ops.length; i++) {
    var op = ops[i];
    if (kinds.indexOf(op.op) === -1 || !samePath(op.path, path)) continue;
    if (op.op === "item" || op.op === "item-set") {
      if ((op.match || null) !== spec) continue;
      if (!spec && !same(op.value, value)) continue;
    }
    return op;
  }
  return null;
}

function mergeItem(arr, item, path, ops) {
  var spec = isObject(item) && typeof item.$match === "string" ? item.$match : null, value = item;
  if (spec) {
    value = {};
    Object.keys(item).forEach(function (k) { if (k !== "$match") value[k] = item[k]; });
  }
  var i = findItem(arr, spec, value), mine = findOp(ops, ["item", "item-set"], path, spec, value);
  if (i === -1) {
    arr.push(value);
    if (mine) mine.value = value;
    else ops.push({ op: "item", path: path, match: spec, value: value });
  } else if (!same(arr[i], value)) {
    if (mine) mine.value = value;
    else ops.push({ op: "item-set", path: path, match: spec, before: arr[i], value: value });
    arr[i] = value;
  }
}

function merge(base, template, path, ops) {
  Object.keys(template).forEach(function (key) {
    var p = path.concat([key]), t = template[key], has = own(base, key);
    if (isObject(t) || Array.isArray(t)) {
      var want = isObject(t) ? "an object" : "an array";
      if (!has) {
        base[key] = isObject(t) ? {} : [];
        if (!findOp(ops, ["mkobj", "mkarr"], p)) ops.push({ op: isObject(t) ? "mkobj" : "mkarr", path: p });
      } else if (kindOf(base[key]) !== want) {
        throw new Refusal(where(p) + " is " + kindOf(base[key]) + " in the file, where Board needs " + want);
      }
      if (isObject(t)) merge(base[key], t, p, ops);
      else t.forEach(function (item) { mergeItem(base[key], item, p, ops); });
      return;
    }
    var mine = findOp(ops, ["add", "set"], p);
    if (!has) {
      base[key] = t;
      if (mine) mine.value = t;
      else ops.push({ op: "add", path: p, value: t });
    } else if (!same(base[key], t)) {
      if (isObject(base[key]) || Array.isArray(base[key])) {
        throw new Refusal(where(p) + " is " + kindOf(base[key]) + " in the file, where Board writes " + kindOf(t));
      }
      if (mine) mine.value = t;
      else ops.push({ op: "set", path: p, before: base[key], value: t });
      base[key] = t;
    }
  });
}

function at(root, path) {
  var cur = root;
  for (var i = 0; i < path.length; i++) {
    if (!isObject(cur) || !own(cur, path[i])) return undefined;
    cur = cur[path[i]];
  }
  return cur;
}

function unmerge(root, ops, kept) {
  for (var x = ops.length - 1; x >= 0; x--) {
    var op = ops[x], key = op.path[op.path.length - 1], parent = at(root, op.path.slice(0, -1));
    if (op.op === "item" || op.op === "item-set") {
      var arr = at(root, op.path);
      if (!Array.isArray(arr)) continue;
      var i = findItem(arr, op.match || null, op.value);
      if (i === -1) continue;
      if (!same(arr[i], op.value)) {
        kept.push(where(op.path) + (op.match ? " item " + op.match : " item"));
        continue;
      }
      if (op.op === "item") arr.splice(i, 1);
      else arr[i] = op.before;
      continue;
    }
    if (!isObject(parent) || !own(parent, key)) continue;
    var v = parent[key];
    if (op.op === "mkobj" || op.op === "mkarr") {
      if ((op.op === "mkobj" && isObject(v) && !Object.keys(v).length) || (op.op === "mkarr" && Array.isArray(v) && !v.length)) {
        delete parent[key];
      }
    } else if (!same(v, op.value)) {
      kept.push(where(op.path));
    } else if (op.op === "add") {
      delete parent[key];
    } else {
      parent[key] = op.before;
    }
  }
}

function engine(args, io) {
  try {
    var mode = args[0], file = args[1], out = args[2], loaded = load(io, file), root = loaded.root;
    if (mode === "same") return canon(root) === canon(load(io, out).root) ? "same" : "differ";
    if (!isObject(root)) throw new Refusal("its top level is " + kindOf(root) + ", not an object");
    var start = canon(root), record, lines = [], input = io.input();
    if (mode === "merge") {
      var template = substitute(JSON.parse(args[3]), input.vars);
      if (!isObject(template)) throw new Refusal("the template is not an object");
      record = input.record === "-" ? { ops: [] } : JSON.parse(input.record);
      merge(root, template, [], record.ops);
    } else if (mode === "drop") {
      var prefix = String(args[3]).split("."), under = [], rest = [], dropped = [];
      record = input.record === "-" ? { ops: [] } : JSON.parse(input.record);
      record.ops.forEach(function (op) {
        (prefix.every(function (k, i) { return op.path[i] === k; }) ? under : rest).push(op);
      });
      unmerge(root, under, dropped);
      dropped.forEach(function (k) { lines.push("kept " + k); });
      record = { ops: rest };
    } else if (mode === "unmerge") {
      record = JSON.parse(input.record);
      var kept = [];
      unmerge(root, record.ops, kept);
      kept.forEach(function (k) { lines.push("kept " + k); });
    } else {
      throw new Refusal("unknown mode " + mode);
    }
    var changed = (loaded.text === null && mode !== "drop") || canon(root) !== start;
    if (changed && out !== "-") io.write(out, JSON.stringify(root, null, 2) + "\n", file);
    lines.push((changed ? "changed" : "same") + (mode === "merge" || mode === "drop" ? " " + JSON.stringify(record) : ""));
    return lines.join("\n");
  } catch (e) {
    var why = e instanceof Refusal ? e.message : "the JSON tool failed: " + (e && e.message ? e.message : String(e));
    return "error " + String(why).replace(/[\r\n]+/g, " ");
  }
}

/* The node backend: core.js plus file I/O. */
var fs = require("fs");
var io = {
  exists: function (p) { return fs.existsSync(p); },
  read: function (p) {
    var bytes = fs.readFileSync(p), text = bytes.toString("utf8");
    if (Buffer.compare(Buffer.from(text, "utf8"), bytes) !== 0) throw new Refusal("it is not valid UTF-8");
    return text;
  },
  write: function (out, text, from) {
    var mode = 384;
    try { mode = fs.statSync(from).mode & 4095; } catch (e) { /* a new file: 0600 */ }
    fs.writeFileSync(out, text, { mode: mode });
    fs.chmodSync(out, mode);
  },
  input: function () {
    var vars = {}, prefix = "BOARD_JSON_VAR_";
    Object.keys(process.env).forEach(function (k) {
      if (k.indexOf(prefix) === 0) vars[k.slice(prefix.length)] = process.env[k];
    });
    return { record: process.env.BOARD_JSON_RECORD || "-", vars: vars };
  }
};
process.stdout.write(engine(process.argv.slice(1), io) + "\n");'
JSON_JXA='/* The JSON editor of Board: the part shared by the node and osascript backends of install.sh
   (installer/json/node.js and jxa.js add the file I/O). installer/json/engine.py is the same
   editor in Python. build.mjs embeds them in install.sh, so they hold no single quote.

   engine(args, io) returns the lines install.sh reads:
     merge   FILE OUT TEMPLATE   "changed RECORD" or "same RECORD"
     unmerge FILE OUT            "kept WHERE" lines, then "changed" or "same"
     same    FILE OTHER          "same" when the two hold the same JSON, else "differ"
     drop    FILE OUT PATH       what RECORD added under the dotted PATH taken back, as unmerge
                                 does: "kept WHERE" lines, then "changed RECORD" or "same RECORD",
                                 RECORD less those ops
   or "error REASON". OUT ("-" for none) is written only on "changed"; install.sh renames it
   over FILE. The record so far and the NAME=VALUE pairs come from io.input(), which reads them
   from the environment (BOARD_JSON_RECORD, "-" for none, and BOARD_JSON_VAR_<NAME>), never
   from argv, where ps would show anyone the token they can hold.
   RECORD is {"ops": [...]}, what Board wrote, so unmerge can take exactly that back:
     mkobj / mkarr PATH         an object or array Board created (removed once empty)
     add PATH VALUE             a value Board added
     set PATH BEFORE VALUE      a value Board replaced (BEFORE goes back)
     item PATH MATCH VALUE      an array item Board added
     item-set PATH MATCH BEFORE VALUE   an array item Board replaced in place
   A value goes back or away only while it still equals what Board wrote; anything changed
   since is left alone and reported as kept.

   The template is JSON. {{NAME}} in its strings is replaced by NAME=VALUE after parsing, so a
   value is data and can never change the JSON around it. An array item may carry
   "$match": "field=value" (equal) or "field~text" (contains): it then replaces the item it
   matches instead of being added beside it.

   A file is refused, never rewritten, when rewriting would lose something: comments or other
   non-JSON, duplicate keys, a number JavaScript would write differently (1.0, 1e5, integers
   past 2^53), integer-like keys JavaScript would move, or a value of another type where the
   template needs an object or array. */

function Refusal(message) { this.message = message; }

var own = function (o, k) { return Object.prototype.hasOwnProperty.call(o, k); };
var isObject = function (v) { return v !== null && typeof v === "object" && !Array.isArray(v); };
var kindOf = function (v) {
  if (v === null) return "null";
  if (Array.isArray(v)) return "an array";
  if (isObject(v)) return "an object";
  return (typeof v === "string" ? "a string" : typeof v === "number" ? "a number" : "a " + typeof v);
};
var where = function (path) { return path.length ? path.join(".") : "the top level"; };
var canon = function (v) {
  if (Array.isArray(v)) return "[" + v.map(canon).join(",") + "]";
  if (isObject(v)) {
    return "{" + Object.keys(v).sort().map(function (k) { return JSON.stringify(k) + ":" + canon(v[k]); }).join(",") + "}";
  }
  return JSON.stringify(v);
};
var same = function (a, b) { return canon(a) === canon(b); };
var isIndex = function (k) { return /^(0|[1-9][0-9]*)$/.test(k) && Number(k) < 4294967295; };

/* Refuse what JSON.parse would accept but a rewrite would change. */
function scan(text) {
  var stack = [], i = 0, n = text.length, number = /-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/g;
  while (i < n) {
    var c = text.charAt(i);
    if (c === "\"") {
      var j = i + 1;
      while (j < n && text.charAt(j) !== "\"") j += text.charAt(j) === "\\" ? 2 : 1;
      var k = j + 1;
      while (k < n && " \t\r\n".indexOf(text.charAt(k)) !== -1) k++;
      var top = stack[stack.length - 1];
      if (top && text.charAt(k) === ":") {
        var key = JSON.parse(text.slice(i, j + 1));
        if (own(top.seen, key)) throw new Refusal("the key \"" + key + "\" appears twice in one object");
        top.seen[key] = true;
        top.keys.push(key);
      }
      i = j + 1;
    } else if (c === "{") {
      stack.push({ keys: [], seen: Object.create(null) });
      i++;
    } else if (c === "[") {
      stack.push(null);
      i++;
    } else if (c === "}" || c === "]") {
      var closed = stack.pop();
      if (closed) {
        var ints = closed.keys.filter(isIndex).sort(function (a, b) { return Number(a) - Number(b); });
        var order = ints.concat(closed.keys.filter(function (x) { return !isIndex(x); }));
        for (var x = 0; x < order.length; x++) {
          if (order[x] !== closed.keys[x]) throw new Refusal("its key \"" + closed.keys[x] + "\" would move: JavaScript puts integer-like keys first");
        }
      }
      i++;
    } else if (c === "-" || (c >= "0" && c <= "9")) {
      number.lastIndex = i;
      var token = number.exec(text)[0];
      if (String(Number(token)) !== token) throw new Refusal("the number " + token + " would be rewritten as " + String(Number(token)));
      i += token.length;
    } else {
      i++;
    }
  }
}

function load(io, file) {
  if (!io.exists(file)) return { text: null, root: {} };
  var text = io.read(file), root;
  if (!text.trim()) return { text: text, root: {} };
  try {
    root = JSON.parse(text);
  } catch (e) {
    throw new Refusal("it is not plain JSON (comments or trailing commas?): " + e.message);
  }
  scan(text);
  return { text: text, root: root };
}

function substitute(v, vars) {
  if (typeof v === "string") {
    return v.replace(/\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}/g, function (m, name) {
      if (!own(vars, name)) throw new Refusal("the template uses {{" + name + "}}, which was not given");
      return vars[name];
    });
  }
  if (Array.isArray(v)) return v.map(function (x) { return substitute(x, vars); });
  if (isObject(v)) {
    var out = {};
    Object.keys(v).forEach(function (k) { out[substitute(k, vars)] = substitute(v[k], vars); });
    return out;
  }
  return v;
}

function matches(spec, item) {
  var m = /^([^=~]+)([=~])([\s\S]*)$/.exec(spec);
  if (!m) throw new Refusal("bad $match \"" + spec + "\"");
  if (!isObject(item) || typeof item[m[1]] !== "string") return false;
  return m[2] === "=" ? item[m[1]] === m[3] : item[m[1]].indexOf(m[3]) !== -1;
}

function findItem(arr, spec, value) {
  for (var i = 0; i < arr.length; i++) {
    if (spec ? matches(spec, arr[i]) : same(arr[i], value)) return i;
  }
  return -1;
}

function samePath(a, b) { return a.length === b.length && a.every(function (k, i) { return k === b[i]; }); }

function findOp(ops, kinds, path, spec, value) {
  for (var i = 0; i < ops.length; i++) {
    var op = ops[i];
    if (kinds.indexOf(op.op) === -1 || !samePath(op.path, path)) continue;
    if (op.op === "item" || op.op === "item-set") {
      if ((op.match || null) !== spec) continue;
      if (!spec && !same(op.value, value)) continue;
    }
    return op;
  }
  return null;
}

function mergeItem(arr, item, path, ops) {
  var spec = isObject(item) && typeof item.$match === "string" ? item.$match : null, value = item;
  if (spec) {
    value = {};
    Object.keys(item).forEach(function (k) { if (k !== "$match") value[k] = item[k]; });
  }
  var i = findItem(arr, spec, value), mine = findOp(ops, ["item", "item-set"], path, spec, value);
  if (i === -1) {
    arr.push(value);
    if (mine) mine.value = value;
    else ops.push({ op: "item", path: path, match: spec, value: value });
  } else if (!same(arr[i], value)) {
    if (mine) mine.value = value;
    else ops.push({ op: "item-set", path: path, match: spec, before: arr[i], value: value });
    arr[i] = value;
  }
}

function merge(base, template, path, ops) {
  Object.keys(template).forEach(function (key) {
    var p = path.concat([key]), t = template[key], has = own(base, key);
    if (isObject(t) || Array.isArray(t)) {
      var want = isObject(t) ? "an object" : "an array";
      if (!has) {
        base[key] = isObject(t) ? {} : [];
        if (!findOp(ops, ["mkobj", "mkarr"], p)) ops.push({ op: isObject(t) ? "mkobj" : "mkarr", path: p });
      } else if (kindOf(base[key]) !== want) {
        throw new Refusal(where(p) + " is " + kindOf(base[key]) + " in the file, where Board needs " + want);
      }
      if (isObject(t)) merge(base[key], t, p, ops);
      else t.forEach(function (item) { mergeItem(base[key], item, p, ops); });
      return;
    }
    var mine = findOp(ops, ["add", "set"], p);
    if (!has) {
      base[key] = t;
      if (mine) mine.value = t;
      else ops.push({ op: "add", path: p, value: t });
    } else if (!same(base[key], t)) {
      if (isObject(base[key]) || Array.isArray(base[key])) {
        throw new Refusal(where(p) + " is " + kindOf(base[key]) + " in the file, where Board writes " + kindOf(t));
      }
      if (mine) mine.value = t;
      else ops.push({ op: "set", path: p, before: base[key], value: t });
      base[key] = t;
    }
  });
}

function at(root, path) {
  var cur = root;
  for (var i = 0; i < path.length; i++) {
    if (!isObject(cur) || !own(cur, path[i])) return undefined;
    cur = cur[path[i]];
  }
  return cur;
}

function unmerge(root, ops, kept) {
  for (var x = ops.length - 1; x >= 0; x--) {
    var op = ops[x], key = op.path[op.path.length - 1], parent = at(root, op.path.slice(0, -1));
    if (op.op === "item" || op.op === "item-set") {
      var arr = at(root, op.path);
      if (!Array.isArray(arr)) continue;
      var i = findItem(arr, op.match || null, op.value);
      if (i === -1) continue;
      if (!same(arr[i], op.value)) {
        kept.push(where(op.path) + (op.match ? " item " + op.match : " item"));
        continue;
      }
      if (op.op === "item") arr.splice(i, 1);
      else arr[i] = op.before;
      continue;
    }
    if (!isObject(parent) || !own(parent, key)) continue;
    var v = parent[key];
    if (op.op === "mkobj" || op.op === "mkarr") {
      if ((op.op === "mkobj" && isObject(v) && !Object.keys(v).length) || (op.op === "mkarr" && Array.isArray(v) && !v.length)) {
        delete parent[key];
      }
    } else if (!same(v, op.value)) {
      kept.push(where(op.path));
    } else if (op.op === "add") {
      delete parent[key];
    } else {
      parent[key] = op.before;
    }
  }
}

function engine(args, io) {
  try {
    var mode = args[0], file = args[1], out = args[2], loaded = load(io, file), root = loaded.root;
    if (mode === "same") return canon(root) === canon(load(io, out).root) ? "same" : "differ";
    if (!isObject(root)) throw new Refusal("its top level is " + kindOf(root) + ", not an object");
    var start = canon(root), record, lines = [], input = io.input();
    if (mode === "merge") {
      var template = substitute(JSON.parse(args[3]), input.vars);
      if (!isObject(template)) throw new Refusal("the template is not an object");
      record = input.record === "-" ? { ops: [] } : JSON.parse(input.record);
      merge(root, template, [], record.ops);
    } else if (mode === "drop") {
      var prefix = String(args[3]).split("."), under = [], rest = [], dropped = [];
      record = input.record === "-" ? { ops: [] } : JSON.parse(input.record);
      record.ops.forEach(function (op) {
        (prefix.every(function (k, i) { return op.path[i] === k; }) ? under : rest).push(op);
      });
      unmerge(root, under, dropped);
      dropped.forEach(function (k) { lines.push("kept " + k); });
      record = { ops: rest };
    } else if (mode === "unmerge") {
      record = JSON.parse(input.record);
      var kept = [];
      unmerge(root, record.ops, kept);
      kept.forEach(function (k) { lines.push("kept " + k); });
    } else {
      throw new Refusal("unknown mode " + mode);
    }
    var changed = (loaded.text === null && mode !== "drop") || canon(root) !== start;
    if (changed && out !== "-") io.write(out, JSON.stringify(root, null, 2) + "\n", file);
    lines.push((changed ? "changed" : "same") + (mode === "merge" || mode === "drop" ? " " + JSON.stringify(record) : ""));
    return lines.join("\n");
  } catch (e) {
    var why = e instanceof Refusal ? e.message : "the JSON tool failed: " + (e && e.message ? e.message : String(e));
    return "error " + String(why).replace(/[\r\n]+/g, " ");
  }
}

/* The osascript (JavaScript for Automation) backend: core.js plus file I/O through Foundation. */
ObjC.import("Foundation");
var files = $.NSFileManager.defaultManager;
var io = {
  exists: function (p) { return files.fileExistsAtPath(p); },
  read: function (p) {
    var text = ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null));
    if (typeof text !== "string") throw new Refusal("it is not valid UTF-8");
    return text;
  },
  write: function (out, text, from) {
    var mode = 384, attributes = files.attributesOfItemAtPathError(from, null);
    if (!attributes.isNil()) mode = ObjC.unwrap(attributes.objectForKey("NSFilePosixPermissions"));
    var data = $.NSString.alloc.initWithUTF8String(text);
    if (data.isNil() || !data.writeToFileAtomicallyEncodingError(out, false, $.NSUTF8StringEncoding, null)) {
      throw new Refusal("cannot write " + out);
    }
    files.setAttributesOfItemAtPathError($({ NSFilePosixPermissions: mode }), out, null);
  },
  input: function () {
    var env = ObjC.deepUnwrap($.NSProcessInfo.processInfo.environment), vars = {}, prefix = "BOARD_JSON_VAR_";
    Object.keys(env).forEach(function (k) {
      if (k.indexOf(prefix) === 0) vars[k.slice(prefix.length)] = env[k];
    });
    return { record: env.BOARD_JSON_RECORD || "-", vars: vars };
  }
};
function run(argv) { return engine(argv, io); }'
JSON_PYTHON='# The JSON editor of install.sh in Python: the same protocol, record and rules as core.js, for
# machines without node. build.mjs embeds this in install.sh, so it holds no single quote. As in
# core.js, the record and the NAME=VALUE pairs come from the environment, never from argv.
# Python keeps key order and big integers, so it refuses only numbers it would write differently
# (1e5, 1.10, -0), duplicate keys, NaN or Infinity, and text it cannot write back as UTF-8.
import json, os, re, sys

class Refusal(Exception):
    pass

def kind(v):
    if v is None: return "null"
    if isinstance(v, bool): return "a boolean"
    if isinstance(v, list): return "an array"
    if isinstance(v, dict): return "an object"
    if isinstance(v, str): return "a string"
    return "a number"

def where(path):
    return ".".join(path) if path else "the top level"

def canon(v):
    return json.dumps(v, sort_keys=True, separators=(",", ":"), ensure_ascii=False)

def same(a, b):
    return canon(a) == canon(b)

def pairs(items):
    obj = {}
    for k, v in items:
        if k in obj:
            raise Refusal("the key \"%s\" appears twice in one object" % k)
        obj[k] = v
    return obj

def as_int(token):
    value = int(token)
    if str(value) != token:
        raise Refusal("the number %s would be rewritten as %s" % (token, value))
    return value

def as_float(token):
    value = float(token)
    if json.dumps(value) != token:
        raise Refusal("the number %s would be rewritten as %s" % (token, json.dumps(value)))
    return value

def no_constant(token):
    raise Refusal("%s is not JSON" % token)

def load(path):
    if not os.path.exists(path):
        return None, {}
    try:
        text = open(path, "rb").read().decode("utf-8")
    except UnicodeDecodeError:
        raise Refusal("it is not valid UTF-8")
    if not text.strip():
        return text, {}
    try:
        root = json.loads(text, object_pairs_hook=pairs, parse_int=as_int, parse_float=as_float, parse_constant=no_constant)
    except ValueError as e:
        raise Refusal("it is not plain JSON (comments or trailing commas?): %s" % e)
    return text, root

def substitute(v, names):
    if isinstance(v, str):
        def put(m):
            if m.group(1) not in names:
                raise Refusal("the template uses {{%s}}, which was not given" % m.group(1))
            return names[m.group(1)]
        return re.sub(r"\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}", put, v)
    if isinstance(v, list):
        return [substitute(x, names) for x in v]
    if isinstance(v, dict):
        return dict((substitute(k, names), substitute(x, names)) for k, x in v.items())
    return v

def matches(spec, item):
    m = re.match(r"^([^=~]+)([=~])(.*)$", spec, re.S)
    if not m:
        raise Refusal("bad $match \"%s\"" % spec)
    if not isinstance(item, dict) or not isinstance(item.get(m.group(1)), str):
        return False
    field = item[m.group(1)]
    return field == m.group(3) if m.group(2) == "=" else m.group(3) in field

def find_item(arr, spec, value):
    for i, x in enumerate(arr):
        if (matches(spec, x) if spec else same(x, value)):
            return i
    return -1

def find_op(ops, kinds, path, spec=None, value=None):
    for op in ops:
        if op["op"] not in kinds or op["path"] != path:
            continue
        if op["op"] in ("item", "item-set"):
            if op.get("match") != spec:
                continue
            if not spec and not same(op["value"], value):
                continue
        return op
    return None

def merge_item(arr, item, path, ops):
    spec = item.get("$match") if isinstance(item, dict) and isinstance(item.get("$match"), str) else None
    value = dict((k, x) for k, x in item.items() if k != "$match") if spec else item
    i = find_item(arr, spec, value)
    mine = find_op(ops, ("item", "item-set"), path, spec, value)
    if i == -1:
        arr.append(value)
        if mine: mine["value"] = value
        else: ops.append({"op": "item", "path": path, "match": spec, "value": value})
    elif not same(arr[i], value):
        if mine: mine["value"] = value
        else: ops.append({"op": "item-set", "path": path, "match": spec, "before": arr[i], "value": value})
        arr[i] = value

def merge(base, template, path, ops):
    for key, t in template.items():
        p = path + [key]
        has = key in base
        if isinstance(t, (dict, list)):
            want = "an object" if isinstance(t, dict) else "an array"
            if not has:
                base[key] = {} if isinstance(t, dict) else []
                if not find_op(ops, ("mkobj", "mkarr"), p):
                    ops.append({"op": "mkobj" if isinstance(t, dict) else "mkarr", "path": p})
            elif kind(base[key]) != want:
                raise Refusal("%s is %s in the file, where Board needs %s" % (where(p), kind(base[key]), want))
            if isinstance(t, dict):
                merge(base[key], t, p, ops)
            else:
                for item in t:
                    merge_item(base[key], item, p, ops)
            continue
        mine = find_op(ops, ("add", "set"), p)
        if not has:
            base[key] = t
            if mine: mine["value"] = t
            else: ops.append({"op": "add", "path": p, "value": t})
        elif not same(base[key], t):
            if isinstance(base[key], (dict, list)):
                raise Refusal("%s is %s in the file, where Board writes %s" % (where(p), kind(base[key]), kind(t)))
            if mine: mine["value"] = t
            else: ops.append({"op": "set", "path": p, "before": base[key], "value": t})
            base[key] = t

def at(root, path):
    cur = root
    for k in path:
        if not isinstance(cur, dict) or k not in cur:
            return None, False
        cur = cur[k]
    return cur, True

def unmerge(root, ops, kept):
    for op in reversed(ops):
        if op["op"] in ("item", "item-set"):
            arr, found = at(root, op["path"])
            if not found or not isinstance(arr, list):
                continue
            i = find_item(arr, op.get("match"), op["value"])
            if i == -1:
                continue
            if not same(arr[i], op["value"]):
                kept.append(where(op["path"]) + (" item " + op["match"] if op.get("match") else " item"))
                continue
            if op["op"] == "item": del arr[i]
            else: arr[i] = op["before"]
            continue
        parent, found = at(root, op["path"][:-1])
        key = op["path"][-1]
        if not found or not isinstance(parent, dict) or key not in parent:
            continue
        v = parent[key]
        if op["op"] in ("mkobj", "mkarr"):
            if (op["op"] == "mkobj" and v == {}) or (op["op"] == "mkarr" and v == []):
                del parent[key]
        elif not same(v, op["value"]):
            kept.append(where(op["path"]))
        elif op["op"] == "add":
            del parent[key]
        else:
            parent[key] = op["before"]

def write(out, text, source):
    try:
        data = text.encode("utf-8")
    except UnicodeEncodeError:
        raise Refusal("it holds text that cannot be written back as UTF-8")
    mode = 0o600
    try:
        mode = os.stat(source).st_mode & 0o7777
    except OSError:
        pass
    fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    os.chmod(out, mode)

def engine(args):
    mode, path, out = args[0], args[1], args[2]
    text, root = load(path)
    if mode == "same":
        return "same" if canon(root) == canon(load(out)[1]) else "differ"
    if not isinstance(root, dict):
        raise Refusal("its top level is %s, not an object" % kind(root))
    start = canon(root)
    lines = []
    record_text = os.environ.get("BOARD_JSON_RECORD") or "-"
    if mode == "merge":
        prefix = "BOARD_JSON_VAR_"
        names = dict((k[len(prefix):], v) for k, v in os.environ.items() if k.startswith(prefix))
        template = substitute(json.loads(args[3]), names)
        if not isinstance(template, dict):
            raise Refusal("the template is not an object")
        record = {"ops": []} if record_text == "-" else json.loads(record_text)
        merge(root, template, [], record["ops"])
    elif mode == "drop":
        prefix = args[3].split(".")
        record = {"ops": []} if record_text == "-" else json.loads(record_text)
        under = [op for op in record["ops"] if op["path"][:len(prefix)] == prefix]
        rest = [op for op in record["ops"] if op["path"][:len(prefix)] != prefix]
        kept = []
        unmerge(root, under, kept)
        lines += ["kept " + k for k in kept]
        record = {"ops": rest}
    elif mode == "unmerge":
        record = json.loads(record_text)
        kept = []
        unmerge(root, record["ops"], kept)
        lines += ["kept " + k for k in kept]
    else:
        raise Refusal("unknown mode %s" % mode)
    changed = (text is None and mode != "drop") or canon(root) != start
    if changed and out != "-":
        write(out, json.dumps(root, indent=2, ensure_ascii=False) + "\n", path)
    status = "changed" if changed else "same"
    if mode in ("merge", "drop"):
        status += " " + json.dumps(record, separators=(",", ":"), ensure_ascii=False)
    lines.append(status)
    return "\n".join(lines)

try:
    answer = engine(sys.argv[1:])
except Refusal as e:
    answer = "error " + re.sub(r"[\r\n]+", " ", str(e))
except Exception as e:
    answer = "error the JSON tool failed: " + re.sub(r"[\r\n]+", " ", str(e))
sys.stdout.write(answer + "\n")'

# ---------------------------------------------------------------------------------- basics

say() { printf '%s\n' "$*"; }
warn() { printf 'board: %s\n' "$*" >&2; }
die() {
	printf 'board: %s\n' "$*" >&2
	exit 1
}
have() { command -v "$1" > /dev/null 2>&1; }

# A token is plain: letters, digits and . _ ~ + / = - (checked in the C locale).
plain_token() { (LC_ALL=C && case $1 in '' | *[!A-Za-z0-9._~+/=-]*) exit 1 ;; esac); }

# sh_quote STRING: STRING in single quotes, safe to paste into a shell command
sh_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

[ -n "${HOME:-}${BOARD_HOME:-}${MYBOARD_HOME:-}" ] || die "neither HOME nor BOARD_HOME is set, so there is nowhere to install"

# expand_home PATH: PATH with a leading ~ read as HOME
expand_home() {
	case $1 in
		'~') printf '%s' "$HOME" ;;
		'~/'*) printf '%s' "$HOME/${1#'~/'}" ;;
		*) printf '%s' "$1" ;;
	esac
}

# Board's folder is ~/.board. A MYBOARD_HOME that an install from before the rename was run with
# stays the folder while BOARD_HOME is unset, so that setup keeps its folder. OLD_HOME is where
# such an install kept its record, for migrate_legacy to take back.
MB_HOME=$(expand_home "${BOARD_HOME:-${MYBOARD_HOME:-$HOME/.board}}")
OLD_HOME=$(expand_home "${MYBOARD_HOME:-$HOME/.myboard}")
case $MB_HOME$OLD_HOME in
	*"$TAB"* | *"$NL"*) die "the Board folder $MB_HOME holds a tab or a newline, which its record cannot hold" ;;
esac
CREDENTIALS=$MB_HOME/credentials
# The credentials this run reads: Board's, or, before they exist, the old install's
CRED_FILE=$CREDENTIALS
[ -f "$CREDENTIALS" ] || [ ! -f "$OLD_HOME/credentials" ] || CRED_FILE=$OLD_HOME/credentials
HOOK=$MB_HOME/hook.sh
MANIFEST=$MB_HOME/installed
RUN_ID=$(date +%Y%m%d-%H%M%S)

ORIGIN=
ORIGIN_GIVEN=0
TOKEN=
TOKEN_FILE=
LOCAL=0
MARKETPLACE=
MARKETPLACE_GIVEN=0
CC_MARKETPLACE=
CX_MARKETPLACE=
CX_ROUTE=config
ONLY=
DRY_RUN=0
UNINSTALL=0
YES=0
ROWS=
NEXT=
FAILED=0
FAILED_APPS=
JSON_BACKEND=
SAFETY=-
PENDING=
ACT_KIND=
ACT_TARGET=
ACT_STARTED=0
ACT_DATA=
ACT_PREV=
RESTORE_FROM=
RESTORE_TO=
TTY_OPEN=0
ECHO_OFF=
board_origin=
board_token=
REPORTED=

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

# act_recorded APP KIND TARGET SAFETY DATA -- DESCRIPTION CMD...: act, for a command that changes an
# app (Claude Code, Codex, Hermes), with what it does recorded BEFORE it runs. A shell runs its
# trap for TERM or INT only once the command has ended, and by then the command may well have
# done its work, so recording it afterwards could leave it done and on no record, beyond the
# reach of --uninstall. The record goes back to what it was (the line it replaced, or none) when
# the interrupt comes before the command started, and when the command failed or was stopped
# and the app says its work is not there (act_landed): Ctrl-C reaches the whole process group,
# so the command may be stopped before it did anything, and one may do its work, then exit 1.
# A line whose command never finished is for --uninstall to find undone, which it takes as done
# (undo_line).
act_recorded() {
	ar_app=$1 ar_kind=$2 ar_target=$3 ar_safety=$4 ar_data=$5
	shift 6
	[ "$DRY_RUN" = 0 ] || {
		act "$@"
		return
	}
	ACT_PREV=
	if [ -n "$(record_get "$ar_kind" "$ar_target" 2)" ]; then
		ACT_PREV=$(record_get "$ar_kind" "$ar_target" 1)$TAB$(record_get "$ar_kind" "$ar_target" 4)$TAB$(record_get "$ar_kind" "$ar_target" 5)
	fi
	record "$ar_app" "$ar_kind" "$ar_target" "$ar_safety" "$ar_data" || return 1
	ACT_KIND=$ar_kind ACT_TARGET=$ar_target ACT_DATA=$ar_data ACT_STARTED=0
	say "  + $1"
	shift
	ACT_STARTED=1
	"$@" < /dev/null
	ar_status=$?
	if [ "$ar_status" -ne 0 ]; then
		if act_landed; then
			warn "the command failed, but its work is there, so it stays on record for --uninstall"
		else
			act_unrecord
		fi
	fi
	ACT_KIND= ACT_TARGET=
	return "$ar_status"
}

# act_landed: is the work of the command act_recorded runs (ACT_KIND, ACT_TARGET, ACT_DATA) there?
# Fails when it is not, or when the app could not say.
act_landed() {
	case $ACT_KIND in
		claude-plugin) app_has claude plugin "$ACT_TARGET" ;;
		claude-enabled) app_has claude on "$ACT_TARGET" ;;
		claude-marketplace) app_has claude marketplace "$ACT_TARGET" ;;
		codex-plugin) app_has codex plugin "$ACT_TARGET" ;;
		codex-marketplace) app_has codex marketplace "$ACT_TARGET" ;;
		hermes-mcp) [ "$(hermes_get "mcp_servers.$SERVER.url")" = "$(json_quote "$ACT_DATA")" ] ;;
		hermes-hook) hermes_hook_rows pre_llm_call | grep -q -x -F -- "$ACT_DATA" ;;
		hermes-tool-hook) hermes_hook_rows post_tool_call | grep -q -x -F -- "${ACT_DATA%%"$US"*}" ;;
		*) return 1 ;;
	esac
}

# act_unrecord: put the record line act_recorded wrote for ACT_KIND and ACT_TARGET back as it was
act_unrecord() {
	if [ -n "$ACT_PREV" ]; then
		record "${ACT_PREV%%"$TAB"*}" "$ACT_KIND" "$ACT_TARGET" "$(printf '%s' "$ACT_PREV" | cut -f 2)" "${ACT_PREV##*"$TAB"}"
	else
		record_drop "$ACT_KIND" "$ACT_TARGET"
	fi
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
	# A command stopped with the installer (Ctrl-C reaches the whole process group) may have done
	# nothing: its line goes unless the app says its work is there.
	if [ -n "$ACT_KIND" ]; then
		[ "$ACT_STARTED" = 1 ] && act_landed || act_unrecord
	fi
	if [ -n "$RESTORE_TO" ]; then
		if [ -n "$RESTORE_FROM" ]; then mv -f "$RESTORE_FROM" "$RESTORE_TO"; else rm -f "$RESTORE_TO"; fi
	fi
	printf '%s' "$PENDING" | while IFS= read -r op_path; do
		[ -z "$op_path" ] || rm -f "$op_path"
	done
	rm -f "$MANIFEST.tmp"
	printf '\nboard: interrupted; run it again to finish, or with --uninstall to take back what it recorded\n' >&2
	exit 130
}

# restore_set FROM TO: until restore_clear, an interrupt puts the copy FROM back as TO (with FROM
# empty, it removes TO, a file that was not there before). For a file edited, then checked with
# the app before it is recorded: an interrupt while the app runs would otherwise leave the edit
# in place and on no record.
restore_set() {
	RESTORE_FROM=$1
	RESTORE_TO=$2
}
restore_clear() {
	RESTORE_FROM=
	RESTORE_TO=
}

# guard_edit TARGET: before commit_file replaces TARGET, keep a copy of it (or note that it is
# new), so that until guard_done an interrupt puts it back: an edit that landed but is not yet on
# record would be beyond --uninstall (hooks left naming the hook.sh it deletes, say).
#   guard_landed  after commit_file: a safety copy it took just now goes too, if the edit does
#   guard_undo    put TARGET back now, as an interrupt would
#   guard_done    the record is written, or the edit put back: stop guarding
guard_edit() {
	GUARD_ORIG=$1.board-orig.$$
	GUARD_BEFORE=$(safety_of "$1")
	GUARD_SAFETY=
	if [ -e "$1" ]; then
		pending_add "$GUARD_ORIG"
		if ! cp -p "$1" "$GUARD_ORIG"; then
			rm -f "$GUARD_ORIG"
			pending_done "$GUARD_ORIG"
			return 1
		fi
		restore_set "$GUARD_ORIG" "$1"
	else
		restore_set "" "$1"
	fi
}
guard_landed() {
	[ "$SAFETY" = "$GUARD_BEFORE" ] || [ "$SAFETY" = - ] || {
		GUARD_SAFETY=$SAFETY
		pending_add "$SAFETY"
	}
}
guard_undo() {
	if [ -n "$RESTORE_FROM" ]; then mv -f "$RESTORE_FROM" "$RESTORE_TO"; else rm -f "$RESTORE_TO"; fi
	[ -z "$GUARD_SAFETY" ] || rm -f "$GUARD_SAFETY"
}
guard_done() {
	restore_clear
	rm -f "$GUARD_ORIG"
	pending_done "$GUARD_ORIG"
	[ -z "$GUARD_SAFETY" ] || pending_done "$GUARD_SAFETY"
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
#   codex-mcp CONFIG SAFETY URL<US>GAP   the board server it added to Codex's config.toml, and
#                                    what it put before it (codex_put_server); a line from before
#                                    GAP was recorded holds the URL alone, and only such a line
#                                    stands for a table of the URL alone
#   hermes-mcp CONFIG SAFETY URL, hermes-hook CONFIG SAFETY COMMAND (hooks.pre_llm_call),
#   hermes-tool-hook CONFIG SAFETY COMMAND<US>MATCHER (hooks.post_tool_call; an install from before
#                                    P4 recorded the COMMAND alone)  what it set in Hermes's
#                                    config.yaml with `hermes config set`
#   hermes-left CONFIG SAFETY CKSUM<US>EXISTED  the bytes Board last left config.yaml as (- before
#                                    its first set lands), and whether the file was there before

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

record_drop() { # KIND TARGET: take the line for KIND and TARGET out of the record
	[ "$DRY_RUN" = 1 ] || [ ! -f "$MANIFEST" ] && return 0
	pending_add "$MANIFEST.tmp"
	(umask 077 && K=$1 V=$2 awk -F "$TAB" '!($2 == ENVIRON["K"] && $3 == ENVIRON["V"])' "$MANIFEST" > "$MANIFEST.tmp") &&
		mv -f "$MANIFEST.tmp" "$MANIFEST"
	rd_status=$?
	pending_done "$MANIFEST.tmp"
	return "$rd_status"
}

# take_back KIND TARGET: take back now what the record's line for KIND and TARGET says this
# installer added, as --uninstall would, and drop the line; nothing to do when there is none
take_back() {
	[ -n "$(record_get "$1" "$2" 2)" ] || return 0
	undo_line "$(record_get "$1" "$2" 1)" "$1" "$2" "$(record_get "$1" "$2" 4)" "$(record_get "$1" "$2" 5)" &&
		record_drop "$1" "$2"
}

# ensure_dir DIR APP: create DIR if it is missing, and its missing parents, recording each one so
# --uninstall can remove them once empty. The Board folder is 0700.
ensure_dir() {
	[ -d "$1" ] && return 0
	ed_parent=$(dirname "$1")
	[ "$ed_parent" = "$1" ] || ensure_dir "$ed_parent" "$2" || return 1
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
# Board owns. A file there that is not exactly what Board last wrote gets a safety copy.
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
	wf_tmp=$wf_target.board-tmp.$$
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
	guard_edit "$wf_target" || {
		rm -f "$wf_tmp"
		pending_done "$wf_tmp"
		warn "could not write $1"
		return 1
	}
	commit_file "$wf_tmp" "$wf_target" "$wf_copy" || {
		guard_done
		warn "could not write $1"
		return 1
	}
	guard_landed
	if record "$3" file "$wf_target" "$SAFETY" "$(checksum "$wf_target")"; then
		guard_done
		say "  wrote $1"
		return 0
	fi
	guard_undo
	guard_done
	warn "could not record $1, so it is back as it was"
	return 1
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
# BOARD_JSON_BACKEND forces one. There is no jq dependency.
json_backend() {
	if [ -z "$JSON_BACKEND" ]; then
		case ${BOARD_JSON_BACKEND:-} in
			node | python3 | osascript) JSON_BACKEND=$BOARD_JSON_BACKEND ;;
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
			*) die "BOARD_JSON_BACKEND must be node, python3 or osascript" ;;
		esac
	fi
	printf '%s\n' "$JSON_BACKEND"
}

# json_engine MODE FILE OUT [TEMPLATE] RECORD [NAME=VALUE...]: the JSON editor's answer, one
# status line last. MODE is merge (with TEMPLATE) or unmerge. RECORD and the values can hold the
# token, so they reach the editor in its environment, never its argv, where ps would show them to
# anyone; a subshell keeps them out of everything else.
json_engine() {
	je_mode=$1
	je_file=$2
	je_out=$3
	shift 3
	je_template=-
	if [ "$je_mode" = merge ] || [ "$je_mode" = drop ]; then
		je_template=$1
		shift
	fi
	(
		export BOARD_JSON_RECORD="$1"
		shift
		for je_pair; do export "BOARD_JSON_VAR_$je_pair"; done
		case $JSON_BACKEND in
			node) exec node -e "$JSON_NODE" "$je_mode" "$je_file" "$je_out" "$je_template" < /dev/null 2> /dev/null ;;
			python3) exec python3 -c "$JSON_PYTHON" "$je_mode" "$je_file" "$je_out" "$je_template" < /dev/null 2> /dev/null ;;
			osascript) exec osascript -l JavaScript -e "$JSON_JXA" "$je_mode" "$je_file" "$je_out" "$je_template" < /dev/null 2> /dev/null ;;
		esac
	)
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
			"changed "*) say "  would: merge Board's settings into $mj_file" ;;
			"same "*) say "  $mj_file already has Board's settings" ;;
			*) warn "cannot edit $mj_file: $(engine_error "$mj_answer")" && return 1 ;;
		esac
		return 0
	fi
	[ "$mj_new" = 0 ] || ensure_dir "$(dirname "$mj_target")" "$mj_app" || return 1
	mj_tmp=$mj_target.board-tmp.$$
	pending_add "$mj_tmp"
	mj_answer=$(json_engine merge "$mj_target" "$mj_tmp" "$mj_template" "${mj_record:--}" "$@")
	case $mj_answer in
		"changed "*) ;;
		"same "*)
			rm -f "$mj_tmp"
			pending_done "$mj_tmp"
			say "  $mj_file already has Board's settings"
			return 0
			;;
		*)
			rm -f "$mj_tmp"
			pending_done "$mj_tmp"
			warn "cannot edit $mj_file: $(engine_error "$mj_answer")"
			return 1
			;;
	esac
	guard_edit "$mj_target" || {
		rm -f "$mj_tmp"
		pending_done "$mj_tmp"
		warn "could not write $mj_file"
		return 1
	}
	commit_file "$mj_tmp" "$mj_target" first || {
		guard_done
		warn "could not write $mj_file"
		return 1
	}
	guard_landed
	if { [ "$mj_new" = 0 ] || record "$mj_app" newfile "$mj_target"; } &&
		record "$mj_app" json "$mj_target" "$SAFETY" "${mj_answer#changed }"; then
		guard_done
		say "  merged Board's settings into $mj_file"
		return 0
	fi
	guard_undo
	guard_done
	[ "$mj_new" = 0 ] || record_drop newfile "$mj_target"
	warn "could not record the edit of $mj_file, so it is back as it was"
	return 1
}

# drop_json FILE PATH APP: take back what Board's record says it added under the dotted PATH in
# FILE (a setting Board no longer writes there), as --uninstall takes back the rest: what the
# person changed since stays, and nothing under PATH stays on record. Interrupt-safe as merge_json:
# the record changes with the file, or the file goes back as it was.
drop_json() {
	dj_target=$(resolve_path "$1") || {
		warn "cannot follow the link $1"
		return 1
	}
	dj_record=$(record_get json "$dj_target" 5)
	[ -n "$dj_record" ] && [ "$dj_record" != - ] && [ -f "$dj_target" ] || return 0
	json_backend > /dev/null || {
		warn "cannot edit $1: node, python3 or osascript is needed"
		return 1
	}
	dj_answer=$(json_engine drop "$dj_target" - "$2" "$dj_record")
	dj_last=$(printf '%s\n' "$dj_answer" | tail -n 1)
	case $dj_last in
		"changed "* | "same "*) ;;
		*)
			warn "cannot edit $1: $(engine_error "$dj_last")"
			return 1
			;;
	esac
	dj_rest=${dj_last#* }
	# Nothing under PATH on record: nothing to take back.
	[ "$dj_rest" != "$dj_record" ] || return 0
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take Board's $2 out of $1"
		return 0
	fi
	printf '%s\n' "$dj_answer" | while IFS= read -r dj_line; do
		case $dj_line in "kept "*) say "  kept ${dj_line#kept } in $1: it changed after install" ;; esac
	done
	case $dj_last in
		"same "*)
			# Gone from the file already: only the record changes.
			record "$3" json "$dj_target" "$(record_get json "$dj_target" 4)" "$dj_rest"
			return
			;;
	esac
	dj_tmp=$dj_target.board-tmp.$$
	pending_add "$dj_tmp"
	case $(json_engine drop "$dj_target" "$dj_tmp" "$2" "$dj_record" | tail -n 1) in
		"changed "*) ;;
		*)
			rm -f "$dj_tmp"
			pending_done "$dj_tmp"
			warn "cannot edit $1: the $JSON_BACKEND JSON tool failed"
			return 1
			;;
	esac
	guard_edit "$dj_target" || {
		rm -f "$dj_tmp"
		pending_done "$dj_tmp"
		warn "could not write $1"
		return 1
	}
	commit_file "$dj_tmp" "$dj_target" first || {
		guard_done
		warn "could not write $1"
		return 1
	}
	guard_landed
	if record "$3" json "$dj_target" "$SAFETY" "$dj_rest"; then
		guard_done
		say "  took Board's $2 out of $1"
		return 0
	fi
	guard_undo
	guard_done
	warn "could not record the edit of $1, so it is back as it was"
	return 1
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
		say "  would: write the Board block in $mb_file"
		return 0
	fi
	mb_new=0
	[ -e "$mb_target" ] || mb_new=1
	[ "$mb_new" = 0 ] || ensure_dir "$(dirname "$mb_target")" "$mb_app" || return 1
	mb_tmp=$mb_target.board-tmp.$$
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
		say "  $mb_file already has the Board block"
		return 0
	fi
	guard_edit "$mb_target" || {
		rm -f "$mb_tmp"
		pending_done "$mb_tmp"
		warn "could not write $mb_file"
		return 1
	}
	commit_file "$mb_tmp" "$mb_target" first || {
		guard_done
		warn "could not write $mb_file"
		return 1
	}
	guard_landed
	if { [ "$mb_new" = 0 ] || record "$mb_app" newfile "$mb_target"; } &&
		record "$mb_app" block "$mb_target" "$SAFETY" "$mb_start$US$mb_end"; then
		guard_done
		say "  wrote the Board block in $mb_file"
		return 0
	fi
	guard_undo
	guard_done
	[ "$mb_new" = 0 ] || record_drop newfile "$mb_target"
	warn "could not record the block in $mb_file, so it is back as it was"
	return 1
}

# hook_command EVENT CLIENT: the hook as one command line, for configs that take a string. It
# runs the same through a shell (Cursor, Gemini) and through shlex and a plain exec (Hermes), so a
# custom BOARD_HOME goes in with env, not as a shell assignment; /bin/sh then runs the hook, so
# a path with = in it is not taken for another assignment. Pass it to merge_json as a NAME=VALUE
# value, never inside the template's text.
hook_command() {
	if [ -n "${BOARD_HOME:-}${MYBOARD_HOME:-}" ]; then
		printf 'env BOARD_HOME=%s /bin/sh %s %s %s\n' "$(sh_quote "$MB_HOME")" "$(sh_quote "$HOOK")" "$1" "$2"
	else
		printf '%s %s %s\n' "$(sh_quote "$HOOK")" "$1" "$2"
	fi
}

# json_quote STRING: STRING as a JSON string. Fails on a control character, which no path or
# token Board writes may hold.
json_quote() {
	case $1 in *[[:cntrl:]]*) return 1 ;; esac
	printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

# hook_argv EVENT CLIENT: the hook as a JSON array template, for configs that take an argv
# (Codex). Give merge_json HOOK="$HOOK" and BOARD_HOME="$MB_HOME" for its placeholders.
hook_argv() {
	if [ -n "${BOARD_HOME:-}${MYBOARD_HOME:-}" ]; then
		printf '["env","BOARD_HOME={{BOARD_HOME}}","{{HOOK}}","%s","%s"]\n' "$1" "$2"
	else
		printf '["{{HOOK}}","%s","%s"]\n' "$1" "$2"
	fi
}

# install_skill DIR APP: write the Board skill to DIR/SKILL.md
install_skill() { write_file "$1/SKILL.md" 644 "$2" "$(emit_skill_md)"; }

# json_rows ARRAY FIELD...: one line per object of a JSON array on stdin, with those FIELDs of
# it, tab-separated. ARRAY is "" for an array at the top level, else the member of the top-level
# object that holds it. A FIELD names a scalar member, or a nested one as a.b; anything inside a
# nested array is skipped. A string is unescaped where that is safe in a line: \" \\ \/ and a
# printable ASCII \uXXXX; a control character or other \uXXXX keeps its escape.
json_rows() {
	jr_array=$1
	shift
	ARRAY=$jr_array FIELDS=$* awk '
		function hexval(h,   i, c, n) {
			n = 0; h = tolower(h)
			for (i = 1; i <= 4; i++) { c = index("0123456789abcdef", substr(h, i, 1)); if (!c) return -1; n = n * 16 + c - 1 }
			return n
		}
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
						if (ch == "\\") {
							e = substr(s, j + 1, 1)
							if (e == "\"" || e == "\\" || e == "/") { v = v e; j += 2; continue }
							if (e == "u" && (code = hexval(substr(s, j + 2, 4))) >= 32 && code < 127) { v = v sprintf("%c", code); j += 6; continue }
							v = v substr(s, j, 2); j += 2; continue
						}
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

# served_marketplace SOURCE: false only when SOURCE is another board's marketplace URL that
# answers 404, as a self-hosted board older than Board's plugins does for
# /plugin/board/marketplace.json; anything else is for Claude Code to try and report
served_marketplace() {
	case $1 in "$PLUGIN_ORIGIN"/*) return 0 ;; https://*) ;; *) return 0 ;; esac
	[ "$(curl -q -s -o /dev/null --connect-timeout 5 --max-time 10 -w '%{http_code}' "$1" 2> /dev/null)" != 404 ]
}

# market_names APP: the names of APP's (claude or codex) marketplaces, one a line; fails when
# APP could not say
market_names() {
	case $1 in
		claude) mn_json=$(claude_cli plugin marketplace list --json 2> /dev/null) || return 1 ;;
		codex) mn_json=$(codex_cli plugin marketplace list --json 2> /dev/null) || return 1 ;;
	esac
	case $1 in
		claude) printf '%s' "$mn_json" | json_rows '' name ;;
		codex) printf '%s' "$mn_json" | json_rows marketplaces name ;;
	esac
}

# market_added APP KIND BEFORE: did adding the marketplace source give APP one named
# MARKETPLACE_NAME? A git source of this repo does not: its root is the old install's marketplace,
# kept as it was for the old plugins. A marketplace the add brought in under another name, absent
# from BEFORE (market_names before the add, or US when APP could not say: then nothing is
# removed), is removed again, and the record line KIND (the add's) goes, so nothing is left that
# --uninstall would not take back.
market_added() {
	[ "$DRY_RUN" = 0 ] || return 0
	ma_now=$(market_names "$1") || return 0
	printf '%s\n' "$ma_now" | grep -q -x -F -- "$MARKETPLACE_NAME" && return 0
	[ "$3" = "$US" ] || printf '%s\n' "$ma_now" | while IFS= read -r ma_name; do
		[ -n "$ma_name" ] && ! printf '%s\n' "$3" | grep -q -x -F -- "$ma_name" || continue
		case $1 in
			claude) claude_cli plugin marketplace remove "$ma_name" --scope user > /dev/null 2>&1 ;;
			codex) codex_cli plugin marketplace remove "$ma_name" > /dev/null 2>&1 ;;
		esac
	done
	record_drop "$2" "$MARKETPLACE_NAME"
	return 1
}

install_claude_code() {
	cc_plugin=board
	cc_other=board-local
	if [ "$LOCAL" = 1 ]; then
		cc_plugin=board-local
		cc_other=board
	fi
	cc_id=$cc_plugin@$MARKETPLACE_NAME
	cc_source=${CC_MARKETPLACE:-$MARKETPLACE}
	cc_market=$(claude_cli plugin marketplace list --json 2> /dev/null | json_rows '' name source repo path url |
		N=$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["N"] { print; exit }')
	if [ -z "$cc_market" ] && ! served_marketplace "$cc_source"; then
		row claude-code yes "plugin $cc_id" "stopped: the board serves no Board plugin"
		next_step "$cc_source answers 404: that board is older than Board's plugins. Update it, or give --marketplace, then run this again."
		return 1
	fi
	if [ -z "$cc_market" ]; then
		cc_before=$(market_names claude) || cc_before=$US
		if ! act_recorded claude-code claude-marketplace "$MARKETPLACE_NAME" - - -- \
			"claude plugin marketplace add $cc_source --scope user" claude_cli plugin marketplace add "$cc_source" --scope user; then
			row claude-code yes "plugin $cc_id" "failed to add the marketplace"
			return 1
		fi
		if ! market_added claude claude-marketplace "$cc_before"; then
			row claude-code yes "plugin $cc_id" "stopped: no Board marketplace there"
			next_step "$cc_source holds no marketplace named $MARKETPLACE_NAME (a clone's root holds the old plugins). Give --marketplace <clone>/marketplaces/board, or leave --marketplace out."
			return 1
		fi
	elif same_marketplace "$cc_source" "$cc_market"; then
		act "claude plugin marketplace update $MARKETPLACE_NAME" claude_cli plugin marketplace update "$MARKETPLACE_NAME" ||
			warn "could not update the $MARKETPLACE_NAME marketplace; installing from what it has"
	else
		cc_from=$(printf '%s' "$cc_market" | awk -F "$TAB" '{ print ($3 != "" ? $3 : ($4 != "" ? $4 : $5)) }')
		row claude-code yes "plugin $cc_id" "stopped: another board marketplace"
		next_step "Claude Code already has a marketplace named $MARKETPLACE_NAME, from ${cc_from:-elsewhere}, not $cc_source. Use --marketplace ${cc_from:-<its source>}, or remove it: claude plugin marketplace remove $MARKETPLACE_NAME --scope user"
		return 1
	fi
	cc_plugins=$(claude_cli plugin list --json 2> /dev/null | json_rows '' id scope enabled)
	cc_state=$(printf '%s\n' "$cc_plugins" | ID=$cc_id awk -F "$TAB" '$1 == ENVIRON["ID"] && $2 == "user" { print ($3 == "false" ? "disabled" : "enabled"); exit }')
	case $cc_state in
		enabled)
			cc_result="already installed"
			# From the marketplace Board added, yet on no record: most likely put there by a run
			# of an installer from before act_recorded that was interrupted, so it goes on record,
			# for --uninstall to take back with the marketplace.
			if [ -z "$(record_get claude-plugin "$cc_id" 2)$(record_get claude-enabled "$cc_id" 2)" ] &&
				[ -n "$(record_get claude-marketplace "$MARKETPLACE_NAME" 2)" ]; then
				record claude-code claude-plugin "$cc_id" && say "  put $cc_id on record: it came from the marketplace Board added"
			fi
			;;
		disabled)
			act_recorded claude-code claude-enabled "$cc_id" - - -- \
				"claude plugin enable $cc_id --scope user" claude_cli plugin enable "$cc_id" --scope user || {
				row claude-code yes "plugin $cc_id" "failed to enable"
				return 1
			}
			cc_result="enabled: it was installed but disabled"
			[ "$DRY_RUN" = 0 ] || cc_result="would enable: it is disabled"
			;;
		*)
			act_recorded claude-code claude-plugin "$cc_id" - - -- \
				"claude plugin install $cc_id --scope user" claude_cli plugin install "$cc_id" --scope user || {
				row claude-code yes "plugin $cc_id" "failed to install"
				return 1
			}
			cc_result=installed
			[ "$DRY_RUN" = 0 ] || cc_result="would install"
			;;
	esac
	# The other variant, for the board before: what Board did to it (on record: installed it, or
	# turned it on) is taken back once this one is in; one of the person's is theirs to remove.
	cc_was=
	[ -z "$(record_get claude-enabled "$cc_other@$MARKETPLACE_NAME" 2)" ] || cc_was=claude-enabled
	[ -z "$(record_get claude-plugin "$cc_other@$MARKETPLACE_NAME" 2)" ] || cc_was=claude-plugin
	if [ -n "$cc_was" ]; then
		if take_back "$cc_was" "$cc_other@$MARKETPLACE_NAME"; then
			record_drop claude-enabled "$cc_other@$MARKETPLACE_NAME"
		else
			next_step "Claude Code still has $cc_other, which Board added for the board before, so every prompt would be captured twice: claude plugin uninstall $cc_other@$MARKETPLACE_NAME --scope user"
		fi
	elif printf '%s\n' "$cc_plugins" | ID=$cc_other@$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["ID"] && $3 != "false" { found = 1 } END { exit !found }'; then
		next_step "Claude Code also has $cc_other, so every prompt would be captured twice: claude plugin uninstall $cc_other@$MARKETPLACE_NAME --scope user"
	fi
	claude_allow_rules || cc_result="$cc_result; allow rules not renamed"
	claude_todo_tools || cc_result="$cc_result; to-do tools not turned on"
	if [ "$LOCAL" = 1 ]; then
		next_step "Claude Code: board-local reads the token in $CREDENTIALS, so there is no Authenticate step."
		[ -n "$TOKEN" ] || [ -f "$CREDENTIALS" ] || next_step "  ...but $CREDENTIALS does not exist yet: run this again with --token-file PATH."
	else
		next_step "In Claude Code: /mcp → plugin:board:board → Authenticate"
	fi
	row claude-code yes "plugin $cc_id" "$cc_result"
}

# ------------------------------------------------------------------------------------ Codex
# By default Codex is connected through its config (install_codex_config); with --marketplace, the
# Codex plugins in marketplaces/board/codex/, from the marketplace in its
# .agents/plugins/marketplace.json (Codex prefers it to .claude-plugin/marketplace.json, which
# lists the Claude plugins). Each carries the skill, the board MCP server and two mcp_tool hooks.
# Proven on 0.160.0 (docs/clients.md):
#   0.149.0  the first release that runs mcp_tool hooks (0.148.0 parses and skips them)
#   0.148.0  http_headers_helper, which board-local reads its token with
#   0.131.0  codex plugin add/list/remove; plugin hooks on by default
CODEX_MIN=0.149.0

# The board's tools Codex runs without asking (bugs/1088). Codex asks before each call of a tool
# whose annotations say destructive, or open-world, and `codex exec`, which never asks, refuses
# it: an agent there could file records but not edit them or move their cards. board_write, which
# edits a record and changes its status (a status patch), is approved with approval_mode
# "approve". board_move is not: it also deletes, moving a record or a whole container to .trash/,
# so Codex keeps asking before it. Neither are the open-world tools (uploads, board_file_delete,
# board_meeting_create, board_app_act). "approve" also stops interactive Codex from asking. The
# Codex plugins declare the same in their .mcp.json, and validate.mjs checks the two agree.
CODEX_APPROVED_TOOLS='board_write'

# codex_token_helper: how Codex reads the Mac app's token from the credentials file, for a board on this machine
# connected through config.toml: the same command as the board-local Codex plugin's
# http_headers_helper (validate.mjs checks the two agree). Codex runs it with sh -c and gives it
# no BOARD_HOME, so it reads ~/.board/credentials.
codex_token_helper() {
	cat <<'BOARD_TOKEN_HELPER'
t=$(tr -d '\r\n' 2>/dev/null < "$HOME/.board/credentials" | sed -n 's/.*"token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'); case $t in '' | *[!A-Za-z0-9._~+/=-]*) printf '{}' ;; *) printf '{"Authorization":"Bearer %s"}' "$t" ;; esac
BOARD_TOKEN_HELPER
}

detect_codex() { have codex; }

# codex_cli ARGS...: codex, run from / with no input, so a project's .codex/ is never read
codex_cli() { (cd / && codex "$@" < /dev/null); }

# version_lt A B: is the version A (x.y.z, maybe -pre) older than B? A pre-release comes before
# its release: 0.149.0-alpha.1 is older than 0.149.0.
version_lt() {
	awk -v a="$1" -v b="$2" 'BEGIN {
		pa = index(a, "-") > 0; pb = index(b, "-") > 0
		sub(/-.*/, "", a); sub(/-.*/, "", b)
		split(a, x, "."); split(b, y, ".")
		for (i = 1; i <= 3; i++) { if (x[i] + 0 < y[i] + 0) exit 0; if (x[i] + 0 > y[i] + 0) exit 1 }
		exit !(pa && !pb) }'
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
	cx_plugin=board
	cx_other=board-local
	if [ "$LOCAL" = 1 ]; then
		cx_plugin=board-local
		cx_other=board
	fi
	cx_id=$cx_plugin@$MARKETPLACE_NAME
	cx_version=$(codex_cli --version 2> /dev/null | awk 'NR == 1 { print $NF }')
	case $cx_version in
		[0-9]*.[0-9]*) ;;
		*) cx_version= ;;
	esac
	if [ -z "$cx_version" ] || version_lt "$cx_version" "$CODEX_MIN"; then
		row codex yes "plugin $cx_id" "needs Codex $CODEX_MIN+ (has ${cx_version:-an unknown version})"
		next_step "Codex ${cx_version:-(unknown version)} cannot run Board's plugin, which needs $CODEX_MIN or later: update it (brew upgrade codex if Homebrew installed it, else npm i -g @openai/codex), then run this again."
		return 1
	fi
	if [ "$CX_ROUTE" = config ]; then
		install_codex_config
		return
	fi
	cx_source=${CX_MARKETPLACE:-$MARKETPLACE}
	cx_market=$(codex_cli plugin marketplace list --json 2> /dev/null |
		json_rows marketplaces name marketplaceSource.sourceType marketplaceSource.source |
		N=$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["N"] { print; exit }')
	if [ -n "$cx_market" ] && ! codex_same_marketplace "$cx_source" "$cx_market"; then
		cx_from=$(printf '%s' "$cx_market" | cut -f 3)
		row codex yes "plugin $cx_id" "stopped: another board marketplace"
		next_step "Codex already has a marketplace named $MARKETPLACE_NAME, from ${cx_from:-elsewhere}, not $cx_source. Use --marketplace ${cx_from:-<its source>}, or remove it: codex plugin marketplace remove $MARKETPLACE_NAME"
		return 1
	fi
	# Before Codex writes config.toml for the plugin. Codex puts its new tables after the last
	# table there; were that still Board's, the person's comment above Board's table would be
	# left above Codex's once Board's went, and Codex removes the comments above a table with it.
	codex_config_takeback || {
		row codex yes "plugin $cx_id" "stopped: the board before is not all taken back"
		next_step "Codex still has part of what Board added to connect it without the plugin (see above), so the plugin is not added beside it, where two boards' hooks would fire. Fix what is said above, then run this again."
		return 1
	}
	# A board server that is not the plugin's would answer in its place: records would go to
	# that server, and the plugin's tool approvals would not apply.
	if [ "$CT_WOULD" = 0 ] && cx_shadow=$(codex_shadowed "$(resolve_path "${CODEX_HOME:-$HOME/.codex}/config.toml")" \
		"$(codex_cli plugin list --json 2> /dev/null | json_rows installed pluginId enabled)"); then
		row codex yes "plugin $cx_id" "stopped: another board MCP server"
		next_step "Codex already has an MCP server named board ($cx_shadow), which would answer in place of the plugin's: records would go there, without the plugin's tool approvals. Keep it, or remove it (codex mcp remove board) and run this again."
		return 1
	fi
	if [ -z "$cx_market" ]; then
		cx_before=$(market_names codex) || cx_before=$US
		act_recorded codex codex-marketplace "$MARKETPLACE_NAME" - - -- \
			"codex plugin marketplace add $cx_source" codex_cli plugin marketplace add "$cx_source" || {
			row codex yes "plugin $cx_id" "failed to add the marketplace"
			return 1
		}
		market_added codex codex-marketplace "$cx_before" || {
			row codex yes "plugin $cx_id" "stopped: no Board marketplace there"
			next_step "$cx_source holds no marketplace named $MARKETPLACE_NAME (a clone's root holds the old plugins). Give --marketplace <clone>/marketplaces/board."
			return 1
		}
	elif [ "$(printf '%s' "$cx_market" | cut -f 2)" = git ]; then
		# A local marketplace is read where it is; only a Git one has a snapshot to refresh.
		act "codex plugin marketplace upgrade $MARKETPLACE_NAME" codex_cli plugin marketplace upgrade "$MARKETPLACE_NAME" ||
			warn "could not upgrade the $MARKETPLACE_NAME marketplace; installing from what it has"
	fi
	cx_plugins=$(codex_cli plugin list --json 2> /dev/null | json_rows installed pluginId enabled)
	cx_state=$(printf '%s\n' "$cx_plugins" | ID=$cx_id awk -F "$TAB" '$1 == ENVIRON["ID"] { print ($2 == "false" ? "off" : "on"); exit }')
	case $cx_state in
		on)
			cx_result="already installed"
			# As for Claude Code: from the marketplace Board added, and on no record.
			if [ -z "$(record_get codex-plugin "$cx_id" 2)" ] && [ -n "$(record_get codex-marketplace "$MARKETPLACE_NAME" 2)" ]; then
				record codex codex-plugin "$cx_id" && say "  put $cx_id on record: it came from the marketplace Board added"
			fi
			;;
		off)
			# Turning it back on (codex plugin add does) could not be undone: Codex has no
			# disable command. The person turned it off, so it stays off.
			cx_result="installed but turned off: left so"
			next_step "Codex has $cx_id turned off; to turn it on: codex plugin add $cx_id"
			;;
		*)
			act_recorded codex codex-plugin "$cx_id" - - -- "codex plugin add $cx_id" codex_cli plugin add "$cx_id" || {
				row codex yes "plugin $cx_id" "failed to install"
				return 1
			}
			cx_result=installed
			[ "$DRY_RUN" = 0 ] || cx_result="would install"
			;;
	esac
	# The other variant, for the board before: Board's own (on record) makes way once this one is
	# in; one of the person's is theirs to remove. A plugin left off is left alone, other and all.
	if [ "$cx_state" != off ] && [ -n "$(record_get codex-plugin "$cx_other@$MARKETPLACE_NAME" 2)" ]; then
		take_back codex-plugin "$cx_other@$MARKETPLACE_NAME" ||
			next_step "Codex still has $cx_other, which Board added for the board before, so every prompt would be captured twice: codex plugin remove $cx_other@$MARKETPLACE_NAME"
	elif printf '%s\n' "$cx_plugins" | ID=$cx_other@$MARKETPLACE_NAME awk -F "$TAB" '$1 == ENVIRON["ID"] && $2 != "false" { found = 1 } END { exit !found }'; then
		next_step "Codex also has $cx_other, so every prompt would be captured twice: codex plugin remove $cx_other@$MARKETPLACE_NAME"
	fi
	if [ "$LOCAL" = 1 ]; then
		next_step "Codex: board-local reads the token in ~/.board/credentials, so there is no sign-in step."
		[ "$MB_HOME" = "$HOME/.board" ] ||
			next_step "  ...but Codex gives its MCP helper no BOARD_HOME, so it reads ~/.board/credentials, not $CREDENTIALS."
	else
		next_step "Codex: sign in to the board once: codex mcp login board"
	fi
	codex_approval_step
	row codex yes "plugin $cx_id" "$cx_result"
}

codex_approval_step() {
	next_step "Approve Board's hooks once in Codex: start codex and choose \"Trust all and continue\" when it says \"Hooks need review\" (or trust them in /hooks). Codex runs no hook until you do, codex exec never asks, and Board does not approve them for you."
}

# codex_mcp_url: the url of the MCP server Codex calls board, or nothing when it has none. A
# plugin's server counts: Codex lists it under the same name.
codex_mcp_url() {
	cm_json=$(codex_cli mcp get "$SERVER" --json 2> /dev/null) || return 0
	printf '[%s]' "$cm_json" | json_rows '' transport.url
}

# codex_loads: can Codex still read its config? (codex mcp list fails when config.toml does not
# parse; with no board server, codex mcp get fails either way)
codex_loads() { codex_cli mcp list --json > /dev/null 2>&1; }

# codex_table URL: the [mcp_servers.board] table Board writes into config.toml for URL
codex_table() {
	printf '[mcp_servers.%s]\n' "$SERVER"
	codex_settings "$1"
}

# codex_settings URL: the settings of that table, one a line. x-board-client tells the board this
# is a Board install, so it answers in Board's words. A board on this machine gets the token
# from the credentials file through http_headers_helper, the way the board-local plugin does;
# a hosted one signs in with OAuth (codex mcp login board). A legacy table (SERVER myboard, being
# taken back) was written with neither.
codex_settings() {
	printf 'url = "%s"\n' "$1"
	if [ "$SERVER" = board ]; then
		printf 'http_headers.x-board-client = "%s"\n' "$CLIENT_VERSION"
		case $1 in "$LOCAL_ORIGIN"/*) printf 'http_headers_helper = %s\n' "$(toml_quote "$(codex_token_helper)")" ;; esac
	fi
	[ "${2:-}" = url ] || for ct_tool in $CODEX_APPROVED_TOOLS; do
		printf 'tools.%s.approval_mode = "approve"\n' "$ct_tool"
	done
}

# toml_quote STRING: STRING as a TOML basic string
toml_quote() { printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }

# codex_server MODE CONFIG [GAP]: the board MCP server's lines in CONFIG, Codex's config.toml:
# every [mcp_servers.board] or [mcp_servers.board.<…>] header, and each line under one that
# is neither blank nor a comment.
#   lines  print those lines
#   pairs  print each setting among them as NAME = VALUE, NAME from mcp_servers.board down and
#          the blanks around = and the dots cut, one a line, sorted: what codex_holds compares,
#          the same however Codex has written the table out (as a sub-table, in another order)
#   drop   print CONFIG without them. The blank and comment lines among them stay: they may be the
#          person's, and they are nothing to TOML. GAP is what codex_put_server put before the
#          table: 1 a blank line, which goes too when it is still there; 2 also the line end it
#          gave a last line that had none, which goes when nothing is left after that line; 0
#          nothing. Only for a table codex_holds says is all Board's.
# Text, not `codex mcp remove`: Codex rewrites config.toml with toml_edit, which counts the blank
# and comment lines before a table as part of it, so removing the table took the person's
# comments above it, and it writes every other MCP server's table out again from its parsed
# config (core/src/config/edit.rs, replace_mcp_servers). A line is a header when its first
# character but blanks is [. Exits 3, printing nothing, when CONFIG has no [mcp_servers.board].
codex_server() {
	cs_endnl=1
	[ ! -s "$2" ] || [ -z "$(tail -c 1 "$2")" ] || cs_endnl=0
	MODE=$1 GAP=${3:-0} ENDNL=$cs_endnl awk '
		function trim(t) { sub(/^[ \t]+/, "", t); sub(/[ \t\r]+$/, "", t); return t }
		{ line[NR] = $0 }
		END {
			blank = "^[ \t\r]*(#.*)?$"
			for (i = 1; i <= NR; i++) {
				l = line[i]
				if (l ~ /^[ \t]*\[/) {
					inside = (l ~ /^[ \t]*\[\[?[ \t]*mcp_servers[ \t]*\.[ \t]*'"$SERVER"'[ \t]*[].]/)
					if (inside) {
						sub_ = l
						sub(/^[ \t]*\[\[?[ \t]*mcp_servers[ \t]*\.[ \t]*'"$SERVER"'[ \t]*/, "", sub_)
						sub(/\].*$/, "", sub_)
						gsub(/[ \t]/, "", sub_)
						sub(/^\./, "", sub_)
					}
				}
				if (inside && l !~ blank) {
					cut[i] = 1
					if (!table && l ~ /^[ \t]*\[[ \t]*mcp_servers[ \t]*\.[ \t]*'"$SERVER"'[ \t]*\]/) table = i
					if (l !~ /^[ \t]*\[/) {
						eq = index(l, "=")
						name = eq ? trim(substr(l, 1, eq - 1)) : trim(l)
						gsub(/[ \t]*\.[ \t]*/, ".", name)
						pair[++pairs] = (sub_ != "" ? sub_ "." : "") name " = " (eq ? trim(substr(l, eq + 1)) : "")
					}
				}
			}
			if (!table) exit 3
			if (ENVIRON["MODE"] == "lines") {
				for (i = 1; i <= NR; i++) if (cut[i]) print line[i]
				exit 0
			}
			if (ENVIRON["MODE"] == "pairs") {
				for (i = 2; i <= pairs; i++) for (j = i; j > 1 && pair[j - 1] > pair[j]; j--) { t = pair[j]; pair[j] = pair[j - 1]; pair[j - 1] = t }
				for (i = 1; i <= pairs; i++) print pair[i]
				exit 0
			}
			gap = ENVIRON["GAP"] + 0
			if (gap >= 1 && table > 1 && line[table - 1] == "") { cut[table - 1] = 1; sep = table - 1 }
			for (i = 1; i <= NR; i++) if (!cut[i]) last = i
			for (i = 1; i <= last; i++) {
				if (cut[i]) continue
				end = "\n"
				if (i == last && ((i == NR && ENVIRON["ENDNL"] == 0) || (gap == 2 && sep && i == sep - 1))) end = ""
				printf "%s%s", line[i], end
			}
		}' "$2"
}

# codex_pairs URL [url]: the settings Board writes for URL, as `codex_server pairs` prints them;
# with "url", those of its table before bugs/1088, the url alone
codex_pairs() {
	codex_settings "$@" | awk '{ pair[NR] = $0 } END { for (i = 2; i <= NR; i++) for (j = i; j > 1 && pair[j - 1] > pair[j]; j--) { t = pair[j]; pair[j] = pair[j - 1]; pair[j - 1] = t }; for (i = 1; i <= NR; i++) print pair[i] }'
}

# codex_holds CONFIG URL [old | within]: does CONFIG's [mcp_servers.board] hold exactly the
# settings Board writes for URL, however Codex has written them out, and nothing else but blank
# and comment lines?
#   old     either those or the url alone, the table of an installer from before bugs/1088 (whose
#           record line has no <US>GAP: every line with one was written with the approval)
#   within  only settings Board writes for URL, maybe not all of them: a line the person took
#           out leaves the rest Board's, to take out
# A setting the person added or changed makes it theirs too, and Board then neither rewrites
# it nor takes it out; one they took out is theirs to have taken out, so it is not put back.
codex_holds() {
	ch_has=$(codex_server pairs "$1") || return 1
	ch_want=$(codex_pairs "$2")
	[ "$ch_has" = "$ch_want" ] && return 0
	case ${3:-} in
		old) [ "$ch_has" = "$(codex_pairs "$2" url)" ] ;;
		within)
			printf '%s\n' "$ch_has" | while IFS= read -r ch_pair; do
				printf '%s\n' "$ch_want" | grep -q -x -F -- "$ch_pair" || exit 1
			done
			;;
		*) return 1 ;;
	esac
}

# codex_put_server CONFIG URL RECORD: make Board's board server in CONFIG the one at URL,
# with CODEX_APPROVED_TOOLS approved. The table is appended after a blank line. With RECORD (its
# codex-mcp line), the table Board wrote before, which codex_holds has said is all Board's, is
# taken out first, so one board's server is ever there. It is kept only if Codex then reads it
# back at URL, so a config.toml Codex could no longer load is put back byte for byte.
codex_put_server() {
	cp_file=$1
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: put [mcp_servers.$SERVER] (url $2) in $cp_file"
		return 0
	fi
	cp_new=0
	[ -e "$cp_file" ] || cp_new=1
	[ "$cp_new" = 0 ] || ensure_dir "$(dirname "$cp_file")" codex || return 1
	cp_tmp=$cp_file.board-tmp.$$
	cp_orig=$cp_file.board-orig.$$
	pending_add "$cp_tmp"
	pending_add "$cp_orig"
	cp_gap=0
	cp_old=
	case $3 in *"$US"*) cp_old=${3#*"$US"} ;; ?*) cp_old=1 ;; esac
	if ! {
		if [ "$cp_new" = 1 ]; then
			(umask 077 && : > "$cp_tmp")
		else
			cp -p "$cp_file" "$cp_orig" && cp -p "$cp_file" "$cp_tmp" &&
				if [ -n "$cp_old" ]; then codex_server drop "$cp_file" "$cp_old" > "$cp_tmp"; fi
		fi && {
			if [ -s "$cp_tmp" ]; then
				cp_gap=1
				[ -z "$(tail -c 1 "$cp_tmp")" ] || cp_gap=2
			fi
			case $cp_gap in 1) printf '\n' ;; 2) printf '\n\n' ;; esac
			codex_table "$2"
		} >> "$cp_tmp"
	}; then
		rm -f "$cp_tmp" "$cp_orig"
		pending_done "$cp_tmp"
		pending_done "$cp_orig"
		warn "could not write $cp_file"
		return 1
	fi
	cp_before=$(safety_of "$cp_file")
	if [ "$cp_new" = 1 ]; then restore_set "" "$cp_file"; else restore_set "$cp_orig" "$cp_file"; fi
	commit_file "$cp_tmp" "$cp_file" first || {
		restore_clear
		rm -f "$cp_orig"
		pending_done "$cp_orig"
		warn "could not write $cp_file"
		return 1
	}
	# A safety copy taken just now goes as well if the file is put back.
	[ "$SAFETY" = "$cp_before" ] || [ "$SAFETY" = - ] || pending_add "$SAFETY"
	if [ "$(codex_mcp_url)" = "$2" ]; then
		if { [ "$cp_new" = 0 ] || record codex newfile "$cp_file"; } && record codex codex-mcp "$cp_file" "$SAFETY" "$2$US$cp_gap"; then
			restore_clear
			rm -f "$cp_orig"
			pending_done "$cp_orig"
			[ "$SAFETY" = "$cp_before" ] || pending_done "$SAFETY"
			say "  put [mcp_servers.$SERVER] (url $2) in $cp_file"
			return 0
		fi
		cp_why="Board could not record it"
	else
		cp_why="Codex could not read it with Board's [mcp_servers.$SERVER] in it"
	fi
	if [ "$cp_new" = 1 ]; then rm -f "$cp_file"; else mv -f "$cp_orig" "$cp_file"; fi
	restore_clear
	pending_done "$cp_orig"
	# The file is as it was, so a safety copy taken of it just now is not needed.
	if [ "$SAFETY" != "$cp_before" ] && [ "$SAFETY" != - ]; then
		rm -f "$SAFETY"
		pending_done "$SAFETY"
	fi
	warn "$cp_why, so $cp_file is back as it was"
	return 1
}

# codex_drop_server CONFIG GAP URL: take Board's board server, at URL, out of CONFIG
# (codex_server drop), keeping the result only if Codex still reads it and no longer has a
# board server at URL; else CONFIG is put back as it was
codex_drop_server() {
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take [mcp_servers.$SERVER] out of $1"
		return 0
	fi
	cd_tmp=$1.board-tmp.$$
	cd_orig=$1.board-orig.$$
	pending_add "$cd_tmp"
	pending_add "$cd_orig"
	cp -p "$1" "$cd_orig" && cp -p "$1" "$cd_tmp" && codex_server drop "$1" "$2" > "$cd_tmp"
	cd_status=$?
	[ "$cd_status" -ne 0 ] || restore_set "$cd_orig" "$1"
	if [ "$cd_status" -eq 0 ] && mv -f "$cd_tmp" "$1"; then
		pending_done "$cd_tmp"
		if codex_loads && [ -z "$(codex_server lines "$1")" ] && [ "$(codex_mcp_url)" != "$3" ]; then
			restore_clear
			rm -f "$cd_orig"
			pending_done "$cd_orig"
			say "  took [mcp_servers.$SERVER] out of $1"
			return 0
		fi
		mv -f "$cd_orig" "$1"
		restore_clear
		pending_done "$cd_orig"
		warn "Codex could not read $1 with Board's [mcp_servers.$SERVER] taken out, so it is back as it was; take the table out by hand"
		return 1
	fi
	restore_clear
	rm -f "$cd_tmp" "$cd_orig"
	pending_done "$cd_tmp"
	pending_done "$cd_orig"
	if [ "$cd_status" -eq 3 ]; then
		warn "Codex reads a $SERVER MCP server that is not an [mcp_servers.$SERVER] table in $1, so it stays; take it out by hand"
	else
		warn "could not write $1"
	fi
	return 1
}

# Codex without its plugin, the default (plugin_routes: Codex adds a marketplace only from git or
# a folder, and every repo is private): the board server in config.toml, the plugin's hooks in
# hooks.json, and the skill in ~/.agents/skills,
# where Codex reads a person's skills. `codex mcp add --url` would write the same table, but on a
# board that offers OAuth it then opens a browser and waits up to 300 s for a sign-in
# (cli/src/mcp_cmd.rs), which would stall an install an agent runs. So the table is written
# here, checked with `codex mcp get` before and after, and taken back line by line
# (codex_server). A table holding a setting Board did not write is the person's as well:
# Board then neither rewrites it nor takes it out (codex_holds).
install_codex_config() {
	cg_action="mcp board, no plugin"
	cg_home=${CODEX_HOME:-$HOME/.codex}
	cg_config=$(resolve_path "$cg_home/config.toml") || return 1
	cg_url=$board_origin/api/mcp
	# Board's plugin, for the board it names, would answer as board too, and capture twice.
	if codex_cli plugin list --json 2> /dev/null | json_rows installed pluginId enabled |
		awk -F "$TAB" '($1 == "board@board" || $1 == "board-local@board") && $2 != "false" { found = 1 } END { exit !found }'; then
		row codex yes "$cg_action" "stopped: Board's plugin is installed"
		next_step "Codex has Board's plugin, which names $PLUGIN_ORIGIN or the Mac app, not $board_origin: remove it (codex plugin remove board@board, or board-local@board) and run this again."
		return 1
	fi
	if ! codex_loads; then
		row codex yes "$cg_action" "stopped: Codex cannot read its config"
		next_step "Codex cannot read $cg_config now (codex mcp list fails), so Board changes nothing in it: fix it, then run this again."
		return 1
	fi
	cg_has=$(codex_mcp_url)
	cg_record=$(record_get codex-mcp "$cg_config" 5)
	cg_mine=${cg_record%%"$US"*}
	cg_form=
	case $cg_record in *"$US"*) ;; ?*) cg_form=old ;; esac
	cg_result=connected
	if [ -n "$cg_has" ] && [ "$cg_has" != "$cg_mine" ]; then
		if [ "$cg_has" != "$cg_url" ]; then
			row codex yes "$cg_action" "stopped: another board MCP server"
			next_step "Codex already has an MCP server named board ($cg_has), not Board's. Keep it, or remove it (codex mcp remove board) and run this again."
			return 1
		fi
		say "  Codex already has the board's MCP server"
		cg_result="already connected"
	elif [ -n "$cg_has" ] && codex_holds "$cg_config" "$cg_url"; then
		say "  Codex already has the board's MCP server"
		cg_result="already connected"
	elif [ -n "$cg_has" ] && codex_holds "$cg_config" "$cg_mine" "$cg_form"; then
		# Exactly what Board wrote, for another board or before bugs/1088: one table for this
		# board takes its place.
		codex_put_server "$cg_config" "$cg_url" "$cg_record" || {
			row codex yes "$cg_action" "failed to add the MCP server"
			return 1
		}
	elif [ -n "$cg_has" ]; then
		say "  Codex's [mcp_servers.$SERVER] in $cg_config is not as Board wrote it (a setting added, changed or taken out), so Board leaves it as it is"
		if [ "$cg_mine" != "$cg_url" ]; then
			row codex yes "$cg_action" "stopped: Board's server was changed"
			next_step "$(codex_edited_note "$cg_config" "$cg_mine" "$cg_url")"
			return 1
		fi
		cg_result="already connected, as you changed it"
	else
		codex_put_server "$cg_config" "$cg_url" "" || {
			row codex yes "$cg_action" "failed to add the MCP server"
			return 1
		}
	fi
	# The plugin's hooks; the Mac app's board, which reads the files Codex writes, also gets
	# board-local's apply_patch one.
	cg_hooks='{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"mcp_tool","server":"board","tool":"board_capture","input":{"prompt":"${prompt}","session_id":"${session_id}","cwd":"${cwd}","client":"codex"},"timeout":15}]}],"Stop":[{"hooks":[{"type":"mcp_tool","server":"board","tool":"board_stop","input":{"session_id":"${session_id}","stop_hook_active":"${stop_hook_active}","client":"codex"},"timeout":15}]}]}}'
	board_on_this_machine && cg_hooks='{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"mcp_tool","server":"board","tool":"board_capture","input":{"prompt":"${prompt}","session_id":"${session_id}","cwd":"${cwd}","client":"codex"},"timeout":15}]}],"PostToolUse":[{"matcher":"apply_patch","hooks":[{"type":"mcp_tool","server":"board","tool":"board_tool","input":{"tool":"${tool_name}","patch":"${tool_input.command}","session_id":"${session_id}","cwd":"${cwd}","client":"codex"},"timeout":5}]}],"Stop":[{"hooks":[{"type":"mcp_tool","server":"board","tool":"board_stop","input":{"session_id":"${session_id}","stop_hook_active":"${stop_hook_active}","client":"codex"},"timeout":15}]}]}}'
	merge_json "$cg_home/hooks.json" "$cg_hooks" codex || return 1
	install_skill "$HOME/.agents/skills/board" codex || return 1
	[ "$DRY_RUN" = 0 ] || cg_result="would connect"
	next_step "Codex: Board is connected through Codex's own config, with no plugin: the board MCP server in $cg_config, its hooks in $cg_home/hooks.json and the skill in ~/.agents/skills/board."
	if board_on_this_machine; then
		next_step "Codex: the board server reads the token in ~/.board/credentials, so there is no sign-in step."
	else
		next_step "Codex: sign in to the board once: codex mcp login board"
	fi
	codex_approval_step
	row codex yes "$cg_action" "$cg_result"
}

codex_edited_note() { # CONFIG MINE URL
	printf '%s\n' "Codex's board server in $1 is the one Board added for $2, changed since (a setting added, changed or taken out), so it is not replaced by one for $3: take [mcp_servers.$SERVER] out of $1 by hand, then run this again."
}

# codex_preflight: refuse, before anything changes, the switch install_codex_config would stop at
# (Codex's board server is Board's for another board, changed since by the person). Stopping
# only there would leave the credentials file, which hook.sh reads, naming the new board while
# Codex still answers from the old one.
codex_preflight() {
	[ "$CX_ROUTE" = config ] && selected codex && detect_codex || return 0
	cf_config=$(resolve_path "${CODEX_HOME:-$HOME/.codex}/config.toml") || return 0
	cf_record=$(record_get codex-mcp "$cf_config" 5)
	cf_mine=${cf_record%%"$US"*}
	[ -n "$cf_mine" ] && [ "$cf_mine" != "$board_origin/api/mcp" ] && [ "$(codex_mcp_url)" = "$cf_mine" ] || return 0
	cf_form=
	case $cf_record in *"$US"*) ;; *) cf_form=old ;; esac
	codex_holds "$cf_config" "$cf_mine" "$cf_form" ||
		die "nothing was changed. $(codex_edited_note "$cf_config" "$cf_mine" "$board_origin/api/mcp")"
}

# codex_config_takeback: before Codex gets Board's plugin, take back what install_codex_config
# added for a board connected without it: its board server in config.toml would take the place
# of the plugin's (a config.toml server wins over a plugin's of the same name:
# codex-mcp/src/catalog.rs), and its two hooks would fire beside the plugin's two. Any one of its
# three record lines (the server, the hooks, the skill) calls for it. The server's line goes last,
# once the hooks and the skill are out too, so a takeback that stops half way is taken up again by
# the next run instead of being skipped. CT_WOULD is 1 when a dry run would take something back.
codex_config_takeback() {
	CT_WOULD=0
	ct_home=${CODEX_HOME:-$HOME/.codex}
	ct_config=$(resolve_path "$ct_home/config.toml") || return 1
	ct_hooks=$(resolve_path "$ct_home/hooks.json") || return 1
	ct_skill=$(resolve_path "$HOME/.agents/skills/board/SKILL.md") || return 1
	ct_mcp=$(record_get codex-mcp "$ct_config" 2)
	[ -n "$ct_mcp$(record_get json "$ct_hooks" 2)$(record_get file "$ct_skill" 2)" ] || return 0
	ct_was=$(record_get codex-mcp "$ct_config" 5)
	ct_was=${ct_was%%"$US"*}
	ct_was=${ct_was:-the board before}
	if [ "$DRY_RUN" = 1 ]; then
		CT_WOULD=1
		say "  would: take back what Board added to connect Codex to $ct_was without the plugin: the board server in $ct_config, its two hooks in $ct_hooks and the skill in $ct_skill"
		return 0
	fi
	say "  taking back what Board added to connect Codex to $ct_was without the plugin"
	if [ -n "$ct_mcp" ]; then
		undo_line codex codex-mcp "$ct_config" "$(record_get codex-mcp "$ct_config" 4)" "$(record_get codex-mcp "$ct_config" 5)" || return 1
	fi
	take_back json "$ct_hooks" && take_back newfile "$ct_hooks" && take_back file "$ct_skill" || return 1
	[ -z "$ct_mcp" ] || record_drop codex-mcp "$ct_config"
}

# codex_shadowed CONFIG PLUGINS: is there an MCP server named board that is not one of Board's
# plugins, which would answer in the plugin's place? One in CONFIG always would; and while
# PLUGINS (codex plugin list rows) has neither Board plugin on, any board server Codex lists
# is another. Prints its url.
codex_shadowed() {
	cs_url=$(codex_mcp_url)
	[ -n "$cs_url" ] || return 1
	if codex_server lines "$1" > /dev/null ||
		! printf '%s\n' "$2" | awk -F "$TAB" '($1 == "board@board" || $1 == "board-local@board") && $2 != "false" { found = 1 } END { exit !found }'; then
		printf '%s\n' "$cs_url"
		return 0
	fi
	return 1
}

undo_codex_mcp() { # CONFIG SAFETY URL<US>GAP: the board server Board added to Codex's config.toml
	need_codex "the $SERVER MCP server in $1" || return 1
	uc_now=$(resolve_path "${CODEX_HOME:-$HOME/.codex}/config.toml") || return 1
	if [ "$uc_now" != "$1" ]; then
		warn "Codex now reads $uc_now, not $1, so the $SERVER MCP server in $1 stays; take it out by hand"
		return 1
	fi
	if ! codex_loads; then
		warn "Codex cannot read $1 now, so the $SERVER MCP server in it stays; take it out by hand"
		return 1
	fi
	uc_url=${3%%"$US"*}
	uc_gap=1
	case $3 in *"$US"*) uc_gap=${3#*"$US"} ;; esac
	uc_has=$(codex_mcp_url)
	if [ -z "$uc_has" ]; then
		say "  the $SERVER MCP server was already gone from $1"
	elif [ "$uc_has" = "$uc_url" ]; then
		if ! codex_holds "$1" "$uc_url" within; then
			warn "kept [mcp_servers.$SERVER] in $1: it holds settings Board did not write, and Board takes out no line it cannot tell is its own; take the table out by hand"
			return 1
		fi
		codex_drop_server "$1" "$uc_gap" "$uc_url" || return 1
	else
		say "  kept the $SERVER MCP server in $1: it changed after install"
	fi
	report_safety "$2"
}

need_codex() { have codex || warn "codex is not on PATH, so $1 stays"; }

# ----------------------------------------------------------------------------------- Hermes
# Hermes (0.20.4) reads MCP servers and shell hooks from config.yaml, and rewrites that file whole
# whenever it saves one (yaml.dump: comments go, so marker lines would too). Board therefore
# edits it only through Hermes's own `hermes config set/unset`, one key at a time, and finds its
# entries again by what they hold. `hermes config get` expands ${VAR} references, so nothing read
# back is ever written back: a hooks.pre_llm_call or hooks.post_tool_call list that already exists
# is left to the person. The second hook runs after Hermes's todo tool, so the board sees the
# to-do list, and for a board on this machine after write_file and patch too (HERMES_TOOLS), so it
# sees what the agent wrote; a hosted board cannot read the files (board_on_this_machine).
# The token goes in Hermes's .env as MCP_BOARD_API_KEY, the name `hermes mcp add --auth header`
# gives it, between marker lines (Hermes keeps comment lines in .env). Hermes asks the person once
# before it runs a new shell hook; Board leaves that question to them.
HERMES_KEY=MCP_BOARD_API_KEY
HERMES_TOOLS='write_file|patch|todo'
HERMES_TODO_TOOLS='todo'

# hermes_tools: the tools Board's post_tool_call hook runs after, for this board
hermes_tools() { if board_on_this_machine; then printf '%s\n' "$HERMES_TOOLS"; else printf '%s\n' "$HERMES_TODO_TOOLS"; fi; }

detect_hermes() { have hermes; }
need_hermes() { have hermes || warn "hermes is not on PATH, so $1 stays"; }

# hermes_cli ARGS...: hermes, run from / with no input
hermes_cli() { (cd / && hermes "$@" < /dev/null); }

# hermes_get KEY: the JSON of KEY in Hermes's config, or nothing when it is not set
hermes_get() { hermes_cli config get --json "$1" 2> /dev/null; }
hermes_quiet() { hermes_cli "$@" > /dev/null; }

# hermes_safety CONFIG: before Hermes first rewrites CONFIG for Board, keep a safety copy; SAFETY
# is then the copy kept for CONFIG
hermes_safety() {
	SAFETY=$(safety_of "$1")
	# A config.yaml Hermes made for Board holds only Board's settings: nothing of the person's to keep.
	hs_left=$(record_get hermes-left "$1" 5)
	[ "${hs_left#*"$US"}" != no ] || return 0
	[ "$SAFETY" = - ] && [ -f "$1" ] && [ "$DRY_RUN" = 0 ] || return 0
	SAFETY=$1.$RUN_ID.bak
	pending_add "$SAFETY"
	if cp -p "$1" "$SAFETY"; then
		# Once taken it is the person's: an interrupt from here on must not delete it.
		pending_done "$SAFETY"
		say "  kept a safety copy of $1 as $SAFETY: Hermes drops its comments when it saves"
		return 0
	fi
	rm -f "$SAFETY"
	pending_done "$SAFETY"
	SAFETY=-
	return 1
}

# hermes_hook_rows EVENT: the commands in hooks.EVENT, one per line
hermes_hook_rows() { hermes_get "hooks.$1" | json_rows '' command; }

# hermes_dry_run: what install_hermes would do, without running hermes, whose first run would
# set up its home: the paths are where HERMES_HOME (or ~/.hermes) puts them
hermes_dry_run() {
	hd_home=${HERMES_HOME:-$HOME/.hermes}
	marker_block "$hd_home/.env" '# >>> board >>>' '# <<< board <<<' "$HERMES_KEY=$board_token" hermes || return 1
	say "  would: hermes config set mcp_servers.board (url $board_origin/api/mcp), unless Hermes has one"
	say "  would: hermes config set hooks.pre_llm_call ($(hook_command prompt hermes)), unless Hermes has some"
	say "  would: hermes config set hooks.post_tool_call ($(hook_command tool hermes), after $(hermes_tools)), unless Hermes has some"
	install_skill "$hd_home/skills/board" hermes || return 1
	row hermes yes "mcp board + hook" "would connect"
}

install_hermes() {
	hm_action="mcp board + hook"
	if [ -z "$board_token" ]; then
		row hermes yes "$hm_action" "needs a token"
		next_step "Hermes reaches the board with its token: run this again with --token-file PATH."
		return 1
	fi
	if [ "$DRY_RUN" = 1 ]; then
		hermes_dry_run
		return
	fi
	hm_config=$(hermes_cli config path 2> /dev/null)
	hm_env=$(hermes_cli config env-path 2> /dev/null)
	case $hm_config in *"$NL"* | *"$TAB"*) hm_config= ;; /*) ;; *) hm_config= ;; esac
	case $hm_env in *"$NL"* | *"$TAB"*) hm_env= ;; /*) ;; *) hm_env= ;; esac
	if [ -z "$hm_config" ] || [ -z "$hm_env" ]; then
		row hermes yes "$hm_action" "failed: hermes config path"
		return 1
	fi
	hm_cmd=$(hook_command prompt hermes)
	hm_tcmd=$(hook_command tool hermes)
	hm_url=$board_origin/api/mcp
	hm_qurl=$(json_quote "$hm_url") && hm_qcmd=$(json_quote "$hm_cmd") && hm_qtcmd=$(json_quote "$hm_tcmd") || {
		row hermes yes "$hm_action" "failed: a path holds a control character"
		return 1
	}
	hm_server="{\"url\": $hm_qurl, \"headers\": {\"Authorization\": \"Bearer \${$HERMES_KEY}\", \"x-board-folder\": \"\${workspaceFolder}\", \"x-board-client\": \"$CLIENT_VERSION\"}}"
	# A server of the person's may have no url at all (a stdio bridge), so the entry is asked for.
	hm_entry=$(hermes_get mcp_servers.board)
	hm_has=$(hermes_get mcp_servers.board.url)
	hm_mine=$(record_get hermes-mcp "$hm_config" 5)
	if [ -n "$hm_entry" ] && [ "$hm_has" != "$hm_qurl" ] && { [ -z "$hm_mine" ] || [ "$hm_mine" = - ]; }; then
		row hermes yes "$hm_action" "stopped: another board MCP server"
		next_step "Hermes already has an MCP server named board${hm_has:+ ($hm_has)}, not Board's. Keep it, or remove it (hermes mcp remove board) and run this again."
		return 1
	fi
	hm_status=0
	hm_result=connected
	# Whether config.yaml was there before Board's first set, on record before that set can run,
	# so an interrupted install is taken back too: Hermes makes the file for a set, and leaves {}
	# behind when the last key goes (hermes_left, undo_hermes_left).
	if [ -z "$(record_get hermes-left "$hm_config" 2)" ]; then
		hm_existed=no
		if [ -n "$(record_get hermes-mcp "$hm_config" 2)$(record_get hermes-hook "$hm_config" 2)" ]; then
			# Set by an installer from before this record. It kept a safety copy before each set
			# when the file was there, so its FIRST set's line says whether it was: the server's,
			# set first, else the hook's (a later copy is of a file it had made itself).
			hm_first=$(record_get hermes-mcp "$hm_config" 4)
			[ -n "$hm_first" ] || hm_first=$(record_get hermes-hook "$hm_config" 4)
			[ "${hm_first:--}" = - ] || hm_existed=yes
		elif [ -f "$hm_config" ]; then
			hm_existed=yes
		fi
		record hermes hermes-left "$hm_config" - "-$US$hm_existed" || return 1
	fi
	marker_block "$hm_env" '# >>> board >>>' '# <<< board <<<' "$HERMES_KEY=$board_token" hermes || return 1
	make_private "$hm_env"
	if [ "$hm_has" = "$hm_qurl" ]; then
		say "  Hermes already has Board's MCP server"
		hm_result="already connected"
	else
		hermes_safety "$hm_config" || return 1
		act_recorded hermes hermes-mcp "$hm_config" "$SAFETY" "$hm_url" -- \
			"hermes config set mcp_servers.board (url $hm_url)" hermes_quiet config set mcp_servers.board "$hm_server" || {
			row hermes yes "$hm_action" "failed to add the MCP server"
			return 1
		}
		hermes_left "$hm_config" || return 1
	fi
	hm_list=$(hermes_get hooks.pre_llm_call)
	hm_rows=$(printf '%s' "$hm_list" | json_rows '' command)
	if printf '%s\n' "$hm_rows" | grep -q -x -F -- "$hm_cmd"; then
		say "  Hermes already runs Board's hook"
	elif case $hm_list in '' | '[]' | null) true ;; *) false ;; esac; then
		hermes_safety "$hm_config" || return 1
		act_recorded hermes hermes-hook "$hm_config" "$SAFETY" "$hm_cmd" -- \
			"hermes config set hooks.pre_llm_call ($hm_cmd)" hermes_quiet config set hooks.pre_llm_call "[{\"command\": $hm_qcmd, \"timeout\": 10}]" || {
			row hermes yes "$hm_action" "failed to add the hook"
			return 1
		}
		hermes_left "$hm_config" || return 1
	else
		hm_status=1
		hm_result="connected; add the hook by hand"
		next_step "Hermes already has pre_llm_call hooks, and Board never rewrites them (hermes config get would expand their \${...} secrets into the file). Add this under hooks.pre_llm_call in $hm_config by hand:"
		next_step "  - command: $hm_qcmd"
		next_step "    timeout: 10"
	fi
	hm_tools=$(hermes_tools)
	hm_tval="[{\"matcher\": \"$hm_tools\", \"command\": $hm_qtcmd, \"timeout\": 10}]"
	hm_tlist=$(hermes_get hooks.post_tool_call)
	hm_trows=$(printf '%s' "$hm_tlist" | json_rows '' command)
	# Board's own hook: alone in the list, and on record. What Board wrote there is the matcher on
	# record (an install from before P4 recorded none, and always wrote HERMES_TOOLS) and timeout 10;
	# an entry that differs from that the person changed, and it is theirs (the P4 review).
	hm_tdata=$(record_get hermes-tool-hook "$hm_config" 5)
	hm_twrote=$HERMES_TOOLS
	case $hm_tdata in *"$US"*) hm_twrote=${hm_tdata#*"$US"} ;; esac
	hm_tnow=$(printf '%s' "$hm_tlist" | json_rows '' matcher timeout)
	hm_tmine=no
	[ "$hm_trows" != "$hm_tcmd" ] || [ -z "$hm_tdata" ] || hm_tmine=yes
	if [ "$hm_tmine" = yes ] && [ "$hm_tnow" != "$hm_twrote${TAB}10" ]; then
		say "  kept Board's post_tool_call hook in $hm_config as you changed it (after ${hm_tnow%%"$TAB"*}, timeout ${hm_tnow#*"$TAB"})"
	elif printf '%s\n' "$hm_trows" | grep -q -x -F -- "$hm_tcmd" && { [ "$hm_tmine" = no ] || [ "$hm_twrote" = "$hm_tools" ]; }; then
		say "  Hermes already runs Board's tool hook"
	elif [ "$hm_tmine" = yes ] || case $hm_tlist in '' | '[]' | null) true ;; *) false ;; esac; then
		# A new list; or Board's own hook as Board wrote it, after other tools than this board's
		# (a board switched between this machine and a hosted one, or an install from before P4): set
		# whole, as new, since nothing in that list is anyone else's.
		hermes_safety "$hm_config" || return 1
		act_recorded hermes hermes-tool-hook "$hm_config" "$SAFETY" "$hm_tcmd$US$hm_tools" -- \
			"hermes config set hooks.post_tool_call ($hm_tcmd, after $hm_tools)" hermes_quiet config set hooks.post_tool_call "$hm_tval" || {
			row hermes yes "$hm_action" "failed to add the tool hook"
			return 1
		}
		hermes_left "$hm_config" || return 1
	else
		hm_status=1
		hm_result="connected; add the hook by hand"
		next_step "Hermes already has post_tool_call hooks, and Board never rewrites them. Add this under hooks.post_tool_call in $hm_config by hand:"
		next_step "  - matcher: \"$hm_tools\""
		next_step "    command: $hm_qtcmd"
		next_step "    timeout: 10"
	fi
	install_skill "$(dirname "$hm_config")/skills/board" hermes || return 1
	[ "$DRY_RUN" = 0 ] || hm_result="would connect"
	next_step "Approve Board's hooks once in Hermes: start hermes in a terminal and answer y when it asks \"Allow this hook to run?\", once for each. Hermes runs no new hook until you do, hermes -z, cron and the gateway never ask, and Board does not approve them for you."
	row hermes yes "$hm_action" "$hm_result"
	return "$hm_status"
}

# hermes_left CONFIG: put on record the bytes Board has just left CONFIG as, with its safety copy
hermes_left() {
	hl_data=$(record_get hermes-left "$1" 5)
	record hermes hermes-left "$1" "$SAFETY" "$(checksum "$1")$US${hl_data#*"$US"}"
}

# hermes_drop_empty CONFIG: remove CONFIG when Hermes made it for Board's settings and nothing is
# left in it: `hermes config unset` of the last key writes {}, a file the person never had
hermes_drop_empty() {
	hd_data=$(record_get hermes-left "$1" 5)
	[ "${hd_data#*"$US"}" = no ] && [ -f "$1" ] || return 0
	case $(tr -d ' \t\r\n' < "$1") in
		'' | '{}') act "remove $1: Hermes made it for Board's settings, and it is empty now" rm -f "$1" ;;
	esac
}

# undo_hermes_left CONFIG SAFETY CKSUM<US>EXISTED: newest on record, so taken back before the
# settings it covers. When CONFIG is still the bytes Board left it as, Board's settings are all
# that changed: the file Hermes made for them goes, or the person's own bytes come back from the
# safety copy, comments and all, which `hermes config unset` would not give back (Hermes rewrites
# the file whole). The settings' own lines then find nothing to take out. Otherwise those lines take
# out Board's settings one by one, and a file left empty goes (hermes_drop_empty).
undo_hermes_left() {
	ul_sum=${3%%"$US"*}
	# A file Hermes made for Board was copied, if at all, only once it held Board's settings (an
	# installer from before this record copied it before each set): such a copy is Board's own.
	if [ "${3#*"$US"}" = no ]; then
		for ul_kind in hermes-mcp hermes-hook hermes-tool-hook hermes-left; do
			ul_copy=$(record_get "$ul_kind" "$1" 4)
			[ -z "$ul_copy" ] || [ "$ul_copy" = - ] || [ ! -f "$ul_copy" ] ||
				act "remove $ul_copy: a copy of Board's own settings, made by an installer from before" rm -f "$ul_copy" || return 1
		done
	fi
	[ -f "$1" ] || return 0
	if [ "$ul_sum" != - ] && [ "$(checksum "$1")" = "$ul_sum" ]; then
		if [ "${3#*"$US"}" = no ]; then
			act "remove $1: Hermes made it for Board's settings alone" rm -f "$1" || return 1
		elif [ "$2" != - ] && [ -f "$2" ]; then
			act "put $1 back as it was before Board, from $2" restore_copy "$2" "$1" || return 1
			report_safety "$2"
		fi
		return 0
	fi
	hermes_drop_empty "$1"
}

# restore_copy COPY TARGET: TARGET becomes COPY's bytes and mode, by a rename beside it
restore_copy() {
	rc_tmp=$2.board-tmp.$$
	pending_add "$rc_tmp"
	if cp -p "$1" "$rc_tmp" && mv -f "$rc_tmp" "$2"; then
		pending_done "$rc_tmp"
		return 0
	fi
	rm -f "$rc_tmp"
	pending_done "$rc_tmp"
	return 1
}

# hermes_same_config CONFIG: is CONFIG still the config Hermes reads?
hermes_same_config() {
	hs_now=$(hermes_cli config path 2> /dev/null)
	[ "$hs_now" = "$1" ] && return 0
	warn "Hermes now reads ${hs_now:-no config}, not $1, so Board's entries in $1 stay; take them out by hand"
	return 1
}

undo_hermes_mcp() { # CONFIG SAFETY URL
	need_hermes "mcp_servers.$SERVER in $1" && hermes_same_config "$1" || return 1
	uh_has=$(hermes_get "mcp_servers.$SERVER.url")
	if [ -z "$uh_has" ]; then
		say "  mcp_servers.$SERVER was already gone from $1"
	elif [ "$uh_has" = "$(json_quote "$3")" ]; then
		act "hermes config unset mcp_servers.$SERVER" hermes_quiet config unset "mcp_servers.$SERVER" || return 1
		hermes_drop_empty "$1"
	else
		say "  kept mcp_servers.$SERVER in $1: it changed after install"
	fi
	report_safety "$2"
}

undo_hermes_hook() { # CONFIG SAFETY COMMAND EVENT (pre_llm_call or post_tool_call)
	need_hermes "the hook in $1" && hermes_same_config "$1" || return 1
	uk_rows=$(hermes_hook_rows "$4")
	if ! printf '%s\n' "$uk_rows" | grep -q -x -F -- "$3"; then
		say "  Board's $4 hook was already gone from $1"
	elif [ "$uk_rows" = "$3" ]; then
		act "hermes config unset hooks.$4" hermes_quiet config unset "hooks.$4" || return 1
		hermes_drop_empty "$1"
	else
		warn "Board's hook stays in $1: hooks.$4 now holds other hooks too, and Board never rewrites them; take out the one running $3 by hand"
		return 1
	fi
	report_safety "$2"
}

# ----------------------------------------------------------- Cursor, Gemini CLI and Antigravity
# Their hooks run a command, so they reach the board through hook.sh and the token; their MCP
# configs carry the same token, as a header (none of them can run a helper for it).

# make_private FILE: FILE now holds the token, so take away what group and others could read
make_private() {
	mp_file=$(resolve_path "$1") || return 0
	[ -f "$mp_file" ] || return 0
	case $(ls -ld "$mp_file" | cut -c5-10) in ------) return 0 ;; esac
	act "make $1 private (mode 600): it holds the board token" chmod go-rwx "$mp_file"
}

# json_lacks FILE TEMPLATE PATH: does the JSON in FILE lack the object at PATH, a JSON array of
# keys? The JSON editor is asked to merge TEMPLATE, an empty object at PATH, and says whether it
# would have to make one. A FILE it cannot read counts as lacking: merge_json then says why.
json_lacks() {
	[ -e "$1" ] && json_backend > /dev/null || return 0
	case $(json_engine merge "$1" - "$2" -) in
		"changed "*"{\"op\":\"mkobj\",\"path\":$3}"* | "error "*) return 0 ;;
	esac
	return 1
}

# need_board_token APP ACTION NAME: refuse, saying how to fix it, when there is no token
need_board_token() {
	[ -n "$board_token" ] && return 0
	row "$1" yes "$2" "needs a token"
	next_step "$3 reaches the board with its token: run this again with --token-file PATH."
	return 1
}

# mine_or_absent APP ACTION FILE: refuse when FILE exists and Board did not write it, so a
# folder of the person's own with Board's name is never taken over
mine_or_absent() {
	mo_file=$(resolve_path "$3") || return 1
	[ -e "$mo_file" ] || return 0
	mo_sum=$(record_get file "$mo_file" 5)
	[ -n "$mo_sum" ] && return 0
	row "$1" yes "$2" "stopped: not Board's"
	next_step "$(dirname "$3") is already there, and Board did not make it: move it away and run this again."
	return 1
}

# Cursor (the IDE and cursor-agent) reads ~/.cursor/mcp.json and ~/.cursor/hooks.json, plain
# JSON that Board key-merges. Its beforeSubmitPrompt hook cannot add to the agent's context, so
# a user rule, ~/.cursor/rules/board.mdc, tells the agent to bind the folder with board_open.
detect_cursor() {
	have cursor || have cursor-agent || [ -d /Applications/Cursor.app ] || [ -d "$HOME/Applications/Cursor.app" ] || [ -d "$HOME/.cursor" ]
}

install_cursor() {
	cu_action="mcp.json + hooks.json"
	need_board_token cursor "$cu_action" Cursor || return 1
	cu_dir=$HOME/.cursor
	cu_mcp=$(resolve_path "$cu_dir/mcp.json") || cu_mcp=$cu_dir/mcp.json
	# A board server Board did not make (its own record says it made the object) is theirs.
	if ! json_lacks "$cu_mcp" '{"mcpServers":{"board":{}}}' '["mcpServers","board"]'; then
		case $(record_get json "$cu_mcp" 5) in
			*'{"op":"mkobj","path":["mcpServers","board"]}'*) ;;
			*)
				row cursor yes "$cu_action" "stopped: another board MCP server"
				next_step "Cursor already has an MCP server named board in $cu_dir/mcp.json, not Board's. Keep it, or remove it and run this again."
				return 1
				;;
		esac
	fi
	cu_status=0
	merge_json "$cu_dir/mcp.json" '{"mcpServers":{"board":{"url":"{{URL}}","headers":{"Authorization":"Bearer {{TOKEN}}","x-board-folder":"${workspaceFolder}","x-board-client":"{{CLIENT}}"}}}}' \
		cursor URL="$board_origin/api/mcp" TOKEN="$board_token" CLIENT="$CLIENT_VERSION" && make_private "$cu_dir/mcp.json" || cu_status=1
	# hooks.json needs "version": 1, which a file of the person's already has: theirs is kept.
	# An empty file is no config yet, and gets it.
	# afterFileEdit runs after the agent edits a file, so a record written inside a board gets its
	# activity line (plans/0059 1.8): for a board on this machine only, which can read the file; a
	# hosted board's install takes back one an earlier install put in (plans/0059 P4). Cursor
	# documents no to-do tool, so there is no progress to send.
	cu_tool=
	if board_on_this_machine; then
		cu_tool='"afterFileEdit":[{"$match":"command~{{HOOK}}","command":"{{TOOL}}"}],'
	else
		drop_json "$cu_dir/hooks.json" hooks.afterFileEdit cursor || cu_status=1
	fi
	cu_hooks='"hooks":{"sessionStart":[{"$match":"command~{{HOOK}}","command":"{{START}}"}],"beforeSubmitPrompt":[{"$match":"command~{{HOOK}}","command":"{{PROMPT}}"}],'$cu_tool'"stop":[{"$match":"command~{{HOOK}}","command":"{{STOP}}"}]}'
	if [ -s "$(resolve_path "$cu_dir/hooks.json")" ]; then cu_hooks="{$cu_hooks}"; else cu_hooks="{\"version\":1,$cu_hooks}"; fi
	# An entry is found again by the hook path as its command quotes it (a ' in it becomes '\'').
	merge_json "$cu_dir/hooks.json" "$cu_hooks" cursor HOOK="$(sh_quote "$HOOK")" START="$(hook_command session-start cursor)" \
		PROMPT="$(hook_command prompt cursor)" TOOL="$(hook_command tool cursor)" STOP="$(hook_command stop cursor)" || cu_status=1
	install_skill "$cu_dir/skills/board" cursor || cu_status=1
	write_file "$cu_dir/rules/board.mdc" 644 cursor "$(emit_cursor_rule)" || cu_status=1
	if [ "$cu_status" = 0 ]; then
		cu_result=connected
		[ "$DRY_RUN" = 0 ] || cu_result="would connect"
		next_step "Cursor asks you to turn the board MCP server on the first time (Settings → MCP)."
		! have claude || next_step "Cursor's \"Include Third-Party Plugins, Skills, and Other Configs\" (Settings → Agents → Third-Party Imports, on by default) can load Board's Claude Code plugin as well; the board drops a prompt captured twice within 10 s, or turn that setting off."
	else
		cu_result="partly: see above"
	fi
	row cursor yes "$cu_action" "$cu_result"
	return "$cu_status"
}

# Gemini CLI: an extension Board owns whole, ~/.gemini/extensions/board. Gemini CLI loads
# any folder there (it needs an install record only under security.allowedExtensions), and runs
# an extension's hooks with no trust prompt, also in folders it does not trust.
detect_gemini() {
	have gemini || [ -f "$HOME/.gemini/settings.json" ] || [ -f "$HOME/.gemini/oauth_creds.json" ] || [ -d "$HOME/.gemini/extensions" ]
}

install_gemini() {
	ge_action="extension board"
	need_board_token gemini "$ge_action" "Gemini CLI" || return 1
	ge_dir=$HOME/.gemini/extensions/board
	mine_or_absent gemini "$ge_action" "$ge_dir/gemini-extension.json" || return 1
	ge_url=$(json_quote "$board_origin/api/mcp") &&
		ge_start=$(json_quote "$(hook_command session-start gemini)") &&
		ge_prompt=$(json_quote "$(hook_command prompt gemini)") &&
		ge_tool=$(json_quote "$(hook_command tool gemini)") &&
		ge_tools=$(json_quote "$(if board_on_this_machine; then echo 'write_file|replace|write_todos'; else echo write_todos; fi)") &&
		ge_stop=$(json_quote "$(hook_command stop gemini)") || {
		row gemini yes "$ge_action" "failed: a path holds a control character"
		return 1
	}
	write_file "$ge_dir/gemini-extension.json" 600 gemini "$(
		cat <<EOF
{
  "name": "board",
  "version": "$CLIENT_VERSION",
  "description": "Board: files every request to the project of the folder you work in.",
  "contextFileName": "GEMINI.md",
  "mcpServers": {
    "board": {
      "httpUrl": $ge_url,
      "headers": {
        "Authorization": "Bearer $board_token",
        "x-board-folder": "\${workspacePath}",
        "x-board-client": "$CLIENT_VERSION"
      },
      "timeout": 30000
    }
  }
}
EOF
	)" || return 1
	write_file "$ge_dir/hooks/hooks.json" 644 gemini "$(
		cat <<EOF
{
  "hooks": {
    "SessionStart": [{ "hooks": [{ "name": "board-session-start", "type": "command", "command": $ge_start, "timeout": 10000 }] }],
    "BeforeAgent": [{ "hooks": [{ "name": "board-prompt", "type": "command", "command": $ge_prompt, "timeout": 10000 }] }],
    "AfterTool": [{ "matcher": $ge_tools, "hooks": [{ "name": "board-tool", "type": "command", "command": $ge_tool, "timeout": 10000 }] }],
    "AfterAgent": [{ "hooks": [{ "name": "board-stop", "type": "command", "command": $ge_stop, "timeout": 10000 }] }]
  }
}
EOF
	)" || return 1
	write_file "$ge_dir/GEMINI.md" 644 gemini "$(emit_gemini_md)" || return 1
	install_skill "$ge_dir/skills/board" gemini || return 1
	ge_result=installed
	[ "$DRY_RUN" = 0 ] || ge_result="would install"
	next_step "Gemini CLI loads the board extension the next time it starts."
	row gemini yes "$ge_action" "$ge_result"
}

# Antigravity: a plugin Board owns whole, ~/.gemini/config/plugins/board, which Antigravity
# 2.0, its IDE and its CLI all read. No Antigravity hook is given the prompt (PreInvocation sees
# only a transcript path), so there are no hooks: the rule has the agent call board_log itself.
detect_antigravity() {
	have agy || have antigravity || [ -d /Applications/Antigravity.app ] || [ -d "$HOME/Applications/Antigravity.app" ] ||
		[ -d "$HOME/.gemini/antigravity" ] || [ -d "$HOME/.gemini/antigravity-cli" ] || [ -d "$HOME/.gemini/config" ]
}

install_antigravity() {
	ag_action="plugin board"
	need_board_token antigravity "$ag_action" Antigravity || return 1
	ag_dir=$HOME/.gemini/config/plugins/board
	mine_or_absent antigravity "$ag_action" "$ag_dir/plugin.json" || return 1
	ag_url=$(json_quote "$board_origin/api/mcp") || return 1
	write_file "$ag_dir/plugin.json" 644 antigravity '{
  "$schema": "https://antigravity.google/schemas/v1/plugin.json",
  "name": "board",
  "description": "Board: the board tools, the filing skill, and a rule to file every request to the project of the folder you work in."
}' || return 1
	write_file "$ag_dir/mcp_config.json" 600 antigravity "$(
		cat <<EOF
{
  "mcpServers": {
    "board": {
      "serverUrl": $ag_url,
      "headers": {
        "Authorization": "Bearer $board_token",
        "x-board-client": "$CLIENT_VERSION"
      }
    }
  }
}
EOF
	)" || return 1
	install_skill "$ag_dir/skills/board" antigravity || return 1
	write_file "$ag_dir/rules/board.md" 644 antigravity "$(emit_antigravity_rule)" || return 1
	ag_result=installed
	[ "$DRY_RUN" = 0 ] || ag_result="would install"
	next_step "Antigravity gives no hook your prompt, so its agent records each request itself with board_log, as Board's rule tells it. Check that the board plugin and its MCP server are on (Settings → Customizations)."
	row antigravity yes "$ag_action" "$ag_result"
}

# ------------------------------------------------------------------------------- the flows

usage() {
	cat <<'EOF'
usage: sh install.sh [--token-file PATH | --token TOKEN] [--origin URL | --local] [--only APPS]
                     [--marketplace SRC] [--dry-run] [--uninstall] [--yes]

  --token-file PATH  read the token from PATH (it lands in ~/.board/credentials, mode 600)
  --token TOKEN      the same from the command line, where shell history and ps can see it;
                     with neither, on a terminal, it asks for the token without echoing it
  --origin URL       the board, scheme://host[:port]
  --local            the board in the Board Mac app, and the board-local plugin
  --marketplace SRC  where Claude Code and Codex find the plugins: a clone's marketplaces/board
                     (default: Claude Code takes the marketplace the board serves, and Codex
                     is connected through its config, with no plugin)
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
					--marketplace) MARKETPLACE=$2 && MARKETPLACE_GIVEN=1 ;;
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
		ORIGIN=$BOARD_DEFAULT_ORIGIN
		[ "$LOCAL" = 0 ] || ORIGIN=$LOCAL_ORIGIN
	fi
	ORIGIN=$(canonical_origin "${ORIGIN%/}")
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
	[ -z "$TOKEN" ] || plain_token "$TOKEN" || die "the token has characters a Board token cannot have (it is not shown)"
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

# open_tty: the terminal (or BOARD_TTY, for tests) on file descriptor 4, opened once
open_tty() {
	[ "$TTY_OPEN" = 1 ] && return 0
	ot_tty=${BOARD_TTY:-/dev/tty}
	(: < "$ot_tty") 2> /dev/null || return 1
	exec 4< "$ot_tty"
	TTY_OPEN=1
}

ask_token() {
	printf 'Board token (Enter to skip): '
	! stty -echo <&4 2> /dev/null || ECHO_OFF=1
	at_token=
	IFS= read -r at_token <&4 || at_token=
	if [ -n "$ECHO_OFF" ]; then
		stty echo <&4 2> /dev/null
		ECHO_OFF=
	fi
	printf '\n'
	TOKEN=$(printf '%s' "$at_token" | tr -d ' \t\r')
	[ -z "$TOKEN" ] || plain_token "$TOKEN" || die "that token has characters a Board token cannot have (it is not shown)"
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

# board_settings: board_origin and board_token, the board and token the credentials file now
# holds, which is what hook.sh will use; the apps whose hooks run it get the same in their config
board_settings() {
	board_origin=$ORIGIN
	board_token=$TOKEN
	[ -z "$TOKEN" ] && [ -f "$CRED_FILE" ] || return 0
	board_token=$(credential_field token)
	plain_token "$board_token" || board_token=
	[ "$ORIGIN_GIVEN" = 0 ] && [ "$LOCAL" = 0 ] || return 0
	bs_origin=$(credential_field origin)
	bs_origin=$(canonical_origin "${bs_origin%/}")
	case $bs_origin in
		http://?* | https://?*)
			case ${bs_origin#*://} in
				*/* | *[!A-Za-z0-9.:_~-]*) ;;
				*) board_origin=$bs_origin ;;
			esac
			;;
	esac
}

# board_on_this_machine: is board_origin a board on this machine (127.0.0.1, localhost or [::1]):
# the Mac app's, or one started here by hand? Only such a board can read the files an agent writes
# here, so only it gets an app's edit hooks (Cursor's afterFileEdit, the edit tools in Gemini's
# AfterTool and Hermes's post_tool_call). A hosted board gets the to-do hooks alone: an edit hook
# would cost each edit a round trip that it answers {} (plans/0059 P4), as the cloud plugins of
# Claude Code and Codex already have no edit hook.
board_on_this_machine() {
	case $(lower "$board_origin") in
		http://127.0.0.1 | http://127.0.0.1:* | https://127.0.0.1 | https://127.0.0.1:*) return 0 ;;
		http://localhost | http://localhost:* | https://localhost | https://localhost:*) return 0 ;;
		http://\[::1\] | http://\[::1\]:* | https://\[::1\] | https://\[::1\]:*) return 0 ;;
	esac
	return 1
}

# canonical_origin ORIGIN: the hosted board under the name its plugins use. Credentials from
# before the rename name it by its older host, which still serves it.
canonical_origin() {
	case $(lower "$1") in
		https://board.founds.dev) printf '%s' https://app.useboard.dev ;;
		*) printf '%s' "$1" ;;
	esac
}

# hosted_board: is board_origin the hosted board, under any of its names, or the one the plugins
# name?
hosted_board() {
	for hb_origin in $HOSTED_ORIGINS $PLUGIN_ORIGIN; do
		[ "$(lower "$board_origin")" != "$(lower "$hb_origin")" ] || return 0
	done
	return 1
}

# plugin_routes: where Claude Code and Codex get Board for board_origin, in CC_MARKETPLACE,
# CX_MARKETPLACE and CX_ROUTE (plugin, or config: no plugin). Every repo is private, so no
# marketplace is fetched from GitHub by default:
#   Claude Code  the marketplace a board serves at /plugin/board/marketplace.json: the hosted one's
#                for the hosted board and for --local (the Mac app serves no plugin: Claude Code
#                installs an archive only over https), and an https board's own otherwise
#   Codex        adds marketplaces only from git or a folder, so it is connected without its
#                plugin: its MCP server, hooks and skill in its own config
#   http         nothing can serve Claude Code a plugin, so an http board that is not --local is
#                refused, before anything changes, unless no app that needs a plugin is in it
# A --marketplace given is used as it is, by both.
plugin_routes() {
	CC_MARKETPLACE=$MARKETPLACE
	CX_MARKETPLACE=$MARKETPLACE
	CX_ROUTE=plugin
	[ "$MARKETPLACE_GIVEN" = 0 ] || return 0
	CX_ROUTE=config
	CC_MARKETPLACE=$PLUGIN_ORIGIN/plugin/board/marketplace.json
	[ "$LOCAL" = 0 ] || return 0
	hosted_board && return 0
	case $board_origin in
		https://*) CC_MARKETPLACE=$board_origin/plugin/board/marketplace.json ;;
		*)
			selected claude-code || selected codex || return 0
			die "$board_origin is an http board, and Claude Code installs Board's plugin only over https. For the board in the Board Mac app, run this again with --local. For another board, give its https origin, or leave out Claude Code and Codex with --only (cursor,hermes,gemini,antigravity)."
			;;
	esac
}

# local_board_check: with --local, refuse before anything changes unless the Mac app answers as
# Board (1.1.0 and later say "product":"board" in /api/health): an older app serves neither the
# names nor the words the new plugins expect. BOARD_LOCAL_HEALTH is for tests.
local_board_check() {
	[ "$LOCAL" = 1 ] || return 0
	lc_health=$(curl -q -s --connect-timeout 2 --max-time 5 "${BOARD_LOCAL_HEALTH:-$LOCAL_ORIGIN/api/health}" 2> /dev/null) || lc_health=
	case $(printf '%s' "$lc_health" | tr -d ' \t\r\n') in
		*'"product":"board"'*) return 0 ;;
	esac
	die "Update the Board Mac app first (Board menu → Check for Updates), then run this again."
}

credential_field() { # FIELD: that field of the credentials file
	tr -d '\r\n' < "$CRED_FILE" | sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p"
}

# ------------------------------------------------------------------------- the old install
# An install from before the rename kept its record in OLD_HOME (~/.myboard, or MYBOARD_HOME) and
# wrote "myboard" everywhere: the plugins myboard@myboard and myboard-local@myboard, the MCP
# server key myboard, hooks that run OLD_HOME/hook.sh. Board's record carries a "format board"
# line; a record without one is such an install's (LEGACY_RECORD, once found). Each app's part of
# it is taken back just before the app is connected under the new names: Hermes keeps one
# pre_llm_call hook of Board's and never rewrites another, and Cursor's and Codex's files are
# edited once, so the old must be out first.
LEGACY_RECORD=

# failed_app APP: did connecting APP fail in this run? It then keeps the old install's setup.
failed_app() { case " $FAILED_APPS " in *" $1 "*) return 0 ;; esac; return 1; }

# record_is_legacy FILE: a record with no format line
record_is_legacy() {
	[ -f "$1" ] && ! awk -F "$TAB" '$2 == "format" { found = 1 } END { exit !found }' "$1"
}

# legacy_preflight: refuse, before anything changes, a Board folder this installer did not make:
# its files would be taken over. One holding only a credentials file is what the README has a
# person make by hand, and is used as it is.
legacy_preflight() {
	[ "$MB_HOME" != "$OLD_HOME" ] && [ -d "$MB_HOME" ] && [ ! -f "$MANIFEST" ] || return 0
	[ -n "$(ls -A "$MB_HOME" | grep -v -x -F credentials)" ] || return 0
	die "$MB_HOME is there, but this installer did not make it (it holds no record), so nothing was changed. To install in another folder, set BOARD_HOME to it."
}

# legacy_set_aside: find the old install's record. In Board's own folder (an old MYBOARD_HOME, now
# Board's too) it is moved out of the way first, to installed.old, so Board's record starts clean;
# a later run (one app at a time, or after an interrupt) finds what is left of it there.
legacy_set_aside() {
	if [ "$OLD_HOME" != "$MB_HOME" ]; then
		! record_is_legacy "$OLD_HOME/installed" || LEGACY_RECORD=$OLD_HOME/installed
		return 0
	fi
	[ ! -f "$MANIFEST.old" ] || LEGACY_RECORD=$MANIFEST.old
	record_is_legacy "$MANIFEST" || return 0
	if [ "$DRY_RUN" = 1 ]; then
		LEGACY_RECORD=$MANIFEST
		return 0
	fi
	# An old installer run since adds to what is set aside, not over it.
	LEGACY_RECORD=$MANIFEST.old
	(umask 077 && cat "$MANIFEST" >> "$LEGACY_RECORD") && rm -f "$MANIFEST" || die "could not move the old install's record aside"
}

# legacy_quiet: the old install's paths and names, cut out of what a person reads
legacy_quiet() { sed 's/[^ ]*[Mm][Yy][Bb][Oo][Aa][Rr][Dd][^ ]*/(the old install)/g'; }

# migrate_legacy: once every app is connected, take back the rest of the old install's record
# (apps selected but not found here), then say how to remove an old plugin on no record. The old
# folder goes once nothing of the old install is left; else its hook.sh hands over to Board's,
# for an app still set up the old way, and its credentials file points at Board's.
migrate_legacy() {
	ml_left=0
	if [ -n "$LEGACY_RECORD" ]; then
		say "the old install"
		legacy_takeback '' || ml_left=1
	fi
	legacy_unrecorded || ml_left=1
	[ "$DRY_RUN" = 0 ] && [ -n "$LEGACY_RECORD" ] || return 0
	ml_rest=$(awk -F "$TAB" '$1 != "core"' "$LEGACY_RECORD")
	if [ "$OLD_HOME" = "$MB_HOME" ]; then
		[ -n "$ml_rest" ] || rm -f "$LEGACY_RECORD"
		return 0
	fi
	if [ "$ml_left" = 0 ] && [ -z "$ml_rest" ]; then
		rm -f "$LEGACY_RECORD" "$OLD_HOME/credentials" "$OLD_HOME/hook.sh"
		if rmdir "$OLD_HOME" 2> /dev/null; then
			say "  removed the old install's folder"
		else
			say "  left the old install's folder: it holds files that are not the old install's"
		fi
		return 0
	fi
	printf '#!/bin/sh\n# Left by the Board installer: an app still set up by the old install runs this.\nexec /bin/sh %s "$@"\n' "$(sh_quote "$HOOK")" > "$OLD_HOME/hook.sh" &&
		chmod 755 "$OLD_HOME/hook.sh" || return 1
	if [ -f "$CREDENTIALS" ]; then
		rm -f "$OLD_HOME/credentials" && ln -s "$CREDENTIALS" "$OLD_HOME/credentials" || return 1
	fi
	say "  kept the old install's folder, its hook handing over to Board's, until what is left of it (above) is gone"
}

# legacy_lines APP: the lines of LEGACY_RECORD legacy_takeback APP would take back: APP's (all
# the selected apps' but those whose connection failed, for ''), never the old folder's own
legacy_lines() {
	[ -f "$LEGACY_RECORD" ] || return 0
	awk -F "$TAB" '$1 != "core"' "$LEGACY_RECORD" | while IFS="$TAB" read -r ll_app ll_rest; do
		if [ -n "$1" ]; then [ "$ll_app" = "$1" ] || continue; fi
		selected "$ll_app" && ! failed_app "$ll_app" && printf '%s\n' "$ll_app"
	done
}

# legacy_takeback APP: undo_line for APP's lines of LEGACY_RECORD ('': every selected app's but
# those whose connection failed), newest first and the files after the edits, with SERVER as the
# old install wrote it. LEGACY_RECORD keeps every other line, and those not taken back. What
# undo_line says goes through legacy_quiet.
legacy_takeback() {
	[ -n "$LEGACY_RECORD" ] && legacy_lines "$1" | grep -q . || return 0
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take back what the old install added${1:+ to $1}, by its record"
		return 0
	fi
	lt_out=$(mktemp "${TMPDIR:-/tmp}/board-legacy.XXXXXX") || return 1
	lt_lines=$(sed -n '1!G;h;$p' "$LEGACY_RECORD")
	lt_keep=
	lt_done=0
	lt_failed=0
	lt_home=$MB_HOME
	lt_manifest=$MANIFEST
	SERVER=myboard
	MB_HOME=$OLD_HOME
	MANIFEST=$LEGACY_RECORD
	for lt_phase in edits files dirs; do
		while IFS="$TAB" read -r lt_app lt_kind lt_target lt_safety lt_data; do
			[ -n "$lt_app" ] || continue
			case $lt_kind in
				file | newfile) lt_in=files ;;
				dir) lt_in=dirs ;;
				*) lt_in=edits ;;
			esac
			lt_line=$lt_app$TAB$lt_kind$TAB$lt_target$TAB$lt_safety$TAB$lt_data
			lt_stays=0
			[ "$lt_app" != core ] && selected "$lt_app" && ! failed_app "$lt_app" || lt_stays=1
			[ -z "$1" ] || [ "$lt_app" = "$1" ] || lt_stays=1
			if [ "$lt_stays" = 1 ]; then
				[ "$lt_phase" != dirs ] || lt_keep=$lt_line$NL$lt_keep
			elif [ "$lt_in" != "$lt_phase" ]; then
				:
			elif [ "$lt_in" = dirs ]; then
				# A folder it made goes once empty, as --uninstall does; one holding other files stays.
				[ ! -d "$lt_target" ] || [ -n "$(ls -A "$lt_target")" ] || rmdir "$lt_target"
			elif undo_line "$lt_app" "$lt_kind" "$lt_target" "$lt_safety" "$lt_data" >> "$lt_out" 2>&1; then
				lt_done=$((lt_done + 1))
			else
				lt_keep=$lt_line$NL$lt_keep
				lt_failed=$((lt_failed + 1))
			fi
		done <<EOF
$lt_lines
EOF
	done
	SERVER=board
	MB_HOME=$lt_home
	MANIFEST=$lt_manifest
	grep -e 'cannot' -e 'kept' -e 'stays' -e 'by hand' "$lt_out" | legacy_quiet
	rm -f "$lt_out"
	(umask 077 && printf '%s' "$lt_keep" > "$LEGACY_RECORD")
	say "  took back $lt_done item(s) the old install added$([ "$lt_failed" = 0 ] || printf '; %s could not be taken back' "$lt_failed")"
	[ "$lt_failed" = 0 ]
}

# legacy_unrecorded: for each app connected now, an old plugin on no record (installed by hand, or by an installer from
# before its record) would capture every prompt a second time, beside Board's. It is the
# person's to remove: say how, in the one line each that may name it.
legacy_unrecorded() {
	lu_status=0
	if selected claude-code && ! failed_app claude-code && detect_claude_code; then
		lu_plugins=$(claude_cli plugin list --json 2> /dev/null | json_rows '' id scope enabled)
		for lu_id in myboard@myboard myboard-local@myboard; do
			printf '%s\n' "$lu_plugins" | ID=$lu_id awk -F "$TAB" '$1 == ENVIRON["ID"] && $2 == "user" && $3 != "false" { found = 1 } END { exit !found }' || continue
			next_step "Claude Code still has the old plugin, which captures every prompt a second time. Remove it:"
			next_step "claude plugin uninstall $lu_id --scope user"
			lu_status=1
		done
	fi
	if selected codex && ! failed_app codex && detect_codex; then
		lu_plugins=$(codex_cli plugin list --json 2> /dev/null | json_rows installed pluginId enabled)
		if printf '%s\n' "$lu_plugins" | awk -F "$TAB" '$1 == "myboard@myboard" && $2 != "false" { found = 1 } END { exit !found }'; then
			next_step "Codex still has the old plugin, which captures every prompt a second time. Remove it:"
			next_step "codex plugin remove myboard@myboard"
			lu_status=1
		fi
		if printf '%s\n' "$lu_plugins" | awk -F "$TAB" '$1 == "myboard-local@myboard" && $2 != "false" { found = 1 } END { exit !found }'; then
			next_step "Codex still has the old plugin for the Mac app, which captures every prompt a second time: remove it in Codex (/plugins)."
			lu_status=1
		fi
	fi
	return "$lu_status"
}

# claude_allow_rules: allow rules in ~/.claude/settings.json that name the old plugin's tools
# (mcp__plugin_myboard_myboard__...) would leave Claude Code asking again about Board's: they are
# renamed, with a safety copy first, and recorded for --uninstall to rename back. Each prefix is
# a whole tool-name prefix inside a JSON string, so the text edit changes no JSON structure.
# Project settings in a repo are the repo's, and are not touched.
claude_allow_rules() {
	ca_file=$(resolve_path "$HOME/.claude/settings.json") || return 0
	[ -f "$ca_file" ] && grep -q -E 'mcp__plugin_myboard(-local)?_myboard__' "$ca_file" || return 0
	ca_count=$(grep -o -E 'mcp__plugin_myboard(-local)?_myboard__' "$ca_file" | wc -l | tr -d ' ')
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: rename $ca_count allow rule(s) in $ca_file to Board's tool names"
		return 0
	fi
	ca_tmp=$ca_file.board-tmp.$$
	pending_add "$ca_tmp"
	if cp -p "$ca_file" "$ca_tmp" &&
		sed -e 's/mcp__plugin_myboard-local_myboard__/mcp__plugin_board-local_board__/g' \
			-e 's/mcp__plugin_myboard_myboard__/mcp__plugin_board_board__/g' "$ca_file" > "$ca_tmp" &&
		guard_edit "$ca_file"; then
		if commit_file "$ca_tmp" "$ca_file" first && guard_landed && record claude-code claude-allow "$ca_file" "$SAFETY" "$ca_count"; then
			guard_done
			say "  renamed $ca_count allow rule(s) in $ca_file to Board's tool names"
			return 0
		fi
		guard_undo
		guard_done
	fi
	rm -f "$ca_tmp"
	pending_done "$ca_tmp"
	warn "could not rename the allow rules in $ca_file"
	return 1
}

# claude_todo_tools: turn Claude Code's to-do tools on (board bugs/1152). Since Claude Code 2.1.268
# they are left out on every model newer than Opus 4.7, Sonnet 4.6 and Haiku 4.5 unless
# CLAUDE_CODE_ENABLE_TODO_TOOLS=1 (code.claude.com/docs/en/tools-reference#task-tool-availability),
# so the plugin's PostToolUse hook, which puts Claude's to-do list on the request it is working on,
# never ran on Claude Code's default model. The variable goes into the env block of
# ~/.claude/settings.json, through merge_json and so on record: --uninstall takes it back while it
# still says "1". A value already set there, "0" included, is the person's and stays.
claude_todo_tools() {
	ct_file=$HOME/.claude/settings.json
	ct_template='{"env":{"CLAUDE_CODE_ENABLE_TODO_TOOLS":"1"}}'
	# A dry run runs no JSON tool at all: python3 alone would write its cache under HOME.
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: turn Claude Code's to-do tools on (CLAUDE_CODE_ENABLE_TODO_TOOLS=1 in $ct_file), unless it is set there already"
		return 0
	fi
	if [ -e "$ct_file" ] && json_backend > /dev/null && ct_target=$(resolve_path "$ct_file"); then
		case $(json_engine merge "$ct_target" - "$ct_template" -) in
			"same "*) return 0 ;;
			*'"op":"set"'*)
				say "  left CLAUDE_CODE_ENABLE_TODO_TOOLS in $ct_file as it is: it is set there already"
				return 0
				;;
		esac
	fi
	merge_json "$ct_file" "$ct_template" claude-code || return 1
	say "  turned Claude Code's to-do tools on (CLAUDE_CODE_ENABLE_TODO_TOOLS=1), so the board shows each request's steps; from Claude Code's next start"
}

undo_claude_allow() { # SETTINGS SAFETY: rename back the allow rules claude_allow_rules renamed
	ua_file=$(resolve_path "$1") || return 1
	[ -f "$ua_file" ] && grep -q -E 'mcp__plugin_board(-local)?_board__' "$ua_file" || return 0
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: rename the allow rules in $1 back"
		return 0
	fi
	ua_tmp=$ua_file.board-tmp.$$
	pending_add "$ua_tmp"
	if cp -p "$ua_file" "$ua_tmp" &&
		sed -e 's/mcp__plugin_board-local_board__/mcp__plugin_myboard-local_myboard__/g' \
			-e 's/mcp__plugin_board_board__/mcp__plugin_myboard_myboard__/g' "$ua_file" > "$ua_tmp" &&
		mv -f "$ua_tmp" "$ua_file"; then
		pending_done "$ua_tmp"
		say "  renamed the allow rules in $1 back"
		report_safety "$2"
		return 0
	fi
	rm -f "$ua_tmp"
	pending_done "$ua_tmp"
	return 1
}

main_install() {
	mi_kind=cloud
	[ "$LOCAL" = 0 ] || mi_kind=local
	say "Board installer$([ "$DRY_RUN" = 0 ] || printf ' (dry run: nothing will change)')"
	say "  board   $ORIGIN ($mi_kind)"
	say "  folder  $MB_HOME"
	# Which board this is decides where the plugins come from, and may refuse it, so it is worked
	# out before anything is asked or changed.
	local_board_check
	legacy_preflight
	board_settings
	plugin_routes
	if [ -z "$TOKEN" ] && [ "$YES" = 0 ] && [ "$DRY_RUN" = 0 ] && [ ! -f "$CRED_FILE" ] && open_tty; then
		ask_token
		board_settings
	fi
	codex_preflight
	confirm

	# The origin and token are checked to hold no quote or backslash, so they can go into the
	# credentials JSON as they are.
	legacy_set_aside
	record core format board || FAILED=1
	say "credentials"
	if [ -n "$TOKEN" ]; then
		write_file "$CREDENTIALS" 600 core "{\"origin\":\"$ORIGIN\",\"token\":\"$TOKEN\"}" || FAILED=1
	elif [ -f "$CRED_FILE" ]; then
		# A board given now wins; else the board on file, under its current name. Credentials still
		# in the old install's folder move here.
		mi_was=$(credential_field origin)
		mi_to=$(canonical_origin "$mi_was")
		[ "$ORIGIN_GIVEN" = 0 ] && [ "$LOCAL" = 0 ] || mi_to=$ORIGIN
		if [ "$mi_to" != "$mi_was" ] || [ "$CRED_FILE" != "$CREDENTIALS" ]; then
			mi_token=$(credential_field token)
			if plain_token "$mi_token"; then
				write_file "$CREDENTIALS" 600 core "{\"origin\":\"$mi_to\",\"token\":\"$mi_token\"}" || FAILED=1
				[ "$CRED_FILE" = "$CREDENTIALS" ] || say "  moved the old install's credentials here; the token stays"
				[ "$mi_to" = "$(canonical_origin "$mi_was")" ] ||
					say "  the board is now $mi_to (it was $(canonical_origin "${mi_was:-not set}")); the token stays"
			else
				warn "cannot switch $CREDENTIALS to $mi_to: it holds no usable token; run again with --token-file PATH"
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
			# What the old install could not take back (its plugin, say) still captures every
			# prompt: Board connected beside it would capture each a second time.
			if ! legacy_takeback "$mi_app"; then
				row "$mi_app" yes - "stopped: the old install is not all taken back"
				next_step "$mi_app still has part of the old install (see above), so Board was not connected beside it. Fix what is said above, then run this again."
				FAILED=1
				FAILED_APPS="$FAILED_APPS $mi_app"
				continue
			fi
			"install_$mi_fn" || {
				FAILED=1
				FAILED_APPS="$FAILED_APPS $mi_app"
			}
		else
			row "$mi_app" no - "not found"
		fi
	done
	migrate_legacy || FAILED=1
	print_results
	return "$FAILED"
}

need_claude() { have claude || warn "claude is not on PATH, so $1 stays"; }

report_safety() { # SAFETY: say that the safety copy stays, if there is one, once
	[ "$1" = - ] || [ ! -e "$1" ] && return 0
	case $NL$REPORTED in *"$NL$1$NL"*) return 0 ;; esac
	REPORTED=$REPORTED$1$NL
	say "  the safety copy $1 stays"
}

undo_json() { # TARGET SAFETY RECORD
	uj_target=$(resolve_path "$1") || return 1
	[ -e "$uj_target" ] || return 0
	json_backend > /dev/null || {
		warn "cannot take Board's settings out of $1: node, python3 or osascript is needed"
		return 1
	}
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take Board's settings out of $1"
		return 0
	fi
	uj_tmp=$uj_target.board-tmp.$$
	pending_add "$uj_tmp"
	uj_answer=$(json_engine unmerge "$uj_target" "$uj_tmp" "$3")
	printf '%s\n' "$uj_answer" | while IFS= read -r uj_line; do
		case $uj_line in "kept "*) say "  kept ${uj_line#kept } in $1: it changed after install" ;; esac
	done
	uj_status=$(printf '%s\n' "$uj_answer" | tail -n 1)
	case $uj_status in
		changed)
			# Board's settings were all that changed since its first edit: the file holds the same
			# JSON as the safety copy taken then, so that copy's bytes go back, mode and all, rather
			# than the JSON tool's rewrite of them (the A4 review: never a byte you didn't write).
			uj_back=0
			if [ "$2" != - ] && [ -f "$2" ] && [ "$(json_engine same "$uj_tmp" "$2" -)" = same ] && cp -p "$2" "$uj_tmp"; then
				uj_back=1
			fi
			if mv -f "$uj_tmp" "$uj_target"; then
				if [ "$uj_back" = 1 ]; then
					say "  put $1 back as it was before Board, from $2"
				else
					say "  took Board's settings out of $1"
				fi
			else
				uj_status=failed
			fi
			;;
		same) say "  Board's settings were already gone from $1" ;;
	esac
	rm -f "$uj_tmp"
	pending_done "$uj_tmp"
	case $uj_status in
		changed | same) report_safety "$2" ;;
		*)
			warn "cannot take Board's settings out of $1: $(engine_error "$uj_status")"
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
			warn "cannot take the Board block out of $1: its marker lines are no longer one pair; fix it by hand"
			return 1
			;;
	esac
	if [ "$DRY_RUN" = 1 ]; then
		say "  would: take the Board block out of $1"
		return 0
	fi
	ub_tmp=$ub_target.board-tmp.$$
	pending_add "$ub_tmp"
	if cp -p "$ub_target" "$ub_tmp" && S=$ub_start E=$ub_end awk '
		$0 == ENVIRON["S"] { inside = 1; next }
		inside && $0 == ENVIRON["E"] { inside = 0; next }
		!inside { print }' "$ub_target" > "$ub_tmp" && mv -f "$ub_tmp" "$ub_target"; then
		pending_done "$ub_tmp"
		say "  took the Board block out of $1"
		report_safety "$2"
		return 0
	fi
	rm -f "$ub_tmp"
	pending_done "$ub_tmp"
	return 1
}

undo_file() { # TARGET SAFETY CKSUM: a file Board wrote whole
	uf_target=$(resolve_path "$1") || return 1
	[ -e "$uf_target" ] || return 0
	if [ "$3" != - ] && [ "$(checksum "$uf_target")" = "$3" ]; then
		act "remove $1" rm -f "$uf_target" || return 1
	else
		act "keep $1 aside as $1.$RUN_ID.yours: it changed after install" mv -f "$uf_target" "$uf_target.$RUN_ID.yours" || return 1
	fi
	report_safety "$2"
}

undo_newfile() { # TARGET: a file Board created; removed once nothing is left in it
	un_target=$(resolve_path "$1") || return 1
	[ -f "$un_target" ] || return 0
	case $(tr -d ' \t\r\n' < "$un_target") in
		'' | '{}') act "remove $1: Board created it, and it is empty now" rm -f "$un_target" ;;
		*) say "  left $1: it holds settings that are not Board's" ;;
	esac
}

# app_has APP WHAT ID: has Claude Code (APP claude) or Codex (codex) the plugin ID installed (WHAT
# plugin; for Claude Code at user scope), on (on, Claude Code only), or the marketplace ID
# (marketplace)? 0 yes, 1 no, 2 when the app could not say.
app_has() {
	case $1:$2 in
		claude:plugin | claude:on)
			ah_json=$(claude_cli plugin list --json 2> /dev/null) || return 2
			printf '%s' "$ah_json" | json_rows '' id scope enabled |
				ID=$3 W=$2 awk -F "$TAB" '$1 == ENVIRON["ID"] && $2 == "user" && (ENVIRON["W"] == "plugin" || $3 != "false") { found = 1 } END { exit !found }'
			;;
		claude:marketplace)
			ah_json=$(claude_cli plugin marketplace list --json 2> /dev/null) || return 2
			printf '%s' "$ah_json" | json_rows '' name | N=$3 awk -F "$TAB" '$1 == ENVIRON["N"] { found = 1 } END { exit !found }'
			;;
		codex:plugin)
			ah_json=$(codex_cli plugin list --json 2> /dev/null) || return 2
			printf '%s' "$ah_json" | json_rows installed pluginId | ID=$3 awk -F "$TAB" '$1 == ENVIRON["ID"] { found = 1 } END { exit !found }'
			;;
		codex:marketplace)
			ah_json=$(codex_cli plugin marketplace list --json 2> /dev/null) || return 2
			printf '%s' "$ah_json" | json_rows marketplaces name | N=$3 awk -F "$TAB" '$1 == ENVIRON["N"] { found = 1 } END { exit !found }'
			;;
		*) return 2 ;;
	esac
}

# undo_app APP WHAT ID DESCRIPTION CMD...: act, unless the app says WHAT ID (app_has) is not there.
# Then the command that put it on record never finished (act_recorded), or it was undone since,
# and there is nothing to take back: a no-op, not an error.
undo_app() {
	ua_app=$1 ua_what=$2 ua_id=$3
	shift 3
	app_has "$ua_app" "$ua_what" "$ua_id"
	if [ $? -eq 1 ]; then
		case $ua_what in
			plugin) say "  $ua_id was not installed, so there is nothing to take back" ;;
			on) say "  $ua_id is not on, so there is nothing to take back" ;;
			marketplace) say "  the $ua_id marketplace was not there, so there is nothing to take back" ;;
		esac
		return 0
	fi
	act "$@"
}

# undo_market APP NAME DESCRIPTION CMD...: undo_app for the marketplace NAME Board added, unless
# a Board plugin is still installed from it once Board's own are taken back (the plugin lines
# are newer, so they are undone first). One on no record is the person's, and removing the
# marketplace would take it away too (Codex 0.160.0 then lists it no more): the marketplace is
# theirs now. One on record is Board's, whose removal failed: the marketplace stays, and stays
# on record, for the next --uninstall to finish.
undo_market() {
	um_app=$1 um_name=$2
	shift 2
	if [ "$DRY_RUN" = 0 ]; then
		for um_id in $um_name@$um_name $um_name-local@$um_name; do
			app_has "$um_app" plugin "$um_id" || continue
			if [ -n "$(record_get "$um_app-plugin" "$um_id" 2)" ]; then
				warn "kept the $um_name marketplace, on record: Board's $um_id is still installed from it; run --uninstall again"
				return 1
			fi
			say "  kept the $um_name marketplace: $um_id, installed from it, is not Board's"
			return 0
		done
	fi
	undo_app "$um_app" marketplace "$um_name" "$@"
}

undo_line() { # APP KIND TARGET SAFETY DATA: take back one recorded line; 1 keeps it on record
	case $2 in
		claude-plugin) need_claude "$3" && undo_app claude plugin "$3" "claude plugin uninstall $3 --scope user" claude_cli plugin uninstall "$3" --scope user ;;
		claude-enabled) need_claude "$3" && undo_app claude on "$3" "claude plugin disable $3 --scope user" claude_cli plugin disable "$3" --scope user ;;
		claude-marketplace) need_claude "$3" && undo_market claude "$3" "claude plugin marketplace remove $3 --scope user" claude_cli plugin marketplace remove "$3" --scope user ;;
		codex-plugin) need_codex "$3" && undo_app codex plugin "$3" "codex plugin remove $3" codex_cli plugin remove "$3" ;;
		codex-marketplace) need_codex "$3" && undo_market codex "$3" "codex plugin marketplace remove $3" codex_cli plugin marketplace remove "$3" ;;
		codex-mcp) undo_codex_mcp "$3" "$4" "$5" ;;
		hermes-mcp) undo_hermes_mcp "$3" "$4" "$5" ;;
		hermes-hook) undo_hermes_hook "$3" "$4" "$5" pre_llm_call ;;
		hermes-tool-hook) undo_hermes_hook "$3" "$4" "${5%%"$US"*}" post_tool_call ;;
		hermes-left) undo_hermes_left "$3" "$4" "$5" ;;
		json) undo_json "$3" "$4" "$5" ;;
		block) undo_block "$3" "$4" "$5" ;;
		file) undo_file "$3" "$4" "$5" ;;
		newfile) undo_newfile "$3" ;;
		format) ;;
		claude-allow) undo_claude_allow "$3" "$4" ;;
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
	say "Board uninstaller$([ "$DRY_RUN" = 0 ] || printf ' (dry run: nothing will change)')"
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
		[ "$mu_app" != core ] || mu_label="board files"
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

[ "${BOARD_INSTALL_LIB:-}" = 1 ] || main "$@"
