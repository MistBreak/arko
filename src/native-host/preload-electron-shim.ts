// Browser-side replacement for `import { contextBridge, ipcRenderer } from 'electron'`
// Used by both `shell-preload.iife.js` (Shell Chrome UI) and `web-preload.iife.js` (Webpage <arko-browser-layer>).

type Listener = (event: unknown, ...args: any[]) => void

interface WebKitBridge {
  messageHandlers?: {
    arkoShellInvoke?: { postMessage: (msg: unknown) => Promise<unknown> }
    arkoShellSend?: { postMessage: (msg: unknown) => void }
    arkoWebSend?: { postMessage: (msg: unknown) => void }
    arkoWindowDrag?: { postMessage: (msg: unknown) => void }
  }
}

declare global {
  interface Window {
    webkit?: WebKitBridge
    __ARKO_PRELOAD_ROLE__?: 'shell' | 'web'
    __arkoIpcDispatch?: (channel: string, args: unknown[]) => void
  }
}

const listenersByChannel = new Map<string, Set<Listener>>()

function registerGlobalDispatcher(): void {
  if (typeof window === 'undefined') return
  window.__arkoIpcDispatch = (channel: string, args: unknown[]) => {
    const set = listenersByChannel.get(channel)
    if (!set || set.size === 0) return
    const syntheticEvent = {}
    for (const fn of Array.from(set)) {
      try {
        fn(syntheticEvent, ...(Array.isArray(args) ? args : []))
      } catch (err) {
        console.error(`[arko-native-preload] listener error on ${channel}:`, err)
      }
    }
  }
}

registerGlobalDispatcher()

export const ipcRenderer = {
  invoke: async (channel: string, ...args: unknown[]): Promise<any> => {
    const handler = window.webkit?.messageHandlers?.arkoShellInvoke
    if (!handler) {
      throw new Error(`Native arkoShellInvoke handler unavailable for channel: ${channel}`)
    }
    const rawReply = await handler.postMessage({ channel, args })
    if (rawReply && typeof rawReply === 'object' && '__arkoError' in (rawReply as Record<string, unknown>)) {
      throw new Error(String((rawReply as Record<string, unknown>).__arkoError))
    }
    return rawReply
  },

  send: (channel: string, ...args: unknown[]): void => {
    const shellSend = window.webkit?.messageHandlers?.arkoShellSend
    if (shellSend && channel.startsWith('arko:')) {
      shellSend.postMessage({ channel, args })
      return
    }
    const webSend = window.webkit?.messageHandlers?.arkoWebSend
    if (webSend) {
      webSend.postMessage({ channel, args })
      return
    }
    shellSend?.postMessage({ channel, args })
  },

  on: (channel: string, listener: Listener) => {
    let set = listenersByChannel.get(channel)
    if (!set) {
      set = new Set()
      listenersByChannel.set(channel, set)
    }
    set.add(listener)
    return ipcRenderer
  },

  once: (channel: string, listener: Listener) => {
    const wrapped: Listener = (ev, ...args) => {
      ipcRenderer.removeListener(channel, wrapped)
      listener(ev, ...args)
    }
    return ipcRenderer.on(channel, wrapped)
  },

  removeListener: (channel: string, listener: Listener) => {
    listenersByChannel.get(channel)?.delete(listener)
    return ipcRenderer
  },

  removeAllListeners: (channel?: string) => {
    if (channel) {
      listenersByChannel.delete(channel)
    } else {
      listenersByChannel.clear()
    }
    return ipcRenderer
  }
}

export const contextBridge = {
  exposeInMainWorld: (apiKey: string, api: unknown): void => {
    if (typeof window !== 'undefined') {
      ;(window as unknown as Record<string, unknown>)[apiKey] = api
    }
  }
}

// Install native macOS `.app-drag` / `.app-no-drag` window dragging in Shell UI
if (typeof window !== 'undefined' && window === window.top) {
  window.addEventListener(
    'mousedown',
    (e: MouseEvent) => {
      if (e.button !== 0) return
      const dragBridge = window.webkit?.messageHandlers?.arkoWindowDrag
      if (!dragBridge) return
      const target = e.target as HTMLElement | null
      if (!target || typeof target.closest !== 'function') return
      if (
        target.closest(
          '.app-no-drag, button, a, input, textarea, select, [role="button"], [contenteditable="true"]'
        )
      ) {
        return
      }
      if (target.closest('.app-drag')) {
        if (e.detail === 2) {
          dragBridge.postMessage({ action: 'zoom' })
        } else {
          dragBridge.postMessage({ action: 'drag' })
        }
      }
    },
    true
  )

  // Webpage-only telemetry hooks (link hover target URL, media playback indicator, SPA navigation, fullscreen)
  if (!window.webkit?.messageHandlers?.arkoShellInvoke && window.webkit?.messageHandlers?.arkoWebSend) {
    const sendWebLifecycle = (event: string, payload?: Record<string, unknown>): void => {
      window.webkit?.messageHandlers?.arkoWebSend?.postMessage({
        channel: '__arko_wc_event__',
        args: [event, payload || {}]
      })
    }

    let lastHoveredHref = ''
    window.addEventListener(
      'mouseover',
      (e: MouseEvent) => {
        const a = (e.target as HTMLElement | null)?.closest?.('a[href]') as HTMLAnchorElement | null
        const nextHref = a?.href || ''
        if (nextHref !== lastHoveredHref) {
          lastHoveredHref = nextHref
          sendWebLifecycle('update-target-url', { url: nextHref })
        }
      },
      { passive: true, capture: true }
    )

    window.addEventListener(
      'play',
      () => sendWebLifecycle('media-started-playing'),
      { passive: true, capture: true }
    )
    window.addEventListener(
      'pause',
      () => sendWebLifecycle('media-paused'),
      { passive: true, capture: true }
    )
    document.addEventListener('fullscreenchange', () => {
      sendWebLifecycle(document.fullscreenElement ? 'enter-html-full-screen' : 'leave-html-full-screen')
    })
    window.addEventListener('popstate', () => {
      sendWebLifecycle('did-navigate-in-page', { url: location.href })
    })
    window.addEventListener('hashchange', () => {
      sendWebLifecycle('did-navigate-in-page', { url: location.href })
    })
  }
}
