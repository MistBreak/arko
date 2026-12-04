// Node-side Electron-free Host Bridge driving the Swift 6 + AppKit + C++20 Chromium M159 Compositor (`Arko Native.app`).
// Implements the host surface consumed by `src/main/*` over newline-delimited `@@ARKO_RPC@@` frames on stdio.

import { spawnSync } from 'node:child_process'
import { EventEmitter } from 'node:events'
import fs from 'node:fs'
import http from 'node:http'
import os from 'node:os'
import path from 'node:path'
import readline from 'node:readline'

const RPC_PREFIX = '@@ARKO_RPC@@'
const IS_SELF_CHECK = process.argv.includes('--daemon-self-check')

const rawStdoutWrite = process.stdout.write.bind(process.stdout)

// Redirect standard console output to stderr so stdout remains a pristine RPC channel
if (!IS_SELF_CHECK) {
  const writeStderr = (...args: unknown[]): void => {
    const line = args
      .map((item) => (typeof item === 'string' ? item : JSON.stringify(item)))
      .join(' ')
    process.stderr.write(`${line}\n`)
  }
  console.log = writeStderr
  console.info = writeStderr
  console.debug = writeStderr
}

let nextHostReqId = 1
const pendingHostCalls = new Map<
  number,
  { resolve: (val: any) => void; reject: (err: Error) => void }
>()

function sendToSwift(payload: Record<string, unknown>): void {
  if (IS_SELF_CHECK) return
  try {
    rawStdoutWrite(`${RPC_PREFIX}${JSON.stringify(payload)}\n`)
  } catch (err) {
    process.stderr.write(`[electron-host-bridge] sendToSwift error: ${String(err)}\n`)
  }
}

function callSwift<T = any>(cmd: string, params: Record<string, unknown> = {}): Promise<T> {
  if (IS_SELF_CHECK) {
    return Promise.resolve(undefined as unknown as T)
  }
  const reqId = nextHostReqId++
  return new Promise<T>((resolve, reject) => {
    pendingHostCalls.set(reqId, { resolve, reject })
    sendToSwift({ type: 'host-call', reqId, cmd, params })
  })
}

// Local loopback static asset server for `out/renderer/` so Shell & Overlay Portal share a clean http://127.0.0.1 origin
let rendererServerUrl: string | null = null

const MIME_BY_EXT: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.woff': 'font/woff',
  '.woff2': 'font/woff2'
}

async function ensureRendererLoopbackServer(rendererDistDir: string): Promise<string> {
  if (rendererServerUrl) return rendererServerUrl
  const resolvedRoot = path.resolve(rendererDistDir)

  const server = http.createServer((req, res) => {
    try {
      const reqUrl = new URL(req.url || '/', 'http://127.0.0.1')
      const relPath = decodeURIComponent(reqUrl.pathname === '/' ? '/index.html' : reqUrl.pathname)
      const safePath = path.resolve(resolvedRoot, `.${relPath}`)
      if (!safePath.startsWith(resolvedRoot) || !fs.existsSync(safePath) || !fs.statSync(safePath).isFile()) {
        res.writeHead(404)
        res.end('Not Found')
        return
      }
      const ext = path.extname(safePath).toLowerCase()
      res.writeHead(200, {
        'Content-Type': MIME_BY_EXT[ext] || 'application/octet-stream',
        'Cache-Control': 'no-cache'
      })
      fs.createReadStream(safePath).pipe(res)
    } catch {
      res.writeHead(500)
      res.end('Internal Error')
    }
  })

  await new Promise<void>((resolve, reject) => {
    server.once('error', reject)
    server.listen(0, '127.0.0.1', () => resolve())
  })
  const addr = server.address()
  const port = typeof addr === 'object' && addr ? addr.port : 0
  rendererServerUrl = `http://127.0.0.1:${port}`
  return rendererServerUrl
}

// ============================================================================
// Session & Cookies
// ============================================================================
class NativeCookieStore extends EventEmitter {
  constructor(private readonly partition: string) {
    super()
  }

  async get(filter?: Record<string, unknown>): Promise<any[]> {
    const res = await callSwift<any[]>('cookies.get', { partition: this.partition, filter: filter || {} })
    return Array.isArray(res) ? res : []
  }

  async set(details: Record<string, unknown>): Promise<void> {
    await callSwift('cookies.set', { partition: this.partition, details })
    this.emit('changed', {}, details, 'explicit', false)
  }

  async flushStore(): Promise<void> {
    return
  }
}

class NativeDownloadItem extends EventEmitter {
  public savePath = ''
  public receivedBytes = 0
  public totalBytes = 0

  constructor(
    public readonly downloadId: string,
    private readonly url: string,
    private readonly filename: string,
    initialSavePath: string,
    initialTotalBytes: number
  ) {
    super()
    this.savePath = initialSavePath
    this.totalBytes = initialTotalBytes
  }

  getFilename(): string {
    return this.filename
  }

  getURL(): string {
    return this.url
  }

  getSavePath(): string {
    return this.savePath
  }

  setSavePath(nextPath: string): void {
    this.savePath = nextPath
  }

  getReceivedBytes(): number {
    return this.receivedBytes
  }

  getTotalBytes(): number {
    return this.totalBytes
  }
}

const activeDownloadsById = new Map<string, NativeDownloadItem>()

class NativeSession extends EventEmitter {
  public readonly cookies: NativeCookieStore
  public readonly extensions: any[] = []
  private userAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.8154.59 Safari/537.36'
  public readonly webRequest = {
    onHeadersReceived: (_filter: any, _listener?: any) => {},
    onBeforeSendHeaders: (_filter: any, _listener?: any) => {},
    onBeforeRequest: (_filter: any, _listener?: any) => {},
    onSendHeaders: (_filter: any, _listener?: any) => {},
    onResponseStarted: (_filter: any, _listener?: any) => {},
    onBeforeRedirect: (_filter: any, _listener?: any) => {},
    onCompleted: (_filter: any, _listener?: any) => {},
    onErrorOccurred: (_filter: any, _listener?: any) => {}
  }

  constructor(public readonly partition: string) {
    super()
    this.cookies = new NativeCookieStore(partition)
  }

  getUserAgent(): string {
    return this.userAgent
  }

  setUserAgent(ua: string): void {
    if (ua) this.userAgent = ua
  }

  fetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
    return globalThis.fetch(input, init)
  }

  async resolveHost(_host: string): Promise<{ endpoints: any[] }> {
    return { endpoints: [] }
  }

  setPermissionRequestHandler(_handler: any): void {}
  setPermissionCheckHandler(_handler: any): void {}
  setDisplayMediaRequestHandler(_handler: any): void {}
  preconnect(_opts: any): void {}

  async loadExtension(extDir: string, _opts?: any): Promise<any> {
    let manifest: Record<string, any> = {}
    try {
      const mfPath = path.join(extDir, 'manifest.json')
      if (fs.existsSync(mfPath)) {
        manifest = JSON.parse(fs.readFileSync(mfPath, 'utf-8'))
      }
    } catch {
      // ignore
    }
    const fallbackId = path.basename(path.dirname(extDir)) || path.basename(extDir)
    const swiftLoaded = await callSwift<{ id?: string; baseURL?: string } | null>('extension.load', {
      partition: this.partition,
      extDir,
      fallbackId
    })
    const id = swiftLoaded?.id || fallbackId
    const item = {
      id,
      name: String(manifest.name || id),
      path: extDir,
      version: String(manifest.version || '1.0.0'),
      url: swiftLoaded?.baseURL || `webkit-extension://${id}/`,
      manifest
    }
    const idx = this.extensions.findIndex((e) => e.id === id)
    if (idx >= 0) this.extensions[idx] = item
    else this.extensions.push(item)
    return item
  }

  removeExtension(extId: string): void {
    const idx = this.extensions.findIndex((e) => e.id === extId)
    if (idx >= 0) this.extensions.splice(idx, 1)
    sendToSwift({ type: 'extension.unload', partition: this.partition, extId })
  }

  getAllExtensions(): any[] {
    return [...this.extensions]
  }
}

const sessionsByPartition = new Map<string, NativeSession>()

export const session = {
  fromPartition(partition: string): NativeSession {
    let ses = sessionsByPartition.get(partition)
    if (!ses) {
      ses = new NativeSession(partition)
      sessionsByPartition.set(partition, ses)
    }
    return ses
  },
  get defaultSession(): NativeSession {
    return session.fromPartition('default')
  }
}

// ============================================================================
// NativeImage
// ============================================================================
export class NativeImageShim {
  constructor(private readonly buf: Buffer, private readonly width = 0, private readonly height = 0) {}

  isEmpty(): boolean {
    return !this.buf || this.buf.byteLength === 0
  }

  getSize(): { width: number; height: number } {
    if (this.width > 0 && this.height > 0) return { width: this.width, height: this.height }
    // Read PNG IHDR dimensions if PNG
    if (this.buf.byteLength >= 24 && this.buf.subarray(0, 4).toString('hex') === '89504e47') {
      return {
        width: this.buf.readUInt32BE(16),
        height: this.buf.readUInt32BE(20)
      }
    }
    return { width: this.buf.byteLength > 0 ? 64 : 0, height: this.buf.byteLength > 0 ? 64 : 0 }
  }

  resize(_opts: { width?: number; height?: number; quality?: string }): NativeImageShim {
    return this
  }

  toPNG(): Buffer {
    return this.buf
  }

  toJPEG(_quality = 80): Buffer {
    return this.buf
  }

  toDataURL(): string {
    if (this.isEmpty()) return ''
    const isJpeg = this.buf.byteLength >= 3 && this.buf[0] === 0xff && this.buf[1] === 0xd8
    const mime = isJpeg ? 'image/jpeg' : 'image/png'
    return `data:${mime};base64,${this.buf.toString('base64')}`
  }
}

export const nativeImage = {
  createFromBuffer(buf: Buffer): NativeImageShim {
    return new NativeImageShim(Buffer.isBuffer(buf) ? buf : Buffer.alloc(0))
  },
  createFromPath(filePath: string): NativeImageShim {
    try {
      if (fs.existsSync(filePath)) {
        return new NativeImageShim(fs.readFileSync(filePath))
      }
    } catch {
      // ignore
    }
    return new NativeImageShim(Buffer.alloc(0))
  },
  createEmpty(): NativeImageShim {
    return new NativeImageShim(Buffer.alloc(0))
  }
}

// ============================================================================
// WebContents & NavigationHistory
// ============================================================================
let nextWcId = 100
const webContentsById = new Map<number, NativeWebContents>()

class NativeNavigationHistory {
  public entries: Array<{ url: string; title: string }> = []
  public activeIndex = -1

  constructor(private readonly wc: NativeWebContents) {}

  get length(): number {
    return this.entries.length
  }

  canGoBack(): boolean {
    return this.activeIndex > 0
  }

  canGoForward(): boolean {
    return this.activeIndex >= 0 && this.activeIndex + 1 < this.entries.length
  }

  getActiveIndex(): number {
    return Math.max(0, this.activeIndex)
  }

  getEntryAtIndex(index: number): { url: string; title: string } {
    return this.entries[index] || { url: this.wc.getURL(), title: this.wc.getTitle() }
  }

  removeEntryAtIndex(index: number): void {
    if (index < 0 || index >= this.entries.length) return
    this.entries.splice(index, 1)
    if (this.activeIndex >= this.entries.length) {
      this.activeIndex = this.entries.length - 1
    }
  }

  goBack(): void {
    if (!this.canGoBack()) return
    this.activeIndex -= 1
    const target = this.entries[this.activeIndex]
    if (target) {
      this.wc._syncUrlAndTitle(target.url, target.title, false)
    }
    sendToSwift({ type: 'wc.goBack', wcId: this.wc.id })
  }

  goForward(): void {
    if (!this.canGoForward()) return
    this.activeIndex += 1
    const target = this.entries[this.activeIndex]
    if (target) {
      this.wc._syncUrlAndTitle(target.url, target.title, false)
    }
    sendToSwift({ type: 'wc.goForward', wcId: this.wc.id })
  }

  recordNavigation(url: string, title?: string): void {
    if (!url) return
    const current = this.entries[this.activeIndex]
    if (current && current.url === url) {
      if (title) current.title = title
      return
    }
    if (this.activeIndex + 1 < this.entries.length) {
      this.entries.splice(this.activeIndex + 1)
    }
    this.entries.push({ url, title: title || url })
    this.activeIndex = this.entries.length - 1
  }
}

export class NativeWebContents extends EventEmitter {
  public readonly id: number
  public readonly session: NativeSession
  public readonly navigationHistory: NativeNavigationHistory
  public readonly debugger = {
    attach: () => {},
    detach: () => {},
    isAttached: () => false,
    sendCommand: async () => ({}),
    on: () => {}
  }

  private currentUrl = ''
  private currentTitle = ''
  private zoomFactor = 1.0
  private audioMuted = false
  private destroyed = false
  public windowOpenHandler: ((details: any) => any) | null = null

  constructor(
    public readonly role: 'shell' | 'overlay' | 'tab' | 'popup',
    partition = 'default',
    explicitId?: number
  ) {
    super()
    this.setMaxListeners(100)
    this.id = explicitId ?? nextWcId++
    this.session = session.fromPartition(partition)
    this.navigationHistory = new NativeNavigationHistory(this)
    webContentsById.set(this.id, this)
  }

  _syncUrlAndTitle(url?: string, title?: string, pushHistory = true): void {
    if (typeof url === 'string' && url.length > 0) {
      this.currentUrl = url
      if (pushHistory) {
        this.navigationHistory.recordNavigation(url, title || this.currentTitle)
      }
    }
    if (typeof title === 'string' && title.length > 0) {
      this.currentTitle = title
      const cur = this.navigationHistory.entries[this.navigationHistory.activeIndex]
      if (cur) cur.title = title
    }
  }

  isDestroyed(): boolean {
    return this.destroyed
  }

  getURL(): string {
    return this.currentUrl
  }

  getTitle(): string {
    return this.currentTitle
  }

  getZoomFactor(): number {
    return this.zoomFactor
  }

  setZoomFactor(factor: number): void {
    this.zoomFactor = factor
    sendToSwift({ type: 'wc.setZoom', wcId: this.id, factor })
  }

  isAudioMuted(): boolean {
    return this.audioMuted
  }

  setAudioMuted(muted: boolean): void {
    this.audioMuted = Boolean(muted)
    sendToSwift({ type: 'wc.setAudioMuted', wcId: this.id, muted: this.audioMuted })
  }

  setUserAgent(_ua: string): void {}

  setWindowOpenHandler(handler: (details: any) => any): void {
    this.windowOpenHandler = handler
  }

  async loadURL(url: string): Promise<void> {
    if (this.destroyed) return
    this._syncUrlAndTitle(url, undefined, true)
    sendToSwift({ type: 'wc.loadURL', wcId: this.id, role: this.role, url })
  }

  reload(): void {
    if (this.destroyed) return
    sendToSwift({ type: 'wc.reload', wcId: this.id })
  }

  focus(): void {
    if (this.destroyed) return
    sendToSwift({ type: 'wc.focus', wcId: this.id })
    this.emit('focus')
  }

  openDevTools(_opts?: any): void {
    sendToSwift({ type: 'wc.openDevTools', wcId: this.id })
  }

  inspectElement(_x: number, _y: number): void {
    sendToSwift({ type: 'wc.openDevTools', wcId: this.id })
  }

  send(channel: string, ...args: unknown[]): void {
    if (this.destroyed) return
    sendToSwift({
      type: 'wc.send',
      wcId: this.id,
      role: this.role,
      channel,
      args
    })
  }

  async executeJavaScript(code: string, _userGesture?: boolean): Promise<any> {
    if (this.destroyed) return undefined
    return await callSwift('wc.executeJS', { wcId: this.id, code })
  }

  async capturePage(): Promise<NativeImageShim> {
    if (this.destroyed) return nativeImage.createEmpty()
    const base64Jpeg = await callSwift<string | null>('wc.capturePage', { wcId: this.id })
    if (!base64Jpeg) return nativeImage.createEmpty()
    return new NativeImageShim(Buffer.from(base64Jpeg, 'base64'), 1280, 800)
  }

  findInPage(text: string, options?: { forward?: boolean; findNext?: boolean }): number {
    const reqId = nextHostReqId++
    sendToSwift({
      type: 'wc.findInPage',
      wcId: this.id,
      requestId: reqId,
      text,
      forward: options?.forward !== false
    })
    return reqId
  }

  stopFindInPage(_action: string): void {
    sendToSwift({ type: 'wc.stopFindInPage', wcId: this.id })
  }

  async savePage(fullPath: string, _saveType?: string): Promise<void> {
    const html = await this.executeJavaScript('document.documentElement ? document.documentElement.outerHTML : ""')
    if (typeof html === 'string') {
      fs.writeFileSync(fullPath, html, 'utf-8')
    }
  }

  close(): void {
    if (this.destroyed) return
    this.destroyed = true
    sendToSwift({ type: 'wc.destroy', wcId: this.id })
    webContentsById.delete(this.id)
    this.emit('destroyed')
  }
}

// ============================================================================
// WebContentsView & BrowserWindow
// ============================================================================
export class WebContentsView {
  public readonly webContents: NativeWebContents
  private visible = true
  private bounds = { x: 0, y: 0, width: 0, height: 0 }

  constructor(options?: { webContents?: NativeWebContents; webPreferences?: Record<string, any> }) {
    if (options?.webContents) {
      this.webContents = options.webContents
    } else {
      const partition = String(options?.webPreferences?.partition || 'default')
      this.webContents = new NativeWebContents('tab', partition)
      sendToSwift({
        type: 'view.createTab',
        wcId: this.webContents.id,
        partition
      })
    }
  }

  setBackgroundColor(color: string): void {
    sendToSwift({ type: 'view.setBackgroundColor', wcId: this.webContents.id, color })
  }

  setBounds(bounds: { x: number; y: number; width: number; height: number }): void {
    this.bounds = { ...bounds }
    sendToSwift({ type: 'view.setBounds', wcId: this.webContents.id, bounds: this.bounds })
  }

  setVisible(visible: boolean): void {
    this.visible = Boolean(visible)
    sendToSwift({ type: 'view.setVisible', wcId: this.webContents.id, visible: this.visible })
  }
}

class WindowContentView {
  public readonly children: WebContentsView[] = []

  addChildView(view: WebContentsView): void {
    const existingIdx = this.children.indexOf(view)
    if (existingIdx >= 0) {
      this.children.splice(existingIdx, 1)
    }
    this.children.push(view)
    sendToSwift({ type: 'window.addChildView', wcId: view.webContents.id })
  }

  removeChildView(view: WebContentsView): void {
    const idx = this.children.indexOf(view)
    if (idx >= 0) {
      this.children.splice(idx, 1)
    }
    sendToSwift({ type: 'window.removeChildView', wcId: view.webContents.id })
  }
}

let primaryBrowserWindow: BrowserWindow | null = null

export class BrowserWindow extends EventEmitter {
  public readonly webContents: NativeWebContents
  public readonly contentView = new WindowContentView()
  private destroyed = false
  private contentBounds: { x: number; y: number; width: number; height: number }
  private readonly isMainShellWindow: boolean

  constructor(options?: Record<string, any>) {
    super()
    this.isMainShellWindow = primaryBrowserWindow === null
    const w = Number(options?.width) || 1440
    const h = Number(options?.height) || 920
    this.contentBounds = { x: 0, y: 0, width: w, height: h }

    if (this.isMainShellWindow) {
      primaryBrowserWindow = this
      this.webContents = new NativeWebContents('shell', 'default', 1)
      sendToSwift({
        type: 'window.configureMain',
        width: w,
        height: h,
        minWidth: Number(options?.minWidth) || 920,
        minHeight: Number(options?.minHeight) || 600,
        title: String(options?.title || 'Arko')
      })
    } else {
      const partition = String(options?.webPreferences?.partition || 'default')
      this.webContents = new NativeWebContents('popup', partition)
      sendToSwift({
        type: 'window.createPopup',
        wcId: this.webContents.id,
        partition,
        width: w,
        height: h,
        title: String(options?.title || 'Sign In')
      })
    }
  }

  static getAllWindows(): BrowserWindow[] {
    return primaryBrowserWindow && !primaryBrowserWindow.isDestroyed() ? [primaryBrowserWindow] : []
  }

  isDestroyed(): boolean {
    return this.destroyed
  }

  isMinimized(): boolean {
    return false
  }

  restore(): void {
    sendToSwift({ type: 'window.restore', wcId: this.webContents.id })
  }

  getContentBounds(): { x: number; y: number; width: number; height: number } {
    return { ...this.contentBounds }
  }

  _updateContentBoundsFromSwift(width: number, height: number): void {
    this.contentBounds = { x: 0, y: 0, width, height }
    this.emit('resize')
  }

  setTitleBarOverlay(_opts: any): void {}

  show(): void {
    sendToSwift({ type: 'window.show', wcId: this.webContents.id })
  }

  focus(): void {
    sendToSwift({ type: 'window.focus', wcId: this.webContents.id })
  }

  close(): void {
    if (this.destroyed) return
    this.destroyed = true
    sendToSwift({ type: 'window.close', wcId: this.webContents.id })
    this.webContents.close()
    this.emit('closed')
  }

  async loadURL(url: string): Promise<void> {
    await this.webContents.loadURL(url)
    if (this.isMainShellWindow) {
      setTimeout(() => this.emit('ready-to-show'), 60)
    }
  }

  async loadFile(filePath: string): Promise<void> {
    const rendererDir = path.dirname(filePath)
    const baseUrl = await ensureRendererLoopbackServer(rendererDir)
    const fileName = path.basename(filePath)
    await this.loadURL(`${baseUrl}/${fileName}`)
  }
}

// ============================================================================
// ipcMain, Menu, dialog, shell, clipboard, safeStorage, app, nativeTheme, net
// ============================================================================
const invokeHandlers = new Map<string, (event: any, ...args: any[]) => any>()
const ipcEmitter = new EventEmitter()
ipcEmitter.setMaxListeners(200)

export const ipcMain = {
  handle(channel: string, handler: (event: any, ...args: any[]) => any): void {
    invokeHandlers.set(channel, handler)
  },
  removeHandler(channel: string): void {
    invokeHandlers.delete(channel)
  },
  on(channel: string, listener: (event: any, ...args: any[]) => void): void {
    ipcEmitter.on(channel, listener)
  },
  removeAllListeners(channel?: string): void {
    if (channel) ipcEmitter.removeAllListeners(channel)
    else ipcEmitter.removeAllListeners()
  }
}

class NativeMenuInstance {
  constructor(public readonly template: any[]) {}

  popup(_opts?: any): void {
    const serialized = this.template.map((item, idx) => ({
      index: idx,
      type: item.type || 'normal',
      label: item.label || '',
      enabled: item.enabled !== false
    }))
    void callSwift<number | null>('menu.popupContext', { items: serialized }).then((chosenIdx) => {
      if (typeof chosenIdx === 'number' && this.template[chosenIdx]?.click) {
        this.template[chosenIdx].click()
      }
    })
  }
}

export const Menu = {
  buildFromTemplate(template: any[]): NativeMenuInstance {
    return new NativeMenuInstance(template)
  },
  setApplicationMenu(_menu: NativeMenuInstance | null): void {
    // Native NSMenu is managed by Swift AppKit host; shortcuts route via before-input-event
  }
}

export const dialog = {
  async showOpenDialog(_winOrOpts: any, maybeOpts?: any): Promise<{ canceled: boolean; filePaths: string[] }> {
    const opts = maybeOpts || _winOrOpts || {}
    const res = await callSwift<{ canceled: boolean; filePaths: string[] }>('dialog.open', { options: opts })
    return res || { canceled: true, filePaths: [] }
  },
  async showSaveDialog(_winOrOpts: any, maybeOpts?: any): Promise<{ canceled: boolean; filePath?: string }> {
    const opts = maybeOpts || _winOrOpts || {}
    const res = await callSwift<{ canceled: boolean; filePath?: string }>('dialog.save', { options: opts })
    return res || { canceled: true }
  },
  async showMessageBox(_winOrOpts: any, maybeOpts?: any): Promise<{ response: number }> {
    const opts = maybeOpts || _winOrOpts || {}
    const res = await callSwift<{ response: number }>('dialog.messageBox', { options: opts })
    return res || { response: 0 }
  }
}

export const shell = {
  async openExternal(url: string): Promise<void> {
    await callSwift('shell.openExternal', { url })
  },
  showItemInFolder(fullPath: string): void {
    sendToSwift({ type: 'shell.showItemInFolder', fullPath })
  },
  async openPath(fullPath: string): Promise<string> {
    await callSwift('shell.openPath', { fullPath })
    return ''
  }
}

export const clipboard = {
  writeText(text: string): void {
    if (process.platform === 'darwin') {
      try {
        spawnSync('/usr/bin/pbcopy', [], { input: String(text || ''), encoding: 'utf-8' })
        return
      } catch {
        // fallback to Swift
      }
    }
    sendToSwift({ type: 'clipboard.writeText', text: String(text || '') })
  },
  writeImage(img: NativeImageShim): void {
    sendToSwift({ type: 'clipboard.writeImage', dataUrl: img?.toDataURL?.() || '' })
  }
}

export const safeStorage = {
  // Returns false so `secret-codec.ts` uses its deterministic owner-only `0600` AES-256-GCM local vault without macOS Keychain popup prompts
  isEncryptionAvailable: () => false,
  encryptString: (plain: string) => Buffer.from(plain, 'utf-8'),
  decryptString: (buf: Buffer) => buf.toString('utf-8')
}

class NativeThemeEmitter extends EventEmitter {
  public themeSource: 'system' | 'light' | 'dark' = 'system'
  public shouldUseDarkColors = true
}

export const nativeTheme = new NativeThemeEmitter()

export const net = {
  fetch: (input: RequestInfo | URL, init?: RequestInit) => globalThis.fetch(input, init)
}

class NativeApp extends EventEmitter {
  public name = 'Arko'
  public isPackaged = Boolean(process.env.ARKO_NATIVE_PACKAGED === '1')
  private readonly switches = new Map<string, string>()
  public readonly commandLine = {
    appendSwitch: (sw: string, val = '') => {
      this.switches.set(sw, String(val))
    },
    getSwitchValue: (sw: string) => this.switches.get(sw) || '',
    hasSwitch: (sw: string) => this.switches.has(sw),
    removeSwitch: (sw: string) => {
      this.switches.delete(sw)
    }
  }
  public readonly dock = {
    setIcon: (_img: any) => {}
  }

  private readyResolved = false
  private readyPromise: Promise<void>
  private resolveReady!: () => void

  constructor() {
    super()
    this.readyPromise = new Promise<void>((resolve) => {
      this.resolveReady = resolve
    })
    setImmediate(() => {
      this.readyResolved = true
      this.resolveReady()
      this.emit('ready')
    })
  }

  private readonly protocolDefaults: Record<string, boolean> = {
    http: process.env.ARKO_DEFAULT_HTTP === '1',
    https: process.env.ARKO_DEFAULT_HTTPS === '1',
    arko: true
  }

  requestSingleInstanceLock(): boolean {
    return true
  }

  isDefaultProtocolClient(scheme: string): boolean {
    return Boolean(this.protocolDefaults[String(scheme || '').toLowerCase()])
  }

  setAsDefaultProtocolClient(scheme: string): boolean {
    const clean = String(scheme || '').toLowerCase()
    if (!clean) return false
    sendToSwift({ type: 'app.setDefaultProtocol', scheme: clean })
    return true
  }

  _updateProtocolDefaults(httpDefault: boolean, httpsDefault: boolean): void {
    this.protocolDefaults.http = httpDefault
    this.protocolDefaults.https = httpsDefault
  }

  whenReady(): Promise<void> {
    return this.readyResolved ? Promise.resolve() : this.readyPromise
  }

  setName(nextName: string): void {
    this.name = nextName
  }

  getName(): string {
    return this.name
  }

  getVersion(): string {
    return process.env.ARKO_APP_VERSION || '0.4.0-chromium.3'
  }

  getLocale(): string {
    return Intl.DateTimeFormat().resolvedOptions().locale || 'en-US'
  }

  getAppPath(): string {
    return process.env.ARKO_APP_ROOT || process.cwd()
  }

  getPath(kind: string): string {
    const home = os.homedir()
    switch (kind) {
      case 'home':
        return home
      case 'userData': {
        if (process.env.ARKO_USER_DATA_DIR) return process.env.ARKO_USER_DATA_DIR
        return path.join(home, 'Library/Application Support/Arko')
      }
      case 'downloads':
        return path.join(home, 'Downloads')
      case 'temp':
        return os.tmpdir()
      case 'exe':
        return process.execPath
      default:
        return path.join(os.tmpdir(), `arko-${kind}`)
    }
  }

  quit(): void {
    this.emit('before-quit')
    sendToSwift({ type: 'app.quit' })
    setTimeout(() => process.exit(0), 50)
  }
}

export const app = new NativeApp()

// ============================================================================
// Incoming Swift -> Node RPC Dispatcher
// ============================================================================
async function handleSwiftMessage(msg: Record<string, any>): Promise<void> {
  switch (msg.type) {
    case 'host-reply': {
      const pending = pendingHostCalls.get(Number(msg.reqId))
      if (!pending) return
      pendingHostCalls.delete(Number(msg.reqId))
      if (msg.ok === false) {
        pending.reject(new Error(String(msg.error || 'Native host call failed')))
      } else {
        pending.resolve(msg.result)
      }
      return
    }

    case 'ipc-invoke': {
      const reqId = Number(msg.reqId)
      const channel = String(msg.channel || '')
      const args = Array.isArray(msg.args) ? msg.args : []
      const senderWc = webContentsById.get(Number(msg.wcId || 1)) || primaryBrowserWindow?.webContents
      const handler = invokeHandlers.get(channel)
      if (!handler) {
        sendToSwift({
          type: 'ipc-reply',
          reqId,
          ok: false,
          error: `No ipcMain.handle registered for '${channel}'`
        })
        return
      }
      try {
        const result = await handler({ sender: senderWc }, ...args)
        sendToSwift({ type: 'ipc-reply', reqId, ok: true, result })
      } catch (err) {
        sendToSwift({
          type: 'ipc-reply',
          reqId,
          ok: false,
          error: err instanceof Error ? err.message : String(err)
        })
      }
      return
    }

    case 'ipc-send': {
      const channel = String(msg.channel || '')
      const args = Array.isArray(msg.args) ? msg.args : []
      const senderWc = webContentsById.get(Number(msg.wcId || 1)) || primaryBrowserWindow?.webContents
      if (channel === '__arko_wc_event__' && senderWc) {
        const evName = String(args[0] || '')
        const payload = (args[1] || {}) as Record<string, any>
        if (evName === 'update-target-url') {
          senderWc.emit('update-target-url', {}, String(payload.url || ''))
        } else if (evName === 'did-navigate-in-page') {
          const nextUrl = String(payload.url || '')
          senderWc._syncUrlAndTitle(nextUrl, undefined, true)
          senderWc.emit('did-navigate-in-page', {}, nextUrl, true)
        } else if (evName) {
          senderWc.emit(evName, {})
        }
        return
      }
      ipcEmitter.emit(channel, { sender: senderWc }, ...args)
      return
    }

    case 'window-open-overlay': {
      const overlayWcId = Number(msg.wcId || 2)
      const shellWc = primaryBrowserWindow?.webContents
      if (!shellWc?.windowOpenHandler) return
      const overlayWc = new NativeWebContents('overlay', 'default', overlayWcId)
      const decision = shellWc.windowOpenHandler({
        url: 'about:blank',
        frameName: 'arko-overlay-layer',
        disposition: 'new-window'
      })
      if (decision?.action === 'allow' && typeof decision.createWindow === 'function') {
        decision.createWindow({ webContents: overlayWc, webPreferences: { transparent: true } })
      }
      return
    }

    case 'window-open-url': {
      const wc = webContentsById.get(Number(msg.wcId)) || primaryBrowserWindow?.webContents
      const url = String(msg.url || '')
      if (wc?.windowOpenHandler) {
        wc.windowOpenHandler({
          url,
          frameName: String(msg.frameName || ''),
          disposition: 'foreground-tab',
          features: String(msg.features || '')
        })
      }
      return
    }

    case 'window-resize': {
      if (primaryBrowserWindow && !primaryBrowserWindow.isDestroyed()) {
        primaryBrowserWindow._updateContentBoundsFromSwift(Number(msg.width), Number(msg.height))
      }
      return
    }

    case 'window-closed': {
      const wcId = Number(msg.wcId || 1)
      if (wcId === 1 && primaryBrowserWindow) {
        primaryBrowserWindow.emit('closed')
        process.exit(0)
      } else {
        const wc = webContentsById.get(wcId)
        wc?.close()
      }
      return
    }

    case 'wc-event': {
      const wc = webContentsById.get(Number(msg.wcId))
      if (!wc || wc.isDestroyed()) return
      const ev = String(msg.event || '')
      switch (ev) {
        case 'did-start-loading':
          wc.emit('did-start-loading')
          break
        case 'did-navigate': {
          const url = String(msg.url || '')
          wc._syncUrlAndTitle(url, msg.title ? String(msg.title) : undefined, true)
          wc.emit('did-navigate', {}, url)
          break
        }
        case 'did-finish-load': {
          if (msg.url || msg.title) {
            wc._syncUrlAndTitle(msg.url ? String(msg.url) : undefined, msg.title ? String(msg.title) : undefined, false)
          }
          wc.emit('did-finish-load')
          wc.emit('did-stop-loading')
          break
        }
        case 'did-fail-load':
          wc.emit(
            'did-fail-load',
            {},
            Number(msg.errorCode || -1),
            String(msg.errorDescription || 'Load failed'),
            String(msg.validatedURL || wc.getURL()),
            msg.isMainFrame !== false
          )
          wc.emit('did-stop-loading')
          break
        case 'page-title-updated': {
          const title = String(msg.title || '')
          wc._syncUrlAndTitle(undefined, title, false)
          wc.emit('page-title-updated', {}, title)
          break
        }
        case 'page-favicon-updated':
          if (Array.isArray(msg.favicons) && msg.favicons.length > 0) {
            wc.emit('page-favicon-updated', {}, msg.favicons)
          }
          break
        case 'did-change-theme-color':
          wc.emit('did-change-theme-color', {}, msg.color ?? null)
          break
        case 'found-in-page':
          wc.emit('found-in-page', {}, msg.result || { requestId: 0, activeMatchOrdinal: 0, matches: 0 })
          break
        case 'before-input-event': {
          let prevented = false
          const evObj = {
            preventDefault: () => {
              prevented = true
            }
          }
          wc.emit('before-input-event', evObj, msg.input || {})
          if (typeof msg.reqId === 'number') {
            sendToSwift({ type: 'before-input-reply', reqId: msg.reqId, prevented })
          }
          break
        }
        case 'context-menu':
          wc.emit('context-menu', {}, msg.params || {})
          break
        default:
          break
      }
      return
    }

    case 'theme-updated': {
      nativeTheme.shouldUseDarkColors = Boolean(msg.isDark)
      nativeTheme.emit('updated')
      return
    }

    case 'protocol-defaults-updated': {
      app._updateProtocolDefaults(Boolean(msg.http), Boolean(msg.https))
      if (primaryBrowserWindow && !primaryBrowserWindow.isDestroyed()) {
        primaryBrowserWindow.emit('focus')
      }
      return
    }

    case 'app-open-targets': {
      const targets = Array.isArray(msg.targets) ? msg.targets : []
      for (const raw of targets) {
        const s = String(raw || '').trim()
        if (!s) continue
        if (/^(?:https?|arko):\/\//i.test(s)) {
          app.emit('open-url', { preventDefault: () => {} }, s)
        } else {
          app.emit('open-file', { preventDefault: () => {} }, s)
        }
      }
      return
    }

    case 'download-started': {
      const dlId = String(msg.downloadId || '')
      const partition = String(msg.partition || 'default')
      const ses = session.fromPartition(partition)
      const item = new NativeDownloadItem(
        dlId,
        String(msg.url || ''),
        String(msg.fileName || 'download'),
        String(msg.savePath || ''),
        Number(msg.totalBytes || 0)
      )
      activeDownloadsById.set(dlId, item)
      ses.emit('will-download', {}, item)
      return
    }

    case 'download-updated': {
      const item = activeDownloadsById.get(String(msg.downloadId || ''))
      if (!item) return
      item.receivedBytes = Number(msg.receivedBytes || item.receivedBytes)
      if (Number(msg.totalBytes) > 0) item.totalBytes = Number(msg.totalBytes)
      item.emit('updated', {}, 'progressing')
      return
    }

    case 'download-done': {
      const dlId = String(msg.downloadId || '')
      const item = activeDownloadsById.get(dlId)
      if (!item) return
      activeDownloadsById.delete(dlId)
      if (Number(msg.receivedBytes) > 0) item.receivedBytes = Number(msg.receivedBytes)
      item.emit('done', {}, String(msg.state || 'completed'))
      return
    }
  }
}

if (!IS_SELF_CHECK) {
  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity })
  rl.on('line', (line) => {
    const trimmed = line.trim()
    if (!trimmed.startsWith('{')) return
    try {
      const parsed = JSON.parse(trimmed)
      void handleSwiftMessage(parsed)
    } catch (err) {
      process.stderr.write(`[electron-host-bridge] JSON parse error: ${String(err)}\n`)
    }
  })
  rl.on('close', () => {
    process.exit(0)
  })
} else {
  // Automated Gate Self-Check: verify full Arko main service graph boots and serves initial snapshot without Electron
  setTimeout(async () => {
    try {
      const handler = invokeHandlers.get('arko:get-initial-state')
      if (!handler) {
        console.error('[daemon-self-check] Missing arko:get-initial-state IPC handler')
        process.exit(1)
      }
      const snapshot = await handler({ sender: primaryBrowserWindow?.webContents })
      if (!snapshot || !Array.isArray(snapshot.profiles) || snapshot.profiles.length === 0) {
        console.error('[daemon-self-check] Invalid BrowserSnapshotState returned')
        process.exit(1)
      }
      console.log(
        `ArkoEngineDaemon OK | Profiles=${snapshot.profiles.length} | Tabs=${snapshot.allTabs?.length ?? 0} | Zero-Electron`
      )
      process.exit(0)
    } catch (err) {
      console.error('[daemon-self-check] FAILED:', err)
      process.exit(1)
    }
  }, 450)
}

export default {
  app,
  BrowserWindow,
  WebContentsView,
  ipcMain,
  session,
  Menu,
  dialog,
  shell,
  clipboard,
  nativeImage,
  nativeTheme,
  safeStorage,
  net
}
