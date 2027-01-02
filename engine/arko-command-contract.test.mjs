import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const repo = join(dirname(fileURLToPath(import.meta.url)), '..')
const read = (path) => readFileSync(join(repo, path), 'utf8')
const only = (path, pattern) => {
  const found = [...read(path).matchAll(pattern)].map((match) => match[1])
  assert.equal(found.length, 1, `${path} should name it once, found ${JSON.stringify(found)}`)
  return found[0]
}
const ardia = 'engine/chromium/src/chrome/browser/ardia'

test('every engine publishes the DevTools token file under the name the arko command reads', () => {
  const readers = {
    'scripts/release/token-smoke.sh': /control="\$data\/Chromium\/([^"]+)"/g,
    'scripts/release/cli-bootstrap-smoke.sh': /control="\$data\/Chromium\/([^"]+)"/g,
  }
  const writers = {
    [`${ardia}/ac_cli_control_file.cc`]: /kControlFileName\[\] = "([^"]+)"/g,
    'scripts/windows/engine/src/chrome/browser/arko/ac_cli_control_file.cc': /FILE_PATH_LITERAL\("([^"]*Control\.json)"\)/g,
  }
  for (const [path, pattern] of Object.entries(readers)) {
    assert.equal(only(path, pattern), 'ArkoControl.json', `${path} reads the control file`)
  }
  for (const [path, pattern] of Object.entries(writers)) {
    assert.equal(only(path, pattern), 'ArkoControl.json', `${path} writes the control file the arko command never finds`)
  }
})

test('the engine reads the environment the app hands its out-of-process engine', () => {
  const epoch = only('crates/arko-engine-ipc/src/process.rs', /EPOCH_ENV: &str = "([^"]+)"/g)
  const pipe = only('crates/arko-engine-ipc/src/process/windows.rs', /PIPE_ENV: &str = "([^"]+)"/g)
  const host = read(`${ardia}/ac_ipc_host.cc`)
  const names = [...host.matchAll(/GetVar\("([A-Z_]+)"\)/g)].map((match) => match[1])
  assert.deepEqual(names.sort(), [epoch, pipe].sort())
})

test('the engine counts the arko command domain under the field the app reports', () => {
  const field = only(`${ardia}/ac_cli_token_policy.cc`, /\{"Arko", "([a-z]+)"\}/g)
  assert.match(read('crates/arko-app/src/engine_cli_counts.rs'), new RegExp(`\\("${field}", "cli_cdp_commands_${field}"\\)`))
})

test('the arko command sees only Arko names from the engine', () => {
  const files = execFileSync('git', ['ls-files', `${ardia}/ac_cli_*`], { cwd: repo, encoding: 'utf8' }).split('\n').filter(Boolean)
  assert.ok(files.length > 20, `expected the engine's arko command sources under ${ardia}`)
  const internalScheme = /SchemeIs\("ardia"\)/
  const leaks = []
  for (const file of files) {
    read(file).split('\n').forEach((line, index) => {
      if (line.trimStart().startsWith('#include') || line.trimStart().startsWith('//')) return
      for (const [, literal] of line.matchAll(/"((?:[^"\\]|\\.)*)"/g)) {
        if (!/ardia/i.test(literal) || internalScheme.test(line) || /^(chrome\/browser\/)?ardia\//.test(literal)) continue
        leaks.push(`${file}:${index + 1}: "${literal}"`)
      }
    })
  }
  assert.deepEqual(leaks, [], 'an upstream sync brought Ardia names back into what the arko command reads')
})
