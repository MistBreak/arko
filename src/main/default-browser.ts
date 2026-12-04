import { app, shell } from 'electron'
import { existsSync } from 'fs'
import os from 'os'
import { extname, resolve } from 'path'
import { pathToFileURL } from 'url'
import { isChatTabUrl, NEW_TAB_URL } from '@shared/constants'
import type { DefaultBrowserStatus, SetDefaultBrowserResult } from '@shared/types'

const ALLOWED_LOCAL_DOC_EXTENSIONS = new Set(['.html', '.htm', '.xhtml', '.shtml', '.pdf'])

function resolvePlatform(): 'darwin' | 'win32' | 'linux' {
  if (process.platform === 'darwin' || process.platform === 'win32') {
    return process.platform
  }
  return 'linux'
}

function checkProtocolClient(scheme: string): boolean {
  try {
    if (process.defaultApp && process.argv.length >= 2) {
      return app.isDefaultProtocolClient(scheme, process.execPath, [resolve(process.argv[1])])
    }
    return app.isDefaultProtocolClient(scheme)
  } catch {
    return false
  }
}

function registerProtocolClient(scheme: string): boolean {
  try {
    if (process.defaultApp && process.argv.length >= 2) {
      return app.setAsDefaultProtocolClient(scheme, process.execPath, [resolve(process.argv[1])])
    }
    return app.setAsDefaultProtocolClient(scheme)
  } catch {
    return false
  }
}

export function getDefaultBrowserStatus(): DefaultBrowserStatus {
  const platform = resolvePlatform()
  const isPackaged = Boolean(app.isPackaged)

  // On macOS in unpackaged dev mode, NSBundle.mainBundle is Electron.app rather than Arko.app
  if (platform === 'darwin' && !isPackaged) {
    return {
      isDefault: false,
      httpDefault: false,
      httpsDefault: false,
      isPackaged: false,
      platform,
      canPromptDirectly: false
    }
  }

  const httpDefault = checkProtocolClient('http')
  const httpsDefault = checkProtocolClient('https')

  return {
    isDefault: httpDefault && httpsDefault,
    httpDefault,
    httpsDefault,
    isPackaged,
    platform,
    canPromptDirectly: platform === 'darwin' || platform === 'linux'
  }
}

export async function openDefaultBrowserSystemSettings(): Promise<boolean> {
  const platform = resolvePlatform()
  try {
    if (platform === 'darwin') {
      const darwinMajor = Number.parseInt(os.release().split('.')[0] || '0', 10)
      const targetPane =
        darwinMajor >= 22
          ? 'x-apple.systempreferences:com.apple.Desktop-Settings.extension'
          : 'x-apple.systempreferences:com.apple.preference.general'
      try {
        await shell.openExternal(targetPane)
        return true
      } catch {
        await shell.openExternal('x-apple.systempreferences:com.apple.preference.general')
        return true
      }
    }

    if (platform === 'win32') {
      await shell.openExternal('ms-settings:defaultapps')
      return true
    }

    return false
  } catch {
    return false
  }
}

export async function setAsDefaultBrowser(options?: {
  openSystemSettings?: boolean
}): Promise<SetDefaultBrowserResult> {
  const platform = resolvePlatform()

  if (options?.openSystemSettings) {
    const opened = await openDefaultBrowserSystemSettings()
    const status = getDefaultBrowserStatus()
    return {
      ok: opened || status.isDefault,
      status,
      openedSystemSettings: opened
    }
  }

  // On macOS unpackaged dev mode, avoid hijacking Electron.app as OS default web browser
  if (platform === 'darwin' && !app.isPackaged) {
    const opened = await openDefaultBrowserSystemSettings()
    return {
      ok: false,
      status: getDefaultBrowserStatus(),
      requiresPackagedApp: true,
      openedSystemSettings: opened
    }
  }

  registerProtocolClient('arko')
  const httpRegistered = registerProtocolClient('http')
  const httpsRegistered = registerProtocolClient('https')

  // Give LaunchServices / OS shell a brief beat to update synchronous state if applicable
  await new Promise((r) => setTimeout(r, 180))
  const status = getDefaultBrowserStatus()

  if (platform === 'darwin') {
    if (!httpRegistered && !httpsRegistered && !status.isDefault) {
      const opened = await openDefaultBrowserSystemSettings()
      return {
        ok: false,
        status,
        openedSystemSettings: opened
      }
    }
    return {
      ok: true,
      status,
      promptedSystemDialog: !status.isDefault
    }
  }

  if (platform === 'win32') {
    let opened = false
    if (!status.isDefault) {
      opened = await openDefaultBrowserSystemSettings()
    }
    return {
      ok: true,
      status,
      openedSystemSettings: opened
    }
  }

  return {
    ok: status.isDefault || (httpRegistered && httpsRegistered),
    status
  }
}

/**
 * Validates and normalizes an external URL or local HTML/PDF document path
 * received via macOS `open-url`/`open-file` or Windows/Linux CLI arguments.
 * Returns `null` for unsafe schemes, flags, or internal build scripts.
 */
export function parseExternalNavigationTarget(rawInput: string): string | null {
  const trimmed = (rawInput || '').trim()
  if (!trimmed || trimmed.startsWith('-')) return null

  if (/^https?:\/\//i.test(trimmed)) {
    try {
      const parsed = new URL(trimmed)
      if (parsed.protocol === 'http:' || parsed.protocol === 'https:') {
        return parsed.toString()
      }
    } catch {
      return null
    }
    return null
  }

  if (/^arko:\/\//i.test(trimmed)) {
    const lower = trimmed.toLowerCase()
    if (lower === 'arko://' || lower === 'arko://newtab' || lower === 'arko://newtab/') {
      return NEW_TAB_URL
    }
    if (isChatTabUrl(trimmed)) {
      return trimmed
    }
    try {
      const parsed = new URL(trimmed)
      const targetParam = parsed.searchParams.get('url')
      if (targetParam && /^https?:\/\//i.test(targetParam.trim())) {
        const inner = new URL(targetParam.trim())
        if (inner.protocol === 'http:' || inner.protocol === 'https:') {
          return inner.toString()
        }
      }
    } catch {
      // fall through
    }
    return NEW_TAB_URL
  }

  if (/^file:\/\//i.test(trimmed)) {
    try {
      const parsed = new URL(trimmed)
      const ext = extname(decodeURIComponent(parsed.pathname)).toLowerCase()
      if (ALLOWED_LOCAL_DOC_EXTENSIONS.has(ext)) {
        return parsed.toString()
      }
    } catch {
      return null
    }
    return null
  }

  // Reject any other explicit URI scheme (e.g. javascript:, data:, vbscript:, mailto:)
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(trimmed)) {
    return null
  }

  // Local HTML/XHTML/PDF file path passed by OS shell (open-file or argv)
  const ext = extname(trimmed).toLowerCase()
  if (ALLOWED_LOCAL_DOC_EXTENSIONS.has(ext)) {
    try {
      const absPath = resolve(trimmed)
      if (existsSync(absPath)) {
        return pathToFileURL(absPath).toString()
      }
    } catch {
      return null
    }
  }

  return null
}

/**
 * Extracts external URLs / HTML documents from a process argv array,
 * skipping executable paths, flags, and Electron dev entry scripts.
 */
export function extractExternalUrlsFromArgv(
  argv: string[],
  options?: { isDefaultApp?: boolean }
): string[] {
  if (!Array.isArray(argv) || argv.length <= 1) return []
  const startIndex = options?.isDefaultApp ? 2 : 1
  const results: string[] = []

  for (let i = startIndex; i < argv.length; i++) {
    const arg = argv[i]
    if (!arg || arg.startsWith('-')) continue
    const target = parseExternalNavigationTarget(arg)
    if (target) {
      results.push(target)
    }
  }

  return results
}
