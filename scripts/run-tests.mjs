import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { build } from 'vite'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..')
const testsDir = path.join(repoRoot, 'tests')

function collectTestFiles(dir) {
  if (!fs.existsSync(dir)) return []
  const out = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) {
      out.push(...collectTestFiles(full))
    } else if (entry.isFile() && entry.name.endsWith('.test.ts')) {
      out.push(full)
    }
  }
  return out.sort()
}

async function main() {
  const testEntries = collectTestFiles(testsDir)
  if (testEntries.length === 0) {
    console.error('No *.test.ts files found in tests/')
    process.exit(1)
  }

  const outDir = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-vitest-lite-'))
  try {
    const inputMap = {}
    for (const file of testEntries) {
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
    process.exit(res.status ?? 1)
  } finally {
    fs.rmSync(outDir, { recursive: true, force: true })
  }
}

main().catch((err) => {
  console.error(err)
  process.exit(1)
})
