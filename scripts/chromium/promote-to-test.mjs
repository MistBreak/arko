#!/usr/bin/env node
import { execFileSync, spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')

function git(args, cwd = repoRoot) {
  return execFileSync('git', args, { cwd, encoding: 'utf8' }).trim()
}

function fail(msg) {
  console.error(`\n[PROMOTE BLOCKED] ${msg}`)
  process.exit(1)
}

function findWorktreeForBranch(branchName) {
  const raw = git(['worktree', 'list', '--porcelain'])
  const blocks = raw.split('\n\n')
  for (const block of blocks) {
    const lines = block.split('\n')
    const wtLine = lines.find((l) => l.startsWith('worktree '))
    const brLine = lines.find((l) => l.startsWith('branch '))
    if (wtLine && brLine && brLine === `branch refs/heads/${branchName}`) {
      return wtLine.slice('worktree '.length).trim()
    }
  }
  return null
}

function main() {
  const qaPath = path.join(repoRoot, 'chromium/QA_STATE.json')
  if (!fs.existsSync(qaPath)) {
    fail('Missing chromium/QA_STATE.json')
  }
  const qa = JSON.parse(fs.readFileSync(qaPath, 'utf8'))
  const sourceBranch = qa.sourceBranch || 'feat/chromium-fork'
  const targetBranch = qa.targetTestBranch || 'test/chromium-fork'

  const currentBranch = git(['rev-parse', '--abbrev-ref', 'HEAD'])
  if (currentBranch !== sourceBranch) {
    fail(`Must run promote:test from '${sourceBranch}' (currently on '${currentBranch}').`)
  }

  const dirty = git(['status', '--porcelain'])
  if (dirty.length > 0) {
    fail(
      `Working tree on '${sourceBranch}' has uncommitted changes. Commit your changes first so exact tested commits are promoted:\n${dirty}`
    )
  }

  console.log(`[promote:test] Running full verification suite before merging '${sourceBranch}' -> '${targetBranch}'...`)
  const verifyScript = path.join(__dirname, 'verify-fork.mjs')
  const verifyRes = spawnSync(process.execPath, [verifyScript], { cwd: repoRoot, stdio: 'inherit' })
  if (verifyRes.status !== 0) {
    fail(`Verification suite failed! Refusing to merge into '${targetBranch}'. Fix failing tests and retry.`)
  }

  const headSha = git(['rev-parse', '--short', 'HEAD'])
  const mergeMsg = `chore(qa-gate): promote ${sourceBranch} (${qa.forkVersion} @ ${headSha}) to ${targetBranch} after passing all test gates`

  const targetWorktree = findWorktreeForBranch(targetBranch)
  if (targetWorktree) {
    const targetDirty = git(['status', '--porcelain'], targetWorktree)
    if (targetDirty.length > 0) {
      fail(`Target test worktree (${targetWorktree}) has uncommitted changes:\n${targetDirty}`)
    }
    console.log(`\n[promote:test] Merging '${sourceBranch}' into '${targetBranch}' worktree at ${targetWorktree}...`)
    execFileSync('git', ['merge', '--no-ff', sourceBranch, '-m', mergeMsg], {
      cwd: targetWorktree,
      stdio: 'inherit'
    })
  } else {
    fail(
      `Branch '${targetBranch}' does not have an active worktree. Expected worktree for '${targetBranch}' or checkout '${targetBranch}' manually.`
    )
  }

  const promotedSha = git(['rev-parse', '--short', 'HEAD'], targetWorktree)
  console.log(`\n[PROMOTE SUCCESS] '${targetBranch}' is now at ${promotedSha} (${qa.forkVersion}).`)
  console.log(`  -> Verify build & behavior in: ${targetWorktree}`)
  console.log(`  -> If issues are found during QA: run \`pnpm run qa:reject -- "describe issue"\` on ${sourceBranch} to continue upgrading.`)
  console.log(`  -> If QA verification passes:     run \`pnpm run qa:approve\` on ${sourceBranch}.`)
}

main()
