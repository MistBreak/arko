#!/usr/bin/env node
import { execFileSync } from 'node:child_process'
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { CHROMIUM_VERSION, ensureCefSdk } from './fetch-cef.mjs'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '../..')
const nativeDir = path.join(repoRoot, 'native')
const pkgPath = path.join(repoRoot, 'package.json')

const CEF_HELPER_VARIANTS = [
  { nameSuffix: '', idSuffix: '' },
  { nameSuffix: ' (Alerts)', idSuffix: '.alerts' },
  { nameSuffix: ' (GPU)', idSuffix: '.gpu' },
  { nameSuffix: ' (Plugin)', idSuffix: '.plugin' },
  { nameSuffix: ' (Renderer)', idSuffix: '.renderer' }
]

export function computeSha512Base64(filePath) {
  const hash = crypto.createHash('sha512')
  hash.update(fs.readFileSync(filePath))
  return hash.digest('base64')
}

export function extractExpectedSha512FromMetadataYml(ymlText, targetFileName) {
  if (!ymlText || !targetFileName) return null
  const lines = String(ymlText).split(/\r?\n/)
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim()
    if (line === `- url: ${targetFileName}` || line === `url: ${targetFileName}`) {
      for (let j = i + 1; j < Math.min(lines.length, i + 5); j++) {
        const sub = lines[j].trim()
        if (sub.startsWith('sha512:')) {
          return sub.slice('sha512:'.length).trim().replace(/^['"]|['"]$/g, '')
        }
      }
    }
  }
  return null
}

export function renderLatestMacYml({
  version,
  zipName,
  zipSha512,
  zipSize,
  dmgName,
  dmgSha512,
  dmgSize,
  releaseDate
}) {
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

export function resolveSandboxAndSigningConfig({ env = process.env, argv = process.argv } = {}) {
  const rawIdentity = (env.CODESIGN_IDENTITY || '-').trim()
  const signingIdentity = rawIdentity.length > 0 ? rawIdentity : '-'
  const isDeveloperIdSigned = signingIdentity !== '-'
  const explicitDisable = env.ARKO_DISABLE_SANDBOX === '1' || argv.includes('--disable-sandbox')
  const explicitEnable = env.ARKO_ENABLE_CEF_SANDBOX === '1' || argv.includes('--enable-sandbox')
  const enableSandbox = !explicitDisable && (explicitEnable || isDeveloperIdSigned)
  return {
    signingIdentity,
    isDeveloperIdSigned,
    enableSandbox
  }
}

export function renderHelperEntitlementsPlist(variantIdSuffix = '') {
  const extraKeys = []
  if (variantIdSuffix === '.renderer') {
    extraKeys.push(
      '  <key>com.apple.security.cs.allow-jit</key>',
      '  <true/>',
      '  <key>com.apple.security.cs.allow-unsigned-executable-memory</key>',
      '  <true/>'
    )
  } else {
    extraKeys.push('  <key>com.apple.security.cs.allow-jit</key>', '  <true/>')
  }
  extraKeys.push('  <key>com.apple.security.cs.disable-library-validation</key>', '  <true/>')
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
${extraKeys.join('\n')}
</dict>
</plist>
`
}

export function renderHostEntitlementsPlist() {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.cs.allow-jit</key>
  <true/>
  <key>com.apple.security.cs.disable-library-validation</key>
  <true/>
  <key>com.apple.security.network.client</key>
  <true/>
  <key>com.apple.security.network.server</key>
  <true/>
  <key>com.apple.security.device.audio-input</key>
  <true/>
  <key>com.apple.security.device.camera</key>
  <true/>
</dict>
</plist>
`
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

function renderHelperInfoPlist({ execName, bundleId, appSemver }) {
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDisplayName</key>
  <string>${execName}</string>
  <key>CFBundleExecutable</key>
  <string>${execName}</string>
  <key>CFBundleIdentifier</key>
  <string>${bundleId}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${execName}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${appSemver}</string>
  <key>CFBundleVersion</key>
  <string>${CHROMIUM_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key>
  <true/>
</dict>
</plist>
`
}

function buildAndBundleCefHelpers({ cefSdk, frameworksDir, appSemver, arch, enableSandbox }) {
  const helperSrc = path.join(nativeDir, 'Helper/arko_cef_helper_main.cc')
  const helperBinCacheDir = path.join(repoRoot, '.cache/cef/helper_bin')
  fs.mkdirSync(helperBinCacheDir, { recursive: true })
  const builtHelperBin = path.join(helperBinCacheDir, 'arko_cef_helper')

  const clangArgs = [
    '-std=c++20',
    '-O3',
    '-arch',
    arch,
    '-mmacosx-version-min=14.0',
    '-fno-exceptions',
    '-fno-rtti',
    '-fno-threadsafe-statics',
    `-I${cefSdk.extractedDir}`
  ]
  if (enableSandbox) {
    clangArgs.push('-DARKO_ENABLE_CEF_SANDBOX=1')
  }
  clangArgs.push(
    helperSrc,
    cefSdk.wrapperLib,
    '-framework',
    'AppKit',
    '-framework',
    'Cocoa',
    '-framework',
    'IOSurface',
    '-lpthread',
    '-o',
    builtHelperBin
  )

  console.log(
    `[build:native-app] Compiling Arko CEF Chromium multi-process Helper executable (Seatbelt sandbox: ${enableSandbox ? 'ON' : 'ad-hoc fallback'})...`
  )
  execFileSync('clang++', clangArgs, { stdio: 'inherit' })

  for (const variant of CEF_HELPER_VARIANTS) {
    const helperName = `Arko Helper${variant.nameSuffix}`
    const helperBundleId = `com.mistbreak.arko.helper${variant.idSuffix}`
    const helperAppDir = path.join(frameworksDir, `${helperName}.app`)
    const helperContentsDir = path.join(helperAppDir, 'Contents')
    const helperMacosDir = path.join(helperContentsDir, 'MacOS')

    fs.mkdirSync(helperMacosDir, { recursive: true })
    const targetExe = path.join(helperMacosDir, helperName)
    fs.copyFileSync(builtHelperBin, targetExe)
    fs.chmodSync(targetExe, 0o755)
    fs.writeFileSync(
      path.join(helperContentsDir, 'Info.plist'),
      renderHelperInfoPlist({ execName: helperName, bundleId: helperBundleId, appSemver }),
      'utf8'
    )
  }
}

function signBundleComponent(targetPath, { signingIdentity = '-', entitlementsPath = null } = {}) {
  const args = ['--force', '--sign', signingIdentity]
  if (signingIdentity !== '-') {
    args.push('--options', 'runtime', '--timestamp')
    if (entitlementsPath && fs.existsSync(entitlementsPath)) {
      args.push('--entitlements', entitlementsPath)
    }
  }
  args.push(targetPath)
  execFileSync('codesign', args, { stdio: 'ignore' })
}

function signNestedMacAppBundle(appBundleDir, frameworksDir, { signingIdentity = '-' } = {}) {
  try {
    execFileSync('xattr', ['-cr', appBundleDir], { stdio: 'ignore' })
  } catch {
    // ignore
  }

  const tmpEntDir =
    signingIdentity !== '-' ? fs.mkdtempSync(path.join(os.tmpdir(), 'arko-entitlements-')) : null

  try {
    // Inside-out signing order required by macOS Gatekeeper / CEF dyld loading:
    // 1. Dynamic libraries inside Chromium Embedded Framework.framework/Libraries (`libcef_sandbox.dylib`, etc.)
    const cefFwDir = path.join(frameworksDir, 'Chromium Embedded Framework.framework')
    const cefLibsDir = path.join(cefFwDir, 'Libraries')
    if (fs.existsSync(cefLibsDir)) {
      for (const entry of fs.readdirSync(cefLibsDir)) {
        if (entry.endsWith('.dylib')) {
          signBundleComponent(path.join(cefLibsDir, entry), { signingIdentity })
        }
      }
    }
    // 2. Chromium Embedded Framework.framework itself
    if (fs.existsSync(cefFwDir)) {
      signBundleComponent(cefFwDir, { signingIdentity })
    }
    // 3. All 5 Helper .app bundles (with process-role Seatbelt/JIT entitlements when Developer ID signed)
    for (const variant of CEF_HELPER_VARIANTS) {
      const helperAppDir = path.join(frameworksDir, `Arko Helper${variant.nameSuffix}.app`)
      if (fs.existsSync(helperAppDir)) {
        let helperEntPath = null
        if (tmpEntDir) {
          helperEntPath = path.join(tmpEntDir, `helper${variant.idSuffix || '.default'}.entitlements`)
          fs.writeFileSync(helperEntPath, renderHelperEntitlementsPlist(variant.idSuffix), 'utf8')
        }
        signBundleComponent(helperAppDir, { signingIdentity, entitlementsPath: helperEntPath })
      }
    }
    // 4. Top-level Arko.app
    let hostEntPath = null
    if (tmpEntDir) {
      hostEntPath = path.join(tmpEntDir, 'host.entitlements')
      fs.writeFileSync(hostEntPath, renderHostEntitlementsPlist(), 'utf8')
    }
    signBundleComponent(appBundleDir, { signingIdentity, entitlementsPath: hostEntPath })
  } finally {
    if (tmpEntDir) {
      fs.rmSync(tmpEntDir, { recursive: true, force: true })
    }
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

  console.log(`[build:native-app] Creating standalone native archive: ${zipName}...`)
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
  const buildArtifacts = process.argv.includes('--artifacts')
  const config = isRelease ? 'release' : 'debug'
  const arch = process.arch === 'x64' ? 'x64' : 'arm64'

  const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'))
  const appSemver = pkg.version || '0.5.0'

  // 1. Ensure official CEF SDK + libcef_dll_wrapper.a are fetched and built
  const cefSdk = ensureCefSdk({ arch })
  const sandboxAndSign = resolveSandboxAndSigningConfig({ env: process.env, argv: process.argv })
  const swiftBuildEnv = {
    ...process.env,
    ARKO_ENABLE_CEF_SANDBOX: sandboxAndSign.enableSandbox ? '1' : '0'
  }

  // 2. Build Swift 6 + Obj-C++20 host executable
  console.log(
    `[build:native-app] Compiling Swift 6 + Embedded Chromium CEF ArkoMacHost (${config}, sandbox=${sandboxAndSign.enableSandbox ? 'on' : 'ad-hoc'})...`
  )
  execFileSync('swift', ['build', '-c', config, '--product', 'arko-mac-host'], {
    cwd: nativeDir,
    env: swiftBuildEnv,
    stdio: 'inherit'
  })

  const binDir = execFileSync('swift', ['build', '-c', config, '--show-bin-path'], {
    cwd: nativeDir,
    env: swiftBuildEnv,
    encoding: 'utf8'
  }).trim()
  const builtBinary = path.join(binDir, 'arko-mac-host')

  const distDir = path.join(repoRoot, 'dist')
  const appBundleDir = path.join(distDir, 'Arko.app')
  const contentsDir = path.join(appBundleDir, 'Contents')
  const macosDir = path.join(contentsDir, 'MacOS')
  const frameworksDir = path.join(contentsDir, 'Frameworks')
  const resourcesDir = path.join(contentsDir, 'Resources')

  fs.rmSync(appBundleDir, { recursive: true, force: true })
  fs.mkdirSync(macosDir, { recursive: true })
  fs.mkdirSync(frameworksDir, { recursive: true })
  fs.mkdirSync(resourcesDir, { recursive: true })

  const targetBinary = path.join(macosDir, 'Arko')
  fs.copyFileSync(builtBinary, targetBinary)
  fs.chmodSync(targetBinary, 0o755)

  // 3. Copy official Chromium Embedded Framework.framework & 5 Helper .app bundles
  console.log('[build:native-app] Embedding Chromium Embedded Framework.framework...')
  execFileSync(
    'ditto',
    [cefSdk.frameworkDir, path.join(frameworksDir, 'Chromium Embedded Framework.framework')],
    { stdio: 'inherit' }
  )
  buildAndBundleCefHelpers({
    cefSdk,
    frameworksDir,
    appSemver,
    arch,
    enableSandbox: sandboxAndSign.enableSandbox
  })

  if (fs.existsSync(path.join(repoRoot, 'resources/cli'))) {
    fs.cpSync(path.join(repoRoot, 'resources/cli'), path.join(resourcesDir, 'cli'), {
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
  <string>${CHROMIUM_VERSION}</string>
  <key>CFBundleShortVersionString</key>
  <string>${appSemver}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleExecutable</key>
  <string>Arko</string>${hasIcns ? '\n  <key>CFBundleIconFile</key>\n  <string>AppIcon</string>' : ''}
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key>
  <true/>
  <key>CADisableMinimumFrameDurationOnPhone</key>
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
</dict>
</plist>
`
  fs.writeFileSync(path.join(contentsDir, 'Info.plist'), infoPlist, 'utf8')

  console.log(
    `[build:native-app] Signing nested CEF libraries, framework, helpers, and Arko.app (identity: ${sandboxAndSign.signingIdentity})...`
  )
  signNestedMacAppBundle(appBundleDir, frameworksDir, {
    signingIdentity: sandboxAndSign.signingIdentity
  })

  const hostBinMB = (fs.statSync(targetBinary).size / (1024 * 1024)).toFixed(2)
  console.log(
    `[build:native-app] Packaged Chromium-powered Arko.app: ${appBundleDir} (Host: ${hostBinMB} MB + Embedded CEF Chromium ${CHROMIUM_VERSION})`
  )

  if (buildArtifacts) {
    buildReleaseDistributables({ appBundleDir, distDir, appVersion: appSemver, arch })
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main()
}
