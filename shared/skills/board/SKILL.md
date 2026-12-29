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
