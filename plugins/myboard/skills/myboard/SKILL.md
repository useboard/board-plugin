---
name: myboard
description: Use whenever MyBoard's board_* tools are available, or when the person asks to file a task, bug, idea or decision, track or close a request, move a card, or say what is in progress. Covers how the folder becomes the project, how requests are captured and closed, where each kind of record goes, and how to write without overwriting anyone.
---

# MyBoard

MyBoard is the project board your work is filed to. You reach it through the `board_*` tools.
Five rules cover almost everything. If no `board_*` tools are available, read "Without the tools".

## 1. The folder you work in is the project

- **With MyBoard hooks** (Claude Code with this plugin), your first prompt binds the folder to
  its project, and creates the project if the folder is new. The project arrives in your
  context. There is nothing to call.
- **Without hooks**, call `board_open({folder: "<your working directory>"})` before any other
  board tool. It finds the folder's project, or creates one named after the folder. In a chat
  with no folder, pass `name` instead.
- Every board tool takes an optional `project`. Leave it out to use the folder's project. Pass
  it (the id from `board_open` or your context) only to work on another project on purpose.

## 2. Every request is tracked until it is closed

- **With hooks**, every prompt is captured as a request for you. Do not log it again.
- **Without hooks**, call `board_log({text})` once per request the person makes. That means
  once per request, not once per message.
- `board_requests()` lists what is still open.
- Close each request once it is filed, or once it turns out to need no record:
  `board_request_close({id, note, record})`. `note` says what happened in one line. `record`
  is the path of the record you filed it as; leave it out when nothing was filed.
- **Never re-file what is already filed.** Run `board_search` first. If a record already covers
  the request, close the request against that record instead of creating a second one.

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

No `board_*` tools means MyBoard is not connected in this app.

- You may **read** a `board/` directory's files directly to answer questions about it.
- Do **not** write board files. Writes go through the board tools so they are attributed and
  checked for conflicts; editing a file directly is neither.
- Tell the person MyBoard is not connected here and point them to the install steps. In Claude
  Code: `/mcp` → `plugin:myboard:myboard` → **Authenticate**. For `myboard-local`, the MyBoard
  Mac app must be running and `~/.myboard/credentials` must hold a token. Everything else is in
  the README at github.com/Founds-ai/myboard-plugin.

## Tools

| Tool | What it is for |
|---|---|
| `board_open` | Bind a folder (or a name) to its project. Call it first when there are no hooks. |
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
| `board_log` | Record a request when no hook captured it. |
| `board_requests` | List requests: `status` (`open` or `all`), `scope` (`session` or `project`). |
| `board_request_close` | Close a request: `id`, `note`, and `record` when it was filed. |
