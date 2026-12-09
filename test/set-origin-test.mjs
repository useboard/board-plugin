#!/usr/bin/env node
// scripts/set-origin.mjs: --dry-run writes nothing, a stamp rewrites the origin AND the host where
// prose names it bare (whole host names only), and stamping back is byte-identical.
//
//   node test/set-origin-test.mjs
//
// Works on copies made with --out under $SET_ORIGIN_TEST_TMP (default: the OS temp dir); the repo
// itself is only read, and the dry-run case checks that it stayed that way.
import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, relative } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const base = mkdtempSync(join(process.env.SET_ORIGIN_TEST_TMP || tmpdir(), 'set-origin-'))
let pass = 0
let failed = 0
const check = (name, ok, detail = '') => {
  ok ? pass++ : failed++
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${!ok && detail ? `\n     ${detail}` : ''}`)
}

const run = (dir, ...args) => spawnSync(process.execPath, [join(dir, 'scripts', 'set-origin.mjs'), ...args], { encoding: 'utf8' })
const SKIP = new Set(['.git', 'node_modules', 'dist', '.DS_Store'])
/** sha256 of every file under dir, keyed by its relative path: the tree as set-origin could change it. */
function tree(dir, root = dir, out = {}) {
  for (const name of readdirSync(dir)) {
    if (SKIP.has(name)) continue
    const path = join(dir, name)
    if (statSync(path).isDirectory()) tree(path, root, out)
    else out[relative(root, path)] = createHash('sha256').update(readFileSync(path)).digest('hex')
  }
  return out
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)

try {
  const ORIGIN = readFileSync(join(repo, 'ORIGIN'), 'utf8').trim()
  const HOST = new URL(ORIGIN).host
  const NEXT = 'https://next-name.example'

  /* ── --dry-run, in place ── */
  const before = tree(repo)
  const dry = run(repo, NEXT, '--dry-run')
  check('--dry-run exits 0', dry.status === 0, dry.stderr)
  check('...names the files it would write, ORIGIN among them',
    /^would write ORIGIN: /m.test(dry.stdout) && /^would write README\.md: /m.test(dry.stdout), dry.stdout)
  check('...and writes nothing in the repo', same(before, tree(repo)))

  /* ── a real stamp, on a copy ── */
  const copy = join(base, 'copy')
  const stamped = run(repo, NEXT, '--out', copy)
  check('--out stamps a copy', stamped.status === 0, stamped.stderr)
  check('...ORIGIN names the new origin', readFileSync(join(copy, 'ORIGIN'), 'utf8') === `${NEXT}\n`)
  const readme = readFileSync(join(copy, 'README.md'), 'utf8')
  check('...README carries no trace of the old origin or its bare host', !readme.includes(HOST), readme.match(new RegExp(`.{0,40}${HOST.replace(/\./g, '\\.')}.{0,40}`))?.[0])
  check('...and names the new host bare where it named the old one bare', readme.includes(`\`${new URL(NEXT).host}\``))
  check('...the cloud plugin points at the new origin',
    JSON.parse(readFileSync(join(copy, 'marketplaces', 'board', 'plugins', 'board', '.mcp.json'), 'utf8')).mcpServers.board.url === `${NEXT}/api/mcp`)
  check('...and so does the Codex one',
    JSON.parse(readFileSync(join(copy, 'marketplaces', 'board', 'codex', 'board', '.mcp.json'), 'utf8')).mcpServers.board.url === `${NEXT}/api/mcp`)
  const frozen = spawnSync('sh', [join(repo, 'test', 'legacy-frozen.sh'), copy], { encoding: 'utf8' })
  check('...and the frozen myboard marketplace is not touched', frozen.status === 0, frozen.stdout)

  /* ── a copy stamped from the old host: the frozen plugins name it, so this is the stamp that could reach them ── */
  const rollback = join(base, 'rollback')
  run(repo, ORIGIN, '--out', rollback)
  writeFileSync(join(rollback, 'ORIGIN'), 'https://board.founds.dev\n')
  const fromOld = run(rollback, NEXT)
  check('a copy whose ORIGIN is the old host stamps', fromOld.status === 0, fromOld.stderr)
  const frozenOld = spawnSync('sh', [join(repo, 'test', 'legacy-frozen.sh'), rollback], { encoding: 'utf8' })
  check('...and leaves the frozen myboard marketplace, which names that host, as it was', frozenOld.status === 0, frozenOld.stdout)

  /* ── and back: byte for byte ── */
  const back = run(copy, ORIGIN)
  check('stamping the copy back exits 0', back.status === 0, back.stderr)
  check('...and the copy is byte-identical to the repo again', same(tree(copy), before),
    Object.keys(before).filter(k => tree(copy)[k] !== before[k]).join(', '))

  /* ── whole host names only ── */
  const probe = join(base, 'probe')
  run(repo, ORIGIN, '--out', probe)
  const docs = join(probe, 'shared', 'set-origin-probe.md')
  const lines = [`(${HOST})`, `sub.${HOST}`, `${HOST}.example`, `${HOST}-x`, `x-${HOST}`, `${HOST}.`, `${HOST}:443`]
  writeFileSync(docs, `${lines.join('\n')}\n`)
  const probed = run(probe, NEXT)
  check('a probe copy stamps', probed.status === 0, probed.stderr)
  const got = readFileSync(docs, 'utf8').trim().split('\n')
  const nextHost = new URL(NEXT).host
  check('...a bare host in brackets, at a sentence end, or before a port is stamped',
    got[0] === `(${nextHost})` && got[5] === `${nextHost}.` && got[6] === `${nextHost}:443`, got.join(' | '))
  check('...a longer name that merely contains it is left alone',
    got[1] === lines[1] && got[2] === lines[2] && got[3] === lines[3] && got[4] === lines[4], got.join(' | '))

  /* ── the refusal: the new host already present for another reason ── */
  const clash = join(base, 'clash')
  run(repo, ORIGIN, '--out', clash)
  writeFileSync(join(clash, 'shared', 'set-origin-clash.md'), `already mentions ${nextHost} and ${HOST}\n`)
  const refused = run(clash, NEXT)
  check('refuses when a file already names the new host, since the stamp could not be undone',
    refused.status !== 0 && /could not be undone/.test(refused.stderr), refused.stderr || refused.stdout)
  check('...and wrote nothing', readFileSync(join(clash, 'ORIGIN'), 'utf8').trim() === ORIGIN)
} finally {
  rmSync(base, { recursive: true, force: true })
}

console.log(`\n${pass} passed, ${failed} failed`)
process.exit(failed ? 1 : 0)
