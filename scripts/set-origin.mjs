#!/usr/bin/env node
// Re-stamp the board origin the plugins talk to.
//
//   node scripts/set-origin.mjs <origin>              stamp this repo in place
//   node scripts/set-origin.mjs <origin> --out <dir>  stamp a copy of the repo in <dir>, for local tests
//
// ORIGIN holds the origin currently stamped. Every occurrence of it in plugins/myboard/** and
// README.md is replaced with <origin>, and ORIGIN is updated to match. myboard-local is not
// stamped: it always talks to the Mac app at 127.0.0.1:4137. Rebuild dist/ afterwards.
import { cpSync, existsSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { basename, dirname, isAbsolute, join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const USAGE = 'usage: node scripts/set-origin.mjs <origin> [--out <dir>]   e.g. http://127.0.0.1:4160'
const NOT_COPIED = new Set(['.git', 'node_modules', 'dist', '.DS_Store'])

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

const args = process.argv.slice(2)
let out = null
const positional = []
for (let i = 0; i < args.length; i++) {
  if (args[i] === '-h' || args[i] === '--help') {
    console.log(USAGE)
    process.exit(0)
  }
  if (args[i] === '--out') {
    out = args[++i]
    if (!out) fail('--out needs a directory')
  } else positional.push(args[i])
}
if (positional.length !== 1) fail(USAGE)

const next = toOrigin(positional[0], 'the new origin')
const current = toOrigin(readFileSync(join(repo, 'ORIGIN'), 'utf8').trim(), 'ORIGIN')

let target = repo
if (out) {
  target = resolve(out)
  const inside = relative(repo, target)
  if (inside === '' || (!inside.startsWith('..') && !isAbsolute(inside))) fail('--out must be outside the repo')
  if (existsSync(target) && readdirSync(target).length > 0) fail(`--out ${target} exists and is not empty`)
  cpSync(repo, target, { recursive: true, filter: (src) => src === repo || !NOT_COPIED.has(basename(src)) })
  console.log(`copied ${repo} -> ${target}`)
}

if (next === current) {
  console.log(`already stamped ${current}`)
  process.exit(0)
}

let total = 0
for (const file of [join(target, 'README.md'), ...files(join(target, 'plugins', 'myboard'))]) {
  const text = readFileSync(file, 'utf8')
  const parts = text.split(current)
  if (parts.length === 1) continue
  writeFileSync(file, parts.join(next))
  total += parts.length - 1
  console.log(`${String(parts.length - 1).padStart(3)}  ${relative(target, file)}`)
}
if (total === 0) fail(`nothing in plugins/myboard/ or README.md carries ${current}; is ORIGIN out of date?`)

writeFileSync(join(target, 'ORIGIN'), `${next}\n`)
console.log(`stamped ${current} -> ${next} (${total} occurrences)${out ? ` in ${target}` : ''}`)
console.log(`rebuild dist/ with: node ${out ? join(target, 'scripts', 'build.mjs') : 'scripts/build.mjs'}`)
