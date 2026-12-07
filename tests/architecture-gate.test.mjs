import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

import {
  computeSha512Base64,
  extractExpectedSha512FromMetadataYml,
  renderHelperEntitlementsPlist,
  renderHostEntitlementsPlist,
  renderLatestMacYml,
  resolveSandboxAndSigningConfig
} from '../scripts/chromium/package-mac-app.mjs'
import { validateRouteAArchitecture } from '../scripts/verify-architecture.mjs'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..')

test('Route-A architecture invariants enforce pure Chrome Runtime, Isolated World, HLC OpLog, and UDS security', () => {
  const res = validateRouteAArchitecture(repoRoot)
  assert.equal(res.ok, true)
})

test('arko-cli supports Unix Domain Socket transport and shadow/apis/oplog commands', () => {
  const cliSrc = fs.readFileSync(path.join(repoRoot, 'resources/cli/arko-cli.cjs'), 'utf8')
  assert.match(cliSrc, /socketPath:\s*endpoint\.socketPath/)
  assert.match(cliSrc, /run_shadow_task/)
  assert.match(cliSrc, /capture_network_apis/)
  assert.match(cliSrc, /read_workspace_oplog/)
})

test('macOS Seatbelt sandbox, Hardened Runtime entitlements, and SHA-512 release manifest integrity', () => {
  const adhocCfg = resolveSandboxAndSigningConfig({ env: {}, argv: [] })
  assert.equal(adhocCfg.signingIdentity, '-')
  assert.equal(adhocCfg.enableSandbox, false)

  const devIdCfg = resolveSandboxAndSigningConfig({
    env: { CODESIGN_IDENTITY: 'Developer ID Application: MistBreak (TEAM123)' },
    argv: []
  })
  assert.equal(devIdCfg.isDeveloperIdSigned, true)
  assert.equal(devIdCfg.enableSandbox, true)

  const rendererEnt = renderHelperEntitlementsPlist('.renderer')
  assert.match(rendererEnt, /com\.apple\.security\.cs\.allow-jit/)
  assert.match(rendererEnt, /com\.apple\.security\.cs\.allow-unsigned-executable-memory/)

  const gpuEnt = renderHelperEntitlementsPlist('.gpu')
  assert.doesNotMatch(gpuEnt, /allow-unsigned-executable-memory/)

  const hostEnt = renderHostEntitlementsPlist()
  assert.match(hostEnt, /com\.apple\.security\.device\.camera/)

  const tmpFile = path.join(os.tmpdir(), `arko-sha512-${Date.now()}.bin`)
  fs.writeFileSync(tmpFile, 'arko-route-a-release-test')
  try {
    const sha = computeSha512Base64(tmpFile)
    const yml = renderLatestMacYml({
      version: '0.6.0',
      zipName: 'Arko-0.6.0-arm64-mac.zip',
      zipSha512: sha,
      zipSize: 25,
      dmgName: 'Arko-0.6.0-arm64.dmg',
      dmgSha512: sha,
      dmgSize: 25,
      releaseDate: '2026-12-07T00:00:00.000Z'
    })
    assert.equal(extractExpectedSha512FromMetadataYml(yml, 'Arko-0.6.0-arm64.dmg'), sha)
  } finally {
    fs.rmSync(tmpFile, { force: true })
  }
})
