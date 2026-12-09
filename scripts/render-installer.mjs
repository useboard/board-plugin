// Renders install.sh from installer/install.src.sh. Every @@MARKER@@ is replaced by its source, so
// install.sh is one self-contained file:
//   @@ORIGIN@@       the origin in ORIGIN, which a board serving install.sh rewrites to itself
//   @@PLUGIN_ORIGIN@@  the same origin, which nothing rewrites: the board the plugins name
//   @@HOOK_SH@@      shared/hook.sh, in a heredoc
//   @@CLIENT_VERSION@@ package.json's version, sent as x-board-client by every config it writes,
//                    so the board answers in the Board dialect
//   @@SKILL_MD@@     shared/skills/board/SKILL.md, in a heredoc
//   @@CURSOR_RULE@@, @@GEMINI_MD@@, @@ANTIGRAVITY_RULE@@   cursor/rules/board.mdc,
//                    gemini/GEMINI.md and antigravity/rules/board.md, in heredocs
//   @@JSON_NODE@@    installer/json/core.js + node.js, in single quotes
//   @@JSON_JXA@@     installer/json/core.js + jxa.js, in single quotes
//   @@JSON_PYTHON@@  installer/json/engine.py, in single quotes
// build.mjs writes it; validate.mjs checks the committed one is current.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

/** package.json's version: the x-board-client header every new config sends. */
export const clientVersion = (repo) => JSON.parse(readFileSync(join(repo, 'package.json'), 'utf8')).version

/** The cloud board's server as Cursor's one-click link installs it (OAuth, so no token). */
export const cursorServer = (repo) => ({
  url: `${readFileSync(join(repo, 'ORIGIN'), 'utf8').trim()}/api/mcp`,
  headers: { 'x-board-folder': '${workspaceFolder}', 'x-board-client': clientVersion(repo) },
})

export function renderInstaller(repo) {
  const read = (path) => readFileSync(join(repo, path), 'utf8')
  const heredoc = (path, delimiter) => {
    const text = read(path).replace(/\n$/, '')
    if (text.split('\n').includes(delimiter)) {
      throw new Error(`${path} has a line "${delimiter}", which would end its heredoc in install.sh early`)
    }
    return text
  }
  const quoted = (...paths) => {
    const text = paths.map(read).join('\n').replace(/\n$/, '')
    if (text.includes("'")) throw new Error(`${paths.join(' + ')} must hold no single quote: install.sh puts it in single quotes`)
    return text
  }
  const parts = {
    '@@GENERATED@@': 'Generated from installer/install.src.sh by scripts/build.mjs: edit that, not this.',
    '@@ORIGIN@@': read('ORIGIN').trim(),
    '@@PLUGIN_ORIGIN@@': read('ORIGIN').trim(),
    '@@CLIENT_VERSION@@': clientVersion(repo),
    '@@HOOK_SH@@': heredoc('shared/hook.sh', 'BOARD_EMBEDDED_HOOK_SH'),
    '@@SKILL_MD@@': heredoc('shared/skills/board/SKILL.md', 'BOARD_EMBEDDED_SKILL_MD'),
    '@@CURSOR_RULE@@': heredoc('cursor/rules/board.mdc', 'BOARD_EMBEDDED_CURSOR_RULE'),
    '@@GEMINI_MD@@': heredoc('gemini/GEMINI.md', 'BOARD_EMBEDDED_GEMINI_MD'),
    '@@ANTIGRAVITY_RULE@@': heredoc('antigravity/rules/board.md', 'BOARD_EMBEDDED_ANTIGRAVITY_RULE'),
    '@@JSON_NODE@@': quoted('installer/json/core.js', 'installer/json/node.js'),
    '@@JSON_JXA@@': quoted('installer/json/core.js', 'installer/json/jxa.js'),
    '@@JSON_PYTHON@@': quoted('installer/json/engine.py'),
  }
  let text = read('installer/install.src.sh')
  for (const [marker, value] of Object.entries(parts)) {
    const pieces = text.split(marker)
    if (pieces.length !== 2) throw new Error(`installer/install.src.sh must hold ${marker} exactly once`)
    text = pieces.join(value) // split/join: a $ in the value is never read as a replacement pattern
  }
  return text
}
