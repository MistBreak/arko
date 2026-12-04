#!/usr/bin/env node
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')
const nativeDir = path.join(repoRoot, 'native')
const lockPath = path.join(repoRoot, 'chromium/upstream.lock.json')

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

function main() {
  if (process.platform !== 'darwin') {
    console.log('[build:native-app] Skipping macOS .app bundle creation on non-darwin OS.')
    return
  }

  const isRelease = process.argv.includes('--release')
  const skipBundles = process.argv.includes('--skip-js-bundles')
  const config = isRelease ? 'release' : 'debug'
  const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'))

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

  const appBundleDir = path.join(repoRoot, 'dist/Arko.app')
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
  const resolvedNodeBin = fs.realpathSync(process.execPath)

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
  <string>${lock.forkVersion}</string>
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

  try {
    execFileSync('codesign', ['--force', '--deep', '--sign', '-', appBundleDir], { stdio: 'ignore' })
  } catch {
    // ignore adhoc sign warning if any
  }

  console.log(`[build:native-app] Packaged full-featured native app: ${appBundleDir}`)
}

main()
