import { nativeImage } from 'electron'

export const FAVICON_PRELOAD_CONCURRENCY = 4
export const FAVICON_FAIL_COOLDOWN_MS = 10 * 60 * 1000
export const SSO_REDIRECT_HOST_RE =
  /^(?:accounts\.google\.com|login\.microsoftonline\.com|login\.live\.com|appleid\.apple\.com|[^.]+\.auth0\.com|[^.]+\.okta\.com|[^.]+\.oktapreview\.com)$/i

const SHARED_HOSTING_SUFFIXES = new Set([
  'github.io',
  'gitlab.io',
  'vercel.app',
  'netlify.app',
  'pages.dev',
  'workers.dev',
  'web.app',
  'firebaseapp.com',
  'herokuapp.com',
  'onrender.com',
  'fly.dev',
  'railway.app'
])

const MULTI_PART_TLDS = new Set([
  'com.cn',
  'net.cn',
  'org.cn',
  'gov.cn',
  'edu.cn',
  'co.uk',
  'org.uk',
  'co.jp',
  'ne.jp',
  'or.jp',
  'com.hk',
  'com.tw',
  'com.sg',
  'com.au',
  'com.br',
  'co.kr',
  'co.in'
])

export function isPrivateOrLocalHost(host: string): boolean {
  const lower = host.toLowerCase().trim()
  if (!lower || lower === 'localhost' || !lower.includes('.')) return true
  if (lower.startsWith('[') || lower.includes(':')) return true
  if (/\.(?:local|lan|internal|intranet|corp|home|test|invalid|localhost)$/i.test(lower)) {
    return true
  }
  if (/^\d{1,3}(?:\.\d{1,3}){3}$/.test(lower)) {
    return true
  }
  return false
}

export function getRegistrableRootDomain(host: string): string | null {
  const lower = host.toLowerCase().trim().replace(/\.+$/, '')
  if (isPrivateOrLocalHost(lower)) return null
  const parts = lower.split('.').filter(Boolean)
  if (parts.length <= 2) return null
  const lastTwo = `${parts[parts.length - 2]}.${parts[parts.length - 1]}`
  if (SHARED_HOSTING_SUFFIXES.has(lastTwo)) return null
  if (MULTI_PART_TLDS.has(lastTwo)) {
    if (parts.length <= 3) return null
    return `${parts[parts.length - 3]}.${lastTwo}`
  }
  return lastTwo
}

export function extractHtmlIconCandidates(html: string, baseUrl: string): string[] {
  const headEnd = html.search(/<\/head\s*>/i)
  const slice = html.slice(0, headEnd > 0 ? Math.min(headEnd + 7, 131072) : 98304)
  const linkRe = /<link\b([^>]{1,1000})>/gi
  const scored: Array<{ url: string; score: number }> = []
  let match: RegExpExecArray | null

  const getAttr = (attrs: string, name: string): string => {
    const re = new RegExp(`\\b${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>"']+))`, 'i')
    const m = re.exec(attrs)
    return (m?.[1] ?? m?.[2] ?? m?.[3] ?? '').trim()
  }

  while ((match = linkRe.exec(slice)) !== null) {
    const attrs = match[1] || ''
    const rel = getAttr(attrs, 'rel').toLowerCase()
    if (
      !rel ||
      !/(?:^|\s)(?:shortcut\s+icon|icon|apple-touch-icon(?:-precomposed)?|fluid-icon)(?:\s|$)/.test(
        rel
      )
    ) {
      continue
    }
    const rawHref = getAttr(attrs, 'href')
      .replace(/&amp;/g, '&')
      .trim()
    if (!rawHref || rawHref.startsWith('javascript:')) continue

    let resolved = ''
    if (rawHref.startsWith('data:image/')) {
      resolved = rawHref
    } else {
      try {
        const u = new URL(rawHref, baseUrl)
        if (u.protocol === 'http:' || u.protocol === 'https:') {
          resolved = u.toString()
        }
      } catch {
        // ignore malformed href
      }
    }
    if (!resolved) continue

    const sizes = getAttr(attrs, 'sizes').toLowerCase()
    const type = getAttr(attrs, 'type').toLowerCase()
    let score = 50
    if (type.includes('svg') || /\.svg(?:$|\?)/i.test(resolved)) {
      score += 38
    } else if (type.includes('png') || /\.png(?:$|\?)/i.test(resolved)) {
      score += 30
    } else if (type.includes('webp') || /\.webp(?:$|\?)/i.test(resolved)) {
      score += 26
    } else if (/\.ico(?:$|\?)/i.test(resolved)) {
      score += 12
    }
    if (rel.includes('apple-touch-icon')) {
      score += 18
    }
    const sizeMatch = /(\d+)\s*x\s*(\d+)/.exec(sizes)
    if (sizeMatch) {
      const w = Number(sizeMatch[1])
      if (w >= 32 && w <= 192) score += 28
      else if (w > 192 && w <= 512) score += 16
      else if (w >= 16) score += 8
    } else if (sizes === 'any') {
      score += 24
    }
    scored.push({ url: resolved, score })
  }

  scored.sort((a, b) => b.score - a.score)
  const unique: string[] = []
  const seen = new Set<string>()
  for (const item of scored) {
    if (!seen.has(item.url)) {
      seen.add(item.url)
      unique.push(item.url)
      if (unique.length >= 5) break
    }
  }
  return unique
}

export function normalizeIconBufferToDataUrl(buf: Buffer, mimeHint?: string): string | null {
  if (!buf || buf.byteLength === 0 || buf.byteLength > 524288) return null
  const headUtf8 = buf.subarray(0, Math.min(320, buf.byteLength)).toString('utf-8').trimStart()
  const lowerHead = headUtf8.toLowerCase()
  if (
    lowerHead.startsWith('<!doctype html') ||
    lowerHead.startsWith('<html') ||
    lowerHead.startsWith('<head') ||
    lowerHead.startsWith('<body') ||
    lowerHead.startsWith('{')
  ) {
    return null
  }

  const isSvg =
    Boolean(mimeHint && mimeHint.includes('svg')) ||
    lowerHead.startsWith('<svg') ||
    (lowerHead.startsWith('<?xml') && lowerHead.includes('<svg'))
  if (isSvg) {
    if (buf.byteLength > 98304) return null
    const fullSvg = buf.toString('utf-8')
    // Reject SVG containing embedded scripts or inline event handlers (`onload=`, `onerror=`, `javascript:`)
    if (
      !/<svg[\s>]/i.test(fullSvg) ||
      /<script[\s>]/i.test(fullSvg) ||
      /\bon[a-z]+\s*=/i.test(fullSvg) ||
      /javascript\s*:/i.test(fullSvg)
    ) {
      return null
    }
    return `data:image/svg+xml;base64,${buf.toString('base64')}`
  }

  try {
    const img = nativeImage.createFromBuffer(buf)
    if (!img.isEmpty()) {
      const sz = img.getSize()
      if (sz.width > 0 && sz.height > 0) {
        const targetImg =
          sz.width > 64 || sz.height > 64
            ? img.resize({ width: 64, height: 64, quality: 'best' })
            : img
        const pngBuf = targetImg.toPNG()
        if (pngBuf.byteLength > 0 && pngBuf.byteLength <= 98304) {
          return `data:image/png;base64,${pngBuf.toString('base64')}`
        }
      }
    }
  } catch {
    // Fallback to magic-byte inspection below
  }

  if (buf.byteLength <= 65536) {
    const hex = buf.subarray(0, 8).toString('hex').toUpperCase()
    if (hex.startsWith('00000100')) {
      return `data:image/x-icon;base64,${buf.toString('base64')}`
    }
    if (hex.startsWith('52494646')) {
      return `data:image/webp;base64,${buf.toString('base64')}`
    }
    if (hex.startsWith('89504E47')) {
      return `data:image/png;base64,${buf.toString('base64')}`
    }
  }
  return null
}
