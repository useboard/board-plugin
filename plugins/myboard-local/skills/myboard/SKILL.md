---
name: myboard
description: Use whenever MyBoard's board_* tools are available, or when the person asks to file a task, bug, idea or decision, track or close a request, move a card, or say what is in progress. Covers how the folder becomes the project, how requests are captured and closed, where each kind of record goes, and how to write without overwriting anyone.
---

# MyBoard

MyBoard is the project board your work is filed to. You reach it through the `board_*` tools.
Six rules cover almost everything. If no `board_*` tools are available, read "Without the tools".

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
`canvas/architecture`, but only when the map already has items; an empty map is left for "Draw it"
on the Architecture page. `board_canvas_draw` adds the new item and its links, and never moves or
rewrites what is already there. `board_move` to `.trash/<id>.md` takes a removed one off.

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
| `memory_recall` | The project's shared memory. No arguments at the start of every session; `query` to search it. |
| `board_whoami` | Which workspace, private or shared, and who you write as. |
| `board_context` | Where a write would land. Call it before the first write into a container. |
| `board_tree` | What is on the board. `path: ""` is the root. |
| `board_read` | One record, with the `hash` you need in order to write. |
| `board_search` | Search before you create. A duplicate is the commonest mistake. |
| `board_activity` | What happened, newest first, and who did it. |
| `board_create` | A new record or container. Refuses if the path exists. |
| `board_write` | Edit a record. Needs `base_hash`. |
| `board_move` | Rename, reparent, or delete via `to: ".trash/<name>"`. |
| `board_canvas_draw` | Draw items and connections on a canvas. Adds only what is missing. |
| `board_note` | Narrate what you are doing. Touches no file. |
| `board_scaffold` | Lay out a starting shape from a template. `dry_run` defaults to true. |
| `board_log` | Record a request that no hook captured. |
| `board_requests` | List requests: `status` (`open` or `all`), `scope` (`session` or `project`). |
| `board_request_close` | Close a request: `id`, `note`, and `record` or `drop`. |
