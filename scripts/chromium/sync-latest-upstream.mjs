#!/usr/bin/env node
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')

const lockPath = path.join(repoRoot, 'chromium/upstream.lock.json')
const qaPath = path.join(repoRoot, 'chromium/QA_STATE.json')
const versionHeaderPath = path.join(
  repoRoot,
  'native/Sources/ChromiumBridgeCpp/include/arko_chromium_version.hpp'
)

export function renderVersionHeader({ version, milestone, commitHash, v8Hash }) {
  return `#ifndef ARKO_CHROMIUM_VERSION_HPP_
#define ARKO_CHROMIUM_VERSION_HPP_

// Auto-synced with chromium/upstream.lock.json via scripts/chromium/sync-latest-upstream.mjs
namespace arko::chromium {

inline constexpr const char* kUpstreamChromiumVersion = "${version}";
inline constexpr int kUpstreamChromiumMilestone = ${milestone};
inline constexpr const char* kUpstreamChromiumCommit =
    "${commitHash}";
inline constexpr const char* kUpstreamV8Commit =
    "${v8Hash}";

}  // namespace arko::chromium

#endif  // ARKO_CHROMIUM_VERSION_HPP_
`
}

async function main() {
  const checkOnly = process.argv.includes('--check')
  const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'))
  const qa = JSON.parse(fs.readFileSync(qaPath, 'utf8'))
  const feedUrl =
    lock.chromium.releaseFeedApi ||
    'https://chromiumdash.appspot.com/fetch_releases?channel=Stable&platform=Mac&num=1'

  console.log(`[chromium:sync-latest] Querying official Chromium Dash API: ${feedUrl}`)
  const resp = await fetch(feedUrl, { headers: { Accept: 'application/json' } })
  if (!resp.ok) {
    throw new Error(`Chromium Dash API returned HTTP ${resp.status}`)
  }

  const releases = await resp.json()
  const latest = Array.isArray(releases) ? releases[0] : null
  if (!latest?.version || !latest?.hashes?.chromium) {
    throw new Error('Unexpected response payload from Chromium Dash API')
  }

  const prevVersion = lock.chromium.version
  const nextVersion = latest.version
  const nextMilestone = Number(latest.milestone) || Number(nextVersion.split('.')[0])
  const nextCommit = latest.hashes.chromium
  const nextV8 = latest.hashes.v8 || ''

  console.log(
    `[chromium:sync-latest] Locked=${prevVersion} | Latest Official Stable=${nextVersion} (M${nextMilestone} @ ${nextCommit.slice(0, 12)})`
  )

  if (checkOnly || prevVersion === nextVersion) {
    if (prevVersion === nextVersion) {
      console.log('[chromium:sync-latest] Already on the latest Chromium Stable version.')
    }
    return
  }

  lock.chromium.milestone = nextMilestone
  lock.chromium.version = nextVersion
  lock.chromium.branchPosition = latest.chromium_main_branch_position ?? lock.chromium.branchPosition
  lock.chromium.commitHash = nextCommit
  lock.chromium.componentHashes = {
    v8: latest.hashes.v8 || '',
    skia: latest.hashes.skia || '',
    dawn: latest.hashes.dawn || '',
    devtools: latest.hashes.devtools || '',
    pdfium: latest.hashes.pdfium || '',
    webrtc: latest.hashes.webrtc || ''
  }

  qa.chromiumBaseline = nextVersion
  qa.chromiumMilestone = nextMilestone

  const patchesDir = path.join(repoRoot, 'chromium/patches')
  for (const patchName of lock.patches) {
    const pFile = path.join(patchesDir, patchName)
    const raw = fs.readFileSync(pFile, 'utf8')
    fs.writeFileSync(
      pFile,
      raw.replace(/Target-Upstream:\s*[0-9.]+/, `Target-Upstream: ${nextVersion}`),
      'utf8'
    )
  }

  fs.writeFileSync(lockPath, JSON.stringify(lock, null, 2) + '\n', 'utf8')
  fs.writeFileSync(qaPath, JSON.stringify(qa, null, 2) + '\n', 'utf8')
  fs.writeFileSync(
    versionHeaderPath,
    renderVersionHeader({
      version: nextVersion,
      milestone: nextMilestone,
      commitHash: nextCommit,
      v8Hash: nextV8
    }),
    'utf8'
  )

  console.log(`[chromium:sync-latest] Updated lockfile, patch series headers, and C++20 header to ${nextVersion}.`)
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(`[chromium:sync-latest] ERROR: ${err.message}`)
    process.exit(1)
  })
}
