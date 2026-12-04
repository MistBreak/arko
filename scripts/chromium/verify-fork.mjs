#!/usr/bin/env node
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')

function fail(msg) {
  console.error(`\n[GATE FAILED] ${msg}`)
  process.exit(1)
}

function runStep(title, cmd, args, cwd = repoRoot) {
  console.log(`\n==> ${title}`)
  const res = spawnSync(cmd, args, { cwd, stdio: 'inherit' })
  if (res.status !== 0) {
    fail(`${title} exited with code ${res.status ?? 1}`)
  }
}

export function validateChromiumManifests(rootDir = repoRoot) {
  const lockPath = path.join(rootDir, 'chromium/upstream.lock.json')
  const qaPath = path.join(rootDir, 'chromium/QA_STATE.json')
  const seriesPath = path.join(rootDir, 'chromium/patches/series')
  const mojoPath = path.join(rootDir, 'chromium/mojo/arko_ai.mojom')
  const releaseGnPath = path.join(rootDir, 'chromium/args/release.gn')
  const debugGnPath = path.join(rootDir, 'chromium/args/debug.gn')

  for (const requiredFile of [lockPath, qaPath, seriesPath, mojoPath, releaseGnPath, debugGnPath]) {
    if (!fs.existsSync(requiredFile)) {
      throw new Error(`Missing required Chromium fork file: ${path.relative(rootDir, requiredFile)}`)
    }
  }

  const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'))
  const qa = JSON.parse(fs.readFileSync(qaPath, 'utf8'))

  if (!/^\d+\.\d+\.\d+\.\d+$/.test(lock.chromium?.version ?? '')) {
    throw new Error(`Invalid Chromium version in upstream.lock.json: ${lock.chromium?.version}`)
  }
  if (lock.forkIteration !== qa.currentIteration || lock.forkVersion !== qa.forkVersion) {
    throw new Error(
      `Iteration mismatch: upstream.lock.json (${lock.forkVersion} #${lock.forkIteration}) vs QA_STATE.json (${qa.forkVersion} #${qa.currentIteration})`
    )
  }
  if (lock.chromium.version !== qa.chromiumBaseline) {
    throw new Error(
      `Chromium baseline mismatch: upstream.lock.json (${lock.chromium.version}) vs QA_STATE.json (${qa.chromiumBaseline})`
    )
  }

  const seriesEntries = fs
    .readFileSync(seriesPath, 'utf8')
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !line.startsWith('#'))

  if (seriesEntries.length === 0) {
    throw new Error('chromium/patches/series must list at least one patch')
  }
  if (JSON.stringify(seriesEntries) !== JSON.stringify(lock.patches)) {
    throw new Error('chromium/patches/series does not match upstream.lock.json patches array')
  }

  for (const patchName of seriesEntries) {
    const patchFile = path.join(rootDir, 'chromium/patches', patchName)
    if (!fs.existsSync(patchFile)) {
      throw new Error(`Missing patch file referenced in series: ${patchName}`)
    }
    const content = fs.readFileSync(patchFile, 'utf8')
    if (!content.includes(`Target-Upstream: ${lock.chromium.version}`)) {
      throw new Error(
        `Patch ${patchName} Target-Upstream header does not match locked Chromium ${lock.chromium.version}`
      )
    }
  }

  const releaseGn = fs.readFileSync(releaseGnPath, 'utf8')
  for (const requiredFlag of [
    'enable_extensions = true',
    'enable_widevine = true',
    'arko_enable_native_swift_shell = true',
    'arko_enable_dia_mojo_ai = true'
  ]) {
    if (!releaseGn.includes(requiredFlag)) {
      throw new Error(`release.gn missing required Arc/Dia parity flag: ${requiredFlag}`)
    }
  }

  const versionHeaderPath = path.join(
    rootDir,
    'native/Sources/ChromiumBridgeCpp/include/arko_chromium_version.hpp'
  )
  if (fs.existsSync(versionHeaderPath)) {
    const headerContent = fs.readFileSync(versionHeaderPath, 'utf8')
    if (!headerContent.includes(`kUpstreamChromiumVersion = "${lock.chromium.version}"`)) {
      throw new Error(
        `arko_chromium_version.hpp version does not match upstream.lock.json (${lock.chromium.version})`
      )
    }
  }

  return { lock, qa, patchCount: seriesEntries.length }
}

function main() {
  console.log('==============================================================')
  console.log(' Arko Chromium Fork — Pre-Promotion Verification Gate Suite')
  console.log('==============================================================')

  try {
    const { lock, patchCount } = validateChromiumManifests(repoRoot)
    console.log(
      `[OK] Gate 1/4: Chromium manifests & ${patchCount} patches verified (${lock.forkVersion} | Chromium ${lock.chromium.version})`
    )
  } catch (err) {
    fail(err instanceof Error ? err.message : String(err))
  }

  const pnpmCmd = process.platform === 'win32' ? 'pnpm.cmd' : 'pnpm'
  runStep('Gate 2/4: TypeScript Node + Web Contract Typecheck', pnpmCmd, ['run', 'typecheck'])
  runStep('Gate 3a/4: Automated Core, Security & Fork Gate Unit Tests', pnpmCmd, ['test'])
  runStep(
    'Gate 3b/4: Build Full Arko UI + Zero-Electron Engine Bundles',
    process.execPath,
    [path.join(__dirname, 'build-native-bundles.mjs')]
  )
  const tmpSelfCheckDir = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-gate-daemon-'))
  try {
    const daemonRes = spawnSync(
      process.execPath,
      [path.join(repoRoot, 'out/native/arko-engine-daemon.cjs'), '--daemon-self-check'],
      {
        cwd: repoRoot,
        stdio: 'inherit',
        env: { ...process.env, ARKO_USER_DATA_DIR: tmpSelfCheckDir }
      }
    )
    if (daemonRes.status !== 0) {
      fail(`Gate 3c/4: Zero-Electron Engine Daemon self-check failed with code ${daemonRes.status ?? 1}`)
    }
  } finally {
    fs.rmSync(tmpSelfCheckDir, { recursive: true, force: true })
  }

  if (process.platform === 'darwin') {
    const nativeDir = path.join(repoRoot, 'native')
    runStep('Gate 4a/4: Native Swift 6 + C++20 (ArkoBrowserCore) XCTest Suite', 'swift', ['test'], nativeDir)
    runStep(
      'Gate 4b/4: Native macOS Host Binary Self-Check',
      'swift',
      ['run', 'arko-mac-host', '--self-check'],
      nativeDir
    )
  } else {
    console.log('\n==> Gate 4/4: Skipping macOS Swift+C++20 host execution on non-darwin runner')
  }

  console.log('\n[ALL GATES PASSED] Branch is verified and eligible to merge into test/chromium-fork.')
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main()
}
