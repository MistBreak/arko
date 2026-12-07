#!/usr/bin/env node
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..')
const testsDir = path.join(repoRoot, 'tests')

function collectFilesBySuffix(dir, suffix) {
  if (!fs.existsSync(dir)) return []
  const out = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) {
      out.push(...collectFilesBySuffix(full, suffix))
    } else if (entry.isFile() && entry.name.endsWith(suffix)) {
      out.push(full)
    }
  }
  return out.sort()
}

async function runMjsTests() {
  const mjsTests = collectFilesBySuffix(testsDir, '.test.mjs')
  if (mjsTests.length === 0) return
  const res = spawnSync(process.execPath, ['--test', ...mjsTests], {
    cwd: repoRoot,
    stdio: 'inherit'
  })
  if (res.status !== 0) {
    process.exit(res.status ?? 1)
  }
}

async function runTsTests() {
  const tsTests = collectFilesBySuffix(testsDir, '.test.ts')
  if (tsTests.length === 0) return

  const { build } = await import('vite')
  const outDir = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-vitest-lite-'))
  try {
    const inputMap = {}
    for (const file of tsTests) {
      const stem = path.relative(testsDir, file).replace(/\.ts$/, '')
      inputMap[stem] = file
    }

    await build({
      root: repoRoot,
      logLevel: 'error',
      resolve: {
        alias: {
          '@shared': path.join(repoRoot, 'src/shared'),
          electron: path.join(repoRoot, 'tests/mocks/electron.ts')
        }
      },
      build: {
        ssr: true,
        outDir,
        emptyOutDir: true,
        sourcemap: 'inline',
        target: 'node20',
        rollupOptions: {
          input: inputMap,
          output: {
            format: 'cjs',
            entryFileNames: '[name].cjs'
          }
        }
      }
    })

    const compiledFiles = Object.keys(inputMap).map((stem) => path.join(outDir, `${stem}.cjs`))
    const res = spawnSync(process.execPath, ['--test', ...compiledFiles], {
      stdio: 'inherit',
      cwd: repoRoot
    })
    if (res.status !== 0) {
      process.exit(res.status ?? 1)
    }
  } finally {
    fs.rmSync(outDir, { recursive: true, force: true })
  }
}

async function main() {
  await runMjsTests()
  await runTsTests()
}

main().catch((err) => {
  console.error(err)
  process.exit(1)
})
