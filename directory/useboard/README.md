# Board for Claude Code

Project management on autopilot. Claude writes down your tasks, bugs and ideas as it works, so you
always see what's done and what's next.

This plugin connects Claude Code to your board at [app.useboard.dev](https://app.useboard.dev).

## What it adds

- **Board's tools over MCP** (`.mcp.json`, one server: `https://app.useboard.dev/api/mcp`): Claude
  reads, searches and files tasks, bugs, ideas, decisions, docs and memory on your board. You sign
  in to Board the first time Claude uses them (OAuth).
- **The Board skill** (`skills/board/SKILL.md`): how Claude files work, keeps the board current and
  closes what it finished.

It has no hooks and runs nothing on your computer.

## What it sends, when, and to which service

**Where:** one service, **Board at `https://app.useboard.dev`**, run by WEVENTURES LTD, into the
workspace you signed in to, over HTTPS. A file's bytes go to Board's own file storage (Cloudflare
R2), by one HTTP PUT to a short-lived link that `board_upload` returns. Nothing goes anywhere else,
and there is no telemetry.

**What, and when:** while you work with Claude, the Board skill has Claude send these to Board
**without asking you each time**:

| What is sent | When |
|---|---|
| The text of each request you make (your prompt, or a one-line summary of it), and a one-line note when it is done | Once per request, to track it until it is closed (`board_log`, `board_request_close`) |
| The tasks, bugs, ideas, decisions, docs and notes Claude writes: titles and bodies, which can quote your prompts, code and file paths | When Claude files or updates a record (`board_create`, `board_write`, `board_note`) |
| The names of your project's apps, services and data stores | When Claude updates the project's architecture map (`board_canvas_draw`) |
| Your working folder's path | At the start of a session, to find the folder's project (`board_open`) |
| The bytes of files Claude makes for you to open or send on (a render, PDF, report, deck or export) | When Claude finishes one, into your project's Drive (`board_upload`) |

Claude asks you first before it fills an empty board from your project. The skill tells it to skip
`.env` files, keys and credentials, and Board refuses a record that carries a live key or token.
It sends no whole transcripts, and no other file unless you ask.

- Privacy policy: https://useboard.dev/privacy
- Docs: https://useboard.dev/docs
- Support: support@useboard.dev

## License

MIT, © WEVENTURES LTD. See [LICENSE](../../LICENSE).
