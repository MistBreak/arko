import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const read = (path) => readFileSync(join(repo, path), 'utf8')
const only = (path, pattern) => {
  const found = [...read(path).matchAll(pattern)].map((match) => match[1])
  assert.equal(found.length, 1, `${path} should name the control file once, found ${JSON.stringify(found)}`)
  return found[0]
}

const readers = {
  'scripts/release/token-smoke.sh': /control="\$data\/Chromium\/([^"]+)"/g,
  'scripts/release/cli-bootstrap-smoke.sh': /control="\$data\/Chromium\/([^"]+)"/g,
}

const writers = {
  'engine/chromium/src/chrome/browser/ardia/ac_cli_control_file.cc': /kControlFileName\[\] = "([^"]+)"/g,
  'scripts/windows/engine/src/chrome/browser/arko/ac_cli_control_file.cc': /FILE_PATH_LITERAL\("([^"]*Control\.json)"\)/g,
}

test('every engine publishes the DevTools token file under the name the arko command reads', () => {
  const expected = 'ArkoControl.json'
  for (const [path, pattern] of Object.entries(readers)) {
    assert.equal(only(path, pattern), expected, `${path} reads the control file`)
  }
  for (const [path, pattern] of Object.entries(writers)) {
    assert.equal(only(path, pattern), expected, `${path} writes the control file the arko command never finds`)
  }
})
