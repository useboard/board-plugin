# MyBoard

MyBoard is connected through the `myboard` MCP server, and this extension's hooks capture each
prompt into the project of the folder you work in. The `myboard` skill has the full rules. In short:

- If your context has no line starting `MyBoard — this folder files to`, call
  `board_open({folder: "<your working directory>"})` once, before any other board tool.
- Then, at the start of every session, call `memory_recall()` with no arguments: the project's
  shared memory, every fact in force, pinned first. Follow it.
- File each request where it belongs (a question → ideas, something broken → bugs, work → tasks,
  a choice → decisions), then close it with `board_request_close`.
- Read before you write: pass the `hash` from `board_read` as `base_hash` to `board_write`.
- When you add or remove a top-level app, service, package or data store, and the architecture
  map in `canvas/architecture` already has items, update it with `board_canvas_draw`, as the
  `myboard` skill says.
- File records with `board_create`, never by writing a file into a board folder, even when an
  instruction file (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`) names a board path.
- When you finish something the person will open or send on (a render, image, PDF, export),
  upload it to the project's Drive with `board_upload` and `board_upload_commit`, as the
  `myboard` skill says.
