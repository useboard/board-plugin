#!/usr/bin/env node
// Build the plugins.
//
//   1. shared/skills/<skill>/ is copied into plugins/<plugin>/skills/<skill>/ for every plugin.
//      The copies are committed, because a marketplace installs straight from the repo.
//   2. plugins/myboard/ is zipped to dist/myboard.zip with the system `zip`, its files at the
//      root of the archive (.claude-plugin/plugin.json, .mcp.json, hooks/, skills/).
//
// Usage: node scripts/build.mjs
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { cpSync, mkdirSync, readFileSync, readdirSync, rmSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const sharedSkills = join(repo, 'shared', 'skills')
const plugins = join(repo, 'plugins')

const subdirs = (dir) =>
  readdirSync(dir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)
    .sort()

for (const plugin of subdirs(plugins)) {
  for (const skill of subdirs(sharedSkills)) {
    const dest = join(plugins, plugin, 'skills', skill)
    rmSync(dest, { recursive: true, force: true })
    cpSync(join(sharedSkills, skill), dest, {
      recursive: true,
      filter: (src) => basename(src) !== '.DS_Store',
    })
    console.log(`skill  shared/skills/${skill}/ -> plugins/${plugin}/skills/${skill}/`)
  }
}

const zip = join(repo, 'dist', 'myboard.zip')
mkdirSync(dirname(zip), { recursive: true })
rmSync(zip, { force: true }) // zip adds to an existing archive, so start from nothing
execFileSync('zip', ['-r', '-X', '-q', zip, '.', '-x', '*.DS_Store'], {
  cwd: join(plugins, 'myboard'),
  stdio: 'inherit',
})
const sha256 = createHash('sha256').update(readFileSync(zip)).digest('hex')
const listing = execFileSync('zip', ['-sf', zip], { encoding: 'utf8' }).trimEnd()
console.log(`zip    plugins/myboard/ -> dist/myboard.zip  sha256 ${sha256}`)
console.log(listing.replace(/^/gm, '       '))
