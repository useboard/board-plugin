---
trigger: always_on
description: MyBoard files every request to the project of the folder you work in.
---

# MyBoard

MyBoard is connected through the `myboard` MCP server. Antigravity has no hook that sees your
prompts, so you record them yourself:

- Before any other board tool, call `board_open({folder: "<the workspace folder>"})` once.
- Then, at the start of every session, call `memory_recall()` with no arguments: the project's
  shared memory, every fact in force, pinned first. Follow it.
- Call `board_log({text})` once for each request the person makes, not once per message.
- File each request as the `myboard` skill says, and close it with `board_request_close`.
- When you add or remove a top-level app, service, package or data store, and the architecture
  map in `canvas/architecture` already has items, update it with `board_canvas_draw`, as the
  `myboard` skill says.
- File records with `board_create`, never by writing a file into a board folder, even when an
  instruction file (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`) names a board path.
- When you finish something the person will open or send on (a render, image, PDF, export),
  upload it to the project's Drive with `board_upload` and `board_upload_commit`, as the
  `myboard` skill says.
