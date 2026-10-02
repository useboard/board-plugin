#!/usr/bin/env node
// Re-stamp the board origin the plugins talk to.
//
//   node scripts/set-origin.mjs <origin>                stamp this repo in place
//   node scripts/set-origin.mjs <origin> --out <dir>    stamp a copy of the repo in <dir>, for local tests
//        [--local-origin <origin>]                      ...and point the copy's myboard-local at another board
//
// ORIGIN holds the origin currently stamped. Every occurrence of it in README.md, install.sh,
// installer/**, plugins/myboard/**, codex/myboard/**, docs/**, shared/** and every plugin's
// skills/** (the copies of shared/, so they cannot drift from it) is replaced with <origin>, and
// ORIGIN is updated to match. Stamping must undo byte for byte, so it
// refuses when <origin> already appears in those files for some other reason.
//
// myboard-local (plugins/ and codex/) talks to the Mac app at 127.0.0.1:4137 and is never
// re-pointed in place. Only a --out copy may point it elsewhere, with --local-origin (tests run a
// throwaway board on :4160).
// Every change is worked out before anything is written. Rebuild dist/ afterwards.
import {
  cpSync, existsSync, lstatSync, readFileSync, readdirSync, readlinkSync, realpathSync, statSync, writeFileSync,
} from 'node:fs'
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const USAGE = 'usage: node scripts/set-origin.mjs <origin> [--out <dir> [--local-origin <origin>]]'
const NOT_COPIED = new Set(['.git', 'node_modules', 'dist', '.DS_Store'])
const LOCAL_MCPS = [join('plugins', 'myboard-local', '.mcp.json'), join('codex', 'myboard-local', '.mcp.json')]

function fail(message) {
  console.error(`set-origin: ${message}`)
  process.exit(1)
}

function toOrigin(text, what) {
  let url
  try {
    url = new URL(text)
  } catch {
    fail(`${what} is not a URL: ${text}`)
  }
  const bare = url.pathname === '/' && !url.search && !url.hash && !url.username && !url.password
  if (!/^https?:$/.test(url.protocol) || !bare) {
    fail(`${what} must be an origin, scheme://host[:port] with nothing after it: ${text}`)
  }
  return url.origin
}

function files(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((d) => {
    const path = join(dir, d.name)
    if (d.isDirectory()) return files(path)
    return d.isFile() && d.name !== '.DS_Store' ? [path] : []
  })
}

/** The real path of `path`, which need not exist yet: its longest existing prefix is resolved. */
function realPath(path) {
  let head = resolve(path)
  const rest = []
  while (!existsSync(head) && dirname(head) !== head) {
    rest.unshift(basename(head))
    head = dirname(head)
  }
  return join(realpathSync(head), ...rest)
}

const args = process.argv.slice(2)
const flags = { '--out': null, '--local-origin': null }
const positional = []
for (let i = 0; i < args.length; i++) {
  if (args[i] === '-h' || args[i] === '--help') {
    console.log(USAGE)
    process.exit(0)
  }
  if (Object.hasOwn(flags, args[i])) {
    const value = args[++i]
    if (!value || value.startsWith('--')) fail(`${args[i - 1]} needs a value`)
    flags[args[i - 1]] = value
  } else positional.push(args[i])
}
if (positional.length !== 1) fail(USAGE)
const out = flags['--out']
if (flags['--local-origin'] && !out) fail('--local-origin works only with --out: myboard-local is never re-pointed in place')

const next = toOrigin(positional[0], 'the new origin')
const current = toOrigin(readFileSync(join(repo, 'ORIGIN'), 'utf8').trim(), 'ORIGIN')
const localNext = flags['--local-origin'] && toOrigin(flags['--local-origin'], '--local-origin')

if (out) {
  let link = null
  try {
    if (lstatSync(out).isSymbolicLink()) link = readlinkSync(out)
  } catch {} // it does not exist yet, which is fine
  if (link !== null) fail(`--out ${resolve(out)} is a symlink (to ${link}); pass a real directory path`)
  const path = relative(realPath(repo), realPath(out))
  const outside = path === '..' || path.startsWith(`..${sep}`) || isAbsolute(path)
  if (!outside) fail(`--out must be outside the repo: ${out}`)
  if (existsSync(out) && (!statSync(out).isDirectory() || readdirSync(out).length > 0)) {
    fail(`--out ${resolve(out)} exists and is not an empty directory`)
  }
}

/** [path relative to the repo, new content, what changed] */
const writes = []

const stampedFiles = [
  ...new Set([
    join(repo, 'README.md'),
    join(repo, 'install.sh'),
    ...files(join(repo, 'installer')),
    ...files(join(repo, 'plugins', 'myboard')),
    ...files(join(repo, 'codex', 'myboard')),
    ...(existsSync(join(repo, 'docs')) ? files(join(repo, 'docs')) : []),
    ...files(join(repo, 'shared')),
    ...['plugins', 'codex'].flatMap((kind) =>
      readdirSync(join(repo, kind))
        .map((plugin) => join(repo, kind, plugin, 'skills'))
        .filter((skills) => existsSync(skills))
        .flatMap(files),
    ),
  ]),
].sort()

if (next !== current) {
  let total = 0
  for (const file of stampedFiles) {
    const text = readFileSync(file, 'utf8')
    const stamped = text.split(current).join(next)
    if (stamped.split(next).join(current) !== text) {
      fail(`${relative(repo, file)} already contains ${next}, so this stamp could not be undone byte for byte`)
    }
    const count = text.split(current).length - 1
    if (count === 0) continue
    writes.push([relative(repo, file), stamped, `${count} x ${current} -> ${next}`])
    total += count
  }
  if (total === 0) fail(`no stamped file carries ${current}; is ORIGIN out of date?`)
  writes.push(['ORIGIN', `${next}\n`, `${current} -> ${next}`])
}

for (const localMcp of localNext ? LOCAL_MCPS : []) {
  const text = readFileSync(join(repo, localMcp), 'utf8')
  const url = JSON.parse(text).mcpServers?.myboard?.url
  if (!url) fail(`${localMcp} has no mcpServers.myboard.url`)
  const localCurrent = new URL(url).origin
  if (localNext !== localCurrent) {
    writes.push([localMcp, text.split(localCurrent).join(localNext), `${localCurrent} -> ${localNext}`])
  }
}

const target = out ? resolve(out) : repo
if (out) {
  cpSync(repo, target, { recursive: true, filter: (src) => src === repo || !NOT_COPIED.has(basename(src)) })
  console.log(`copied ${repo} -> ${target}`)
}
for (const [file, text, change] of writes) {
  writeFileSync(join(target, file), text)
  console.log(`${file}: ${change}`)
}
if (writes.length === 0) console.log(`nothing to change: already ${current}`)
else console.log(`rebuild dist/ with: node ${join(out ? target : '.', 'scripts', 'build.mjs')}`)
