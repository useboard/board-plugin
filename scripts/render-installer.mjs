// Renders install.sh from installer/install.src.sh. Every @@MARKER@@ is replaced by its source, so
// install.sh is one self-contained file:
//   @@ORIGIN@@       the origin in ORIGIN, which a board serving install.sh rewrites to itself
//   @@PLUGIN_ORIGIN@@  the same origin, which nothing rewrites: the board the plugins name
//   @@HOOK_SH@@      shared/hook.sh, in a heredoc
//   @@SKILL_MD@@     shared/skills/myboard/SKILL.md, in a heredoc
//   @@CURSOR_RULE@@, @@GEMINI_MD@@, @@ANTIGRAVITY_RULE@@   cursor/rules/myboard.mdc,
//                    gemini/GEMINI.md and antigravity/rules/myboard.md, in heredocs
//   @@JSON_NODE@@    installer/json/core.js + node.js, in single quotes
//   @@JSON_JXA@@     installer/json/core.js + jxa.js, in single quotes
//   @@JSON_PYTHON@@  installer/json/engine.py, in single quotes
// build.mjs writes it; validate.mjs checks the committed one is current.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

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
    '@@HOOK_SH@@': heredoc('shared/hook.sh', 'MYBOARD_EMBEDDED_HOOK_SH'),
    '@@SKILL_MD@@': heredoc('shared/skills/myboard/SKILL.md', 'MYBOARD_EMBEDDED_SKILL_MD'),
    '@@CURSOR_RULE@@': heredoc('cursor/rules/myboard.mdc', 'MYBOARD_EMBEDDED_CURSOR_RULE'),
    '@@GEMINI_MD@@': heredoc('gemini/GEMINI.md', 'MYBOARD_EMBEDDED_GEMINI_MD'),
    '@@ANTIGRAVITY_RULE@@': heredoc('antigravity/rules/myboard.md', 'MYBOARD_EMBEDDED_ANTIGRAVITY_RULE'),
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
