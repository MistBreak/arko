#!/usr/bin/env node
import fs from 'node:fs'
import { builtinModules } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import react from '@vitejs/plugin-react'
import { build } from 'vite'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')

const nodeExternals = new Set([
  ...builtinModules,
  ...builtinModules.map((m) => `node:${m}`)
])

async function buildRendererShell() {
  console.log('[build-native-bundles] 1/4 Building full Arko React 19 + Tailwind v4 Shell UI...')
  await build({
    configFile: false,
    root: path.join(repoRoot, 'src/renderer'),
    base: './',
    logLevel: 'warn',
    plugins: [react()],
    resolve: {
      alias: {
        '@renderer': path.join(repoRoot, 'src/renderer/src'),
        '@shared': path.join(repoRoot, 'src/shared')
      }
    },
    css: {
      postcss: path.join(repoRoot, 'postcss.config.mjs')
    },
    build: {
      outDir: path.join(repoRoot, 'out/renderer'),
      emptyOutDir: true,
      target: 'esnext'
    }
  })
}

async function buildPreloadBundle(entryRel, outFileName, globalName) {
  await build({
    configFile: false,
    root: repoRoot,
    logLevel: 'warn',
    resolve: {
      alias: {
        '@shared': path.join(repoRoot, 'src/shared'),
        electron: path.join(repoRoot, 'src/native-host/preload-electron-shim.ts')
      }
    },
    build: {
      outDir: path.join(repoRoot, 'out/native'),
      emptyOutDir: false,
      minify: false,
      target: 'es2022',
      lib: {
        entry: path.join(repoRoot, entryRel),
        name: globalName,
        formats: ['iife'],
        fileName: () => outFileName
      }
    }
  })
}

async function buildEngineDaemon() {
  console.log('[build-native-bundles] 4/4 Bundling Zero-Electron Arko Engine Daemon (arko-engine-daemon.cjs)...')
  await build({
    configFile: false,
    root: repoRoot,
    logLevel: 'warn',
    resolve: {
      alias: {
        '@shared': path.join(repoRoot, 'src/shared'),
        electron: path.join(repoRoot, 'src/native-host/electron-host-bridge.ts')
      },
      conditions: ['node']
    },
    ssr: {
      noExternal: true,
      external: Array.from(nodeExternals)
    },
    build: {
      ssr: path.join(repoRoot, 'src/main/index.ts'),
      outDir: path.join(repoRoot, 'out/native'),
      emptyOutDir: false,
      minify: false,
      sourcemap: false,
      target: 'node22',
      rollupOptions: {
        external: (id) => nodeExternals.has(id) || id.startsWith('node:'),
        output: {
          format: 'cjs',
          entryFileNames: 'arko-engine-daemon.cjs',
          inlineDynamicImports: true
        }
      }
    }
  })
}

async function main() {
  fs.mkdirSync(path.join(repoRoot, 'out/native'), { recursive: true })
  await buildRendererShell()
  console.log('[build-native-bundles] 2/4 Building Native Shell Preload (shell-preload.iife.js)...')
  await buildPreloadBundle('src/preload/index.ts', 'shell-preload.iife.js', 'ArkoShellPreload')
  console.log('[build-native-bundles] 3/4 Building Native Web Preload (web-preload.iife.js)...')
  await buildPreloadBundle('src/preload/web-preload.ts', 'web-preload.iife.js', 'ArkoWebPreload')
  await buildEngineDaemon()
  console.log('[build-native-bundles] All native bundles built successfully.')
}

main().catch((err) => {
  console.error('[build-native-bundles] FAILED:', err)
  process.exit(1)
})
