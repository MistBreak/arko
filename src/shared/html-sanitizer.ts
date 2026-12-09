/**
 * Strict allowlist HTML sanitizer for Markdown & Reader output in the privileged Arko shell renderer.
 * Defends against stored / prompt-injection / webpage-article XSS without external runtime dependencies.
 */

const FORBIDDEN_CONTAINER_TAGS = new Set([
  'script',
  'style',
  'iframe',
  'frame',
  'frameset',
  'object',
  'embed',
  'applet',
  'svg',
  'math',
  'form',
  'input',
  'textarea',
  'select',
  'option',
  'meta',
  'link',
  'base',
  'template',
  'noscript',
  'audio',
  'video',
  'source',
  'track',
  'canvas',
  'portal',
  'head',
  'title'
])

const ALLOWED_TAGS = new Set([
  'p',
  'br',
  'hr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'strong',
  'b',
  'em',
  'i',
  'del',
  's',
  'u',
  'ins',
  'mark',
  'code',
  'pre',
  'blockquote',
  'ul',
  'ol',
  'li',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'th',
  'td',
  'a',
  'img',
  'div',
  'span',
  'sup',
  'sub',
  'kbd',
  'details',
  'summary',
  'button'
])

const VOID_TAGS = new Set(['br', 'hr', 'img'])

const SAFE_CLASS_TOKEN_RE = /^[a-zA-Z0-9_-]{1,64}$/
const SAFE_DATA_IMAGE_RE = /^data:image\/(?:png|jpeg|jpg|gif|webp);base64,[a-zA-Z0-9+/=\s]+$/i

function escapeHtmlText(raw: string): string {
  return raw
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
}

function escapeHtmlAttrValue(raw: string): string {
  return raw
    .replace(/&/g, '&amp;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
}

export function isSafeLinkHref(rawHref: string): boolean {
  const trimmed = rawHref.trim()
  if (!trimmed || /[\u0000-\u001f\u007f]/.test(trimmed)) return false
  try {
    const parsed = new URL(trimmed)
    const proto = parsed.protocol.toLowerCase()
    return proto === 'https:' || proto === 'http:' || proto === 'mailto:'
  } catch {
    return false
  }
}

export function isSafeImageSrc(rawSrc: string): boolean {
  const trimmed = rawSrc.trim()
  if (!trimmed || /[\u0000-\u001f\u007f]/.test(trimmed)) return false
  if (SAFE_DATA_IMAGE_RE.test(trimmed)) return true
  try {
    const parsed = new URL(trimmed)
    const proto = parsed.protocol.toLowerCase()
    return proto === 'https:' || proto === 'http:'
  } catch {
    return false
  }
}

function sanitizeClassAttr(rawClass: string): string {
  return rawClass
    .split(/\s+/)
    .map((t) => t.trim())
    .filter((t) => SAFE_CLASS_TOKEN_RE.test(t))
    .join(' ')
}

function filterAllowedAttributes(
  tag: string,
  rawAttrs: Map<string, string>
): Map<string, string> | null {
  const clean = new Map<string, string>()

  if (tag === 'button') {
    const isCopyBtn = rawAttrs.get('data-arko-copy-code') === '1'
    const citeVal = rawAttrs.get('data-arko-cite')
    // Only allow internal Arko Markdown UI buttons (copy code & citation pills)
    if (!isCopyBtn && !citeVal) {
      return null
    }
    clean.set('type', 'button')
    const cls = sanitizeClassAttr(rawAttrs.get('class') || '')
    if (cls) clean.set('class', cls)
    if (isCopyBtn) clean.set('data-arko-copy-code', '1')
    if (citeVal) clean.set('data-arko-cite', citeVal.slice(0, 128))
    const title = rawAttrs.get('title')
    if (title) clean.set('title', title.slice(0, 200))
    return clean
  }

  const cls = sanitizeClassAttr(rawAttrs.get('class') || '')
  if (cls && ['div', 'span', 'code', 'pre', 'th', 'td'].includes(tag)) {
    clean.set('class', cls)
  }

  if (tag === 'a') {
    const href = rawAttrs.get('href') || ''
    if (isSafeLinkHref(href)) {
      clean.set('href', href.trim())
      clean.set('rel', 'noopener noreferrer')
    }
    const title = rawAttrs.get('title')
    if (title) clean.set('title', title.slice(0, 240))
  } else if (tag === 'img') {
    const src = rawAttrs.get('src') || ''
    if (!isSafeImageSrc(src)) {
      return null
    }
    clean.set('src', src.trim())
    const alt = rawAttrs.get('alt')
    if (alt !== undefined) clean.set('alt', alt.slice(0, 300))
    const title = rawAttrs.get('title')
    if (title) clean.set('title', title.slice(0, 240))
    for (const dim of ['width', 'height'] as const) {
      const val = rawAttrs.get(dim)
      if (val && /^\d{1,4}$/.test(val.trim())) {
        clean.set(dim, val.trim())
      }
    }
  } else if (tag === 'th' || tag === 'td') {
    const align = (rawAttrs.get('align') || '').toLowerCase().trim()
    if (align === 'left' || align === 'center' || align === 'right') {
      clean.set('align', align)
    }
    for (const spanAttr of ['colspan', 'rowspan'] as const) {
      const v = rawAttrs.get(spanAttr)
      if (v && /^[1-9]\d?$/.test(v.trim())) {
        clean.set(spanAttr, v.trim())
      }
    }
  } else if (tag === 'ol') {
    const start = rawAttrs.get('start')
    if (start && /^\d{1,6}$/.test(start.trim())) {
      clean.set('start', start.trim())
    }
  } else if (tag === 'details') {
    if (rawAttrs.has('open')) {
      clean.set('open', '')
    }
  }

  return clean
}

function sanitizeDomNode(node: Node, doc: Document): Node | null {
  if (node.nodeType === 3 /* TEXT_NODE */) {
    return doc.createTextNode(node.nodeValue || '')
  }
  if (node.nodeType !== 1 /* ELEMENT_NODE */) {
    return null
  }

  const el = node as Element
  const tag = el.tagName.toLowerCase()
  if (FORBIDDEN_CONTAINER_TAGS.has(tag)) {
    return null
  }

  const rawAttrs = new Map<string, string>()
  for (const attr of Array.from(el.attributes)) {
    const name = attr.name.toLowerCase()
    if (name.startsWith('on') || name === 'style' || name === 'srcdoc' || name === 'formaction') {
      continue
    }
    rawAttrs.set(name, attr.value)
  }

  if (!ALLOWED_TAGS.has(tag)) {
    const frag = doc.createDocumentFragment()
    for (const child of Array.from(el.childNodes)) {
      const sanitizedChild = sanitizeDomNode(child, doc)
      if (sanitizedChild) frag.appendChild(sanitizedChild)
    }
    return frag
  }

  const allowedAttrs = filterAllowedAttributes(tag, rawAttrs)
  if (!allowedAttrs) {
    if (tag === 'img') return null
    const frag = doc.createDocumentFragment()
    for (const child of Array.from(el.childNodes)) {
      const sanitizedChild = sanitizeDomNode(child, doc)
      if (sanitizedChild) frag.appendChild(sanitizedChild)
    }
    return frag
  }

  const safeEl = doc.createElement(tag)
  for (const [k, v] of allowedAttrs.entries()) {
    safeEl.setAttribute(k, v)
  }
  if (!VOID_TAGS.has(tag)) {
    for (const child of Array.from(el.childNodes)) {
      const sanitizedChild = sanitizeDomNode(child, doc)
      if (sanitizedChild) safeEl.appendChild(sanitizedChild)
    }
  }
  return safeEl
}

function parseTagAttributes(attrSource: string): Map<string, string> {
  const attrs = new Map<string, string>()
  const attrRe = /([a-zA-Z0-9_:-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/g
  let m: RegExpExecArray | null
  while ((m = attrRe.exec(attrSource)) !== null) {
    const name = m[1].toLowerCase()
    if (name.startsWith('on') || name === 'style' || name === 'srcdoc' || name === 'formaction') {
      continue
    }
    const rawVal = m[2] ?? m[3] ?? m[4] ?? ''
    const decoded = rawVal
      .replace(/&#x([0-9a-f]+);?/gi, (_s, hex) => String.fromCodePoint(parseInt(hex, 16) || 0))
      .replace(/&#(\d+);?/g, (_s, dec) => String.fromCodePoint(parseInt(dec, 10) || 0))
      .replace(/&quot;/gi, '"')
      .replace(/&#39;|&apos;/gi, "'")
      .replace(/&lt;/gi, '<')
      .replace(/&gt;/gi, '>')
      .replace(/&amp;/gi, '&')
    attrs.set(name, decoded)
  }
  return attrs
}

/**
 * Deterministic fallback tokenizer used when `DOMParser` is unavailable (e.g. Node unit tests).
 */
function sanitizeHtmlFallback(rawHtml: string): string {
  // Remove comments and forbidden container blocks first
  let working = rawHtml.replace(/<!--[\s\S]*?-->/g, '')
  for (const badTag of FORBIDDEN_CONTAINER_TAGS) {
    const blockRe = new RegExp(`<${badTag}\\b[^>]*>[\\s\\S]*?<\\/${badTag}\\s*>`, 'gi')
    const selfRe = new RegExp(`<\\/?${badTag}\\b[^>]*\\/?>`, 'gi')
    working = working.replace(blockRe, '').replace(selfRe, '')
  }

  const out: string[] = []
  const openStack: Array<{ rawTag: string; emitted: boolean }> = []
  const tokenRe = /<\/?([a-zA-Z][a-zA-Z0-9:-]*)(\s[^>]*)?\s*\/?>|([^<]+)|</g
  let match: RegExpExecArray | null

  while ((match = tokenRe.exec(working)) !== null) {
    const full = match[0]
    const tagName = match[1]?.toLowerCase()
    const attrPart = match[2] || ''
    const textPart = match[3]

    if (textPart !== undefined) {
      out.push(textPart)
      continue
    }
    if (!tagName) {
      out.push('&lt;')
      continue
    }

    const isClosing = full.startsWith('</')
    if (isClosing) {
      if (!ALLOWED_TAGS.has(tagName) || VOID_TAGS.has(tagName)) {
        continue
      }
      for (let i = openStack.length - 1; i >= 0; i--) {
        if (openStack[i].rawTag === tagName) {
          const popped = openStack.splice(i, 1)[0]
          if (popped.emitted) {
            out.push(`</${tagName}>`)
          }
          break
        }
      }
      continue
    }

    if (!ALLOWED_TAGS.has(tagName)) {
      continue
    }

    const parsedAttrs = parseTagAttributes(attrPart)
    const allowedAttrs = filterAllowedAttributes(tagName, parsedAttrs)
    if (!allowedAttrs) {
      if (!VOID_TAGS.has(tagName)) {
        openStack.push({ rawTag: tagName, emitted: false })
      }
      continue
    }

    const serializedAttrs = Array.from(allowedAttrs.entries())
      .map(([k, v]) => (v === '' && k === 'open' ? 'open' : `${k}="${escapeHtmlAttrValue(v)}"`))
      .join(' ')
    const attrSuffix = serializedAttrs ? ` ${serializedAttrs}` : ''

    if (VOID_TAGS.has(tagName)) {
      out.push(`<${tagName}${attrSuffix}>`)
    } else {
      openStack.push({ rawTag: tagName, emitted: true })
      out.push(`<${tagName}${attrSuffix}>`)
    }
  }

  while (openStack.length > 0) {
    const unclosed = openStack.pop()!
    if (unclosed.emitted) {
      out.push(`</${unclosed.rawTag}>`)
    }
  }

  return out.join('')
}

export function sanitizeMarkdownHtml(rawHtml: string): string {
  if (!rawHtml) return ''

  if (typeof DOMParser !== 'undefined') {
    const parser = new DOMParser()
    const doc = parser.parseFromString(`<body>${rawHtml}</body>`, 'text/html')
    const cleanHost = doc.createElement('div')
    for (const child of Array.from(doc.body.childNodes)) {
      const cleanNode = sanitizeDomNode(child, doc)
      if (cleanNode) cleanHost.appendChild(cleanNode)
    }
    return cleanHost.innerHTML
  }

  return sanitizeHtmlFallback(rawHtml)
}

export { escapeHtmlText, escapeHtmlAttrValue }
