#!/usr/bin/env node
// Build the plugins.
//
//   1. Each plugin's skills/ under marketplaces/board/ (plugins/* and codex/*) is deleted and
//      copied afresh from shared/skills/, so no stale skill survives: `board`, the rules, and one
//      short pointer for each skill Board comes with, which reads its steps from Board itself. The
//      copies are committed, because a marketplace installs straight from the repo. The old myboard
//      marketplace at the repo root is frozen (test/legacy-frozen.sh) and never written here.
//   2. marketplaces/board/plugins/board/ is zipped to dist/board.zip with the system `zip`, its files at the
//      root of the archive. The zip is reproducible: it is made from a staging copy in which every
//      entry has the same fixed time and a normalised mode, entries go in sorted order, and
//      `zip -X` leaves out extra attributes. It is built twice, and the build fails if the two
//      archives differ.
//   3. install.sh is rendered from installer/install.src.sh, with shared/hook.sh, the skill, the
//      per-app context files and the origin embedded (scripts/render-installer.mjs). It is
//      committed, like the skill copies.
//   4. cursor/install-links.txt, Cursor's one-click links for the cloud board, from ORIGIN.
//
// Usage: node scripts/build.mjs
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import {
  chmodSync, cpSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, utimesSync, writeFileSync,
} from 'node:fs'
import { basename, dirname, join, relative, sep } from 'node:path'
import { fileURLToPath } from 'node:url'
import { cursorServer, renderInstaller } from './render-installer.mjs'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const SKILL = 'board'
const sharedSkills = join(repo, 'shared', 'skills')
const sharedSkill = join(sharedSkills, SKILL)
const market = join(repo, 'marketplaces', 'board')
const plugins = join(market, 'plugins')
const dist = join(repo, 'dist')
// Local time, which is what zip records, so the archive is the same in every time zone.
const FIXED_TIME = new Date(1980, 0, 1, 0, 0, 0)
const notDsStore = (src) => basename(src) !== '.DS_Store'

const subdirs = (dir) =>
  readdirSync(dir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)
    .sort()

for (const [kind, root] of [['plugins', plugins], ['codex', join(market, 'codex')]]) {
  for (const plugin of subdirs(root)) {
    const skills = join(root, plugin, 'skills')
    rmSync(skills, { recursive: true, force: true })
    // shared/skills/myboard is the frozen marketplace's.
    const names = subdirs(sharedSkills).filter((n) => n !== 'myboard')
    for (const name of names) cpSync(join(sharedSkills, name), join(skills, name), { recursive: true, filter: notDsStore })
    console.log(`skills shared/skills/{${names.join(',')}}/ -> marketplaces/board/${kind}/${plugin}/skills/`)
  }
}

/** Every directory (ending in /) and file under `root`, relative to it, in sorted order. */
function entries(root) {
  const out = []
  const walk = (dir) => {
    for (const d of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, d.name)
      const name = relative(root, path).split(sep).join('/')
      if (d.isDirectory()) {
        out.push(`${name}/`)
        walk(path)
      } else out.push(name)
    }
  }
  walk(root)
  return out.sort()
}

/** Zip marketplaces/board/plugins/<plugin>/ to `zipPath` reproducibly and return the archive's sha256. */
function zipPlugin(plugin, zipPath) {
  const stage = join(dist, `.stage-${plugin}`)
  rmSync(stage, { recursive: true, force: true })
  cpSync(join(plugins, plugin), stage, { recursive: true, filter: notDsStore })
  const names = entries(stage)
  for (const name of names) {
    const path = join(stage, name)
    const executable = name.endsWith('/') || (statSync(path).mode & 0o111) !== 0
    chmodSync(path, executable ? 0o755 : 0o644)
    utimesSync(path, FIXED_TIME, FIXED_TIME)
  }
  rmSync(zipPath, { force: true }) // zip adds to an existing archive, so start from nothing
  execFileSync('zip', ['-X', '-q', zipPath, '-@'], { cwd: stage, input: `${names.join('\n')}\n` })
  rmSync(stage, { recursive: true, force: true })
  return createHash('sha256').update(readFileSync(zipPath)).digest('hex')
}

mkdirSync(dist, { recursive: true })
const zip = join(dist, 'board.zip')
const check = join(dist, '.check-board.zip')
const sha256 = zipPlugin('board', zip)
const again = zipPlugin('board', check)
rmSync(check, { force: true })
if (again !== sha256) {
  console.error(`build: two builds of dist/board.zip differ (${sha256} vs ${again}); the zip is not reproducible`)
  process.exit(1)
}
console.log(`zip    marketplaces/board/plugins/board/ -> dist/board.zip  sha256 ${sha256}  (built twice, identical)`)
console.log(execFileSync('zip', ['-sf', zip], { encoding: 'utf8' }).trimEnd().replace(/^/gm, '       '))

const installer = join(repo, 'install.sh')
writeFileSync(installer, renderInstaller(repo))
chmodSync(installer, 0o755)
console.log('install.sh <- installer/install.src.sh + shared/hook.sh + shared/skills/board/SKILL.md + ORIGIN')

// 4. Cursor's one-click install links for the cloud board (OAuth, so no token), from ORIGIN.
//    https://cursor.com/docs/mcp/install-links: CONFIG is the server's JSON, without its name,
//    base64-encoded, then URL-encoded the way that page's own link generator does it: the
//    cursor:// link turns + into %2B first, so a + reaches Cursor's handler intact.
const origin = readFileSync(join(repo, 'ORIGIN'), 'utf8').trim()
const base64 = Buffer.from(JSON.stringify(cursorServer(repo))).toString('base64')
const config = encodeURIComponent(base64)
const deepConfig = encodeURIComponent(base64.replace(/\+/g, '%2B'))
writeFileSync(
  join(repo, 'cursor', 'install-links.txt'),
  [
    '# Generated by scripts/build.mjs from ORIGIN: add the cloud board to Cursor (it signs in with OAuth).',
    '# The cursor:// link opens Cursor; the https:// one is for web pages, which drop custom schemes.',
    `cursor://anysphere.cursor-deeplink/mcp/install?name=board&config=${deepConfig}`,
    `https://cursor.com/en/install-mcp?name=board&config=${config}`,
    '',
  ].join('\n'),
)
console.log('cursor/install-links.txt <- ORIGIN')
