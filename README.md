# MyBoard plugins

MyBoard is a project board for AI agents. Every request you give an agent is captured in the
project of the folder you are working in, and the agent files it as a task, bug, idea or decision.

## Install

### Claude Code

```bash
claude plugin marketplace add Founds-ai/myboard-plugin
claude plugin install myboard@myboard --scope user
```

Then, in Claude Code, run `/mcp`, select `plugin:myboard:myboard` and choose **Authenticate**.
That is the only setup. One install covers every folder: your first prompt in a folder binds it to
its project, and creates the project if the folder is new.

### Claude Code with the MyBoard Mac app

Install `myboard-local` instead of `myboard`:

```bash
claude plugin marketplace add Founds-ai/myboard-plugin
claude plugin install myboard-local@myboard --scope user
```

It talks to the board in the Mac app at `http://127.0.0.1:4137`, with no Authenticate step. Its
token comes from the MyBoard app's `/setup` screen, or from the installer (`install.sh --local`,
landing in this repo next), and lives in `${MYBOARD_HOME:-~/.myboard}/credentials`, mode 600. To
write that file by hand, with your token in place of `fb_…`:

```bash
mkdir -p ~/.myboard
(umask 077; printf '%s' '{"origin":"http://127.0.0.1:4137","token":"fb_…"}' > ~/.myboard/credentials)
```

To keep the file in another folder, set `MYBOARD_HOME` to that folder.

### claude.ai, Claude Desktop and Cowork

Customize → Plugins → add marketplace `Founds-ai/myboard-plugin` → Connect.

Chat runs no hooks, so there the agent records requests itself with `board_log`. The skill tells
it how.

### Other apps

- **ChatGPT**: Settings → Security → Developer mode → Plugins → + → `https://board.founds.dev/api/mcp`,
  with OAuth.
- **Codex, Cursor, Hermes, Gemini, Antigravity**: installer coming — `install.sh`, landing in this repo next.

## What is in it

| Path | What it is |
|---|---|
| `plugins/myboard/` | The cloud plugin. `.mcp.json` points at `https://board.founds.dev/api/mcp` (OAuth). |
| `plugins/myboard-local/` | The Mac app plugin. `.mcp.json` points at `http://127.0.0.1:4137/api/mcp`; `scripts/token.sh` supplies the token. |
| `shared/skills/myboard/` | The skill. `build` copies it into each plugin. |
| `ORIGIN` | The board origin, stamped into `plugins/myboard/`, the skill and this README. |

Both plugins carry the same two hooks, `mcp_tool` calls to the plugin's own server: `UserPromptSubmit`
calls `board_capture`, and `Stop` calls `board_stop`. There is no `SessionStart` hook, because
Claude Code refuses `mcp_tool` hooks on that event.

## Develop

```bash
npm run build                                # skill copies + dist/myboard.zip (reproducible)
npm run validate                             # manifests, marketplace, skills, hooks, URLs, modes, no bin/, claude plugin validate
npm run set-origin -- <origin>               # re-stamp the board origin in place
npm run set-origin -- <origin> --out <dir>   # stamp a copy instead, for local tests
npm run set-origin -- <origin> --out <dir> --local-origin <origin>   # the copy's myboard-local too
```

`<origin>` is `scheme://host[:port]` and nothing after it. `set-origin` refuses a stamp it could not
undo byte for byte, and re-points `myboard-local` only in a `--out` copy, never in place.

`build` makes the zip from a staging copy with fixed file times, sorted entries and `zip -X`, builds
it twice, and fails if the two archives differ, so the same sources always give the same sha256.

Edit the skill in `shared/skills/myboard/`, never in a plugin's copy. Run `build`, then commit the
copies with it: a marketplace installs straight from this repo.
