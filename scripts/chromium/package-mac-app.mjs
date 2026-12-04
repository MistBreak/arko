#!/usr/bin/env node
import { execFileSync } from 'node:child_process'
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')
const nativeDir = path.join(repoRoot, 'native')
const lockPath = path.join(repoRoot, 'chromium/upstream.lock.json')
const pkgPath = path.join(repoRoot, 'package.json')

export function computeSha512Base64(filePath) {
  const hash = crypto.createHash('sha512')
  hash.update(fs.readFileSync(filePath))
  return hash.digest('base64')
}

export function renderLatestMacYml({ version, zipName, zipSha512, zipSize, dmgName, dmgSha512, dmgSize, releaseDate }) {
  const lines = [
    `version: ${version}`,
    'files:',
    `  - url: ${zipName}`,
    `    sha512: ${zipSha512}`,
    `    size: ${zipSize}`
  ]
  if (dmgName && dmgSha512 && dmgSize) {
    lines.push(`  - url: ${dmgName}`, `    sha512: ${dmgSha512}`, `    size: ${dmgSize}`)
  }
  lines.push(
    `path: ${zipName}`,
    `sha512: ${zipSha512}`,
    `releaseDate: '${releaseDate || new Date().toISOString()}'`,
    ''
  )
  return lines.join('\n')
}

function buildIcnsIfAvailable(sourcePng, destIcns) {
  if (!fs.existsSync(sourcePng) || process.platform !== 'darwin') return false
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-iconset-'))
  const iconsetDir = path.join(tmpDir, 'AppIcon.iconset')
  fs.mkdirSync(iconsetDir, { recursive: true })
  try {
    const sizes = [16, 32, 128, 256, 512]
    for (const sz of sizes) {
      execFileSync(
        'sips',
        ['-z', String(sz), String(sz), sourcePng, '--out', path.join(iconsetDir, `icon_${sz}x${sz}.png`)],
        { stdio: 'ignore' }
      )
      execFileSync(
        'sips',
        [
          '-z',
          String(sz * 2),
          String(sz * 2),
          sourcePng,
          '--out',
          path.join(iconsetDir, `icon_${sz}x${sz}@2x.png`)
        ],
        { stdio: 'ignore' }
      )
    }
    execFileSync('iconutil', ['-c', 'icns', iconsetDir, '-o', destIcns], { stdio: 'ignore' })
    return fs.existsSync(destIcns)
  } catch {
    return false
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true })
  }
}

function buildReleaseDistributables({ appBundleDir, distDir, appVersion, arch }) {
  const zipName = `Arko-${appVersion}-${arch}-mac.zip`
  const dmgName = `Arko-${appVersion}-${arch}.dmg`
  const zipPath = path.join(distDir, zipName)
  const dmgPath = path.join(distDir, dmgName)
  const ymlPath = path.join(distDir, 'latest-mac.yml')

  fs.rmSync(zipPath, { force: true })
  fs.rmSync(dmgPath, { force: true })

  console.log(`[build:native-app] Creating one-click updater archive: ${zipName}...`)
  execFileSync('ditto', ['-c', '-k', '--sequesterRsrc', '--keepParent', appBundleDir, zipPath], {
    stdio: 'inherit'
  })

  console.log(`[build:native-app] Creating drag-to-Applications disk image: ${dmgName}...`)
  const dmgStage = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-dmg-stage-'))
  try {
    execFileSync('ditto', [appBundleDir, path.join(dmgStage, 'Arko.app')])
    fs.symlinkSync('/Applications', path.join(dmgStage, 'Applications'))
    execFileSync(
      'hdiutil',
      ['create', '-volname', 'Arko', '-srcfolder', dmgStage, '-ov', '-format', 'UDZO', dmgPath],
      { stdio: 'ignore' }
    )
  } finally {
    fs.rmSync(dmgStage, { recursive: true, force: true })
  }

  const zipSha512 = computeSha512Base64(zipPath)
  const zipSize = fs.statSync(zipPath).size
  const dmgSha512 = fs.existsSync(dmgPath) ? computeSha512Base64(dmgPath) : ''
  const dmgSize = fs.existsSync(dmgPath) ? fs.statSync(dmgPath).size : 0

  const yml = renderLatestMacYml({
    version: appVersion,
    zipName,
    zipSha512,
    zipSize,
    dmgName,
    dmgSha512,
    dmgSize
  })
  fs.writeFileSync(ymlPath, yml, 'utf8')
  console.log(`[build:native-app] Wrote update manifest: ${ymlPath}`)
}

function main() {
  if (process.platform !== 'darwin') {
    console.log('[build:native-app] Skipping macOS .app bundle creation on non-darwin OS.')
    return
  }

  const isRelease = process.argv.includes('--release')
  const embedRuntime = isRelease || process.argv.includes('--standalone')
  const buildArtifacts = process.argv.includes('--artifacts')
  const skipBundles = process.argv.includes('--skip-js-bundles')
  const config = isRelease ? 'release' : 'debug'

  const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'))
  const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'))
  const appSemver = pkg.version || '0.4.0'

  if (!skipBundles) {
    execFileSync(process.execPath, [path.join(__dirname, 'build-native-bundles.mjs')], {
      cwd: repoRoot,
      stdio: 'inherit'
    })
  }

  console.log(`[build:native-app] Compiling Swift 6 + C++20 ArkoMacHost (${config})...`)
  execFileSync('swift', ['build', '-c', config, '--product', 'arko-mac-host'], {
    cwd: nativeDir,
    stdio: 'inherit'
  })

  const binDir = execFileSync('swift', ['build', '-c', config, '--show-bin-path'], {
    cwd: nativeDir,
    encoding: 'utf8'
  }).trim()
  const builtBinary = path.join(binDir, 'arko-mac-host')

  const distDir = path.join(repoRoot, 'dist')
  const appBundleDir = path.join(distDir, 'Arko.app')
  const contentsDir = path.join(appBundleDir, 'Contents')
  const macosDir = path.join(contentsDir, 'MacOS')
  const resourcesDir = path.join(contentsDir, 'Resources')
  const appPayloadDir = path.join(resourcesDir, 'app')

  fs.rmSync(appBundleDir, { recursive: true, force: true })
  fs.mkdirSync(macosDir, { recursive: true })
  fs.mkdirSync(path.join(appPayloadDir, 'out'), { recursive: true })

  // Copy native Swift+C++20 host binary
  const targetBinary = path.join(macosDir, 'Arko')
  fs.copyFileSync(builtBinary, targetBinary)
  fs.chmodSync(targetBinary, 0o755)

  const resolvedNodeBin = fs.realpathSync(process.execPath)
  if (embedRuntime) {
    // Embed standalone engine runtime inside Contents/MacOS/arko-node so end users need zero external Node install
    // and src/main/updater.ts `resolveMacAppBundlePath()` resolves `.../Arko.app` natively!
    const bundledNodeTarget = path.join(macosDir, 'arko-node')
    fs.copyFileSync(resolvedNodeBin, bundledNodeTarget)
    fs.chmodSync(bundledNodeTarget, 0o755)
  }

  // Bundle full Arko Renderer UI + Preloads + Zero-Electron Engine Daemon + CLI/Skill assets
  fs.cpSync(path.join(repoRoot, 'out/renderer'), path.join(appPayloadDir, 'out/renderer'), {
    recursive: true
  })
  fs.cpSync(path.join(repoRoot, 'out/native'), path.join(appPayloadDir, 'out/native'), {
    recursive: true
  })
  if (fs.existsSync(path.join(repoRoot, 'resources'))) {
    fs.cpSync(path.join(repoRoot, 'resources'), path.join(appPayloadDir, 'resources'), {
      recursive: true
    })
  }

  const iconPng = path.join(repoRoot, 'resources/icon.png')
  const hasIcns = buildIcnsIfAvailable(iconPng, path.join(resourcesDir, 'AppIcon.icns'))

  const infoPlist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>Arko</string>
  <key>CFBundleDisplayName</key>
  <string>Arko</string>
  <key>CFBundleIdentifier</key>
  <string>com.mistbreak.arko</string>
  <key>CFBundleVersion</key>
  <string>${lock.chromium.version}</string>
  <key>CFBundleShortVersionString</key>
  <string>${appSemver}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleExecutable</key>
  <string>Arko</string>${hasIcns ? '\n  <key>CFBundleIconFile</key>\n  <string>AppIcon</string>' : ''}
  <key>ArkoNodeBinaryPath</key>
  <string>${resolvedNodeBin}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
  </dict>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>Arko Browser Protocol</string>
      <key>CFBundleTypeRole</key>
      <string>Editor</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>arko</string>
      </array>
    </dict>
    <dict>
      <key>CFBundleURLName</key>
      <string>HTTP URL</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>http</string>
        <string>https</string>
      </array>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>HTML Document</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>public.html</string>
        <string>public.xhtml</string>
      </array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key>
      <string>PDF Document</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>com.adobe.pdf</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
`
  fs.writeFileSync(path.join(contentsDir, 'Info.plist'), infoPlist, 'utf8')

  // Remove any quarantine extended attributes before adhoc signing
  try {
    execFileSync('xattr', ['-cr', appBundleDir], { stdio: 'ignore' })
  } catch {
    // ignore
  }
  try {
    execFileSync('codesign', ['--force', '--deep', '--sign', '-', appBundleDir], { stdio: 'ignore' })
  } catch {
    // ignore adhoc sign warning if any
  }

  console.log(`[build:native-app] Packaged full-featured native app: ${appBundleDir}`)

  if (buildArtifacts) {
    const arch = process.arch === 'x64' ? 'x64' : 'arm64'
    buildReleaseDistributables({ appBundleDir, distDir, appVersion: appSemver, arch })
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main()
}
