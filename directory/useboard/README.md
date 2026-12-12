# Board for Claude Code

Project management on autopilot. Claude writes down your tasks, bugs and ideas as it works, so you
always see what's done and what's next.

This plugin connects Claude Code to your board at [app.useboard.dev](https://app.useboard.dev).

## What it adds

- **Board's tools over MCP** (`.mcp.json`): Claude reads, searches and files tasks, bugs, ideas,
  decisions, docs and memory on your board. You sign in to Board the first time Claude uses them
  (OAuth).
- **The Board skill** (`skills/board/SKILL.md`): how Claude files work, keeps the board current and
  closes what it finished.

It has no hooks and runs nothing on your computer.

## What it sends, and where

Only what Claude asks Board's tools to do — a record to create, a search to run, a file to upload —
goes to **your own Board** at `https://app.useboard.dev`, over HTTPS, signed in as you. There is no
telemetry.

One step goes to a second address, still Board's: **a file upload**. `board_upload` returns a
short-lived upload link to Board's own file storage (Cloudflare R2), and the skill sends the file's
bytes there in one HTTP PUT before `board_upload_commit` registers it. Nothing goes anywhere else.

- Privacy policy: https://useboard.dev/privacy
- Docs: https://useboard.dev/docs
- Support: support@useboard.dev

## License

MIT, © WEVENTURES LTD. See [LICENSE](../../LICENSE).
