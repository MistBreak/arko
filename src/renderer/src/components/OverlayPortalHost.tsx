import React, { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'

interface OverlayPortalHostProps {
  isDark: boolean
  sashDragging: boolean
  offsetX?: number
  offsetY?: number
  children: React.ReactNode
}

function syncStylesheetsToOverlay(srcDoc: Document, dstDoc: Document): void {
  const desiredNodes = Array.from(
    srcDoc.head.querySelectorAll<HTMLStyleElement | HTMLLinkElement>(
      'style, link[rel="stylesheet"]'
    )
  )

  const existingByKey = new Map<string, HTMLElement>()
  for (const child of Array.from(dstDoc.head.querySelectorAll<HTMLElement>('[data-arko-style-key]'))) {
    const k = child.getAttribute('data-arko-style-key')
    if (k) existingByKey.set(k, child)
  }

  const nextKeys = new Set<string>()
  desiredNodes.forEach((node, idx) => {
    const tag = node.tagName.toLowerCase()
    if (tag === 'link') {
      const linkNode = node as HTMLLinkElement
      const absHref = linkNode.href
      if (!absHref) return
      const key = `link:${absHref}`
      nextKeys.add(key)
      if (!existingByKey.has(key)) {
        const clone = dstDoc.createElement('link')
        clone.rel = 'stylesheet'
        clone.href = absHref
        if (linkNode.media) clone.media = linkNode.media
        clone.setAttribute('data-arko-style-key', key)
        dstDoc.head.appendChild(clone)
      }
    } else if (tag === 'style') {
      const styleNode = node as HTMLStyleElement
      const viteId = styleNode.getAttribute('data-vite-dev-id')
      const key = viteId ? `vite:${viteId}` : `inline:${idx}`
      nextKeys.add(key)
      const content = styleNode.textContent || ''
      const existing = existingByKey.get(key)
      if (existing) {
        if (existing.textContent !== content) {
          existing.textContent = content
        }
      } else {
        const clone = dstDoc.createElement('style')
        clone.setAttribute('data-arko-style-key', key)
        clone.textContent = content
        dstDoc.head.appendChild(clone)
      }
    }
  })

  for (const [key, el] of existingByKey.entries()) {
    if (!nextKeys.has(key)) {
      el.remove()
    }
  }
}

let sharedOverlayWindow: Window | null = null

export const OverlayPortalHost: React.FC<OverlayPortalHostProps> = ({
  isDark,
  sashDragging,
  offsetX = 0,
  offsetY = 0,
  children
}) => {
  const [portalRoot, setPortalRoot] = useState<HTMLDivElement | null>(null)
  const [winSize, setWinSize] = useState(() => ({
    w: window.innerWidth,
    h: window.innerHeight
  }))
  const overlayWinRef = useRef<Window | null>(null)
  const sashDraggingRef = useRef(sashDragging)
  sashDraggingRef.current = sashDragging

  useLayoutEffect(() => {
    let win: Window | null =
      sharedOverlayWindow && !sharedOverlayWindow.closed ? sharedOverlayWindow : null
    if (!win) {
      try {
        win = window.open('about:blank', 'arko-overlay-layer')
      } catch {
        win = null
      }
      sharedOverlayWindow = win
    }
    if (!win || !win.document) {
      return
    }
    overlayWinRef.current = win
    const doc = win.document
    doc.title = 'Arko Overlay Layer'

    doc.documentElement.style.cssText =
      'background: transparent !important; width: 100%; height: 100%; margin: 0; padding: 0; overflow: hidden;'
    doc.body.style.cssText =
      'background: transparent !important; width: 100%; height: 100%; margin: 0; padding: 0; overflow: hidden;'

    let baseReset = doc.getElementById('arko-overlay-base-style') as HTMLStyleElement | null
    if (!baseReset) {
      baseReset = doc.createElement('style')
      baseReset.id = 'arko-overlay-base-style'
      baseReset.textContent = `
        html, body, #arko-overlay-portal-root {
          background: transparent !important;
          width: 100%;
          height: 100%;
          margin: 0;
          padding: 0;
          overflow: hidden;
        }
      `
      doc.head.appendChild(baseReset)
    }

    syncStylesheetsToOverlay(window.document, doc)

    let mountEl = doc.getElementById('arko-overlay-portal-root') as HTMLDivElement | null
    if (!mountEl) {
      mountEl = doc.createElement('div')
      mountEl.id = 'arko-overlay-portal-root'
      doc.body.innerHTML = ''
      doc.body.appendChild(mountEl)
    }
    setPortalRoot(mountEl)

    const headObserver = new MutationObserver(() => {
      if (overlayWinRef.current && !overlayWinRef.current.closed) {
        syncStylesheetsToOverlay(window.document, overlayWinRef.current.document)
      }
    })
    headObserver.observe(window.document.head, {
      childList: true,
      subtree: true,
      characterData: true,
      attributes: true
    })

    // Forward unhandled window-level keydown (e.g. Escape in modals) to parent window listeners
    const onOverlayKeyDown = (e: KeyboardEvent): void => {
      if (e.defaultPrevented) return
      const synthetic = new KeyboardEvent('keydown', {
        key: e.key,
        code: e.code,
        keyCode: e.keyCode,
        ctrlKey: e.ctrlKey,
        metaKey: e.metaKey,
        shiftKey: e.shiftKey,
        altKey: e.altKey,
        repeat: e.repeat,
        bubbles: true,
        cancelable: true
      })
      window.dispatchEvent(synthetic)
      if (synthetic.defaultPrevented) {
        e.preventDefault()
      }
    }

    const onOverlayMouseMove = (e: MouseEvent): void => {
      if (!sashDraggingRef.current) return
      window.dispatchEvent(
        new MouseEvent('mousemove', {
          clientX: e.clientX,
          clientY: e.clientY,
          screenX: e.screenX,
          screenY: e.screenY,
          buttons: e.buttons,
          bubbles: true
        })
      )
    }

    const onOverlayMouseUp = (e: MouseEvent): void => {
      if (!sashDraggingRef.current) return
      window.dispatchEvent(
        new MouseEvent('mouseup', {
          clientX: e.clientX,
          clientY: e.clientY,
          screenX: e.screenX,
          screenY: e.screenY,
          button: e.button,
          buttons: e.buttons,
          bubbles: true
        })
      )
    }

    const onOverlayDropOrDragEnd = (): void => {
      window.dispatchEvent(new Event('dragend'))
    }

    win.addEventListener('keydown', onOverlayKeyDown)
    win.addEventListener('mousemove', onOverlayMouseMove)
    win.addEventListener('mouseup', onOverlayMouseUp)
    win.addEventListener('drop', onOverlayDropOrDragEnd)
    win.addEventListener('dragend', onOverlayDropOrDragEnd)

    return () => {
      headObserver.disconnect()
      try {
        win?.removeEventListener('keydown', onOverlayKeyDown)
        win?.removeEventListener('mousemove', onOverlayMouseMove)
        win?.removeEventListener('mouseup', onOverlayMouseUp)
        win?.removeEventListener('drop', onOverlayDropOrDragEnd)
        win?.removeEventListener('dragend', onOverlayDropOrDragEnd)
      } catch {
        // ignore if window already closed
      }
    }
  }, [])

  useEffect(() => {
    const win = overlayWinRef.current
    if (!win || win.closed || !win.document?.documentElement) return
    win.document.documentElement.classList.toggle('dark', isDark)
  }, [isDark, portalRoot])

  const hasOffset = offsetX !== 0 || offsetY !== 0
  useEffect(() => {
    if (!hasOffset) return
    const onResize = (): void => {
      setWinSize({ w: window.innerWidth, h: window.innerHeight })
    }
    onResize()
    window.addEventListener('resize', onResize)
    return () => window.removeEventListener('resize', onResize)
  }, [hasOffset])

  const content = (
    <div
      className={`${hasOffset ? 'fixed' : 'w-full h-full relative'} ${
        isDark ? 'dark text-zinc-100' : 'text-zinc-900'
      }`}
      style={
        hasOffset
          ? {
              left: 0,
              top: 0,
              width: winSize.w,
              height: winSize.h,
              transform: `translate3d(${-offsetX}px, ${-offsetY}px, 0)`,
              background: 'transparent'
            }
          : { background: 'transparent' }
      }
    >
      {sashDragging && (
        <div
          className="fixed inset-0 z-50 cursor-col-resize select-none"
          style={{ background: 'transparent' }}
        />
      )}
      {children}
    </div>
  )

  if (!portalRoot) {
    return <>{children}</>
  }

  return createPortal(content, portalRoot)
}
