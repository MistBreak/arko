import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import { extractExpectedSha512FromMetadataYml } from '../src/main/updater'
import { renderLatestMacYml } from '../scripts/chromium/package-mac-app.mjs'

const repoRoot = process.cwd()

test('Chromium fork lockfile, GN args, Mojo IDL, and patch series are consistent', () => {
  const lock = JSON.parse(fs.readFileSync(path.join(repoRoot, 'chromium/upstream.lock.json'), 'utf8'))
  const qa = JSON.parse(fs.readFileSync(path.join(repoRoot, 'chromium/QA_STATE.json'), 'utf8'))
  const series = fs
    .readFileSync(path.join(repoRoot, 'chromium/patches/series'), 'utf8')
    .split('\n')
    .map((line) => line.trim())
    .filter(Boolean)

  assert.equal(lock.internalScheme, 'arko')
  assert.equal(lock.forkIteration, qa.currentIteration)
  assert.equal(lock.forkVersion, qa.forkVersion)
  assert.equal(lock.chromium.version, qa.chromiumBaseline)
  assert.deepEqual(series, lock.patches)

  for (const patchFile of series) {
    const content = fs.readFileSync(path.join(repoRoot, 'chromium/patches', patchFile), 'utf8')
    assert.match(content, new RegExp(`Target-Upstream:\\s*${lock.chromium.version.replace(/\./g, '\\.')}`))
  }

  const mojoContent = fs.readFileSync(path.join(repoRoot, 'chromium/mojo/arko_ai.mojom'), 'utf8')
  assert.match(mojoContent, /interface DiaPageAgentHost/)
  assert.match(mojoContent, /CaptureSemanticSnapshot/)
})

test('QA feedback loop bumps iteration and upgrades Chromium patch headers cleanly in isolated sandbox', () => {
  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-fork-qa-test-'))
  try {
    const initialLock = JSON.parse(fs.readFileSync(path.join(repoRoot, 'chromium/upstream.lock.json'), 'utf8'))
    fs.cpSync(path.join(repoRoot, 'chromium'), path.join(tmpRoot, 'chromium'), { recursive: true })
    fs.mkdirSync(path.join(tmpRoot, 'scripts/chromium'), { recursive: true })
    fs.copyFileSync(
      path.join(repoRoot, 'scripts/chromium/qa-feedback.mjs'),
      path.join(tmpRoot, 'scripts/chromium/qa-feedback.mjs')
    )

    execFileSync(
      process.execPath,
      [
        path.join(tmpRoot, 'scripts/chromium/qa-feedback.mjs'),
        'reject',
        'Split View resize jitter on 120Hz external display',
        '--chromium',
        '159.0.8154.60'
      ],
      { cwd: tmpRoot }
    )

    const updatedLock = JSON.parse(fs.readFileSync(path.join(tmpRoot, 'chromium/upstream.lock.json'), 'utf8'))
    const updatedQa = JSON.parse(fs.readFileSync(path.join(tmpRoot, 'chromium/QA_STATE.json'), 'utf8'))

    const expectedIter = initialLock.forkIteration + 1
    assert.equal(updatedLock.forkIteration, expectedIter)
    assert.equal(updatedLock.forkVersion, `0.4.0-chromium.${expectedIter}`)
    assert.equal(updatedLock.chromium.version, '159.0.8154.60')
    assert.equal(updatedQa.status, 'in_development')
    assert.equal(updatedQa.history.at(-1)?.action, 'qa_rejected_continue_upgrade')

    const firstPatch = fs.readFileSync(
      path.join(tmpRoot, 'chromium/patches/0001-arko-brand-and-schemes.patch'),
      'utf8'
    )
    assert.match(firstPatch, /Target-Upstream: 159\.0\.8154\.60/)
  } finally {
    fs.rmSync(tmpRoot, { recursive: true, force: true })
  }
})

test('renderLatestMacYml generates SHA-512 manifest compatible with UpdateManager checksum verifier', () => {
  const fakeSha = Buffer.alloc(64, 0x42).toString('base64')
  const yml = renderLatestMacYml({
    version: '0.4.0',
    zipName: 'Arko-0.4.0-arm64-mac.zip',
    zipSha512: fakeSha,
    zipSize: 48123456,
    dmgName: 'Arko-0.4.0-arm64.dmg',
    dmgSha512: fakeSha,
    dmgSize: 50123456,
    releaseDate: '2026-12-04T12:00:00.000Z'
  })
  const extracted = extractExpectedSha512FromMetadataYml(yml, 'Arko-0.4.0-arm64-mac.zip')
  assert.equal(extracted, fakeSha)
})
