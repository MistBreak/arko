import { BrowserWindow, dialog, type Session } from 'electron'
import { isInternalArkoUrl } from '@shared/constants'
import { tr } from '@shared/i18n'
import type { AppLanguage } from '@shared/types'

const AUTO_ALLOWED_PERMISSIONS = new Set<string>([
  'fullscreen',
  'pointerLock',
  'clipboard-sanitized-write'
])

const PROMPTABLE_PERMISSIONS = new Set<string>([
  'media',
  'geolocation',
  'notifications',
  'clipboard-read',
  'display-capture',
  'midi'
])

const KNOWN_OAUTH_POPUP_HOST_RE =
  /^(?:accounts\.google\.com|appleid\.apple\.com|login\.microsoftonline\.com|login\.live\.com|(?:[^.]+\.)?auth0\.com|(?:[^.]+\.)?okta\.com|(?:[^.]+\.)?oktapreview\.com|open\.feishu\.cn|open\.larksuite\.com|open\.weixin\.qq\.com|checkout\.stripe\.com)$/i

const KNOWN_OAUTH_POPUP_PATH_RE =
  /^(?:github\.com\/login\/oauth|api\.twitter\.com\/oauth|x\.com\/i\/oauth2|(?:www\.)?paypal\.com\/checkoutnow)(?:\/|$)/i

function extractOriginKey(rawUrl?: string | null): string | null {
  if (!rawUrl) return null
  try {
    const parsed = new URL(rawUrl)
    if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') return null
    return parsed.origin.toLowerCase()
  } catch {
    return null
  }
}

function getPermissionDisplayLabel(permission: string, lang?: AppLanguage): string {
  switch (permission) {
    case 'media':
      return tr(lang, 'camera or microphone', '摄像头或麦克风')
    case 'geolocation':
      return tr(lang, 'your location', '地理位置信息')
    case 'notifications':
      return tr(lang, 'desktop notifications', '桌面通知')
    case 'clipboard-read':
      return tr(lang, 'clipboard contents', '读取剪贴板内容')
    case 'display-capture':
      return tr(lang, 'screen sharing', '屏幕录制与共享')
    case 'midi':
      return tr(lang, 'MIDI devices', 'MIDI 音频设备')
    default:
      return permission
  }
}

/**
 * Configures origin-scoped permission check & interactive user consent handlers on a Chromium session.
 */
export function attachSessionPermissionHandlers(params: {
  ses: Session
  getParentWindow: () => BrowserWindow | null
  getLanguage: () => AppLanguage | undefined
}): void {
  const { ses, getParentWindow, getLanguage } = params
  // Cache key: `${origin}|${permission}` -> boolean
  const decisions = new Map<string, boolean>()
  let promptChain: Promise<void> = Promise.resolve()

  ses.setPermissionCheckHandler((_webContents, permission, requestingOrigin) => {
    if (AUTO_ALLOWED_PERMISSIONS.has(permission)) return true
    if (!PROMPTABLE_PERMISSIONS.has(permission)) return false
    const origin = extractOriginKey(requestingOrigin)
    if (!origin) return false
    return decisions.get(`${origin}|${permission}`) === true
  })

  ses.setPermissionRequestHandler((webContents, permission, callback, details) => {
    if (AUTO_ALLOWED_PERMISSIONS.has(permission)) {
      callback(true)
      return
    }
    if (!PROMPTABLE_PERMISSIONS.has(permission)) {
      callback(false)
      return
    }

    const rawUrl =
      (details as { requestingUrl?: string })?.requestingUrl ||
      (!webContents.isDestroyed() ? webContents.getURL() : '')
    const origin = extractOriginKey(rawUrl)
    if (!origin) {
      callback(false)
      return
    }

    // Require HTTPS or loopback for sensitive permissions like media/geolocation
    if (
      (permission === 'media' || permission === 'geolocation' || permission === 'display-capture') &&
      !origin.startsWith('https://') &&
      !origin.startsWith('http://localhost') &&
      !origin.startsWith('http://127.0.0.1')
    ) {
      callback(false)
      return
    }

    const cacheKey = `${origin}|${permission}`
    if (decisions.has(cacheKey)) {
      callback(decisions.get(cacheKey)!)
      return
    }

    promptChain = promptChain.then(async () => {
      if (decisions.has(cacheKey)) {
        callback(decisions.get(cacheKey)!)
        return
      }
      const win = getParentWindow()
      if (!win || win.isDestroyed()) {
        callback(false)
        return
      }
      const lang = getLanguage()
      const label = getPermissionDisplayLabel(permission, lang)
      try {
        const { response } = await dialog.showMessageBox(win, {
          type: 'question',
          buttons: [
            tr(lang, 'Allow for this session', '本次会话允许'),
            tr(lang, 'Allow once', '仅允许一次'),
            tr(lang, 'Block', '拒绝')
          ],
          defaultId: 0,
          cancelId: 2,
          title: tr(lang, 'Site Permission Request', '网站权限请求'),
          message: tr(
            lang,
            `${origin} wants to access ${label}`,
            `${origin} 请求访问${label}`
          ),
          detail: tr(
            lang,
            'Only grant access if you trust this website.',
            '请仅在你信任该网站时授予此权限。'
          )
        })
        if (response === 0) {
          decisions.set(cacheKey, true)
          callback(true)
        } else if (response === 1) {
          callback(true)
        } else {
          decisions.set(cacheKey, false)
          callback(false)
        }
      } catch {
        callback(false)
      }
    })
  })
}

export function parsePopupWindowDimensions(features: string): { width: number; height: number } {
  const wMatch = features.match(/\bwidth\s*=\s*(\d{2,4})\b/i)
  const hMatch = features.match(/\bheight\s*=\s*(\d{2,4})\b/i)
  const rawW = wMatch ? Number(wMatch[1]) : 520
  const rawH = hMatch ? Number(hMatch[1]) : 680
  return {
    width: Math.max(340, Math.min(1180, rawW)),
    height: Math.max(400, Math.min(920, rawH))
  }
}

/**
 * Distinguishes OAuth / SSO / payment popups (which require a real child window + `window.opener`)
 * from regular `_blank` external link clicks (which should open cleanly as a new Arko tab).
 */
export function isPopupOrOAuthWindowRequest(params: {
  url: string
  frameName?: string
  features?: string
  disposition?: string
}): boolean {
  const { url, frameName = '', features = '', disposition = '' } = params
  if (!url || !/^https?:\/\//i.test(url)) return false

  try {
    const parsed = new URL(url)
    const host = parsed.hostname.toLowerCase()
    const hostAndPath = `${host}${parsed.pathname}`
    if (KNOWN_OAUTH_POPUP_HOST_RE.test(host) || KNOWN_OAUTH_POPUP_PATH_RE.test(hostAndPath)) {
      return true
    }
  } catch {
    return false
  }

  const lowerFeatures = features.toLowerCase()
  const hasExplicitPopupFlag =
    /\bpopup(?:\s*=\s*(?:1|yes|true))?\b/.test(lowerFeatures) ||
    (/\bwidth\s*=\s*\d+/.test(lowerFeatures) && /\bheight\s*=\s*\d+/.test(lowerFeatures))

  if (disposition === 'new-window' || hasExplicitPopupFlag) {
    return true
  }

  if (frameName && /^(?:oauth|auth|sso|login|popup|stripe|paypal)/i.test(frameName.trim())) {
    return true
  }

  return false
}

/**
 * Validates that an AI-Agent-requested navigation URL uses a safe web or internal scheme
 * (blocking `file://`, `javascript:`, `data:`, and `chrome-extension://`).
 */
export function isSafeAgentNavigationUrl(resolvedUrl: string): boolean {
  const trimmed = (resolvedUrl || '').trim()
  if (!trimmed) return false
  if (isInternalArkoUrl(trimmed)) return true
  try {
    const parsed = new URL(trimmed)
    return parsed.protocol === 'https:' || parsed.protocol === 'http:'
  } catch {
    return false
  }
}
