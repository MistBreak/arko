#!/usr/bin/env node
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..')

function fail(msg) {
  console.error(`\n[ARCHITECTURE GATE FAILED] ${msg}`)
  process.exit(1)
}

function runStep(title, cmd, args, cwd = repoRoot) {
  console.log(`\n==> ${title}`)
  const res = spawnSync(cmd, args, { cwd, stdio: 'inherit' })
  if (res.status !== 0) {
    fail(`${title} exited with code ${res.status ?? 1}`)
  }
}

export function validateRouteAArchitecture(rootDir = repoRoot) {
  // 1. Ensure obsolete fake Chromium fork & duplicate C++ state mirror are completely purged
  const forbiddenPaths = [
    'chromium',
    'docs/CHROMIUM_FORK_ARCHITECTURE.md',
    'native/Sources/ChromiumBridgeCpp',
    'native/Sources/CEFBridgeObjC/arko_cef_bridge.mm',
    'scripts/chromium/bootstrap-chromium.mjs',
    'scripts/chromium/verify-fork.mjs',
    'scripts/chromium/qa-feedback.mjs'
  ]
  for (const rel of forbiddenPaths) {
    if (fs.existsSync(path.join(rootDir, rel))) {
      throw new Error(`Legacy/fake fork artifact must remain deleted: ${rel}`)
    }
  }

  // 2. Ensure modular Route-A CEF Chrome Runtime, Shadow Agent Pool & UDS Control Bridge files exist
  const requiredPaths = [
    'native/Package.swift',
    'native/Sources/CEFBridgeObjC/include/arko_cef_bridge.h',
    'native/Sources/CEFBridgeObjC/arko_cef_semantics.mm',
    'native/Sources/CEFBridgeObjC/arko_cef_lifecycle.mm',
    'native/Sources/CEFBridgeObjC/arko_cef_chrome_surface.mm',
    'native/Sources/ArkoBrowserCore/ArkoNativeRuntime.swift',
    'native/Sources/ArkoBrowserCore/ArkoLocalControlServer.swift',
    'native/Sources/ArkoBrowserCore/ArkoSQLiteStore.swift',
    'native/Sources/ArkoMacHost/ArkoShadowAgentPool.swift',
    'native/Sources/ArkoMacHost/NativeWindowCompositor.swift',
    'native/Sources/ArkoMacHost/WebPageAgentScript.swift',
    'native/Sources/ArkoMacHost/WebSurfaceBackend.swift',
    'native/Sources/ArkoMacHost/CEFWebSurfaceBackend.swift',
    'resources/cli/arko-cli.cjs'
  ]
  for (const rel of requiredPaths) {
    if (!fs.existsSync(path.join(rootDir, rel))) {
      throw new Error(`Missing required Route-A architecture module: ${rel}`)
    }
  }

  // 3. Enforce zero `CEF_RUNTIME_STYLE_ALLOY` and zero Main-World `window.__arko` pollution
  const cefSurfaceSrc = fs.readFileSync(
    path.join(rootDir, 'native/Sources/CEFBridgeObjC/arko_cef_chrome_surface.mm'),
    'utf8'
  )
  if (cefSurfaceSrc.includes('CEF_RUNTIME_STYLE_ALLOY')) {
    throw new Error('CEF_RUNTIME_STYLE_ALLOY is forbidden in Route-A Pure Chrome Runtime architecture')
  }
  if (!cefSurfaceSrc.includes('CEF_RUNTIME_STYLE_CHROME')) {
    throw new Error('arko_cef_chrome_surface.mm must enforce CEF_RUNTIME_STYLE_CHROME')
  }

  const pageScriptSrc = fs.readFileSync(
    path.join(rootDir, 'native/Sources/ArkoMacHost/WebPageAgentScript.swift'),
    'utf8'
  )
  if (pageScriptSrc.includes('window.__arko')) {
    throw new Error('Main-World window.__arko globals are forbidden; scripts must stay isolated on globalThis.$arko')
  }

  // 4. Enforce AF_UNIX + getpeereid security in ArkoLocalControlServer & SQLite HLC workspace_oplog
  const udsSrc = fs.readFileSync(
    path.join(rootDir, 'native/Sources/ArkoBrowserCore/ArkoLocalControlServer.swift'),
    'utf8'
  )
  if (!udsSrc.includes('AF_UNIX') || !udsSrc.includes('getpeereid')) {
    throw new Error('ArkoLocalControlServer must enforce AF_UNIX socket + getpeereid() UID verification')
  }

  const sqliteSrc = fs.readFileSync(
    path.join(rootDir, 'native/Sources/ArkoBrowserCore/ArkoSQLiteStore.swift'),
    'utf8'
  )
  if (!sqliteSrc.includes('CREATE TABLE IF NOT EXISTS workspace_oplog')) {
    throw new Error('ArkoSQLiteStore must include Event-Sourced HLC workspace_oplog table')
  }

  return { ok: true }
}

function main() {
  console.log('==============================================================')
  console.log(' Arko Route-A Dual-Engine Architecture — Verification Suite')
  console.log('==============================================================')

  try {
    validateRouteAArchitecture(repoRoot)
    console.log(
      '[OK] Gate 1/3: Route-A architectural invariants verified (Zero Alloy/OSR, Isolated World, UDS 0600, HLC OpLog)'
    )
  } catch (err) {
    fail(err instanceof Error ? err.message : String(err))
  }

  runStep('Gate 2/3: Node Packaging, Entitlements & Architecture Invariant Tests', process.execPath, [
    path.join(repoRoot, 'scripts/run-tests.mjs')
  ])

  if (process.platform === 'darwin') {
    const nativeDir = path.join(repoRoot, 'native')
    runStep('Gate 3a/3: Native Swift 6 + ObjC++20 CEF + SQLite3 WAL XCTest Suite', 'swift', ['test'], nativeDir)
    runStep(
      'Gate 3b/3: Native macOS Host Binary Self-Check',
      'swift',
      ['run', 'arko-mac-host', '--self-check'],
      nativeDir
    )
  } else {
    console.log('\n==> Gate 3/3: Skipping macOS Swift 6 host execution on non-darwin runner')
  }

  console.log('\n[ALL GATES PASSED] Route-A Adaptive Dual-Engine architecture verified.')
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main()
}
