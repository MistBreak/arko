#!/usr/bin/env node
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')
const lockPath = path.join(repoRoot, 'chromium/upstream.lock.json')
const qaPath = path.join(repoRoot, 'chromium/QA_STATE.json')

function parseArgs(argv) {
  const mode = argv[0] // 'reject' | 'approve'
  let chromiumVersion = null
  const notes = []

  for (let i = 1; i < argv.length; i++) {
    if (argv[i] === '--chromium' && argv[i + 1]) {
      chromiumVersion = argv[++i]
    } else if (argv[i] !== '--') {
      notes.push(argv[i])
    }
  }
  return { mode, chromiumVersion, note: notes.join(' ').trim() }
}

function bumpPatchHeaders(oldVer, newVer) {
  const patchesDir = path.join(repoRoot, 'chromium/patches')
  const series = fs
    .readFileSync(path.join(patchesDir, 'series'), 'utf8')
    .split('\n')
    .map((s) => s.trim())
    .filter(Boolean)

  for (const patchFile of series) {
    const full = path.join(patchesDir, patchFile)
    const content = fs.readFileSync(full, 'utf8')
    const updated = content.replace(`Target-Upstream: ${oldVer}`, `Target-Upstream: ${newVer}`)
    fs.writeFileSync(full, updated, 'utf8')
  }
}

function main() {
  const { mode, chromiumVersion, note } = parseArgs(process.argv.slice(2))
  if (mode !== 'reject' && mode !== 'approve') {
    console.error('Usage: node scripts/chromium/qa-feedback.mjs <reject|approve> ["feedback note"] [--chromium X.Y.Z.W]')
    process.exit(1)
  }

  const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'))
  const qa = JSON.parse(fs.readFileSync(qaPath, 'utf8'))

  if (mode === 'approve') {
    qa.status = 'qa_approved'
    qa.history.push({
      iteration: qa.currentIteration,
      version: qa.forkVersion,
      action: 'qa_approved',
      timestamp: new Date().toISOString(),
      note: note || 'Manual QA verification passed on test/chromium-fork'
    })
    fs.writeFileSync(qaPath, JSON.stringify(qa, null, 2) + '\n', 'utf8')
    console.log(`[QA APPROVED] ${qa.forkVersion} marked as verified on ${qa.targetTestBranch}.`)
    return
  }

  // mode === 'reject': record QA issue, bump iteration (and optional Chromium upstream version), continue upgrading
  if (!note) {
    console.error('[qa:reject] Please provide a brief reason describing the QA issue so the upgrade iteration is tracked.')
    process.exit(1)
  }

  const prevVersion = qa.forkVersion
  const prevChromium = lock.chromium.version
  const nextIteration = lock.forkIteration + 1
  const baseSemver = lock.forkVersion.replace(/-chromium\.\d+$/, '')
  const nextForkVersion = `${baseSemver}-chromium.${nextIteration}`

  qa.history.push({
    iteration: qa.currentIteration,
    version: prevVersion,
    action: 'qa_rejected_continue_upgrade',
    timestamp: new Date().toISOString(),
    note
  })

  if (chromiumVersion) {
    if (!/^\d+\.\d+\.\d+\.\d+$/.test(chromiumVersion)) {
      console.error(`[qa:reject] Invalid Chromium version '${chromiumVersion}' (expected X.Y.Z.W)`)
      process.exit(1)
    }
    bumpPatchHeaders(prevChromium, chromiumVersion)
    lock.chromium.version = chromiumVersion
    lock.chromium.milestone = Number(chromiumVersion.split('.')[0]) || lock.chromium.milestone
    qa.chromiumBaseline = chromiumVersion
    qa.chromiumMilestone = lock.chromium.milestone

    const versionHeaderPath = path.join(
      repoRoot,
      'native/Sources/ChromiumBridgeCpp/include/arko_chromium_version.hpp'
    )
    if (fs.existsSync(versionHeaderPath)) {
      const hdr = fs.readFileSync(versionHeaderPath, 'utf8')
      const nextHdr = hdr
        .replace(/kUpstreamChromiumVersion = "[^"]+"/, `kUpstreamChromiumVersion = "${chromiumVersion}"`)
        .replace(
          /kUpstreamChromiumMilestone = \d+/,
          `kUpstreamChromiumMilestone = ${lock.chromium.milestone ?? 159}`
        )
      fs.writeFileSync(versionHeaderPath, nextHdr, 'utf8')
    }
  }

  lock.forkIteration = nextIteration
  lock.forkVersion = nextForkVersion
  qa.currentIteration = nextIteration
  qa.forkVersion = nextForkVersion
  qa.status = 'in_development'

  fs.writeFileSync(lockPath, JSON.stringify(lock, null, 2) + '\n', 'utf8')
  fs.writeFileSync(qaPath, JSON.stringify(qa, null, 2) + '\n', 'utf8')

  console.log(`[QA REOPENED -> UPGRADE ITERATION #${nextIteration}]`)
  console.log(`  Previous iteration : ${prevVersion} (Chromium ${prevChromium}) -> REJECTED`)
  console.log(`  Next iteration     : ${nextForkVersion} (Chromium ${lock.chromium.version}) -> IN_DEVELOPMENT`)
  console.log(`  Reason             : ${note}`)
  console.log(`  Next steps         : Implement fixes/upgrades on feat/chromium-fork, commit, and re-run \`pnpm run promote:test\`.`)
}

main()
