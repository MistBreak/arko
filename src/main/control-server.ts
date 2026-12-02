import { app } from 'electron'
import crypto from 'crypto'
import fs from 'fs'
import http from 'http'
import os from 'os'
import path from 'path'
import type { ExternalControlState } from '@shared/types'
import type { BrowserManager } from './browser-manager'

const DEFAULT_CONTROL_PORT = 43915
const MAX_BODY_BYTES = 2 * 1024 * 1024
const LAUNCHER_MARKER = 'arko-managed-cli-launcher'

function parseImageDataUrl(dataUrl?: string): { mimeType: string; data: string } | null {
  if (!dataUrl) return null
  const m = dataUrl.match(/^data:(image\/[a-z0-9.+-]+);base64,([\s\S]+)$/i)
  if (!m) return null
  return { mimeType: m[1].toLowerCase(), data: m[2].trim() }
}

function timingSafeMatch(expected: string, actual: string): boolean {
  const a = Buffer.from(expected, 'utf-8')
  const b = Buffer.from(actual, 'utf-8')
  if (a.length !== b.length) return false
  return crypto.timingSafeEqual(a, b)
}

export class ExternalControlServer {
  private server: http.Server | null = null
  private getBrowserManager: () => BrowserManager | null
  private enabled: boolean
  private host = '127.0.0.1'
  private port: number | null = null
  private token: string
  private lastError?: string

  private readonly arkoHomeDir: string
  private readonly tokenFilePath: string
  private readonly endpointFilePath: string
  private readonly runtimeBinDir: string
  private readonly runtimeCliScriptPath: string
  private readonly runtimeSkillDir: string
  private readonly runtimeSkillFilePath: string

  constructor(params: {
    enabled: boolean
    getBrowserManager: () => BrowserManager | null
  }) {
    this.enabled = params.enabled
    this.getBrowserManager = params.getBrowserManager

    const home = os.homedir()
    this.arkoHomeDir = path.join(home, '.arko')
    this.tokenFilePath = path.join(this.arkoHomeDir, 'control-token')
    this.endpointFilePath = path.join(this.arkoHomeDir, 'control-endpoint.json')
    this.runtimeBinDir = path.join(this.arkoHomeDir, 'bin')
    this.runtimeCliScriptPath = path.join(this.runtimeBinDir, 'arko-cli.cjs')
    this.runtimeSkillDir = path.join(this.arkoHomeDir, 'skills', 'arko-browser')
    this.runtimeSkillFilePath = path.join(this.runtimeSkillDir, 'SKILL.md')

    this.ensureArkoHomeDirs()
    this.token = this.loadOrCreateToken()
    this.syncBundledRuntimeAssets()
  }

  private ensureArkoHomeDirs(): void {
    try {
      fs.mkdirSync(this.arkoHomeDir, { recursive: true, mode: 0o700 })
      fs.mkdirSync(this.runtimeBinDir, { recursive: true, mode: 0o700 })
      fs.mkdirSync(this.runtimeSkillDir, { recursive: true, mode: 0o700 })
    } catch {
      // ignore fs permission edge cases
    }
  }

  private loadOrCreateToken(): string {
    try {
      if (fs.existsSync(this.tokenFilePath)) {
        const raw = fs.readFileSync(this.tokenFilePath, 'utf-8').trim()
        if (/^[a-f0-9]{48,128}$/i.test(raw)) {
          return raw
        }
      }
    } catch {
      // regenerate below
    }
    return this.writeNewToken()
  }

  private writeNewToken(): string {
    const next = crypto.randomBytes(32).toString('hex')
    try {
      this.ensureArkoHomeDirs()
      fs.writeFileSync(this.tokenFilePath, `${next}\n`, { encoding: 'utf-8', mode: 0o600 })
      if (process.platform !== 'win32') {
        fs.chmodSync(this.tokenFilePath, 0o600)
      }
    } catch {
      // keep in-memory token if disk write fails
    }
    return next
  }

  private resolveBundledFile(subPath: string): string | null {
    const relInResources = path.join('resources', subPath)
    const candidates = [
      path.join(process.cwd(), relInResources),
      path.join(process.resourcesPath || '', subPath),
      path.join(app.getAppPath(), relInResources),
      path.join(
        app.getAppPath().replace(/app\.asar([\\/]|$)/, 'app.asar.unpacked$1'),
        relInResources
      ),
      path.join(__dirname, '../../', relInResources)
    ]
    for (const c of candidates) {
      if (c && fs.existsSync(c) && fs.statSync(c).isFile()) {
        return c
      }
    }
    return null
  }

  public syncBundledRuntimeAssets(): void {
    try {
      this.ensureArkoHomeDirs()
      const srcCli = this.resolveBundledFile('cli/arko-cli.cjs')
      if (srcCli) {
        fs.copyFileSync(srcCli, this.runtimeCliScriptPath)
        if (process.platform !== 'win32') {
          fs.chmodSync(this.runtimeCliScriptPath, 0o755)
        }
      }

      const srcSkill = this.resolveBundledFile('skills/arko-browser/SKILL.md')
      if (srcSkill) {
        fs.copyFileSync(srcSkill, this.runtimeSkillFilePath)
      }

      // Record last known app launch metadata (kept across quits so CLI can auto-launch Arko)
      const lastAppFile = path.join(this.arkoHomeDir, 'last-app.json')
      const launchMeta = {
        isPackaged: app.isPackaged,
        execPath: process.execPath,
        appPath: app.getAppPath(),
        platform: process.platform,
        updatedAt: Date.now()
      }
      fs.writeFileSync(lastAppFile, `${JSON.stringify(launchMeta, null, 2)}\n`, {
        encoding: 'utf-8',
        mode: 0o600
      })
    } catch (err) {
      console.warn('[ExternalControlServer] Failed syncing runtime CLI/skill assets:', err)
    }
  }

  private getPreferredCliLauncherPath(): string {
    const home = os.homedir()
    if (process.platform === 'win32') {
      const localAppData = process.env.LOCALAPPDATA || path.join(home, 'AppData', 'Local')
      return path.join(localAppData, 'Microsoft', 'WindowsApps', 'arko.cmd')
    }
    return path.join(home, '.local', 'bin', 'arko')
  }

  private getAgentSkillTargetPath(): string {
    return path.join(os.homedir(), '.agents', 'skills', 'arko-browser', 'SKILL.md')
  }

  private isCliLauncherInstalled(): boolean {
    const p = this.getPreferredCliLauncherPath()
    try {
      if (!fs.existsSync(p)) return false
      const content = fs.readFileSync(p, 'utf-8')
      return content.includes(LAUNCHER_MARKER)
    } catch {
      return false
    }
  }

  private isSkillInstalled(): boolean {
    const p = this.getAgentSkillTargetPath()
    try {
      return fs.existsSync(p)
    } catch {
      return false
    }
  }

  public getToken(): string {
    return this.token
  }

  public getState(): ExternalControlState {
    const cliLauncherPath = this.getPreferredCliLauncherPath()
    const cliInstalled = this.isCliLauncherInstalled()
    const effectiveCliCmd = cliInstalled ? 'arko' : 'node'
    const effectiveMcpArgs = cliInstalled ? ['mcp'] : [this.runtimeCliScriptPath, 'mcp']

    return {
      enabled: this.enabled,
      running: Boolean(this.server && this.port),
      host: this.host,
      port: this.port,
      url: this.port ? `http://${this.host}:${this.port}` : null,
      mcpHttpUrl: this.port ? `http://${this.host}:${this.port}/v1/mcp` : null,
      endpointFile: this.endpointFilePath,
      cliInstalled,
      cliLauncherPath,
      cliScriptPath: this.runtimeCliScriptPath,
      skillInstalled: this.isSkillInstalled(),
      skillPath: this.getAgentSkillTargetPath(),
      mcpStdioCommand: effectiveCliCmd,
      mcpStdioArgs: effectiveMcpArgs,
      lastError: this.lastError
    }
  }

  private writeEndpointFile(): void {
    if (!this.port) return
    try {
      this.ensureArkoHomeDirs()
      const payload = {
        pid: process.pid,
        host: this.host,
        port: this.port,
        url: `http://${this.host}:${this.port}`,
        mcpHttpUrl: `http://${this.host}:${this.port}/v1/mcp`,
        token: this.token,
        version: app.getVersion(),
        isPackaged: app.isPackaged,
        execPath: process.execPath,
        appPath: app.getAppPath(),
        cliScriptPath: this.runtimeCliScriptPath,
        updatedAt: Date.now()
      }
      const tmp = `${this.endpointFilePath}.tmp`
      fs.writeFileSync(tmp, `${JSON.stringify(payload, null, 2)}\n`, {
        encoding: 'utf-8',
        mode: 0o600
      })
      if (process.platform !== 'win32') {
        fs.chmodSync(tmp, 0o600)
      }
      fs.renameSync(tmp, this.endpointFilePath)
    } catch (err) {
      console.warn('[ExternalControlServer] Failed writing endpoint file:', err)
    }
  }

  private clearEndpointFileIfOwned(): void {
    try {
      if (!fs.existsSync(this.endpointFilePath)) return
      const parsed = JSON.parse(fs.readFileSync(this.endpointFilePath, 'utf-8'))
      if (parsed?.pid === process.pid) {
        fs.unlinkSync(this.endpointFilePath)
      }
    } catch {
      // ignore
    }
  }

  public async start(): Promise<ExternalControlState> {
    if (!this.enabled) {
      await this.stop()
      return this.getState()
    }
    if (this.server && this.port) {
      this.writeEndpointFile()
      return this.getState()
    }

    this.syncBundledRuntimeAssets()
    this.lastError = undefined

    const preferredPort = Number(process.env.ARKO_CONTROL_PORT) || DEFAULT_CONTROL_PORT

    try {
      await this.listenOnPort(preferredPort)
    } catch (err: any) {
      if (err?.code === 'EADDRINUSE' && preferredPort !== 0) {
        try {
          await this.listenOnPort(0)
        } catch (fallbackErr: any) {
          this.lastError = fallbackErr?.message || String(fallbackErr)
        }
      } else {
        this.lastError = err?.message || String(err)
      }
    }

    if (this.port) {
      this.writeEndpointFile()
    }
    return this.getState()
  }

  private listenOnPort(portToTry: number): Promise<void> {
    return new Promise((resolve, reject) => {
      const srv = http.createServer((req, res) => {
        void this.handleRequest(req, res)
      })

      const onError = (err: Error): void => {
        srv.removeListener('listening', onListening)
        try {
          srv.close()
        } catch {
          // ignore
        }
        reject(err)
      }

      const onListening = (): void => {
        srv.removeListener('error', onError)
        const addr = srv.address()
        this.server = srv
        this.port = typeof addr === 'object' && addr ? addr.port : portToTry
        resolve()
      }

      srv.once('error', onError)
      srv.once('listening', onListening)
      srv.listen(portToTry, this.host)
    })
  }

  public async stop(): Promise<void> {
    this.clearEndpointFileIfOwned()
    const srv = this.server
    this.server = null
    this.port = null
    if (!srv) return
    await new Promise<void>((resolve) => {
      srv.close(() => resolve())
    })
  }

  public async setEnabled(enabled: boolean): Promise<ExternalControlState> {
    this.enabled = enabled
    if (enabled) {
      return await this.start()
    }
    await this.stop()
    return this.getState()
  }

  public async rotateToken(): Promise<ExternalControlState> {
    this.token = this.writeNewToken()
    if (this.server && this.port) {
      this.writeEndpointFile()
    }
    return this.getState()
  }

  public installCliAndSkill(): {
    ok: boolean
    state: ExternalControlState
    message?: string
    error?: string
  } {
    try {
      this.syncBundledRuntimeAssets()
      if (!fs.existsSync(this.runtimeCliScriptPath)) {
        return {
          ok: false,
          state: this.getState(),
          error: `CLI runtime script missing at ${this.runtimeCliScriptPath}`
        }
      }

      const launcherPath = this.getPreferredCliLauncherPath()
      fs.mkdirSync(path.dirname(launcherPath), { recursive: true })

      // Prevent clobbering an unrelated third-party binary named `arko`
      if (fs.existsSync(launcherPath)) {
        const existing = fs.readFileSync(launcherPath, 'utf-8')
        if (!existing.includes(LAUNCHER_MARKER)) {
          return {
            ok: false,
            state: this.getState(),
            error: `File already exists at ${launcherPath} and was not created by Arko.`
          }
        }
      }

      if (process.platform === 'win32') {
        const winLauncher = [
          '@echo off',
          `REM ${LAUNCHER_MARKER}`,
          'where node >nul 2>nul',
          'if %ERRORLEVEL% EQU 0 (',
          `  node "${this.runtimeCliScriptPath}" %*`,
          '  exit /b %ERRORLEVEL%',
          ')',
          `set ELECTRON_RUN_AS_NODE=1`,
          `"${process.execPath}" "${this.runtimeCliScriptPath}" %*`
        ].join('\r\n')
        fs.writeFileSync(launcherPath, `${winLauncher}\r\n`, 'utf-8')
      } else {
        const posixLauncher = [
          '#!/usr/bin/env sh',
          `# ${LAUNCHER_MARKER}`,
          `CLI_SCRIPT="${this.runtimeCliScriptPath}"`,
          'if command -v node >/dev/null 2>&1; then',
          '  exec node "$CLI_SCRIPT" "$@"',
          'fi',
          'for NODE_CANDIDATE in /opt/homebrew/bin/node /usr/local/bin/node; do',
          '  if [ -x "$NODE_CANDIDATE" ]; then',
          '    exec "$NODE_CANDIDATE" "$CLI_SCRIPT" "$@"',
          '  fi',
          'done',
          `if [ -x "${process.execPath}" ]; then`,
          `  ELECTRON_RUN_AS_NODE=1 exec "${process.execPath}" "$CLI_SCRIPT" "$@"`,
          'fi',
          'if [ -x "/Applications/Arko.app/Contents/MacOS/Arko" ]; then',
          '  ELECTRON_RUN_AS_NODE=1 exec "/Applications/Arko.app/Contents/MacOS/Arko" "$CLI_SCRIPT" "$@"',
          'fi',
          'echo "Error: Could not locate Node.js or Arko runtime for arko CLI." >&2',
          'exit 1'
        ].join('\n')
        fs.writeFileSync(launcherPath, `${posixLauncher}\n`, { encoding: 'utf-8', mode: 0o755 })
        fs.chmodSync(launcherPath, 0o755)
      }

      // Install Agent Skill into ~/.agents/skills/arko-browser/SKILL.md (and ~/.claude/skills if ~/.claude exists)
      if (fs.existsSync(this.runtimeSkillFilePath)) {
        const targetSkillFile = this.getAgentSkillTargetPath()
        fs.mkdirSync(path.dirname(targetSkillFile), { recursive: true })
        fs.copyFileSync(this.runtimeSkillFilePath, targetSkillFile)

        const claudeRoot = path.join(os.homedir(), '.claude')
        if (fs.existsSync(claudeRoot) && fs.statSync(claudeRoot).isDirectory()) {
          const claudeSkillDir = path.join(claudeRoot, 'skills', 'arko-browser')
          fs.mkdirSync(claudeSkillDir, { recursive: true })
          fs.copyFileSync(this.runtimeSkillFilePath, path.join(claudeSkillDir, 'SKILL.md'))
        }
      }

      return {
        ok: true,
        state: this.getState(),
        message: `Installed CLI at ${launcherPath}`
      }
    } catch (err: any) {
      return {
        ok: false,
        state: this.getState(),
        error: err?.message || String(err)
      }
    }
  }

  private sendJson(res: http.ServerResponse, statusCode: number, body: unknown): void {
    const data = JSON.stringify(body)
    res.writeHead(statusCode, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff'
    })
    res.end(data)
  }

  private readJsonBody(req: http.IncomingMessage): Promise<any> {
    return new Promise((resolve, reject) => {
      const chunks: Buffer[] = []
      let total = 0
      req.on('data', (chunk: Buffer) => {
        total += chunk.length
        if (total > MAX_BODY_BYTES) {
          req.destroy()
          reject(new Error('Payload too large'))
          return
        }
        chunks.push(chunk)
      })
      req.on('end', () => {
        const raw = Buffer.concat(chunks).toString('utf-8').trim()
        if (!raw) {
          resolve({})
          return
        }
        try {
          resolve(JSON.parse(raw))
        } catch {
          reject(new Error('Invalid JSON body'))
        }
      })
      req.on('error', reject)
    })
  }

  private verifyRequestSecurity(req: http.IncomingMessage, res: http.ServerResponse): boolean {
    // Block any browser-initiated cross-origin / fetch requests
    if (req.headers.origin || req.headers['sec-fetch-site']) {
      this.sendJson(res, 403, {
        ok: false,
        error: 'Forbidden: Browser cross-origin requests are not allowed.'
      })
      return false
    }

    // DNS rebinding protection: Host header must be loopback
    const hostHeader = String(req.headers.host || '').split(':')[0].toLowerCase()
    if (hostHeader && hostHeader !== '127.0.0.1' && hostHeader !== 'localhost') {
      this.sendJson(res, 403, { ok: false, error: 'Forbidden: Invalid Host header.' })
      return false
    }

    // Bearer token check
    const authHeader = String(req.headers.authorization || '').trim()
    const match = authHeader.match(/^Bearer\s+(.+)$/i)
    if (!match || !timingSafeMatch(this.token, match[1].trim())) {
      this.sendJson(res, 401, {
        ok: false,
        error: 'Unauthorized: Valid Bearer token required (see ~/.arko/control-endpoint.json).'
      })
      return false
    }

    return true
  }

  private async handleRequest(req: http.IncomingMessage, res: http.ServerResponse): Promise<void> {
    if (!this.verifyRequestSecurity(req, res)) return

    const urlObj = new URL(req.url || '/', `http://${this.host}:${this.port || DEFAULT_CONTROL_PORT}`)
    const pathname = urlObj.pathname

    const bm = this.getBrowserManager()
    if (!bm) {
      this.sendJson(res, 503, { ok: false, error: 'Arko BrowserManager is still initializing.' })
      return
    }

    try {
      if (req.method === 'GET' && pathname === '/v1/status') {
        this.sendJson(res, 200, {
          ok: true,
          pid: process.pid,
          version: app.getVersion(),
          host: this.host,
          port: this.port,
          ...bm.getExternalStatusSnapshot()
        })
        return
      }

      if (req.method === 'GET' && pathname === '/v1/tools') {
        this.sendJson(res, 200, {
          ok: true,
          tools: bm.getExternalControlTools()
        })
        return
      }

      if (req.method === 'POST' && pathname === '/v1/call') {
        const body = await this.readJsonBody(req)
        const name = String(body?.name || '').trim()
        const args = body?.arguments && typeof body.arguments === 'object' ? body.arguments : {}
        if (!name) {
          this.sendJson(res, 400, { ok: false, error: 'Missing tool `name`.' })
          return
        }
        const execRes = await bm.executeExternalTool(name, args)
        this.sendJson(res, 200, execRes)
        return
      }

      if (req.method === 'POST' && pathname === '/v1/mcp') {
        await this.handleMcpHttpJsonRpc(req, res, bm)
        return
      }

      this.sendJson(res, 404, { ok: false, error: `Unknown endpoint: ${req.method} ${pathname}` })
    } catch (err: any) {
      this.sendJson(res, 500, {
        ok: false,
        error: err?.message || 'Internal control server error'
      })
    }
  }

  private async handleMcpHttpJsonRpc(
    req: http.IncomingMessage,
    res: http.ServerResponse,
    bm: BrowserManager
  ): Promise<void> {
    const rpc = await this.readJsonBody(req)
    if (Array.isArray(rpc)) {
      const responses: unknown[] = []
      for (const item of rpc) {
        const out = await this.dispatchSingleMcpRpc(item, bm)
        if (out !== null) responses.push(out)
      }
      if (responses.length === 0) {
        res.writeHead(202).end()
      } else {
        this.sendJson(res, 200, responses)
      }
      return
    }

    const single = await this.dispatchSingleMcpRpc(rpc, bm)
    if (single === null) {
      res.writeHead(202).end()
    } else {
      this.sendJson(res, 200, single)
    }
  }

  private async dispatchSingleMcpRpc(
    msg: any,
    bm: BrowserManager
  ): Promise<Record<string, unknown> | null> {
    const method = String(msg?.method || '')
    const hasId = msg && Object.prototype.hasOwnProperty.call(msg, 'id') && msg.id !== undefined

    // Notifications do not expect a JSON-RPC response object
    if (!hasId) {
      return null
    }

    const id = msg.id

    if (method === 'initialize') {
      const clientProto =
        typeof msg?.params?.protocolVersion === 'string'
          ? msg.params.protocolVersion
          : '2024-11-05'
      return {
        jsonrpc: '2.0',
        id,
        result: {
          protocolVersion: clientProto,
          capabilities: {
            tools: {}
          },
          serverInfo: {
            name: 'arko-browser',
            version: app.getVersion()
          }
        }
      }
    }

    if (method === 'ping') {
      return { jsonrpc: '2.0', id, result: {} }
    }

    if (method === 'tools/list') {
      const tools = bm.getExternalControlTools().map((t) => ({
        name: t.name,
        description: t.description,
        inputSchema: t.parameters
      }))
      return {
        jsonrpc: '2.0',
        id,
        result: { tools }
      }
    }

    if (method === 'tools/call') {
      const name = String(msg?.params?.name || '').trim()
      const args =
        msg?.params?.arguments && typeof msg.params.arguments === 'object'
          ? msg.params.arguments
          : {}
      if (!name) {
        return {
          jsonrpc: '2.0',
          id,
          error: { code: -32602, message: 'Missing tool name in tools/call' }
        }
      }
      const execRes = await bm.executeExternalTool(name, args)
      const content: Array<Record<string, unknown>> = [
        {
          type: 'text',
          text: execRes.output || execRes.summary || (execRes.ok ? 'OK' : 'Tool failed')
        }
      ]
      const parsedImg = parseImageDataUrl(execRes.imageDataUrl)
      if (parsedImg) {
        content.push({
          type: 'image',
          data: parsedImg.data,
          mimeType: parsedImg.mimeType
        })
      }
      return {
        jsonrpc: '2.0',
        id,
        result: {
          content,
          isError: !execRes.ok
        }
      }
    }

    return {
      jsonrpc: '2.0',
      id,
      error: {
        code: -32601,
        message: `Method not found: ${method}`
      }
    }
  }
}
