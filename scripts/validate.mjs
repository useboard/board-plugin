#!/usr/bin/env node
// Validate the repo. Exits 1 if any check fails.
//
// Two trees. The old myboard marketplace at the root (.claude-plugin/, .agents/, plugins/, codex/,
// shared/skills/myboard/) is frozen: check 0 holds it to test/legacy-frozen.sha256, byte for
// byte, and nothing else here reads it. Every other check is of the board marketplace in
// marketplaces/board/, whose plugins are board and board-local.
//
//   0. the frozen tree is byte-identical to 990ae6e (test/legacy-frozen.sh), and the new
//      marketplace's name is not the frozen one's, so neither can stand in for the other
//   1. every JSON file parses (a file that does not is reported once)
//   2. every marketplace entry's source directory holds a plugin.json with the entry's name
//   3. each plugin's skills/ holds exactly shared/skills/ (but myboard), byte for byte (run build.mjs);
//      a pointer to one of the skills Board comes with is named after its folder and reads that one;
//      shared/skills/myboard/ is the frozen tree's
//   4. each plugin's hooks are exactly UserPromptSubmit -> board_capture, Stop -> board_stop and
//      PostToolUse -> board_tool, one per matcher in CLAUDE_TOOL_MATCHERS for that plugin (the
//      cloud plugin's board is hosted and can do nothing with a local file, so it has the to-do
//      matcher only), each with a timeout, all mcp_tool calls to plugin:<plugin name>:board.
//      Never an mcp_tool on SessionStart: Claude Code refuses those ("no MCP client context"); the one
//      SessionStart hook is a command hook, hooks/session-start.sh, which runs at launch.
//   5. .mcp.json declares the board server at <ORIGIN>/api/mcp (board), or at
//      http://127.0.0.1:4137/api/mcp (board-local; not checked in a stamped copy, which has no .git),
//      with the headers x-board-entrypoint: ${CLAUDE_CODE_ENTRYPOINT:-} and x-board-client:
//      <package.json version>; plugin.json's version is that version, and so is shared/hook.sh's
//      CLIENT_VERSION
//   6. every .sh is executable, on disk and in the git index, and parses with sh -n and
//      dash -n (where dash is installed); and
//      install.sh is current: what build.mjs would render from its sources now
//   7. no plugin has a top-level bin/ (claude.ai chat and Cowork refuse such a plugin)
//   8. `claude plugin validate` passes for each plugin and for the marketplace (60 s limit each)
//   9. the Codex marketplace (.agents/plugins/marketplace.json) lists exactly codex/board and
//      codex/board-local; each has a .codex-plugin/plugin.json of that name, the skill copies,
//      and hooks that are exactly UserPromptSubmit -> board_capture, Stop -> board_stop and, for
//      board-local only, PostToolUse (apply_patch) -> board_tool,
//      mcp_tool calls to the bare server name "board" (Codex does not use plugin:<p>:<s>) with
//      client "codex" and a timeout; its .mcp.json points board at <ORIGIN>/api/mcp, or at
//      http://127.0.0.1:4137/api/mcp with an http_headers_helper that is run here against a
//      fake HOME and must print the bearer header for a plain token and {} for anything else,
//      and is the installer's codex_token_helper; it sends x-board-client in http_headers;
//      and its tools approve exactly CODEX_APPROVED_TOOLS in installer/install.src.sh, the tools
//      the installer approves when it connects Codex without the plugin (bugs/1088)
//  10. cursor/install-links.txt is current: both links install <ORIGIN>/api/mcp as board; and
//      the Cursor rule, the Antigravity rule and GEMINI.md have the frontmatter their apps need,
//      and they and the skill tell the agent to call memory_recall() at the start of a session,
//      and to update the architecture map (canvas/architecture, board_canvas_draw) when it adds or
//      removes a top-level app, service, package or data store, only when the map already has items
//
// The zip's reproducibility is checked by build.mjs, which builds it twice.
// Usage: node scripts/validate.mjs
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { cursorServer, renderInstaller } from './render-installer.mjs'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const market = join(repo, 'marketplaces', 'board')
const SERVER = 'board'
const VERSION = JSON.parse(readFileSync(join(repo, 'package.json'), 'utf8')).version
const LOCAL_URL = 'http://127.0.0.1:4137/api/mcp'
// The tools after which Claude Code calls board_tool (plans/0059 1.8): the edit tools, whose file
// may be a record of the Mac app's board, and the to-do tools, whose list is a request's progress.
// The cloud board is hosted: a path on the agent's disk names nothing there, so a call after every
// edit would be a round trip for nothing (the A4 review), and the cloud plugin has the to-do one.
const EDIT_MATCHER = 'Write|Edit|MultiEdit|NotebookEdit'
const TODO_MATCHER = 'TodoWrite|TaskCreate|TaskUpdate'
const CLAUDE_TOOL_MATCHERS = { board: [TODO_MATCHER], 'board-local': [EDIT_MATCHER, TODO_MATCHER] }
/* Plus ONE SessionStart COMMAND hook, hooks/session-start.sh (12 Dec 2026): Claude Code runs command hooks at
   launch, and skips mcp_tool ones there (still refused below). It prints fixed context; it calls nothing. */
const START_HOOK = 'SessionStart -> (command hook)'
const START_COMMAND = 'sh "${CLAUDE_PLUGIN_ROOT}/hooks/session-start.sh"'
const hooksFor = (name) => [...(CLAUDE_TOOL_MATCHERS[name] ?? []).map(() => 'PostToolUse -> board_tool'), START_HOOK, 'Stop -> board_stop', 'UserPromptSubmit -> board_capture'].sort()
const NOT_SCANNED = new Set(['.git', 'node_modules', 'dist'])
const isRepo = existsSync(join(repo, '.git'))

const problems = []
const problem = (message) => {
  problems.push(message)
  console.log(`FAIL  ${message}`)
}
const ok = (message) => console.log(`ok    ${message}`)
const skip = (message) => console.log(`skip  ${message}`)
const rel = (path) => relative(repo, path) || '.'

function files(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((d) => {
    if (NOT_SCANNED.has(d.name) || d.name === '.DS_Store') return []
    const path = join(dir, d.name)
    return d.isDirectory() ? files(path) : [path]
  })
}

const subdirs = (dir) =>
  readdirSync(dir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)
    .sort()

const parsed = new Map()
/** A JSON file's content, or undefined. A file that does not parse is reported once. */
function readJson(path) {
  if (!parsed.has(path)) {
    try {
      parsed.set(path, JSON.parse(readFileSync(path, 'utf8')))
    } catch (error) {
      parsed.set(path, undefined)
      problem(`${rel(path)}: ${error.message}`)
    }
  }
  return parsed.get(path)
}

// 1. JSON
const jsonFiles = files(repo).filter((f) => f.endsWith('.json'))
const before = problems.length
for (const file of jsonFiles) readJson(file)
if (problems.length === before) ok(`${jsonFiles.length} JSON files parse`)

// 0. The frozen tree, and the two marketplaces' names
const frozen = spawnSync('sh', [join(repo, 'test', 'legacy-frozen.sh'), repo], { encoding: 'utf8' })
if (frozen.status !== 0) problem(`the frozen myboard marketplace changed:\n${frozen.stdout.trim()}`)
else ok('the frozen myboard marketplace is byte-identical to 990ae6e')
const oldName = readJson(join(repo, '.claude-plugin', 'marketplace.json'))?.name
const newName = readJson(join(market, '.claude-plugin', 'marketplace.json'))?.name
if (oldName !== 'myboard' || newName !== 'board') problem(`the marketplaces are named "${oldName}" (root) and "${newName}" (marketplaces/board); must be "myboard" and "board"`)
else ok('the frozen marketplace is myboard and the new one board')

// 2. Marketplace entries
const marketplacePath = join(market, '.claude-plugin', 'marketplace.json')
for (const entry of readJson(marketplacePath)?.plugins ?? []) {
  const where = `${rel(marketplacePath)} "${entry?.name}"`
  if (typeof entry?.source !== 'string') {
    skip(`${where}: source is not a local directory`)
    continue
  }
  const dir = join(market, entry.source)
  const manifestPath = join(dir, '.claude-plugin', 'plugin.json')
  if (!existsSync(dir)) problem(`${where}: source ${entry.source} does not exist`)
  else if (!existsSync(manifestPath)) problem(`${where}: ${entry.source} has no .claude-plugin/plugin.json`)
  else {
    const manifest = readJson(manifestPath) // a file that does not parse is already reported
    if (manifest && manifest.name !== entry.name) problem(`${where}: ${rel(manifestPath)} is named "${manifest.name}"`)
    else if (manifest) ok(`${where} -> ${rel(dir)}`)
  }
}

const pluginsDir = join(market, 'plugins')
const sharedSkills = join(repo, 'shared', 'skills')
const plugins = subdirs(pluginsDir)

// 3. Skill copies
const digest = (dir) =>
  existsSync(dir)
    ? new Map(files(dir).map((f) => [relative(dir, f), createHash('sha256').update(readFileSync(f)).digest('hex')]))
    : new Map()
// `board`, the rules; then a pointer for each skill Board comes with (board repo, lib/skills/own.ts;
// its `use-board` is `board` here). shared/skills/myboard is the frozen tree's.
const POINTERS = ['fill-my-board', 'plan-my-week', 'meeting-to-tasks', 'weekly-report', 'keep-clients-current', 'where-we-left-off', 'review-docs']
const skills = ['board', ...POINTERS]
{
  const there = subdirs(sharedSkills).filter((n) => n !== 'myboard').sort()
  if (there.join() !== [...skills].sort().join()) problem(`shared/skills/ holds [${there.join(', ')}], must hold [${[...skills].sort().join(', ')}]`)
}
for (const name of POINTERS) {
  const path = join(sharedSkills, name, 'SKILL.md')
  const text = existsSync(path) ? readFileSync(path, 'utf8') : ''
  const front = /^---\nname: ([^\n]+)\ndescription: ([^\n]+)\n---\n/.exec(text)
  if (front?.[1] !== name || front[2].length > 1024 || /[<>]/.test(front[2])) problem(`${rel(path)}: its frontmatter must be a name, ${name}, and a one-line description of at most 1,024 characters`)
  else if (!text.includes(`board_skills({name: "${name}"})`)) problem(`${rel(path)} does not read its steps from Board`)
  else ok(`${rel(path)} reads its steps from Board`)
}
for (const plugin of plugins) {
  const dir = join(pluginsDir, plugin, 'skills')
  const extra = existsSync(dir) ? readdirSync(dir).filter((n) => n !== '.DS_Store' && !skills.includes(n)) : []
  if (extra.length) problem(`${rel(dir)} holds ${extra.join(', ')}, which shared/skills/ does not; run node scripts/build.mjs`)
  for (const skill of skills) {
    const want = digest(join(sharedSkills, skill))
    const have = digest(join(dir, skill))
    const differ = [...new Set([...want.keys(), ...have.keys()])].filter((f) => want.get(f) !== have.get(f))
    if (differ.length) problem(`${rel(join(dir, skill))} differs from shared/skills/${skill} (${differ.join(', ')}); run node scripts/build.mjs`)
    else ok(`${rel(join(dir, skill))} matches shared/skills/${skill}`)
  }
}

// 4. Hooks, 5. server URL, 7. no bin/
function hookFiles(pluginDir, manifest) {
  const found = []
  const standard = join(pluginDir, 'hooks', 'hooks.json')
  if (existsSync(standard)) found.push([rel(standard), readJson(standard)])
  for (const entry of [manifest?.hooks].flat()) {
    const path = typeof entry === 'string' ? join(pluginDir, entry) : undefined
    if (path && path !== standard) found.push([rel(path), readJson(path)])
    else if (entry && typeof entry === 'object') found.push([`${rel(pluginDir)}/.claude-plugin/plugin.json#hooks`, entry])
  }
  return found
}

const origin = readFileSync(join(repo, 'ORIGIN'), 'utf8').trim()
const expectedUrl = { board: `${origin}/api/mcp`, 'board-local': LOCAL_URL }

for (const plugin of plugins) {
  const dir = join(pluginsDir, plugin)
  const manifest = readJson(join(dir, '.claude-plugin', 'plugin.json'))
  if (!manifest) continue
  const server = `plugin:${manifest.name}:${SERVER}`
  const at = problems.length
  const seen = []
  for (const [where, config] of hookFiles(dir, manifest)) {
    for (const [event, groups] of Object.entries(config?.hooks ?? {})) {
      for (const hook of (Array.isArray(groups) ? groups : []).flatMap((g) => g?.hooks ?? [])) {
        seen.push(`${event} -> ${hook?.type === 'mcp_tool' ? hook.tool : `(${hook?.type} hook)`}`)
        if (hook?.type === 'command' && event === 'SessionStart'
          && (hook.command !== START_COMMAND || !existsSync(join(dir, 'hooks', 'session-start.sh')))) {
          problem(`${where} SessionStart: the command hook must be exactly ${START_COMMAND}, and hooks/session-start.sh must exist`)
        }
        if (hook?.type !== 'mcp_tool') continue
        if (hook.server !== server) problem(`${where} ${event} -> ${hook.tool}: server is "${hook.server}", must be "${server}"`)
        if (event === 'SessionStart') {
          problem(`${where} SessionStart -> ${hook.tool}: Claude Code refuses mcp_tool hooks on SessionStart ("no MCP client context")`)
        }
        if (event === 'PostToolUse' && !(Number.isInteger(hook.timeout) && hook.timeout > 0 && hook.timeout <= 10)) {
          problem(`${where} PostToolUse -> ${hook.tool}: needs a timeout of 1-10 s, it runs after every edit`)
        }
      }
    }
    const matchers = (config?.hooks?.PostToolUse ?? []).map((g) => g?.matcher).sort()
    const wantMatchers = [...(CLAUDE_TOOL_MATCHERS[manifest.name] ?? [])].sort()
    if (matchers.join('\n') !== wantMatchers.join('\n')) {
      problem(`${where} PostToolUse matchers are [${matchers.join(', ')}], must be [${wantMatchers.join(', ')}]`)
    }
  }
  const HOOKS = hooksFor(manifest.name)
  if (seen.sort().join() !== HOOKS.join()) problem(`${rel(dir)}: hooks are [${seen.join(', ')}], must be exactly [${HOOKS.join(', ')}]`)
  if (problems.length === at) ok(`${rel(dir)}: hooks are exactly ${HOOKS.join(', ')}, on ${server}`)

  const mcpPath = join(dir, '.mcp.json')
  const url = existsSync(mcpPath) ? readJson(mcpPath)?.mcpServers?.[SERVER]?.url : undefined
  const want = expectedUrl[manifest.name]
  if (!url) problem(`${rel(mcpPath)} must declare the "${SERVER}" server, with a url`)
  else if (!want) skip(`${rel(mcpPath)}: no expected url for a plugin named "${manifest.name}"`)
  else if (want === LOCAL_URL && !isRepo) skip(`${rel(mcpPath)}: url ${url} not checked in a stamped copy`)
  else if (url !== want) problem(`${rel(mcpPath)}: url is ${url}, must be ${want}`)
  else ok(`${rel(mcpPath)}: ${SERVER} at ${url}`)
  // Claude Code fills it from CLAUDE_CODE_ENTRYPOINT, which says how it was started, so the board
  // can tell a run nobody watches from a session (bugs/1087); ":-" keeps an unset one quiet.
  // x-board-client says the plugin is a Board one, so the board answers in Board's words.
  const headers = existsSync(mcpPath) ? readJson(mcpPath)?.mcpServers?.[SERVER]?.headers : undefined
  const wantHeaders = { 'x-board-client': VERSION, 'x-board-entrypoint': '${CLAUDE_CODE_ENTRYPOINT:-}' }
  if (JSON.stringify(headers) !== JSON.stringify(wantHeaders)) problem(`${rel(mcpPath)}: headers must be ${JSON.stringify(wantHeaders)}, are ${JSON.stringify(headers)}`)
  if (manifest.version !== VERSION) problem(`${rel(dir)}/.claude-plugin/plugin.json: version is ${manifest.version}, must be package.json's ${VERSION}`)

  if (existsSync(join(dir, 'bin'))) problem(`${rel(dir)}/bin exists; claude.ai chat and Cowork refuse a plugin with a top-level bin/`)
  else ok(`${rel(dir)}: no top-level bin/`)
}

// 6. Shell scripts: executable on disk and in git, and parse with sh -n (and dash -n, where
//    dash is installed: it is the strictest common /bin/sh)
const shells = ['sh', ...(spawnSync('dash', ['-c', ':']).status === 0 ? ['dash'] : [])]
for (const file of files(repo).filter((f) => f.endsWith('.sh'))) {
  const index = isRepo ? spawnSync('git', ['ls-files', '-s', '--', rel(file)], { cwd: repo, encoding: 'utf8' }) : null
  const mode = index?.stdout?.split(' ')[0] || null
  const unparsed = shells
    .map((shell) => [shell, spawnSync(shell, ['-n', file], { encoding: 'utf8' })])
    .find(([, run]) => run.status !== 0)
  if ((statSync(file).mode & 0o111) === 0) problem(`${rel(file)} is not executable; chmod +x it`)
  else if (mode && mode !== '100755') problem(`${rel(file)} is in git as ${mode}, without its executable bit; git update-index --chmod=+x it`)
  else if (unparsed) problem(`${rel(file)} does not parse with ${unparsed[0]}: ${`${unparsed[1].stderr}`.trim().split('\n')[0]}`)
  else ok(`${rel(file)} is executable${mode ? ', in git too,' : ''} and parses with ${shells.join(' and ')}`)
}

// 6b. install.sh is what build.mjs would render now
try {
  const want = renderInstaller(repo)
  const have = existsSync(join(repo, 'install.sh')) ? readFileSync(join(repo, 'install.sh'), 'utf8') : null
  if (have !== want) problem('install.sh is stale against installer/install.src.sh, shared/hook.sh, the skill or ORIGIN; run node scripts/build.mjs')
  else ok('install.sh is current with installer/install.src.sh, shared/hook.sh, the skill and ORIGIN')
} catch (error) {
  problem(`install.sh cannot be rendered: ${error.message}`)
}

// 8. claude plugin validate
for (const target of [...plugins.map((p) => join(pluginsDir, p)), market]) {
  const run = spawnSync('claude', ['plugin', 'validate', target], { encoding: 'utf8', timeout: 60_000 })
  if (run.error) {
    const why = { ENOENT: 'the claude CLI is not on PATH', ETIMEDOUT: 'timed out after 60 s' }[run.error.code] ?? run.error.message
    problem(`claude plugin validate ${rel(target)}: ${why}`)
    continue
  }
  const output = `${run.stdout}${run.stderr}`.trim()
  if (output) console.log(output.replace(/^/gm, '      '))
  if (run.status !== 0) problem(`claude plugin validate ${rel(target)} exited ${run.status}`)
  else ok(`claude plugin validate ${rel(target)}`)
}

// 9. Codex plugins
const codexDir = join(market, 'codex')
const CODEX_PLUGINS = ['board', 'board-local']
const CODEX_HOOKS = {
  UserPromptSubmit: { tool: 'board_capture', input: { prompt: '${prompt}', session_id: '${session_id}', cwd: '${cwd}', client: 'codex' } },
  // Codex runs PostToolUse after apply_patch, its one file-writing tool, and not after update_plan:
  // board-local only, since the cloud board can do nothing with a local file (CODEX_LOCAL_ONLY).
  PostToolUse: { tool: 'board_tool', matcher: 'apply_patch', input: { tool: '${tool_name}', patch: '${tool_input.command}', session_id: '${session_id}', cwd: '${cwd}', client: 'codex' } },
  Stop: { tool: 'board_stop', input: { session_id: '${session_id}', stop_hook_active: '${stop_hook_active}', client: 'codex' } },
}
const CODEX_LOCAL_ONLY = new Set(['PostToolUse'])
const codexHooksFor = (name) => Object.fromEntries(Object.entries(CODEX_HOOKS).filter(([event]) => name === 'board-local' || !CODEX_LOCAL_ONLY.has(event)))
const codexMarketPath = join(market, '.agents', 'plugins', 'marketplace.json')
const codexMarket = existsSync(codexMarketPath) ? readJson(codexMarketPath) : undefined
if (!codexMarket) problem(`${rel(codexMarketPath)} is missing; Codex would read .claude-plugin/marketplace.json and install the Claude plugins`)
else {
  const listed = (codexMarket.plugins ?? []).map((p) => `${p?.name}=${typeof p?.source === 'string' ? p.source : p?.source?.path}`)
  const want = CODEX_PLUGINS.map((name) => `${name}=./codex/${name}`)
  if (codexMarket.name !== 'board') problem(`${rel(codexMarketPath)}: name is "${codexMarket.name}", must be "board"`)
  else if (listed.sort().join() !== want.sort().join()) problem(`${rel(codexMarketPath)}: plugins are [${listed.join(', ')}], must be [${want.join(', ')}]`)
  else ok(`${rel(codexMarketPath)} lists ${want.join(', ')}`)
}
const codexUrl = { board: `${origin}/api/mcp`, 'board-local': LOCAL_URL }
const installerSource = readFileSync(join(repo, 'installer', 'install.src.sh'), 'utf8')
const approvedLine = /^CODEX_APPROVED_TOOLS='([a-z_ ]+)'$/m.exec(installerSource)
const installerHelper = /\ncodex_token_helper\(\) \{\n\tcat <<'BOARD_TOKEN_HELPER'\n(.*)\nBOARD_TOKEN_HELPER\n\}/.exec(installerSource)?.[1]
if (!approvedLine) problem('installer/install.src.sh has no CODEX_APPROVED_TOOLS line')
const approved = JSON.stringify(Object.fromEntries((approvedLine?.[1] ?? '').split(' ').filter(Boolean).map((t) => [t, { approval_mode: 'approve' }])))
for (const name of CODEX_PLUGINS) {
  const dir = join(codexDir, name)
  const at = problems.length
  const manifest = existsSync(join(dir, '.codex-plugin', 'plugin.json')) ? readJson(join(dir, '.codex-plugin', 'plugin.json')) : undefined
  if (!manifest) {
    problem(`${rel(dir)} has no .codex-plugin/plugin.json`)
    continue
  }
  if (manifest.name !== name) problem(`${rel(dir)}/.codex-plugin/plugin.json is named "${manifest.name}"`)
  for (const field of ['skills', 'mcpServers', 'hooks']) {
    const path = manifest[field]
    if (typeof path !== 'string' || !path.startsWith('./')) problem(`${rel(dir)}/.codex-plugin/plugin.json: ${field} must be a "./" path`)
    else if (!existsSync(join(dir, path))) problem(`${rel(dir)}/.codex-plugin/plugin.json: ${field} ${path} does not exist`)
  }
  for (const skill of skills) {
    const want = digest(join(sharedSkills, skill))
    const have = digest(join(dir, 'skills', skill))
    if ([...new Set([...want.keys(), ...have.keys()])].some((f) => want.get(f) !== have.get(f))) {
      problem(`${rel(dir)}/skills/${skill} differs from shared/skills/${skill}; run node scripts/build.mjs`)
    }
  }
  if (manifest.version !== VERSION) problem(`${rel(dir)}/.codex-plugin/plugin.json: version is ${manifest.version}, must be package.json's ${VERSION}`)
  const hooks = typeof manifest.hooks === 'string' && existsSync(join(dir, manifest.hooks)) ? readJson(join(dir, manifest.hooks)) : undefined
  const events = Object.keys(hooks?.hooks ?? {}).sort()
  const wantHooks = codexHooksFor(name)
  if (events.join() !== Object.keys(wantHooks).sort().join()) problem(`${rel(dir)}: hook events are [${events.join(', ')}], must be [${Object.keys(wantHooks).sort().join(', ')}]`)
  for (const [event, spec] of Object.entries(wantHooks)) {
    const handlers = (hooks?.hooks?.[event] ?? []).flatMap((g) => g?.hooks ?? [])
    const h = handlers[0]
    const matcher = hooks?.hooks?.[event]?.[0]?.matcher
    if (handlers.length !== 1) problem(`${rel(dir)} ${event}: ${handlers.length} handlers, must be 1`)
    else if (matcher !== spec.matcher) problem(`${rel(dir)} ${event}: matcher is ${JSON.stringify(matcher)}, must be ${JSON.stringify(spec.matcher)}`)
    else if (h.type !== 'mcp_tool' || h.server !== SERVER || h.tool !== spec.tool) {
      problem(`${rel(dir)} ${event}: must be mcp_tool ${SERVER} ${spec.tool}, is ${h.type} ${h.server} ${h.tool}`)
    } else if (JSON.stringify(h.input) !== JSON.stringify(spec.input)) problem(`${rel(dir)} ${event}: input is ${JSON.stringify(h.input)}, must be ${JSON.stringify(spec.input)}`)
    else if (!(Number.isInteger(h.timeout) && h.timeout > 0 && h.timeout <= 30)) problem(`${rel(dir)} ${event}: needs a timeout of 1-30 s (Codex waits 600 s by default)`)
  }
  const server = existsSync(join(dir, '.mcp.json')) ? readJson(join(dir, '.mcp.json'))?.mcpServers?.[SERVER] : undefined
  if (!server?.url) problem(`${rel(dir)}/.mcp.json must declare the "${SERVER}" server, with a url`)
  else if (codexUrl[name] === LOCAL_URL && !isRepo) skip(`${rel(dir)}/.mcp.json: url ${server.url} not checked in a stamped copy`)
  else if (server.url !== codexUrl[name]) problem(`${rel(dir)}/.mcp.json: url is ${server.url}, must be ${codexUrl[name]}`)
  if (name === 'board' && server && Object.keys(server).join() !== 'url,http_headers,tools') problem(`${rel(dir)}/.mcp.json: the cloud server must hold only its url (OAuth via codex mcp login), http_headers and tools`)
  if (server && JSON.stringify(server.http_headers) !== JSON.stringify({ 'x-board-client': VERSION })) problem(`${rel(dir)}/.mcp.json: http_headers must be {"x-board-client":"${VERSION}"}, are ${JSON.stringify(server.http_headers)}`)
  if (name === 'board-local' && server && server.http_headers_helper !== installerHelper) problem(`${rel(dir)}/.mcp.json: http_headers_helper differs from codex_token_helper in installer/install.src.sh`)
  if (server && JSON.stringify(server.tools) !== approved) problem(`${rel(dir)}/.mcp.json: tools is ${JSON.stringify(server.tools)}, must approve exactly CODEX_APPROVED_TOOLS: ${approved}`)
  if (name === 'board-local' && server) {
    const fake = mkdtempSync(join(tmpdir(), 'board-validate-'))
    const helper = (credentials) => {
      mkdirSync(join(fake, '.board'), { recursive: true })
      writeFileSync(join(fake, '.board', 'credentials'), credentials)
      // Codex runs the helper as sh -c with only HOME, PATH and a few locale variables.
      return spawnSync('sh', ['-c', server.http_headers_helper ?? 'exit 1'], { encoding: 'utf8', env: { HOME: fake, PATH: '/usr/bin:/bin' } })
    }
    const good = helper('{"origin":"http://127.0.0.1:4137","token":"fb_a1.B2~c3+d4/e5=f6-"}\n')
    const pretty = helper('{\n  "origin": "http://127.0.0.1:4137",\n  "token": "fb_pretty"\n}\n')
    const bad = helper('{"origin":"x","token":"fb_\\"evil"}\n')
    rmSync(join(fake, '.board'), { recursive: true, force: true })
    const none = spawnSync('sh', ['-c', server.http_headers_helper ?? 'exit 1'], { encoding: 'utf8', env: { HOME: fake, PATH: '/usr/bin:/bin' } })
    rmSync(fake, { recursive: true, force: true })
    if (good.status !== 0 || good.stdout !== '{"Authorization":"Bearer fb_a1.B2~c3+d4/e5=f6-"}') problem(`${rel(dir)}/.mcp.json: http_headers_helper printed ${JSON.stringify(good.stdout)} for a plain token`)
    else if (pretty.stdout !== '{"Authorization":"Bearer fb_pretty"}') problem(`${rel(dir)}/.mcp.json: http_headers_helper printed ${JSON.stringify(pretty.stdout)} for credentials over several lines`)
    else if (bad.status !== 0 || bad.stdout !== '{}') problem(`${rel(dir)}/.mcp.json: http_headers_helper printed ${JSON.stringify(bad.stdout)} for a token with a quote, must print {}`)
    else if (none.status !== 0 || none.stdout !== '{}' || none.stderr !== '') problem(`${rel(dir)}/.mcp.json: with no credentials file, http_headers_helper must print {} and nothing on stderr (Codex logs it on every request); it printed ${JSON.stringify(none.stdout)}, stderr ${JSON.stringify(none.stderr)}`)
  }
  if (existsSync(join(dir, 'bin'))) problem(`${rel(dir)}/bin exists`)
  if (problems.length === at) ok(`${rel(dir)}: ${name}, hooks ${Object.keys(wantHooks).join(' and ')} on ${SERVER}, server at ${server.url}`)
}

// 10. Cursor's install links (build.mjs writes them from ORIGIN) and the per-app context files
const linkPath = join(repo, 'cursor', 'install-links.txt')
const links = existsSync(linkPath) ? readFileSync(linkPath, 'utf8').split('\n').filter((l) => /^(cursor|https):\/\//.test(l)) : []
const wantServer = JSON.stringify(cursorServer(repo))
const decoded = links.map((link) => {
  try {
    const url = new URL(link)
    const config = (url.searchParams.get('config') ?? '').replace(/%2B/g, '+') // the cursor:// link's extra step
    return [url.searchParams.get('name'), Buffer.from(config, 'base64').toString('utf8')]
  } catch {
    return [null, null]
  }
})
if (links.length !== 2) problem(`${rel(linkPath)} must hold the cursor:// and the https:// install link; run node scripts/build.mjs`)
else if (decoded.some(([name, config]) => name !== SERVER || config !== wantServer)) {
  problem(`${rel(linkPath)} does not install ${wantServer} as "${SERVER}"; run node scripts/build.mjs`)
} else ok(`${rel(linkPath)}: both links install ${wantServer}`)
// The frontmatter is what lies between the first two --- lines; the key must be inside it.
for (const [path, key] of [
  ['cursor/rules/board.mdc', /^alwaysApply: true$/m],
  ['antigravity/rules/board.md', /^trigger: always_on$/m],
]) {
  const text = existsSync(join(repo, path)) ? readFileSync(join(repo, path), 'utf8') : ''
  const frontmatter = /^---\n([\s\S]*?)\n---\n/.exec(text)?.[1]
  if (frontmatter === undefined) problem(`${path} is missing or has no frontmatter`)
  else if (!key.test(frontmatter)) problem(`${path}: its frontmatter lacks ${key}`)
  else ok(`${path} has ${key} in its frontmatter`)
}
if (!/^# Board\n/.test(existsSync(join(repo, 'gemini/GEMINI.md')) ? readFileSync(join(repo, 'gemini/GEMINI.md'), 'utf8') : '')) problem('gemini/GEMINI.md is missing or does not start with "# Board"')
const hookVersion = /^CLIENT_VERSION='([^']*)'$/m.exec(readFileSync(join(repo, 'shared', 'hook.sh'), 'utf8'))?.[1]
if (hookVersion !== VERSION) problem(`shared/hook.sh: CLIENT_VERSION is ${hookVersion}, must be package.json's ${VERSION}`)
else ok(`shared/hook.sh sends x-board-client: ${VERSION}`)
// The board's memory is read at the start of every session: the skill says so, and so does every
// context file an app loads always, since an app may load the skill only when a task matches it.
for (const path of ['shared/skills/board/SKILL.md', 'cursor/rules/board.mdc', 'gemini/GEMINI.md', 'antigravity/rules/board.md']) {
  const text = existsSync(join(repo, path)) ? readFileSync(join(repo, path), 'utf8') : ''
  if (!text.includes('`memory_recall()`')) problem(`${path} does not tell the agent to call memory_recall() at the start of a session`)
  else ok(`${path} names memory_recall() for the start of a session`)
  // The architecture map stays current (board plans/0059 2.7): whoever adds or removes a top-level
  // app, service, package or data store updates canvas/architecture, only when the map already has
  // items (every board scaffolds an empty one, and an empty map is "Draw it"'s to start), and the
  // skill and every always-loaded rule say so in those words. Not "module": that is any new file.
  const flat = text.replace(/\s+/g, ' ')
  if (!text.includes('`canvas/architecture`') || !text.includes('board_canvas_draw')
    || !flat.includes('a top-level app, service, package or data store')
    /* The Claude skill's rule since plans/0070 (12 Dec 2026): an EMPTY map is offered, and drawn after a yes.
       The other clients' rules keep the older "only when the map already has items". Either is a rule. */
    || !(flat.includes('already has items') || flat.includes('When the map is empty, offer to draw it'))) {
    problem(`${path} does not tell the agent to update canvas/architecture with board_canvas_draw when it adds or removes a top-level app, service, package or data store, and only when the map already has items`)
  } else ok(`${path} tells the agent when to keep canvas/architecture current`)
}

if (problems.length) {
  console.log(`\nvalidate: ${problems.length} problem(s)`)
  process.exit(1)
}
console.log('\nvalidate: all checks passed')
