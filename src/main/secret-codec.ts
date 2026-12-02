import { app, safeStorage } from 'electron'
import { spawnSync } from 'child_process'
import crypto from 'crypto'
import fs from 'fs'
import path from 'path'

const MASK_BULLETS = '••••••••'
let cachedMacStableSignature: boolean | null = null
const vaultKeyCache = new Map<string, Buffer>()

function hasStableMacCodeSigningIdentity(): boolean {
  if (cachedMacStableSignature !== null) return cachedMacStableSignature
  if (!app?.isPackaged) {
    cachedMacStableSignature = false
    return false
  }
  try {
    const res = spawnSync('/usr/bin/codesign', ['-dv', process.execPath], {
      encoding: 'utf-8',
      timeout: 1500
    })
    const info = `${res.stdout || ''}\n${res.stderr || ''}`
    const isAdhoc = /Signature=adhoc/i.test(info) || /TeamIdentifier=not set/i.test(info)
    const hasTeam = /TeamIdentifier=[A-Z0-9]{5,}/i.test(info)
    cachedMacStableSignature = !isAdhoc && hasTeam
  } catch {
    cachedMacStableSignature = false
  }
  return cachedMacStableSignature
}

function canUseOsKeychain(): boolean {
  try {
    // On macOS, ad-hoc signed or unpackaged bundles have unstable CDHash across updates,
    // which causes OS Keychain (`safeStorage`) to block startup with password prompts.
    if (process.platform === 'darwin' && Boolean(process.versions?.electron)) {
      if (!hasStableMacCodeSigningIdentity()) {
        return false
      }
    }
    return (
      typeof safeStorage?.isEncryptionAvailable === 'function' &&
      safeStorage.isEncryptionAvailable()
    )
  } catch {
    return false
  }
}

function getOrCreateLocalVaultKey(): Buffer | null {
  try {
    const userData = app.getPath('userData')
    const storeDir = path.join(userData, 'arko-browser-store')
    const keyPath = path.join(storeDir, '.vault-key')
    const cached = vaultKeyCache.get(keyPath)
    if (cached) return cached

    fs.mkdirSync(storeDir, { recursive: true, mode: 0o700 })
    if (fs.existsSync(keyPath)) {
      const raw = fs.readFileSync(keyPath, 'utf-8').trim()
      const decoded = Buffer.from(raw, 'base64')
      if (decoded.byteLength === 32) {
        vaultKeyCache.set(keyPath, decoded)
        return decoded
      }
    }

    const freshKey = crypto.randomBytes(32)
    fs.writeFileSync(keyPath, freshKey.toString('base64'), { encoding: 'utf-8', mode: 0o600 })
    enforceOwnerOnlyFileMode(keyPath)
    vaultKeyCache.set(keyPath, freshKey)
    return freshKey
  } catch {
    return null
  }
}

export function encodeSecretWithLocalVault(plain: string): string | null {
  const key = getOrCreateLocalVaultKey()
  if (!key) return null
  try {
    const iv = crypto.randomBytes(12)
    const cipher = crypto.createCipheriv('aes-256-gcm', key, iv)
    const encrypted = Buffer.concat([cipher.update(plain, 'utf-8'), cipher.final()])
    const tag = cipher.getAuthTag()
    return `aes:${iv.toString('hex')}:${tag.toString('hex')}:${encrypted.toString('base64')}`
  } catch {
    return null
  }
}

function decodeSecretWithLocalVault(payload: string): string {
  const parts = payload.split(':')
  if (parts.length !== 4) return ''
  const key = getOrCreateLocalVaultKey()
  if (!key) return ''
  try {
    const iv = Buffer.from(parts[1], 'hex')
    const tag = Buffer.from(parts[2], 'hex')
    const data = Buffer.from(parts[3], 'base64')
    const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv)
    decipher.setAuthTag(tag)
    return Buffer.concat([decipher.update(data), decipher.final()]).toString('utf-8')
  } catch {
    return ''
  }
}

export function encodeSecret(plain: string): string {
  if (!plain) return ''
  if (canUseOsKeychain()) {
    try {
      return `enc:${safeStorage.encryptString(plain).toString('base64')}`
    } catch {
      // Fallback to local AES-256-GCM vault below
    }
  }
  const vaultEncoded = encodeSecretWithLocalVault(plain)
  if (vaultEncoded) {
    return vaultEncoded
  }
  return `b64:${Buffer.from(plain, 'utf-8').toString('base64')}`
}

export function decodeSecret(encoded?: string | null): string {
  if (!encoded) return ''
  const trimmed = encoded.trim()
  if (!trimmed) return ''
  try {
    if (trimmed.startsWith('enc:')) {
      const buf = Buffer.from(trimmed.slice(4), 'base64')
      return safeStorage.decryptString(buf)
    }
    if (trimmed.startsWith('aes:')) {
      return decodeSecretWithLocalVault(trimmed)
    }
    if (trimmed.startsWith('b64:')) {
      return Buffer.from(trimmed.slice(4), 'base64').toString('utf-8')
    }
  } catch {
    return ''
  }
  // Seamless migration for legacy plaintext keys previously saved in settings.json
  return trimmed
}

export function isEncryptedSecretString(value?: string | null): boolean {
  return Boolean(
    value && (value.startsWith('enc:') || value.startsWith('aes:') || value.startsWith('b64:'))
  )
}

export function maskApiKeyForRenderer(plainKey?: string | null): string {
  const trimmed = (plainKey || '').trim()
  if (!trimmed) return ''
  if (trimmed === 'ollama') return 'ollama'
  if (trimmed.includes(MASK_BULLETS)) return trimmed
  if (trimmed.length <= 8) {
    return `${trimmed.slice(0, 1)}${MASK_BULLETS}`
  }
  const prefixLen = trimmed.startsWith('sk-') ? Math.min(5, trimmed.length - 4) : 3
  return `${trimmed.slice(0, prefixLen)}${MASK_BULLETS}${trimmed.slice(-4)}`
}

export function isMaskedApiKey(candidate?: string | null): boolean {
  return Boolean(candidate && candidate.includes(MASK_BULLETS))
}

export function enforceOwnerOnlyFileMode(filePath: string): void {
  if (process.platform === 'win32') return
  try {
    fs.chmodSync(filePath, 0o600)
  } catch {
    // ignore chmod failure on unsupported filesystems
  }
}
