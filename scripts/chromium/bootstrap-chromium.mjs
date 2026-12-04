#!/usr/bin/env node
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')
const lockPath = path.join(repoRoot, 'chromium/upstream.lock.json')

function checkTool(cmd, args = ['--version']) {
  try {
    const out = execFileSync(cmd, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
    return { available: true, summary: out.trim().split('\n')[0] }
  } catch {
    return { available: false, summary: 'not installed' }
  }
}

function main() {
  const args = process.argv.slice(2)
  const checkOnly = args.includes('--check-only') || !args.includes('--fetch')

  if (!fs.existsSync(lockPath)) {
    console.error(`[chromium:bootstrap] Missing ${lockPath}`)
    process.exit(1)
  }

  const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'))
  const shortSha = (lock.chromium.commitHash || '').slice(0, 12)
  console.log(
    `=== Arko Chromium Fork Bootstrap (${lock.forkVersion} | Chromium M${lock.chromium.milestone ?? ''} ${lock.chromium.version}${shortSha ? ` @ ${shortSha}` : ''}) ===`
  )

  const tools = {
    git: checkTool('git'),
    python3: checkTool('python3'),
    clangxx: checkTool('clang++'),
    swift: checkTool('swift'),
    gn: checkTool('gn'),
    ninja: checkTool('ninja')
  }

  for (const [name, info] of Object.entries(tools)) {
    const badge = info.available ? 'OK  ' : 'OPT '
    console.log(`  [${badge}] ${name.padEnd(8)} -> ${info.summary}`)
  }

  if (!tools.git.available || !tools.python3.available || !tools.clangxx.available) {
    console.error('[chromium:bootstrap] Missing required core toolchain (git/python3/clang++).')
    process.exit(1)
  }

  if (checkOnly) {
    console.log('\n[chromium:bootstrap] Preflight check passed. Run with `--fetch` when ready to sync depot_tools & chromium/src.')
    return
  }

  const chromiumDir = path.join(repoRoot, 'chromium')
  const depotToolsDir = path.join(chromiumDir, 'depot_tools')
  if (!fs.existsSync(depotToolsDir)) {
    console.log(`[chromium:bootstrap] Cloning depot_tools into ${depotToolsDir}...`)
    execFileSync('git', ['clone', '--depth=1', lock.chromium.depotToolsRepo, depotToolsDir], {
      stdio: 'inherit'
    })
  }

  const gclientFile = path.join(chromiumDir, '.gclient')
  const gclientSpec = `solutions = [
  {
    "name": "src",
    "url": "${lock.chromium.gitRepo}@refs/tags/${lock.chromium.version}",
    "managed": False,
    "custom_deps": {},
    "custom_vars": {
      "checkout_pgo_profiles": True,
    },
  },
]
`
  fs.writeFileSync(gclientFile, gclientSpec, 'utf8')
  console.log(`[chromium:bootstrap] Wrote ${gclientFile} pinned to refs/tags/${lock.chromium.version}`)
  console.log(`[chromium:bootstrap] Run: PATH="${depotToolsDir}:$PATH" gclient sync --nohooks --with_branch_heads --with_tags`)
}

main()
