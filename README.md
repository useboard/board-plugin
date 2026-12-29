# Board plugins

Board is a project board for AI agents. Every request you give an agent is captured in the
project of the folder you are working in, and the agent files it as a task, bug, idea or decision.

## Quick start

1. **Get a board.** Install the Board Mac app, or sign in to the hosted board at
   https://app.useboard.dev (the plugins in this repo name `app.useboard.dev`).
2. **Connect.** On the board, open **Connect an agent** and pick the tab for your app: Claude Code,
   Codex, Cursor, Gemini CLI, Hermes, claude.ai, Claude Desktop or ChatGPT.
3. **Copy prompt**, and paste it into that app's agent. The agent runs the board's installer for
   that app and ends by saying what is left to you, such as signing in or approving the hooks once.

A tab that needs a token (in the Mac app, every coding agent's tab; on the hosted board, Cursor,
Gemini CLI and Hermes) has you make it there first, and its prompt carries it: see
[Your token](#your-token). A chat app's tab (claude.ai, Claude Desktop, ChatGPT) gives a connector
URL to paste in that app instead.

Then work as usual: each request you give the agent is filed in the project of the folder you work
in. The rest of this README is the same setup by hand.

## Install

Every repo is private, so nothing is fetched from GitHub: the board serves its installer, and the
installer connects every app it finds. With your token saved as `~/board-token`
([Your token](#your-token)):

```bash
curl -fsSL https://app.useboard.dev/install | sh -s -- --token-file ~/board-token
```

For the board in the Board Mac app, add `--local`. It needs the Board Mac app (1.1.0 or later):
an older app is refused before anything changes, with "Update the Board Mac app first (Board menu
→ Check for Updates), then run this again."

### Claude Code

The installer adds the marketplace the board serves, `https://app.useboard.dev/plugin/board/marketplace.json`,
and installs `board@board` (or `board-local@board` with `--local`). Then, in Claude Code, run
`/mcp`, select `plugin:board:board` and choose **Authenticate**. That is the only setup. One
install covers every folder: your first prompt in a folder binds it to its project, and creates
the project if the folder is new.

`board-local` talks to the board in the Mac app at `http://127.0.0.1:4137`, with no Authenticate
step. Its token comes from the Board app's **Connect an agent** screen, and lives in
`${BOARD_HOME:-~/.board}/credentials`, mode 600. To write the file by hand, with your token in
place of `fb_…`:

```bash
mkdir -p ~/.board
(umask 077; printf '%s' '{"origin":"http://127.0.0.1:4137","token":"fb_…"}' > ~/.board/credentials)
```

To keep the file in another folder, set `BOARD_HOME` to that folder.

### Codex

Needs **Codex 0.149.0 or later**, the first release that runs `mcp_tool` hooks. Check with
`codex --version`; update with `brew upgrade codex` if Homebrew installed it, else
`npm i -g @openai/codex`. `install.sh` refuses an older Codex and says so.

Codex adds a plugin marketplace only from git or a folder, so the installer connects it without a
plugin, through its own config:

- `[mcp_servers.board]` in `~/.codex/config.toml`, sending `x-board-client`, with `board_write`
  approved (it edits a record and moves its card, so Codex runs it without asking, and so can
  `codex exec`, which never asks; Codex still asks before `board_move` and the tools that reach
  outside the board); for the Mac app's board, an `http_headers_helper` that reads the token from
  `~/.board/credentials` (always that path: Codex gives the helper no `BOARD_HOME`);
- the hooks in `~/.codex/hooks.json`: `UserPromptSubmit` calls `board_capture` and `Stop` calls
  `board_stop`, and for the Mac app's board `PostToolUse` after `apply_patch` calls `board_tool`;
- the skill in `~/.agents/skills/board`.

Then sign in once with `codex mcp login board` (not for the Mac app's board), and **approve
Board's hooks once**: start `codex` and choose **Trust all and continue** when it says "Hooks need
review" (or trust them in `/hooks`). Codex runs no hook until you do, and `codex exec` never asks,
so until then nothing is captured. Board does not approve them for you.

With a clone of this repo, `--marketplace <clone>/marketplaces/board` installs the Codex plugins
(`codex/board`, `codex/board-local`) instead.

### claude.ai, Claude Desktop and Cowork

Customize → Plugins → upload `board.zip` (the board's **Connect an agent** screen offers it, and
`npm run build` makes it in `dist/`).

Chat runs no hooks, so there the agent records requests itself with `board_log`. The skill tells
it how.

### Other apps

- **ChatGPT**: Settings → Security → Developer mode → Plugins → + → `https://app.useboard.dev/api/mcp`,
  with OAuth.
- **Cursor, Hermes, Gemini CLI, Antigravity**: `install.sh` sets them up (below). They need the
  board token, because their hooks reach the board through `~/.board/hook.sh`.

### From the old plugins

An install made before the rename (`~/.myboard`, the `myboard` plugins) keeps working as it is.
Running the installer moves it over: the credentials move to `~/.board` (a stored
`board.founds.dev` origin becomes `https://app.useboard.dev`), every app is connected under the
new names, and then what the old install recorded is taken back, app by app; Claude Code allow
rules naming `mcp__plugin_myboard_myboard__…` in `~/.claude/settings.json` are renamed to the new
tool names (recorded, so `--uninstall` renames them back). `~/.myboard` goes once nothing of the
old install is left. An old plugin the old install did not record (one installed by hand) stays,
and the installer prints the one command that removes it; until then `~/.myboard/hook.sh` hands
over to `~/.board/hook.sh`. A `~/.board` this installer did not make (other than a hand-made
credentials file) is refused: set `BOARD_HOME` to install elsewhere.

The old `myboard` marketplace in this repo's root (`.claude-plugin/`, `.agents/`, `plugins/`,
`codex/`, `shared/skills/myboard/`) is frozen byte for byte (`test/legacy-frozen.sh`), so a
`claude plugin marketplace update myboard` changes nothing for those who still have it.

### Your token

Wherever this README says `--token-file <file>`, `<file>` is a file holding your Board token. The
board makes the token on its **Connect an agent** screen and shows it once:

- **Mac app**: press **Make the token**. One token serves every AI app on that Mac.
- **Hosted board**: open the Cursor, Gemini CLI or Hermes tab and press **Create an agent token**.
  Claude Code and Codex need none on the hosted board: they sign in instead.

Copy it, then save it without it reaching your shell history (macOS; elsewhere, paste it into the
file with an editor and `chmod 600` it):

```bash
(umask 077; pbpaste > ~/board-token)
```

The board keeps only the token's hash, so it cannot show it again; if you lose it, make another.

### Cursor

`sh install.sh --token-file <file> --only cursor` key-merges `~/.cursor/mcp.json` (the `board`
server, with the token and `x-board-folder: ${workspaceFolder}`) and `~/.cursor/hooks.json`
(`sessionStart`, `beforeSubmitPrompt` and `stop` run `hook.sh`). It also adds the skill to
`~/.cursor/skills/board` and a rule, `~/.cursor/rules/board.mdc`. Cursor's prompt hook cannot
hand the agent the project, so the rule tells it to call `board_open`. Turn the server on when
Cursor asks. `mcp.json` then holds the token, so it is made private (mode 600). A `board` server
of your own there is never replaced: the installer stops and says so.

Cursor's "Include Third-Party Plugins, Skills, and Other Configs" setting, on by default, can load
the Claude Code plugin as well. The board drops a prompt captured twice within 10 s, or turn the
setting off. To add only the cloud board's MCP server, without hooks, use one of the links in
`cursor/install-links.txt`.

### Hermes

`sh install.sh --token-file <file> --only hermes` sets `mcp_servers.board` and
`hooks.pre_llm_call` with `hermes config set`, puts the token in Hermes's `.env` as
`MCP_BOARD_API_KEY`, and adds the skill to `~/.hermes/skills/board`. Hermes rewrites
`config.yaml` whole when it saves, dropping comments, so Board edits it only through Hermes and
keeps a safety copy first.

Then **approve Board's hooks once**: start `hermes` in a terminal and answer **y** when it asks
"Allow this hook to run?", once for `pre_llm_call` and once for `post_tool_call`. Hermes asks once
per hook, and `hermes -z`, cron and the gateway never ask, so until then nothing is captured.
Board does not approve them for you.

### Gemini CLI and Antigravity

`sh install.sh --token-file <file> --only gemini,antigravity` writes:

- **Gemini CLI**: the extension `~/.gemini/extensions/board`, with the MCP server, the skill,
  `GEMINI.md`, and hooks on `SessionStart`, `BeforeAgent` and `AfterAgent`. Gemini loads it at its
  next start.
- **Antigravity**: the plugin `~/.gemini/config/plugins/board`, with the MCP server, the skill
  and an always-on rule. No Antigravity hook is given your prompt, so the rule has the agent
  record each request with `board_log`.

What each app sends and expects is in [docs/clients.md](docs/clients.md).

### Every app at once: install.sh

`install.sh` sets up this machine: it writes the token to `~/.board/credentials` (mode 600),
installs the hook client `~/.board/hook.sh`, then connects every app it detects: Claude Code,
Codex, Cursor, Hermes, Gemini CLI and Antigravity. Its last lines say what is left to you; for
Codex and Hermes that is approving Board's hooks once, when the app asks.

The board serves it, so one line does it all, with your token saved as `~/board-token`
([Your token](#your-token)):

```bash
curl -fsSL https://app.useboard.dev/install | sh -s -- --token-file ~/board-token
```

From a copy of this repo:

```bash
sh install.sh --token-file <file>           # the cloud board, token read from <file>
sh install.sh --local --token-file <file>   # the board in the Board Mac app (1.1.0 or later)
sh install.sh                               # on a terminal: asks for the token, without echoing it
sh install.sh --dry-run                     # print every step, change nothing
sh install.sh --uninstall                   # take back exactly what it added
```

### A board of your own

A board you host serves its own installer at `<origin>/install`, and its own marketplace:

- **Claude Code** gets `<origin>/plugin/board/marketplace.json`, whose plugin names the board.
  A board too old to serve it answers 404, and the installer says so in one line and stops there.
- **Codex** is connected through its config, as above, with the server at `<origin>/api/mcp`.
  A change you make to that table (a setting added, changed or taken out) is yours: a run again
  leaves it as it is, and says so. Run the installer of another board later and the table makes
  way for that board's; a table you changed is not replaced: the installer stops before changing
  anything, and says so.
- **An http board** (other than the Mac app, which is `--local`) is refused while Claude Code or
  Codex is in the run, because Claude Code installs plugins only over https. Name the apps that
  need no plugin with `--only`.
- **`--marketplace`**, when you give it (a clone's `marketplaces/board`), is used as it is, by
  Claude Code and Codex. A source with no marketplace named `board` is refused, and what it added
  is removed again: a git source of this repo is one, since its root holds the old plugins.

Between `board` and `board-local` (`--local`), the one Board installed before makes way, in Claude
Code and in Codex, so a prompt is captured once; one you installed yourself stays, and the
installer says how to remove it. An MCP server named `board` of your own in
`~/.codex/config.toml` or Cursor's `mcp.json` is never replaced: the installer stops there and
says so.

`--token <token>` works too, but the token then lands in your shell history and shows in `ps`
while the installer runs: prefer `--token-file` or the prompt. `sh install.sh --help` lists the
rest: `--origin`, `--only`, `--marketplace` and `--yes`. It edits JSON with node, python3 or, on
macOS, osascript, and needs no `jq`.

What it adds is recorded in `~/.board/installed`, and `--uninstall` takes back exactly that:
- in a JSON file, the keys and array items it added, unless you changed them since (those stay,
  and it says so); a value it replaced gets the old one back;
- in a YAML, TOML, Markdown or `.env` file, the block between its marker lines;
- in Codex's `config.toml`, the `[mcp_servers.board]` table it added, and the blank line before
  it, when every setting in the table is one Board wrote (as it wrote it, or as Codex wrote it
  back; one you took out may be missing): its lines go, and every other line and comment stays.
  A table holding a setting of yours stays whole, and it says so;
- in Hermes's `config.yaml`, the `mcp_servers.board` and `hooks.pre_llm_call` it set, with
  `hermes config unset`, unless you changed them since;
- a file it wrote whole is deleted if unchanged, else kept aside as `<file>.<time>.yours`.

A command it runs in Claude Code, Codex or Hermes is recorded before it runs, so one that an
interrupt (Ctrl-C) let finish is still taken back; one that never finished, `--uninstall` finds
not there and passes over. A run again records a plugin that came from the marketplace it added
but is on no record, as an interrupted run of an earlier installer leaves it.

Before its first edit of a file you had, it keeps a safety copy, `<file>.<time>.bak`. It never
restores one by itself and never deletes one: they are yours to restore or remove. A file it
cannot rewrite without losing something (comments, duplicate keys, numbers that would be
rewritten, markers that are not one pair) is refused and left as it is.

`hook.sh <event> <client>` is how apps whose hooks run a command reach the board. It reads the
hook's JSON on stdin, posts it to `<origin>/api/agents/hook`, prints the board's answer (or `{}`;
Cursor's prompt hook gets `{"continue":true}`), and always exits 0, so a board that is down never
breaks the app. It sends at most 256 KB and
waits 5 s for the answer. From Hermes it sends up to 8 MB and waits 9 s: Hermes's payload
carries the whole conversation (the board reads only its last user turn), and Hermes allows its
hook 10 s.

## What is in it

| Path | What it is |
|---|---|
| `marketplaces/board/` | The `board` marketplace: `.claude-plugin/marketplace.json` (Claude Code) and `.agents/plugins/marketplace.json` (Codex). |
| `marketplaces/board/plugins/board/` | The cloud plugin. `.mcp.json` points at `https://app.useboard.dev/api/mcp` (OAuth) and sends `x-board-client` and `x-board-entrypoint`. |
| `marketplaces/board/plugins/board-local/` | The Mac app plugin. `.mcp.json` points at `http://127.0.0.1:4137/api/mcp`; `scripts/token.sh` supplies the token. |
| `marketplaces/board/codex/board/`, `.../codex/board-local/` | The same two for Codex (`.codex-plugin/plugin.json`). The local one's `http_headers_helper` reads the token from `~/.board/credentials`. |
| `shared/skills/board/` | The skill: the rules. `build` copies it, and the pointers below, into each plugin, Claude's and Codex's. |
| `shared/skills/{fill-my-board,plan-my-week,meeting-to-tasks,weekly-report,keep-clients-current,where-we-left-off,review-docs}/` | One pointer for each skill Board comes with, so it stands in the app's own skill list (`/board:plan-my-week`). It holds no steps: it reads them from Board with `board_skills`, which also knows whether the person switched it off. |
| `.claude-plugin/`, `.agents/`, `plugins/`, `codex/`, `shared/skills/board/` | The old `board` marketplace, frozen byte for byte (`test/legacy-frozen.sha256`) for those who still have it. Never edited, never built. |
| `shared/hook.sh` | The hook client for apps whose hooks run a command. It sends `x-board-client`. |
| `installer/install.src.sh` | The installer's source. `build` renders it into `install.sh`, with `hook.sh`, the skill, the JSON editor, the origin and the version inside. |
| `installer/json/` | The JSON editor `install.sh` uses: `core.js` (with `node.js` or `jxa.js` for osascript) and the same in `engine.py`. |
| `install.sh` | The installer, one self-contained file. Generated: edit its source, not it. |
| `cursor/`, `gemini/`, `antigravity/` | The Cursor rule and install links, Gemini's `GEMINI.md`, Antigravity's rule: `build` puts the first three into `install.sh` and writes the links. |
| `docs/clients.md` | What each app sends the board and expects back, with sources: the contract for the board's hook answers. |
| `test/install-test.sh` | Tests for `hook.sh` and `install.sh`: a fake HOME, stub apps, a stub board. |
| `ORIGIN` | The board origin, stamped into `marketplaces/board/plugins/board/`, `marketplaces/board/codex/board/`, `install.sh`, the skill and this README. |
| `package.json` `version` | Sent as `x-board-client` by every config and by `hook.sh`, so the board answers in Board's words; each plugin's `version` is the same (`validate` checks). |

All four new plugins carry the same hooks, `mcp_tool` calls to the plugin's own server:
`UserPromptSubmit` calls `board_capture`, `PostToolUse` calls `board_tool`, and `Stop` calls
`board_stop`. `board_tool` runs after Claude Code's to-do tools (TodoWrite, TaskCreate,
TaskUpdate), whose list becomes the progress of the request, and in the `-local` plugins after the
edit tools too (Claude Code's Write, Edit, MultiEdit and NotebookEdit; Codex's apply_patch), so a
record file written inside the Mac app's board gets its activity line. The cloud board is hosted
and can do nothing with a local file, so the cloud plugins skip that call; Codex's cloud plugin,
with no to-do hook to run, has no `PostToolUse` at all (`docs/clients.md`). Claude Code names that server
`plugin:<plugin>:board` and Codex plainly `board`. There is no `mcp_tool` hook on `SessionStart`,
because Claude Code refuses those on that event: the Claude Code plugins run a command hook there,
`hooks/session-start.sh`, which prints fixed context and Board's rules (the board's
`lib/mcp/guide.ts` `sessionGuide`, held to it by the board's `plugin-bundle-test`).

Claude Code 2.1.268 and later leave the to-do tools out on every model newer than Opus 4.7,
Sonnet 4.6 and Haiku 4.5 unless `CLAUDE_CODE_ENABLE_TODO_TOOLS=1`, so the to-do hook never ran on
the default model (board `bugs/1152`). The installer sets it in the `env` block of
`~/.claude/settings.json` when it installs a Claude Code plugin, on record for `--uninstall`, and
leaves a value the person set there alone.

## Develop

```bash
npm run build                                # skill copies, dist/board.zip (reproducible), install.sh
npm run validate                             # the frozen tree, manifests, marketplace, skills, hooks, URLs, headers, scripts, install.sh, claude plugin validate
npm test                                     # the frozen tree, hook.sh and install.sh against a fake HOME and stubs (BOARD_TEST_SHELL=dash too)
npm run set-origin -- <origin>               # re-stamp the board origin in place
npm run set-origin -- <origin> --out <dir>   # stamp a copy instead, for local tests
npm run set-origin -- <origin> --out <dir> --local-origin <origin>   # the copy's board-local too
```

`<origin>` is `scheme://host[:port]` and nothing after it. `set-origin` refuses a stamp it could not
undo byte for byte, re-points `board-local` only in a `--out` copy, never in place, and never
touches the frozen tree.

`build` makes the zip from a staging copy with fixed file times, sorted entries and `zip -X`, builds
it twice, and fails if the two archives differ, so the same sources always give the same sha256.

Edit a skill in `shared/skills/`, never in a plugin's copy, and the installer in
`installer/install.src.sh`, never `install.sh`. Run `build`, then commit the generated files with
their sources: a marketplace installs straight from this repo.

`install.sh`'s stamp line is `BOARD_DEFAULT_ORIGIN='<origin>'`: a board serving the file rewrites
that one line to itself, and leaves `PLUGIN_ORIGIN` alone.

Codex keeps an installed plugin in a cache folder named after its `version`: bump `package.json`'s
`version` and every plugin's with every change.
