# What each app sends MyBoard, and what it expects back

Checked 2026-10-02. This is the contract the board's hook answers are written against
(`board_capture` and `board_stop` over MCP, and `POST /api/agents/hook` for `hook.sh`). Every fact
is marked:

- **Proven**: watched on this Mac against a stub board, with the version named.
- **Docs**: the vendor's documentation, linked.
- **Source**: the vendor's source code, file named.

## At a glance

| App | How MyBoard is installed | How a prompt reaches the board | How the folder reaches the board | Approval the person gives once |
|---|---|---|---|---|
| Claude Code | plugin `myboard` / `myboard-local` | `mcp_tool` hooks: `board_capture`, `board_stop` | `cwd` in `board_capture` | none |
| Codex ≥ 0.149.0 | plugin `myboard` / `myboard-local` (`codex/`) | `mcp_tool` hooks: `board_capture`, `board_stop` | `cwd` in `board_capture` | trust the hooks (TUI) |
| Cursor | `~/.cursor/mcp.json`, `hooks.json`, skill, rule | `hook.sh` on `sessionStart`, `beforeSubmitPrompt`, `stop` | `workspace_roots` in the hook; `x-myboard-folder: ${workspaceFolder}` | turn the MCP server on |
| Hermes | `hermes config set`, `.env`, skill | `hook.sh` on `pre_llm_call` | `cwd` in the hook; `x-myboard-folder: ${workspaceFolder}` | allow the shell hook |
| Gemini CLI | extension `~/.gemini/extensions/myboard` | `hook.sh` on `SessionStart`, `BeforeAgent`, `AfterAgent` | `cwd` in the hook; `x-myboard-folder: ${workspacePath}` | none |
| Antigravity | plugin `~/.gemini/config/plugins/myboard` | none: the agent calls `board_log` | `board_open({folder})` by the agent | turn the plugin on |

`hook.sh <event> <client>` posts the app's hook JSON unchanged to
`<origin>/api/agents/hook?event=<event>&client=<client>` with the bearer token, and prints the
board's answer, or, when anything fails, `{}`. Cursor's `beforeSubmitPrompt` (`prompt cursor`)
gets `{"continue":true}` instead, because Cursor documents no `{}` answer there. So for every
command-hook app below, **the board's answer is exactly what the app reads**, in that app's own
shape. It sends a payload of up to
256 KB, or up to 8 MB when `client=hermes`; a larger one is not sent, and the app gets `{}`. It
gives the board 2 s to connect and 5 s in all to answer, or 9 s for Hermes.

### What the board must get right (for A7 and A8)

1. **Codex's Stop takes no `hookSpecificOutput`.** Codex parses hook output strictly
   (`deny_unknown_fields`). On Stop it accepts only `continue`, `stopReason`, `systemMessage`,
   `suppressOutput`, `decision` and `reason`. Claude's `{"hookSpecificOutput":{…}}` on Stop is
   rejected as "invalid stop hook JSON output" and the turn just ends. To make Codex continue:
   `{"decision":"block","reason":"<reminder>"}`. Proven, 0.160.0. The plan's `hook-output.ts`
   table puts `codex` with `claude-code`; that holds for UserPromptSubmit, not for Stop.
2. **`stop_hook_active` has two types.** Claude Code's `mcp_tool` input gives the string `"true"`
   or `"false"`. Codex keeps the JSON type, so it is the boolean `true` or `false`. Gemini sends a
   boolean. Accept both.
3. **Loops are the board's to stop.** Codex has no cap on Stop continuations. Gemini's only cap is
   100 turns. Answer `{}` whenever `stop_hook_active` is true, as the board already plans to.
4. **Gemini re-runs BeforeAgent on every AfterAgent retry, with the retry reason as `prompt`.**
   Do not capture the board's own reminder as a request.
5. **`cwd` is the real path.** Codex and Hermes resolve symbolic links: a repo opened as
   `/Users/x/data/repo` arrives as `/Volumes/Disk/data/repo`. Proven for both.
6. **Hermes sends the whole conversation every turn, and the board reads only its last user
   turn.** Its `pre_llm_call` payload carries `extra.conversation_history` (588 bytes on the
   first turn here, growing every turn), so `hook.sh` lets Hermes send up to 8 MB. The board's
   `/api/agents/hook` takes the prompt from `extra.user_message`, which is the last
   `"role": "user"` entry of that history, and ignores the rest of it.
7. **Gemini escapes `<` and `>`** in `additionalContext` (to `&lt;` and `&gt;`), so the project
   block should not need them.
8. **The board ignores an `x-myboard-folder` that was never filled in.** A header value that
   still looks like an unsubstituted `${…}` (Cursor's global `mcp.json` may send
   `${workspaceFolder}` as it is) is treated as absent. The folder then comes from the hook
   (`workspace_roots[0]` for Cursor) or from the agent's `board_open({folder})`.

## Claude Code

Installed as a plugin (README). Sources: [hooks reference](https://code.claude.com/docs/en/hooks)
(modified 2026-10-01) and the 2026-10-02 spike (Claude Code 2.1.245).

- **Server name** in an `mcp_tool` hook: `plugin:<plugin>:<server>`, so
  `plugin:myboard:myboard`. A bare `myboard` fails with "not connected". Proven (spike).
- **Placeholders**: `"${prompt}"` and similar are filled from the hook's input. Booleans arrive
  as strings: `stop_hook_active` is `"true"` or `"false"`. Proven (spike).
- **SessionStart**: `mcp_tool` hooks are skipped at launch ("no MCP client context"). They run
  only when SessionStart fires again after `/clear` or a compaction. Docs, proven (spike).

UserPromptSubmit input (Docs, verbatim):

```json
{
  "session_id": "abc123",
  "transcript_path": "/Users/.../.claude/projects/.../00893aaf-19fa-41d2-8238-13269b9b3ca0.jsonl",
  "cwd": "/Users/...",
  "permission_mode": "default",
  "hook_event_name": "UserPromptSubmit",
  "prompt": "Write a function to calculate the factorial of a number"
}
```

Stop adds `stop_hook_active`, `last_assistant_message`, `background_tasks` and `session_crons`.

`board_capture` receives `{"prompt", "session_id", "cwd", "client": "claude-code"}`, and
`board_stop` receives `{"session_id", "stop_hook_active", "client": "claude-code"}`.

Answers:

| Event | To add context | To continue the turn | Nothing |
|---|---|---|---|
| UserPromptSubmit | `{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"…"},"systemMessage":"…"}` | | `{}` |
| Stop | | `{"decision":"block","reason":"…"}`, or `{"hookSpecificOutput":{"hookEventName":"Stop","additionalContext":"…"}}` (Proven: it continues) | `{}` |

Claude Code stops after 8 continuations in a row (`CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`). Docs.

## Codex

Proven live on Codex CLI **0.160.0** (`codex exec`) against a stub board and a stub model, with a
sandbox `CODEX_HOME`. Docs: [hooks](https://learn.chatgpt.com/docs/hooks),
[MCP](https://learn.chatgpt.com/docs/extend/mcp),
[plugins](https://developers.openai.com/plugins/build/plugins). Source: `openai/codex` at
`rust-v0.160.0` (`codex-rs/hooks`, `codex-rs/core-plugins`, `codex-rs/codex-mcp`).

**Install.** `codex plugin marketplace add <owner/repo | path>` then
`codex plugin add myboard@myboard`.
- The marketplace is `.agents/plugins/marketplace.json`. Codex reads it before
  `.claude-plugin/marketplace.json`. Proven: without it, Codex offers the Claude plugins.
- The plugin is `codex/myboard/.codex-plugin/plugin.json`, with `skills`, `mcpServers` and
  `hooks` paths.
- Codex copies it to `$CODEX_HOME/plugins/cache/myboard/<plugin>/<version>/` and writes
  `[plugins."myboard@myboard"] enabled = true` to `config.toml`.
- `codex plugin remove` and `codex plugin marketplace remove` undo both. Proven.

**Versions.** Release notes ([releases](https://github.com/openai/codex/releases)):

| Release | What it added |
|---|---|
| 0.124.0 | hooks are stable |
| 0.129.0 | hook trust |
| 0.131.0 | `codex plugin add/list/remove`, and plugin hooks on by default |
| 0.148.0 | `http_headers_helper` |
| 0.149.0 | `mcp_tool` hooks run (0.148.0 parses them and skips them) |

The installer requires **0.149.0**.

**Server name** in an `mcp_tool` hook: the plain key from the plugin's `.mcp.json`, `myboard`.
`plugin:myboard:myboard` fails. Proven. A `config.toml` `[mcp_servers.myboard]` would win over the
plugin's server of the same name (Source: `codex-mcp/src/catalog.rs`).

**Placeholders.** `"${field}"` filling a whole value keeps its JSON type; inside a longer string it
is text; a missing field fails the hook. Source: `hooks/src/engine/mcp_runner.rs`.

**Trust.** Codex runs a hook only after the person trusts it. Proven: without trust,
`codex exec` ran no hook and said nothing.
- At startup the TUI shows "Hooks need review" with "Trust all and continue".
- Trust is stored as `[hooks.state."myboard@myboard:hooks/hooks.json:user_prompt_submit:0:0"]`
  `trusted_hash = "sha256:…"`.
- `--dangerously-bypass-hook-trust` skips it for one run.
- MyBoard does not write trust for the person.

**What `board_capture` and `board_stop` received** (Proven, verbatim; `_meta.threadId` equals
`session_id`):

```json
{"prompt":"Reply DONE","session_id":"01a0fa53-e809-77a0-aaa4-7bf7c53a72c5","cwd":"/Volumes/Sheriff SSD/companyos-data/tmp/0048/c4-test/repo-live","client":"codex"}
{"session_id":"01a0fa53-e809-77a0-aaa4-7bf7c53a72c5","stop_hook_active":false,"client":"codex"}
{"session_id":"01a0fa53-e809-77a0-aaa4-7bf7c53a72c5","stop_hook_active":true,"client":"codex"}
```

**Hook inputs** (Source: `hooks/schema/generated/*.input.schema.json`):

| Event | Fields |
|---|---|
| UserPromptSubmit | `session_id`, `turn_id`, `transcript_path`, `cwd`, `hook_event_name`, `model`, `permission_mode`, `prompt` (optional: `agent_id`, `agent_type`) |
| Stop | `session_id`, `turn_id`, `transcript_path`, `cwd`, `hook_event_name`, `model`, `permission_mode`, `stop_hook_active` (boolean), `last_assistant_message` |
| SessionStart | `session_id`, `transcript_path`, `cwd`, `hook_event_name`, `model`, `permission_mode`, `source` |

`mcp_tool` also works on SessionStart in Codex (Proven), but the board has no tool for it, so the
plugin uses only UserPromptSubmit and Stop.

**Answers** (Proven; parsing is strict, so no other keys are allowed):

| Event | To add context | To continue the turn | Nothing |
|---|---|---|---|
| UserPromptSubmit | `{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"…"},"systemMessage":"…"}`, which reaches the model as a developer message | | `{}` |
| Stop | | `{"decision":"block","reason":"…"}`: `reason` becomes a new user message, `<hook_prompt hook_run_id="stop:…">…</hook_prompt>` | `{}` |

On Stop, `{"systemMessage":"…"}` shows a warning to the person and does not continue the turn (a
quiet-mode reminder). Codex has no continuation cap.

**Tool approval** (`bugs/1088`). Codex asks the person before it calls an MCP tool whose
annotations say destructive, or, unless they say read-only, open-world; `codex exec`, whose approval
policy is "never", refuses such a call instead (Source: `core/src/mcp_tool_call.rs`,
`requires_mcp_tool_approval`). A tool whose `approval_mode` is `"approve"` is never asked about, in
`codex exec` or interactively (`codex-mcp/src/mcp/mod.rs`). So the plugins' `.mcp.json` and the
installer's `config.toml` table approve `board_write`, which edits a record and changes its status.
`board_move` keeps the default, so Codex asks before it: it also deletes, moving a record or a
whole container to `.trash/`. So do the open-world tools (uploads, `board_file_delete`,
`board_meeting_create`, `board_app_act`). A person's own policy under
`[plugins."myboard@myboard".mcp_servers.myboard]` can only narrow the plugin's
(`core-plugins/src/loader.rs`, `restrict_to`).

Proven with 0.160.0 (`codex exec`, a stub model, and a stub MCP server offering the tools with the
board's annotations), 2026-11-17:

| Server | `board_write`, a status patch | `board_write`, a body edit | `board_move` | `board_upload` |
|---|---|---|---|---|
| `url` only (before) | "MCP tool call requires approval, but approval policy is never" | the same | the same | the same |
| the installer's table | ran | ran | refused, as before | refused, as before |
| the `myboard` plugin, stamped for the stub | ran | ran | refused, as before | refused, as before |

**Another board** (one the plugins in this repo do not name, at https). Codex adds
marketplaces only from git or a folder, so it cannot take the marketplace such a board serves.
`install.sh` connects it without the plugin:
- it appends `[mcp_servers.myboard]` (`url = "<origin>/api/mcp"`, and `board_write` approved) to
  `$CODEX_HOME/config.toml`, after a blank line;
- it puts the plugin's two hooks in `$CODEX_HOME/hooks.json` and the skill in
  `~/.agents/skills/myboard`;
- uninstall takes out the table's lines, and the blank line it put before them, and nothing else:
  blank and comment lines between them stay. It does so only when the table holds exactly the
  settings MyBoard wrote, as it wrote them or as Codex writes them back (a `tools` sub-table, after
  a `codex mcp add` or `remove` of another server), or some of them: one the person took out may
  be missing. A table holding a setting the person added or changed stays whole, with a line
  saying so. A run again leaves a table the person changed in any of these ways as it is; only a
  url-only table recorded by an installer from before `bugs/1088` (its record line has no gap
  field) is written again with the approval.

It does not run `codex mcp add --url`, which writes the same table: when the board offers OAuth,
that command then opens a browser and waits up to 300 s for a sign-in (`cli/src/mcp_cmd.rs`,
`DEFAULT_OAUTH_TIMEOUT_SECS`), and would stall an install an agent runs. Nor does it run
`codex mcp remove myboard`: Codex writes `config.toml` with `toml_edit`, which counts the blank
and comment lines above a table as part of it, so the person's comments above MyBoard's table
went with it (the C3–C5 review, I1), and it writes every other MCP server's table out again from
its parsed config (`core/src/config/edit.rs`, `replace_mcp_servers`). The table is checked with
`codex mcp get` before and after each edit; a `config.toml` Codex can no longer read is put back.

**Switching boards** leaves one connected (the C3–C5 review, I2):
- to another board connected without the plugin, MyBoard's table is replaced by one for the new
  board, unless the person changed it: then the installer stops before changing anything, the
  credentials file included;
- to a board the plugins name (or `--local`), the table, the two hooks and the skill MyBoard
  added come out before the plugin goes in. Left in, the `config.toml` server would answer in the
  plugin server's place, and four hooks would fire. Any one of their three record lines calls for
  this, and the server's line is dropped last, so a takeback that stops half way is taken up
  again by the next run; until it completes, the plugin is not added;
- between `myboard` and `myboard-local`, the one MyBoard installed (on record) is removed once the
  other is in; one the person installed stays, with a line saying how to remove it;
- a `myboard` server that is not MyBoard's plugin, in `config.toml` or listed while neither MyBoard
  plugin is on, would answer in the plugin's place, so the installer stops before the plugin;
- from the plugin to another board, the installer stops and asks the person to remove the plugin,
  as before.

Proven with 0.160.0 in a sandbox `CODEX_HOME`:
- `codex mcp get myboard` reads the server;
- the app-server's `hooks/list` loads both hooks (`source: user`, `untrusted` until approved);
- install then uninstall left `config.toml` byte for byte as it was (2026-11-17), with a
  trailing comment, a comment ending the last table, no last line end, CRLF line ends, and a
  comment above a table;
- a switch to another such board left one `[mcp_servers.myboard]`, at the new board, and a switch
  to the plugin left none, no `hooks.json` and no skill; uninstall after either left
  `config.toml` as it was before the first board.

**Authentication.**
- Cloud: OAuth, through `codex mcp login myboard`. It finds a plugin's server. Proven: it reached
  OAuth discovery.
- Mac app: `myboard-local`'s `http_headers_helper` runs `sh -c` with only HOME, PATH and locale
  variables, and prints `{"Authorization":"Bearer <token>"}` from `~/.myboard/credentials`.
  Proven: every request carried the token. It cannot see `MYBOARD_HOME`.

## Cursor

Config only: Cursor is not installed on this Mac. Sources: [hooks](https://cursor.com/docs/hooks),
[third-party hooks](https://cursor.com/docs/reference/third-party-hooks),
[MCP](https://cursor.com/docs/mcp), [install links](https://cursor.com/docs/mcp/install-links) and
[skills](https://cursor.com/docs/skills). Forum posts by Cursor staff are dated.

**Files.**
- `~/.cursor/hooks.json` is `{"version": 1, "hooks": {"<event>": [{"command": "…"}]}}`. User
  hooks run from `~/.cursor/`, through a shell.
- `~/.cursor/mcp.json` has `url` and `headers`. `${workspaceFolder}` is interpolated in `url` and
  `headers`. What it means in the global file is not documented; if Cursor sends it as it is,
  the board ignores the header (item 8 above).
- Skills are read from `~/.cursor/skills/`. User rules are read from `~/.cursor/rules/*.mdc`
  ([help center](https://cursor.com/help/customization/rules)).

Every hook receives:

```json
{
  "conversation_id": "string",
  "generation_id": "string",
  "model": "string",
  "model_id": "string",
  "model_params": [{ "id": "string", "value": "string" }],
  "hook_event_name": "string",
  "cursor_version": "string",
  "workspace_roots": ["<path>"],
  "user_email": "string | null",
  "transcript_path": "string | null"
}
```

| Event (`hook.sh` event) | Adds to the input | Answer |
|---|---|---|
| `sessionStart` (`session-start`) | `session_id`, `is_background_agent`, `composer_mode` | `{"additional_context":"…"}` (and optionally `"env"`). Fire-and-forget, and the context is often dropped: staff confirmed a race, 2026-04-09, and it still happened on 3.14.7, 2026-08-03 |
| `beforeSubmitPrompt` (`prompt`) | `prompt`, `attachments`; a 3.16.17 sample also had `session_id` and `composer_mode` | `{"continue": true}`, which `hook.sh` also prints when the board cannot answer. It **cannot add context** (staff, 2026-04-24) |
| `stop` (`stop`) | `status` (`completed`, `aborted` or `error`), `loop_count` | `{"followup_message":"…"}`, sent as the next user message, or `{}`. At most 5 follow-ups per script (`loop_limit`). Treat `loop_count > 0` as `stop_hook_active` |

Mapping (A8):

| Board field | Cursor field |
|---|---|
| prompt | `prompt` |
| session key | `conversation_id`, "the reliable correlation key" (staff, 2026-08-21) |
| folder | `workspace_roots[0]` |

Because `beforeSubmitPrompt` cannot inject the project block, the installer also writes the rule
`~/.cursor/rules/myboard.mdc`, which tells the agent to call `board_open` when the block is
missing. `cursor-agent -p` does not fire `beforeSubmitPrompt` or `stop` at all (staff,
2026-08-21).

**Third-party imports.** "Include Third-Party Plugins, Skills, and Other Configs" is on by default
(Settings → Agents → Third-Party Imports; the CLI ignores the toggle).
- It loads Claude Code's hooks from `~/.claude/settings.json`, mapping UserPromptSubmit to
  `beforeSubmitPrompt` and Stop to `stop`.
- Non-official reports (CLI 2026.09.10) say it also loads the Claude Code plugins enabled there,
  their hooks included.
- Its docs list only `command` and `prompt` hook types. Whether it runs the Claude plugin's
  `mcp_tool` hooks is not documented.
- So a person with MyBoard in both apps may get each prompt captured twice. The board drops an
  identical prompt within 10 s (A7), and the installer tells the person about the setting.

**Install link** (cloud board, OAuth): `cursor/install-links.txt`, written by `build.mjs`. CONFIG
is the server JSON without its name, base64-encoded, then URL-encoded the way Cursor's own
generator does it.

## Hermes

Proven live on **Hermes Agent 0.20.4** (`hermes -z`), with a sandbox `HERMES_HOME`, its free
OpenRouter model (`nvidia/nemotron-3-ultra-550b-a55b:free`) and a stub board. Docs, in the
installed copy:
- `website/docs/user-guide/features/hooks.md` (shell hooks, `pre_llm_call`, consent)
- `mcp.md`, `skills.md` and `reference/mcp-config-reference.md`

Source: `agent/shell_hooks.py`, `hermes_cli/config.py` and `hermes_cli/mcp_config.py`.

**Install.** MyBoard edits Hermes's config only through Hermes's own CLI.
- `hermes config set mcp_servers.myboard '{"url": "<origin>/api/mcp", "headers": {"Authorization": "Bearer ${MCP_MYBOARD_API_KEY}", "x-myboard-folder": "${workspaceFolder}"}}'`
- `hermes config set hooks.pre_llm_call '[{"command": "<hook.sh> prompt hermes", "timeout": 10}]'`

It does not use marker blocks in `config.yaml`, for two reasons:
- Hermes rewrites `config.yaml` with `yaml.dump` whenever it saves, which drops comments and so
  any marker lines.
- `hermes mcp add` is interactive.

Details:
- The token goes to Hermes's `.env` as `MCP_MYBOARD_API_KEY`, the name `hermes mcp add --auth
  header` uses, between marker lines; Hermes keeps comment lines in `.env`.
- `hermes config get` expands `${VAR}`, so a list read back is never written back. A
  `hooks.pre_llm_call` the person already has is left for them to edit.
- The hook command is parsed with `shlex` and run with no shell, so a custom `MYBOARD_HOME` is
  passed with `env`.

**Consent.** Hermes asks once per `(event, command)` at a terminal and stores the answer in
`$HERMES_HOME/shell-hooks-allowlist.json`. `hermes -z`, cron and the gateway never ask: they skip
an unapproved hook. Proven: no hook call before approval, one after `--accept-hooks`. MyBoard
leaves the approval to the person.

**`pre_llm_call` input** (Proven, verbatim, line breaks added; `conversation_history` already
holds the current message):

```json
{"hook_event_name":"pre_llm_call","tool_name":null,"tool_input":null,
 "session_id":"20261002_050513_c2cb53",
 "cwd":"/Volumes/Sheriff SSD/companyos-data/tmp/0048/c5-test/repo-h",
 "extra":{"task_id":"3b5a30fd-2356-42e5-8899-3565b0786ad1",
  "turn_id":"20261002_050513_c2cb53:3b5a30fd-2356-42e5-8899-3565b0786ad1:641f0145",
  "user_message":"Reply DONE",
  "conversation_history":[{"role":"user","content":"Reply DONE","timestamp":1790906713.5201569}],
  "is_first_turn":true,"model":"nvidia/nemotron-3-ultra-550b-a55b:free","platform":"cli",
  "sender_id":"","telemetry_schema_version":"hermes.observer.v1"}}
```

**Answer:** `{"context": "…"}`, appended to the user message of that turn. Proven: the model
answered "DONE ZEBRA" to the stub's context. `{}` adds nothing. Hermes has no shell-hook event
that continues a finished turn, so there is no stop hook.

Mapping (A8):

| Board field | Hermes field |
|---|---|
| prompt | `extra.user_message` (before skill injection): the last user turn, also the last `"role": "user"` entry of `extra.conversation_history` |
| session key | `session_id` |
| folder | `cwd` |

The board reads nothing else of `extra.conversation_history`. `hook.sh` sends Hermes payloads
of up to 8 MB (256 KB for every other app), because the history grows every turn.

**MCP.** Proven by `hermes mcp test myboard` and `hermes -z`:
- `Authorization` arrives as `Bearer <token>`, filled in from `.env`.
- `x-myboard-folder` is the session's working folder, as a real path. It was `/` for
  `hermes mcp test`, run from `/`.

## Gemini CLI

Config only: Gemini CLI is not installed on this Mac. Docs:
[hooks](https://geminicli.com/docs/hooks/), [hooks reference](https://geminicli.com/docs/hooks/reference/),
[extensions reference](https://geminicli.com/docs/extensions/reference/) and
[MCP servers](https://geminicli.com/docs/tools/mcp-server/). Source: `google-gemini/gemini-cli`
v0.62.0, `packages/core/src/hooks/types.ts` and `packages/cli/src/config/extension-manager.ts`.

**Install.** MyBoard writes the whole extension folder `~/.gemini/extensions/myboard/`:
- `gemini-extension.json` (mode 600). Its MCP server is
  `{"httpUrl": "<origin>/api/mcp", "headers": {"Authorization": "Bearer <token>", "x-myboard-folder": "${workspacePath}"}}`.
- `hooks/hooks.json`, `GEMINI.md` and `skills/myboard/SKILL.md`.

Gemini loads a folder written by hand; it needs install metadata only under
`security.allowedExtensions`. Extension hooks run with no trust prompt, even in folders Gemini
does not trust. Hook commands run through `bash -c`, from the project folder, with timeouts in
milliseconds.

Every hook receives `session_id`, `transcript_path`, `cwd`, `hook_event_name` and `timestamp`.

| Event (`hook.sh` event) | Adds to the input | Answer |
|---|---|---|
| `SessionStart` (`session-start`) | `source` (`startup`, `resume` or `clear`) | `{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"…"}}`, the first turn of the history (interactive) or put before the prompt (non-interactive) |
| `BeforeAgent` (`prompt`) | `prompt` | `{"hookSpecificOutput":{"hookEventName":"BeforeAgent","additionalContext":"…"}}`, added to the prompt for this turn only, inside `<hook_context>` |
| `AfterAgent` (`stop`) | `prompt`, `prompt_response`, `stop_hook_active` (boolean) | `{"decision":"block","reason":"…"}` retries the turn with `reason` as the new prompt; `{}` ends it |

Gemini reads `additionalContext` whatever the `hookEventName` (Source, `types.ts`). `{"continue":
false}` stops the agent loop. Use it never.

## Antigravity

Config only. Docs: [plugins](https://antigravity.google/docs/plugins),
[MCP](https://antigravity.google/docs/mcp), [rules](https://antigravity.google/docs/rules),
[hooks](https://antigravity.google/docs/hooks) and
[changelog](https://antigravity.google/docs/changelog). The raw Markdown of each page is at
`<page>.md`.

**Install.** MyBoard writes the whole plugin folder `~/.gemini/config/plugins/myboard/`, which
Antigravity 2.0, its IDE and its CLI read:
- `plugin.json`: `$schema`, `name` and `description` only, because the schema allows nothing
  else.
- `mcp_config.json` (mode 600):
  `{"mcpServers":{"myboard":{"serverUrl":"<origin>/api/mcp","headers":{"Authorization":"Bearer <token>"}}}}`.
  Expanding variables in headers is not documented, so there is no folder header.
- `skills/myboard/SKILL.md`.
- `rules/myboard.md`, with `trigger: always_on`. Its values are `model_decision`, `always_on`,
  `glob` and `manual`.

**No hooks.** Antigravity's hooks are `PreToolUse`, `PostToolUse`, `PreInvocation`,
`PostInvocation` and `Stop`. None of them is given the prompt: `PreInvocation` gets
`conversationId`, `workspacePaths`, `transcriptPath`, `artifactDirectoryPath`, `modelName`,
`invocationNum` and `initialNumSteps`. So Antigravity uses the hookless path:
- the rule tells the agent to call `board_open({folder})`, then `board_log({text})` once per
  request;
- the board's `initialize` instructions say the same.

If hooks are added later:

| Event | Answer |
|---|---|
| `PreInvocation` | `{"injectSteps":[{"ephemeralMessage":"…"}]}` |
| `Stop` | `{"decision":"continue","reason":"…"}` |

Both use camelCase JSON.

## Decisions (2026-10-02)

1. **Hermes payloads: the cap is per client.** `hook.sh` sends up to 8 MB for `client=hermes` and
   256 KB for every other app. The board's `/api/agents/hook` reads only the last user turn from
   Hermes's payload (item 6 above).
2. **An unfilled `x-myboard-folder` is ignored.** The board treats a value that still looks like
   `${…}` as absent (item 8 above).
3. **MyBoard never approves its own hooks.**
   - Codex ("Trust all and continue") and Hermes ("Allow this hook to run?") ask the person once,
     and the installer's last lines and the README tell them to.
   - The installer could have pre-approved exactly MyBoard's hooks: Codex `trusted_hash` from
     `hooks/list`, Hermes `shell-hooks-allowlist.json`. It does not, because those prompts exist
     to stop a program from enabling its own hooks.
4. **The board's time to answer is per client too.** `hook.sh` runs curl with
   `--max-time 9` for `client=hermes`, because Hermes allows its hook 10 s and its payload can
   be 8 MB, and `--max-time 5` for every other app. Every app keeps `--connect-timeout 2`.
   - Tested: a board that answers after 6 s reaches Hermes, while Cursor gets `{}` at 5 s.
   - Measured on this Mac: reading and posting an 8.38 MB payload to a local board took 2.1 s
     under `sh` and 1.0 s under `dash`.
   - So only a payload near 8 MB to a board that also takes nearly 9 s can pass Hermes's 10 s.
     Hermes then stops the hook and carries on without its context, as with any hook failure.
5. **A board the plugins do not name gets its own route.** `install.sh` keeps the stamp it was
   built with in `PLUGIN_ORIGIN`, which a board serving the file does not rewrite (it rewrites
   only `MYBOARD_DEFAULT_ORIGIN`), and compares the board's origin with it.
   - At https, Claude Code adds `<origin>/plugin/marketplace.json`, the marketplace the board
     serves, and Codex is connected without its plugin (above).
   - At http, other than the Mac app's `--local`, the install is refused while Claude Code or
     Codex is in it; Claude Code installs plugins only over https.
   - A `--marketplace` given is used as it is.
