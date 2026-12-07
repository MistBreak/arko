#!/usr/bin/env node
import { execFileSync } from 'node:child_process'
import crypto from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')

export const CEF_VERSION = '156.0.34+g69a489b+chromium-156.0.8078.129'
export const CHROMIUM_VERSION = '156.0.8078.129'
export const CHROMIUM_MILESTONE = 156

const CEF_ARCH_SPEC = {
  arm64: {
    archiveName: `cef_binary_${CEF_VERSION}_macosarm64_minimal.tar.xz`,
    url: `https://cef-builds.spotifycdn.com/cef_binary_156.0.34%2Bg69a489b%2Bchromium-156.0.8078.129_macosarm64_minimal.tar.xz`,
    sha1: '6403eee9228056869299b493835e4db73e30bcfa'
  },
  x64: {
    archiveName: `cef_binary_${CEF_VERSION}_macosx64_minimal.tar.xz`,
    url: `https://cef-builds.spotifycdn.com/cef_binary_156.0.34%2Bg69a489b%2Bchromium-156.0.8078.129_macosx64_minimal.tar.xz`,
    sha1: null
  }
}

function computeSha1(filePath) {
  const hash = crypto.createHash('sha1')
  hash.update(fs.readFileSync(filePath))
  return hash.digest('hex')
}

export function ensureCefSdk({ arch = process.arch === 'x64' ? 'x64' : 'arm64' } = {}) {
  if (process.platform !== 'darwin') {
    return { available: false, reason: 'non-darwin' }
  }
  const spec = CEF_ARCH_SPEC[arch]
  if (!spec) {
    throw new Error(`Unsupported CEF macOS architecture: ${arch}`)
  }

  const cacheDir = path.join(repoRoot, '.cache/cef')
  const archivePath = path.join(cacheDir, arch === 'arm64' ? 'cef_macosarm64_minimal.tar.xz' : `cef_macos_${arch}_minimal.tar.xz`)
  const extractedDir = path.join(cacheDir, 'extracted')
  const buildDir = path.join(extractedDir, 'build')
  const wrapperLib = path.join(buildDir, 'libcef_dll_wrapper/libcef_dll_wrapper.a')
  const frameworkDir = path.join(extractedDir, 'Release/Chromium Embedded Framework.framework')

  fs.mkdirSync(cacheDir, { recursive: true })

  if (!fs.existsSync(archivePath) || (spec.sha1 && computeSha1(archivePath) !== spec.sha1)) {
    console.log(`[cef:sdk] Downloading official CEF ${CEF_VERSION} (${arch})...`)
    execFileSync('curl', ['-L', '--fail', '--progress-bar', '-o', archivePath, spec.url], {
      stdio: 'inherit'
    })
    if (spec.sha1) {
      const actualSha1 = computeSha1(archivePath)
      if (actualSha1 !== spec.sha1) {
        throw new Error(`CEF archive SHA1 mismatch: expected ${spec.sha1}, got ${actualSha1}`)
      }
    }
  }

  if (!fs.existsSync(frameworkDir) || !fs.existsSync(path.join(extractedDir, 'include/cef_app.h'))) {
    console.log('[cef:sdk] Extracting CEF SDK...')
    fs.rmSync(extractedDir, { recursive: true, force: true })
    fs.mkdirSync(extractedDir, { recursive: true })
    execFileSync('tar', ['-xf', archivePath, '-C', extractedDir, '--strip-components=1'], {
      stdio: 'inherit'
    })
  }

  if (!fs.existsSync(wrapperLib)) {
    console.log(`[cef:sdk] Compiling libcef_dll_wrapper.a (Release, ${arch}, C++20)...`)
    fs.mkdirSync(buildDir, { recursive: true })
    execFileSync(
      'cmake',
      ['-G', 'Unix Makefiles', '-DCMAKE_BUILD_TYPE=Release', `-DPROJECT_ARCH=${arch}`, '-DUSE_SANDBOX=OFF', '..'],
      { cwd: buildDir, stdio: 'inherit' }
    )
    execFileSync('cmake', ['--build', '.', '--target', 'libcef_dll_wrapper', '-j8'], {
      cwd: buildDir,
      stdio: 'inherit'
    })
  }

  return {
    available: true,
    cefVersion: CEF_VERSION,
    chromiumVersion: CHROMIUM_VERSION,
    extractedDir,
    frameworkDir,
    wrapperLib
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const res = ensureCefSdk()
  console.log(`[cef:sdk] Ready: ${res.frameworkDir}`)
}
