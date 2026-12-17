# Board for Claude Code

Board is the project board Claude works in. This plugin connects Claude Code to your board at
[app.useboard.dev](https://app.useboard.dev): Claude writes down your tasks, bugs and ideas as it
works, and you see what's done, what's next and what's broken.

## What it adds

- **Board's tools over MCP** (`.mcp.json`): read, search and file tasks, bugs, ideas, decisions,
  docs and memory on your board. You sign in to Board the first time Claude uses them.
- **The Board skill** (`skills/board/SKILL.md`): how Claude files work, keeps the board current and
  closes what it finished.
- **Hooks** (`hooks/hooks.json`) that keep the board in step with your session:
  - `SessionStart` runs `hooks/session-start.sh`, which prints fixed context telling Claude that
    this session files to the folder's board, and Board's rules: say which board, search before
    filing, read comments before acting, give people links rather than file paths. It reads
    nothing and sends nothing.
  - `UserPromptSubmit` records each prompt as a request on the board of the folder you work in.
  - `Stop` names the requests still open in this session.
  - `PostToolUse` (after a to-do update) turns your to-do list into the progress of the open request.
    Claude Code leaves its to-do tools out on its newest models unless
    `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`, so Board's installer sets that in `~/.claude/settings.json`
    (unless you already set it there yourself); `--uninstall` takes it back.

## What it sends, and where

Everything goes only to **your own Board** at `https://app.useboard.dev`, over HTTPS, signed in as
you (OAuth). Nothing goes anywhere else, and there is no telemetry.

| Hook | Sends |
|---|---|
| `UserPromptSubmit` | the prompt text, the working folder path, the session id |
| `Stop` | the session id, and whether this stop follows one a hook asked for |
| `PostToolUse` (to-do tools only: TodoWrite, TaskCreate, TaskUpdate) | the to-do items or the task's id, title and status, the tool's name, the working folder path, the session id |
| `SessionStart` | nothing: it prints fixed text locally |

Board's tools send what you or Claude ask them to (a record to create, a search to run).

- Privacy policy: https://useboard.dev/privacy
- Docs: https://useboard.dev/docs
- Support: support@useboard.dev

## License

MIT, © WEVENTURES LTD. See [LICENSE](../../../../LICENSE).
