#!/bin/sh
# Board's SessionStart hook: a COMMAND hook, because Claude Code skips mcp_tool hooks at SessionStart
# ("no MCP client context", measured 12 Dec 2026). It runs at launch, resume, /clear and compaction,
# and tells the model the session files to this folder's board; the prompt hook (board_capture) does
# the filing and names the project on the first prompt. Static text: no network, no token, no state.
cat <<'JSON'
{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"Board is on in this session: each prompt you get is filed as a request on the board of this folder's project by Board's hooks, and Board's tools (board_*) are connected. If your context does not yet name the project this folder files to (a line containing '— this folder files to'), call board_context before you file anything. After a compaction, call board_context again before filing."}}
JSON
