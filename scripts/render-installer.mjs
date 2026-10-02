// Renders install.sh from installer/install.src.sh: the origin in ORIGIN, shared/hook.sh and
// shared/skills/myboard/SKILL.md go where their @@markers@@ are, so install.sh is one
// self-contained file. build.mjs writes it; validate.mjs checks the committed one is current.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

export function renderInstaller(repo) {
  const read = (path) => readFileSync(join(repo, path), 'utf8')
  const embed = (path, delimiter) => {
    const text = read(path).replace(/\n$/, '')
    if (text.split('\n').includes(delimiter)) {
      throw new Error(`${path} has a line "${delimiter}", which would end its heredoc in install.sh early`)
    }
    return text
  }
  const parts = {
    '@@GENERATED@@': 'Generated from installer/install.src.sh by scripts/build.mjs: edit that, not this.',
    '@@ORIGIN@@': read('ORIGIN').trim(),
    '@@HOOK_SH@@': embed('shared/hook.sh', 'MYBOARD_EMBEDDED_HOOK_SH'),
    '@@SKILL_MD@@': embed('shared/skills/myboard/SKILL.md', 'MYBOARD_EMBEDDED_SKILL_MD'),
  }
  let text = read('installer/install.src.sh')
  for (const [marker, value] of Object.entries(parts)) {
    const pieces = text.split(marker)
    if (pieces.length !== 2) throw new Error(`installer/install.src.sh must hold ${marker} exactly once`)
    text = pieces.join(value) // split/join: a $ in the value is never read as a replacement pattern
  }
  return text
}
