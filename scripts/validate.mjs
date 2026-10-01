#!/usr/bin/env node
// Validate the repo. Exits 1 if any check fails.
//
//   1. every JSON file parses
//   2. every marketplace entry's source directory holds a plugin.json with the entry's name
//   3. each plugin's skills/<skill>/ is byte-identical to shared/skills/<skill>/ (run build.mjs)
//   4. every mcp_tool hook names its own plugin's server, plugin:<plugin name>:myboard, that
//      server is declared in the plugin's .mcp.json, and no mcp_tool hook is on SessionStart
//      (Claude Code refuses those: "no MCP client context")
//   5. no plugin has a top-level bin/ (claude.ai chat and Cowork refuse such a plugin)
//   6. `claude plugin validate` passes for each plugin and for the marketplace at the repo root
//
// Usage: node scripts/validate.mjs
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const SERVER = 'myboard'
const NOT_SCANNED = new Set(['.git', 'node_modules', 'dist'])

const problems = []
const problem = (message) => {
  problems.push(message)
  console.log(`FAIL  ${message}`)
}
const ok = (message) => console.log(`ok    ${message}`)
const rel = (path) => relative(repo, path) || '.'

function files(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((d) => {
    if (NOT_SCANNED.has(d.name) || d.name === '.DS_Store') return []
    const path = join(dir, d.name)
    return d.isDirectory() ? files(path) : [path]
  })
}

function readJson(path) {
  try {
    return JSON.parse(readFileSync(path, 'utf8'))
  } catch (error) {
    problem(`${rel(path)}: ${error.message}`)
    return undefined
  }
}

const subdirs = (dir) =>
  readdirSync(dir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)
    .sort()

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
    console.log(`skip  ${where}: source is not a local directory`)
    continue
  }
  const dir = join(repo, entry.source)
  const manifestPath = join(dir, '.claude-plugin', 'plugin.json')
  if (!existsSync(dir)) problem(`${where}: source ${entry.source} does not exist`)
  else if (!existsSync(manifestPath)) problem(`${where}: ${entry.source} has no .claude-plugin/plugin.json`)
  else {
    const name = readJson(manifestPath)?.name
    if (name !== entry.name) problem(`${where}: ${rel(manifestPath)} is named "${name}"`)
    else ok(`${where} -> ${rel(dir)}`)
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
for (const skill of subdirs(sharedSkills)) {
  const want = digest(join(sharedSkills, skill))
  for (const plugin of plugins) {
    const copy = join(pluginsDir, plugin, 'skills', skill)
    const have = digest(copy)
    const differ = [...new Set([...want.keys(), ...have.keys()])].filter((f) => want.get(f) !== have.get(f))
    if (differ.length) problem(`${rel(copy)} differs from shared/skills/${skill} (${differ.join(', ')}); run node scripts/build.mjs`)
    else ok(`${rel(copy)} matches shared/skills/${skill}`)
  }
}

// 4. Hook servers, 5. no bin/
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

for (const plugin of plugins) {
  const dir = join(pluginsDir, plugin)
  const manifest = readJson(join(dir, '.claude-plugin', 'plugin.json'))
  if (!manifest) continue
  const expected = `plugin:${manifest.name}:${SERVER}`
  const problemsBefore = problems.length
  let count = 0
  for (const [where, config] of hookFiles(dir, manifest)) {
    for (const [event, groups] of Object.entries(config?.hooks ?? {})) {
      for (const hook of (Array.isArray(groups) ? groups : []).flatMap((g) => g?.hooks ?? [])) {
        if (hook?.type !== 'mcp_tool') continue
        count++
        if (hook.server !== expected) problem(`${where} ${event} -> ${hook.tool}: server is "${hook.server}", must be "${expected}"`)
        if (event === 'SessionStart') {
          problem(`${where} SessionStart -> ${hook.tool}: Claude Code refuses mcp_tool hooks on SessionStart ("no MCP client context")`)
        }
      }
    }
  }
  if (count > 0) {
    const mcpPath = join(dir, '.mcp.json')
    const servers = existsSync(mcpPath) ? readJson(mcpPath)?.mcpServers : undefined
    if (!servers?.[SERVER]) problem(`${rel(mcpPath)} must declare the "${SERVER}" server the hooks call`)
  }
  if (problems.length === problemsBefore) ok(`${rel(dir)}: ${count} mcp_tool hook(s) call ${expected}`)

  if (existsSync(join(dir, 'bin'))) problem(`${rel(dir)}/bin exists; claude.ai chat and Cowork refuse a plugin with a top-level bin/`)
  else ok(`${rel(dir)}: no top-level bin/`)
}

// 6. claude plugin validate
for (const target of [...plugins.map((p) => join(pluginsDir, p)), repo]) {
  const run = spawnSync('claude', ['plugin', 'validate', target], { encoding: 'utf8' })
  if (run.error) {
    problem(`claude plugin validate ${rel(target)}: ${run.error.code === 'ENOENT' ? 'the claude CLI is not on PATH' : run.error.message}`)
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
