#!/usr/bin/env node
// Validate the repo. Exits 1 if any check fails.
//
//   1. every JSON file parses (a file that does not is reported once)
//   2. every marketplace entry's source directory holds a plugin.json with the entry's name
//   3. each plugin's skills/ holds exactly the skills in shared/skills/, byte for byte (run build.mjs)
//   4. each plugin's hooks are exactly UserPromptSubmit -> board_capture and Stop -> board_stop,
//      both mcp_tool calls to plugin:<plugin name>:myboard. Never SessionStart: Claude Code
//      refuses mcp_tool hooks there ("no MCP client context").
//   5. .mcp.json declares the myboard server at <ORIGIN>/api/mcp (myboard), or at
//      http://127.0.0.1:4137/api/mcp (myboard-local; not checked in a stamped copy, which has no .git)
//   6. every .sh is executable, on disk and in the git index, and parses with sh -n and
//      dash -n (where dash is installed); and
//      install.sh is current: what build.mjs would render from its sources now
//   7. no plugin has a top-level bin/ (claude.ai chat and Cowork refuse such a plugin)
//   8. `claude plugin validate` passes for each plugin and for the marketplace (60 s limit each)
//
// The zip's reproducibility is checked by build.mjs, which builds it twice.
// Usage: node scripts/validate.mjs
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { renderInstaller } from './render-installer.mjs'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const SERVER = 'myboard'
const LOCAL_URL = 'http://127.0.0.1:4137/api/mcp'
const HOOKS = ['Stop -> board_stop', 'UserPromptSubmit -> board_capture']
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

// 2. Marketplace entries
const marketplacePath = join(repo, '.claude-plugin', 'marketplace.json')
for (const entry of readJson(marketplacePath)?.plugins ?? []) {
  const where = `${rel(marketplacePath)} "${entry?.name}"`
  if (typeof entry?.source !== 'string') {
    skip(`${where}: source is not a local directory`)
    continue
  }
  const dir = join(repo, entry.source)
  const manifestPath = join(dir, '.claude-plugin', 'plugin.json')
  if (!existsSync(dir)) problem(`${where}: source ${entry.source} does not exist`)
  else if (!existsSync(manifestPath)) problem(`${where}: ${entry.source} has no .claude-plugin/plugin.json`)
  else {
    const manifest = readJson(manifestPath) // a file that does not parse is already reported
    if (manifest && manifest.name !== entry.name) problem(`${where}: ${rel(manifestPath)} is named "${manifest.name}"`)
    else if (manifest) ok(`${where} -> ${rel(dir)}`)
  }
}

const pluginsDir = join(repo, 'plugins')
const sharedSkills = join(repo, 'shared', 'skills')
const plugins = subdirs(pluginsDir)

// 3. Skill copies
const digest = (dir) =>
  existsSync(dir)
    ? new Map(files(dir).map((f) => [relative(dir, f), createHash('sha256').update(readFileSync(f)).digest('hex')]))
    : new Map()
const skills = subdirs(sharedSkills)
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
const expectedUrl = { myboard: `${origin}/api/mcp`, 'myboard-local': LOCAL_URL }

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
        if (hook?.type !== 'mcp_tool') continue
        if (hook.server !== server) problem(`${where} ${event} -> ${hook.tool}: server is "${hook.server}", must be "${server}"`)
        if (event === 'SessionStart') {
          problem(`${where} SessionStart -> ${hook.tool}: Claude Code refuses mcp_tool hooks on SessionStart ("no MCP client context")`)
        }
      }
    }
  }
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
for (const target of [...plugins.map((p) => join(pluginsDir, p)), repo]) {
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

if (problems.length) {
  console.log(`\nvalidate: ${problems.length} problem(s)`)
  process.exit(1)
}
console.log('\nvalidate: all checks passed')
