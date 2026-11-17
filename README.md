# MyBoard plugins

MyBoard is a project board for AI agents. Every request you give an agent is captured in the
project of the folder you are working in, and the agent files it as a task, bug, idea or decision.

## Quick start

1. **Get a board.** Install the MyBoard Mac app, or sign in to the hosted board at
   https://board.founds.dev.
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
token comes from the MyBoard app's `/setup` screen, and lives in
`${MYBOARD_HOME:-~/.myboard}/credentials`, mode 600. `sh install.sh --local --token <token>` writes
that file and installs the plugin in one go (see below). To write the file by hand, with your
token in place of `fb_…`:

```bash
mkdir -p ~/.myboard
(umask 077; printf '%s' '{"origin":"http://127.0.0.1:4137","token":"fb_…"}' > ~/.myboard/credentials)
```

To keep the file in another folder, set `MYBOARD_HOME` to that folder.

### Codex

Needs **Codex 0.149.0 or later**, the first release that runs the plugin's hooks. Check with
`codex --version`; update with `brew upgrade codex` if Homebrew installed it, else
`npm i -g @openai/codex`. `install.sh` refuses an older Codex and says so.

```bash
codex plugin marketplace add Founds-ai/myboard-plugin
codex plugin add myboard@myboard
codex mcp login myboard
```

Then **approve MyBoard's hooks once**: start `codex` and choose **Trust all and continue** when it
says "Hooks need review" (or trust them in `/hooks`). Codex runs no hook until you do, and
`codex exec` never asks, so until then nothing is captured. MyBoard does not approve them for you.

The plugin carries the skill, the `myboard` MCP server and two hooks: `UserPromptSubmit` calls
`board_capture` and `Stop` calls `board_stop`, both `mcp_tool` calls to the plugin's server, which
Codex names plainly `myboard`. `myboard-local` adds a third: `PostToolUse` after `apply_patch`
calls `board_tool`. The server approves `board_write`, which edits a record
and moves its card (a status change), so Codex runs it without asking, and so can `codex exec`,
which never asks and would refuse it. Codex still asks before `board_move`, which can also move
a whole folder to the trash, and before the tools that reach outside the board.

With the MyBoard Mac app, install `myboard-local@myboard` instead and skip the login: its server
reads the token from `~/.myboard/credentials` (always that path: Codex gives the helper no
`MYBOARD_HOME`). `sh install.sh --local --token-file <file> --only codex` does all of it.

Codex reads `.agents/plugins/marketplace.json`, which lists `codex/myboard` and
`codex/myboard-local`, in preference to `.claude-plugin/marketplace.json`.

### claude.ai, Claude Desktop and Cowork

Customize → Plugins → add marketplace `Founds-ai/myboard-plugin` → Connect.

Chat runs no hooks, so there the agent records requests itself with `board_log`. The skill tells
it how.

### Other apps

- **ChatGPT**: Settings → Security → Developer mode → Plugins → + → `https://board.founds.dev/api/mcp`,
  with OAuth.
- **Cursor, Hermes, Gemini CLI, Antigravity**: `install.sh` sets them up (below). They need the
  board token, because their hooks reach the board through `~/.myboard/hook.sh`.

### Your token

Wherever this README says `--token-file <file>`, `<file>` is a file holding your MyBoard token. The
board makes the token on its **Connect an agent** screen and shows it once:

- **Mac app**: press **Make the token**. One token serves every AI app on that Mac.
- **Hosted board**: open the Cursor, Gemini CLI or Hermes tab and press **Create an agent token**.
  Claude Code and Codex need none on the hosted board: they sign in instead.

Copy it, then save it without it reaching your shell history (macOS; elsewhere, paste it into the
file with an editor and `chmod 600` it):

```bash
(umask 077; pbpaste > ~/myboard-token)
```

The board keeps only the token's hash, so it cannot show it again; if you lose it, make another.

### Cursor

`sh install.sh --token-file <file> --only cursor` key-merges `~/.cursor/mcp.json` (the `myboard`
server, with the token and `x-myboard-folder: ${workspaceFolder}`) and `~/.cursor/hooks.json`
(`sessionStart`, `beforeSubmitPrompt` and `stop` run `hook.sh`). It also adds the skill to
`~/.cursor/skills/myboard` and a rule, `~/.cursor/rules/myboard.mdc`. Cursor's prompt hook cannot
hand the agent the project, so the rule tells it to call `board_open`. Turn the server on when
Cursor asks. `mcp.json` then holds the token, so it is made private (mode 600). A `myboard` server
of your own there is never replaced: the installer stops and says so.

Cursor's "Include Third-Party Plugins, Skills, and Other Configs" setting, on by default, can load
the Claude Code plugin as well. The board drops a prompt captured twice within 10 s, or turn the
setting off. To add only the cloud board's MCP server, without hooks, use one of the links in
`cursor/install-links.txt`.

### Hermes

`sh install.sh --token-file <file> --only hermes` sets `mcp_servers.myboard` and
`hooks.pre_llm_call` with `hermes config set`, puts the token in Hermes's `.env` as
`MCP_MYBOARD_API_KEY`, and adds the skill to `~/.hermes/skills/myboard`. Hermes rewrites
`config.yaml` whole when it saves, dropping comments, so MyBoard edits it only through Hermes and
keeps a safety copy first.

Then **approve MyBoard's hooks once**: start `hermes` in a terminal and answer **y** when it asks
"Allow this hook to run?", once for `pre_llm_call` and once for `post_tool_call`. Hermes asks once
per hook, and `hermes -z`, cron and the gateway never ask, so until then nothing is captured.
MyBoard does not approve them for you.

### Gemini CLI and Antigravity

`sh install.sh --token-file <file> --only gemini,antigravity` writes:

- **Gemini CLI**: the extension `~/.gemini/extensions/myboard`, with the MCP server, the skill,
  `GEMINI.md`, and hooks on `SessionStart`, `BeforeAgent` and `AfterAgent`. Gemini loads it at its
  next start.
- **Antigravity**: the plugin `~/.gemini/config/plugins/myboard`, with the MCP server, the skill
  and an always-on rule. No Antigravity hook is given your prompt, so the rule has the agent
  record each request with `board_log`.

What each app sends and expects is in [docs/clients.md](docs/clients.md).

### Every app at once: install.sh

`install.sh` sets up this machine: it writes the token to `~/.myboard/credentials` (mode 600),
installs the hook client `~/.myboard/hook.sh`, then connects every app it detects: Claude Code,
Codex, Cursor, Hermes, Gemini CLI and Antigravity. Its last lines say what is left to you; for
Codex and Hermes that is approving MyBoard's hooks once, when the app asks.

The board serves it, so one line does it all, with your token saved as `~/myboard-token`
([Your token](#your-token)):

```bash
curl -fsSL https://board.founds.dev/install | sh -s -- --token-file ~/myboard-token
```

From a copy of this repo:

```bash
sh install.sh --token-file <file>           # the cloud board, token read from <file>
sh install.sh --local --token-file <file>   # the board in the MyBoard Mac app
sh install.sh                               # on a terminal: asks for the token, without echoing it
sh install.sh --dry-run                     # print every step, change nothing
sh install.sh --uninstall                   # take back exactly what it added
```

### A board of your own

A board you host serves its own installer at `<origin>/install`. The plugins in this repo name
`board.founds.dev`, so for a board at any other origin `install.sh` takes another route:

- **Claude Code** gets the marketplace that board serves, `<origin>/plugin/marketplace.json`,
  whose plugin names the board.
- **Codex** gets no plugin, because it adds marketplaces only from git or a folder. Instead:
  - `[mcp_servers.myboard]` is added to `~/.codex/config.toml`, with `board_write` approved as
    the plugin approves it;
  - the plugin's two hooks go in `~/.codex/hooks.json`, and the skill in `~/.agents/skills/myboard`;
  - then sign in with `codex mcp login myboard`, and approve the hooks once.
  - A change you make to that table (a setting added, changed or taken out) is yours: a run
    again leaves the table as it is, and says so.
  - Run the installer of another board later and these make way: that board's server replaces
    this one, or, for the board the plugins name, all three come out before the plugin goes in.
    A table you changed is not replaced: the installer stops before changing anything, and says
    so.
- **An http board** (other than the Mac app, which is `--local`) is refused while Claude Code or
  Codex is in the run, because Claude Code installs plugins only over https. Name the apps that
  need no plugin with `--only`.
- **`--marketplace`**, when you give it, is used as it is.

Between the cloud plugin and `myboard-local` (`--local`), the one MyBoard installed before makes
way, in Claude Code and in Codex, so a prompt is captured once; one you installed yourself stays,
and the installer says how to remove it. An MCP server named `myboard` of your own in
`~/.codex/config.toml` would answer in place of the Codex plugin's, so the installer stops there
and says so.

`--token <token>` works too, but the token then lands in your shell history and shows in `ps`
while the installer runs: prefer `--token-file` or the prompt. `sh install.sh --help` lists the
rest: `--origin`, `--only`, `--marketplace` and `--yes`. It edits JSON with node, python3 or, on
macOS, osascript, and needs no `jq`.

What it adds is recorded in `~/.myboard/installed`, and `--uninstall` takes back exactly that:
- in a JSON file, the keys and array items it added, unless you changed them since (those stay,
  and it says so); a value it replaced gets the old one back;
- in a YAML, TOML, Markdown or `.env` file, the block between its marker lines;
- in Codex's `config.toml`, the `[mcp_servers.myboard]` table it added, and the blank line before
  it, when every setting in the table is one MyBoard wrote (as it wrote it, or as Codex wrote it
  back; one you took out may be missing): its lines go, and every other line and comment stays.
  A table holding a setting of yours stays whole, and it says so;
- in Hermes's `config.yaml`, the `mcp_servers.myboard` and `hooks.pre_llm_call` it set, with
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
| `plugins/myboard/` | The cloud plugin. `.mcp.json` points at `https://board.founds.dev/api/mcp` (OAuth). |
| `plugins/myboard-local/` | The Mac app plugin. `.mcp.json` points at `http://127.0.0.1:4137/api/mcp`; `scripts/token.sh` supplies the token. |
| `codex/myboard/`, `codex/myboard-local/` | The same two for Codex (`.codex-plugin/plugin.json`). The local one's `http_headers_helper` reads the token from `~/.myboard/credentials`. |
| `.agents/plugins/marketplace.json` | The Codex marketplace, `myboard`. Codex prefers it to `.claude-plugin/marketplace.json`. |
| `shared/skills/myboard/` | The skill. `build` copies it into each plugin, Claude's and Codex's. |
| `shared/hook.sh` | The hook client for apps whose hooks run a command. |
| `installer/install.src.sh` | The installer's source. `build` renders it into `install.sh`, with `hook.sh`, the skill, the JSON editor and the origin inside. |
| `installer/json/` | The JSON editor `install.sh` uses: `core.js` (with `node.js` or `jxa.js` for osascript) and the same in `engine.py`. |
| `install.sh` | The installer, one self-contained file. Generated: edit its source, not it. |
| `cursor/`, `gemini/`, `antigravity/` | The Cursor rule and install links, Gemini's `GEMINI.md`, Antigravity's rule: `build` puts the first three into `install.sh` and writes the links. |
| `docs/clients.md` | What each app sends the board and expects back, with sources: the contract for the board's hook answers. |
| `test/install-test.sh` | Tests for `hook.sh` and `install.sh`: a fake HOME, stub apps, a stub board. |
| `ORIGIN` | The board origin, stamped into `plugins/myboard/`, `codex/myboard/`, `install.sh`, the skill and this README. |

All four plugins carry the same hooks, `mcp_tool` calls to the plugin's own server:
`UserPromptSubmit` calls `board_capture`, `PostToolUse` calls `board_tool`, and `Stop` calls
`board_stop`. `board_tool` runs after Claude Code's to-do tools (TodoWrite, TaskCreate,
TaskUpdate), whose list becomes the progress of the request, and in the `-local` plugins after the
edit tools too (Claude Code's Write, Edit, MultiEdit and NotebookEdit; Codex's apply_patch), so a
record file written inside the Mac app's board gets its activity line. The cloud board is hosted
and can do nothing with a local file, so the cloud plugins skip that call; Codex's cloud plugin,
with no to-do hook to run, has no `PostToolUse` at all (`docs/clients.md`). Claude Code names that server
`plugin:<plugin>:myboard` and Codex plainly `myboard`. There is no `SessionStart` hook, because
Claude Code refuses `mcp_tool` hooks on that event.

## Develop

```bash
npm run build                                # skill copies, dist/myboard.zip (reproducible), install.sh
npm run validate                             # manifests, marketplace, skills, hooks, URLs, scripts, install.sh, claude plugin validate
npm test                                     # hook.sh and install.sh against a fake HOME and stubs (MYBOARD_TEST_SHELL=dash too)
npm run set-origin -- <origin>               # re-stamp the board origin in place
npm run set-origin -- <origin> --out <dir>   # stamp a copy instead, for local tests
npm run set-origin -- <origin> --out <dir> --local-origin <origin>   # the copy's myboard-local too
```

`<origin>` is `scheme://host[:port]` and nothing after it. `set-origin` refuses a stamp it could not
undo byte for byte, and re-points `myboard-local` only in a `--out` copy, never in place.

`build` makes the zip from a staging copy with fixed file times, sorted entries and `zip -X`, builds
it twice, and fails if the two archives differ, so the same sources always give the same sha256.

Edit the skill in `shared/skills/myboard/`, never in a plugin's copy, and the installer in
`installer/install.src.sh`, never `install.sh`. Run `build`, then commit the generated files with
their sources: a marketplace installs straight from this repo.

Codex keeps an installed plugin in a cache folder named after its `version`: bump it in
`codex/*/.codex-plugin/plugin.json` with every change. Codex updates it with
`codex plugin marketplace upgrade myboard` then `codex plugin add myboard@myboard`, which reinstalls.
