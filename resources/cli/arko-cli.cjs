#!/usr/bin/env node
'use strict'

const { spawn, spawnSync } = require('child_process')
const fs = require('fs')
const http = require('http')
const os = require('os')
const path = require('path')

const ARKO_HOME = process.env.ARKO_HOME || path.join(os.homedir(), '.arko')
const ENDPOINT_FILE =
  process.env.ARKO_ENDPOINT_FILE || path.join(ARKO_HOME, 'control-endpoint.json')
const LAST_APP_FILE = path.join(ARKO_HOME, 'last-app.json')
const LAUNCHER_MARKER = 'arko-managed-cli-launcher'

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms))
}

function readJsonSafe(filePath) {
  try {
    if (!fs.existsSync(filePath)) return null
    return JSON.parse(fs.readFileSync(filePath, 'utf-8'))
  } catch {
    return null
  }
}

function httpRequestJson(endpoint, method, routePath, bodyObj, timeoutMs = 20000) {
  return new Promise((resolve, reject) => {
    const payload = bodyObj !== undefined ? Buffer.from(JSON.stringify(bodyObj), 'utf-8') : null
    const useUnixSocket =
      typeof endpoint.socketPath === 'string' &&
      endpoint.socketPath.length > 0 &&
      fs.existsSync(endpoint.socketPath)
    const transportOpts = useUnixSocket
      ? { socketPath: endpoint.socketPath }
      : {
          hostname: endpoint.host || '127.0.0.1',
          port: Number(endpoint.port)
        }
    const req = http.request(
      {
        ...transportOpts,
        path: routePath,
        method,
        timeout: timeoutMs,
        headers: {
          Authorization: `Bearer ${endpoint.token}`,
          Accept: 'application/json',
          ...(payload
            ? {
                'Content-Type': 'application/json; charset=utf-8',
                'Content-Length': payload.length
              }
            : {})
        }
      },
      (res) => {
        const chunks = []
        res.on('data', (chunk) => chunks.push(chunk))
        res.on('end', () => {
          const raw = Buffer.concat(chunks).toString('utf-8').trim()
          if (res.statusCode === 202 || !raw) {
            resolve({ statusCode: res.statusCode || 200, data: null })
            return
          }
          try {
            resolve({ statusCode: res.statusCode || 200, data: JSON.parse(raw) })
          } catch {
            reject(new Error(`Non-JSON response (${res.statusCode}): ${raw.slice(0, 240)}`))
          }
        })
      }
    )

    req.on('timeout', () => {
      req.destroy(new Error(`Request timed out after ${timeoutMs}ms`))
    })
    req.on('error', reject)

    if (payload) req.write(payload)
    req.end()
  })
}

async function probeLiveEndpoint() {
  const ep = readJsonSafe(ENDPOINT_FILE)
  if (!ep || !ep.token || (!ep.socketPath && !ep.port)) return null
  try {
    const res = await httpRequestJson(ep, 'GET', '/v1/status', undefined, 2200)
    if (res.statusCode === 200 && res.data && res.data.ok) {
      return { endpoint: ep, status: res.data }
    }
  } catch {
    // stale or unreachable endpoint
  }
  return null
}

function trySpawnArkoBrowser() {
  const platform = process.platform
  if (platform === 'darwin') {
    const appCandidates = [
      '/Applications/Arko.app',
      path.join(os.homedir(), 'Applications', 'Arko.app')
    ]
    for (const appBundle of appCandidates) {
      if (fs.existsSync(appBundle)) {
        const child = spawn('open', ['-g', '-a', appBundle], {
          detached: true,
          stdio: 'ignore'
        })
        child.unref()
        return true
      }
    }
  }

  const lastApp = readJsonSafe(LAST_APP_FILE)
  if (lastApp && lastApp.execPath && fs.existsSync(lastApp.execPath)) {
    const args = lastApp.isPackaged ? [] : lastApp.appPath ? [lastApp.appPath] : []
    const env = { ...process.env }
    delete env.ELECTRON_RUN_AS_NODE
    const child = spawn(lastApp.execPath, args, {
      detached: true,
      stdio: 'ignore',
      env
    })
    child.unref()
    return true
  }

  return false
}

async function ensureConnected(allowAutoLaunch = true) {
  const live = await probeLiveEndpoint()
  if (live) return live

  if (allowAutoLaunch && trySpawnArkoBrowser()) {
    const deadline = Date.now() + 14000
    while (Date.now() < deadline) {
      await sleep(350)
      const polled = await probeLiveEndpoint()
      if (polled) return polled
    }
  }

  throw new Error(
    'Arko Browser is not running or External AI Control is disabled.\n' +
      'Start Arko Browser (or enable External Control in Arko Settings -> Connect Tools).'
  )
}

// Tools that may suspend on the in-app approval card. Arko's default approval timeout is
// 60s, so these calls must wait longer than that or the CLI would give up while the user
// is still deciding.
const APPROVAL_AWARE_TOOLS = new Set([
  'interact_with_page',
  'agent.act',
  'evaluate_page_script',
  'page.eval',
  'open_or_navigate_tab',
  'tabs.open',
  'manage_tabs',
  'manage_bookmarks',
  'control_browser_view',
  'run_shadow_task',
  'shadow.run'
])
const APPROVAL_AWARE_TIMEOUT_MS = 120000

function timeoutForTool(name, explicit) {
  const base = typeof explicit === 'number' && explicit > 0 ? explicit : 35000
  // An explicit caller timeout must never cut an approval wait short.
  return APPROVAL_AWARE_TOOLS.has(String(name)) ? Math.max(base, APPROVAL_AWARE_TIMEOUT_MS) : base
}

async function callTool(name, args, opts = {}) {
  const { endpoint } = await ensureConnected(opts.allowAutoLaunch !== false)
  const res = await httpRequestJson(
    endpoint,
    'POST',
    '/v1/call',
    { name, arguments: args || {} },
    timeoutForTool(name, opts.timeoutMs)
  )
  if (res.statusCode >= 400 || !res.data) {
    throw new Error(
      (res.data && res.data.error) || `Control server HTTP error (${res.statusCode})`
    )
  }
  return res.data
}

function parseCliArgs(argv) {
  const positionals = []
  const flags = {}

  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]
    if (arg === '--') {
      positionals.push(...argv.slice(i + 1))
      break
    }
    if (arg.startsWith('--')) {
      const eqIdx = arg.indexOf('=')
      if (eqIdx !== -1) {
        flags[arg.slice(2, eqIdx)] = arg.slice(eqIdx + 1)
      } else {
        const key = arg.slice(2)
        const next = argv[i + 1]
        if (
          next !== undefined &&
          !next.startsWith('-') &&
          ![
            'json',
            'enter',
            'append',
            'double',
            'uncheck',
            'no-launch',
            'help'
          ].includes(key)
        ) {
          flags[key] = next
          i++
        } else {
          flags[key] = true
        }
      }
      continue
    }
    if (arg === '-o' && argv[i + 1] !== undefined) {
      flags.out = argv[++i]
      continue
    }
    if (arg === '-h') {
      flags.help = true
      continue
    }
    positionals.push(arg)
  }

  return { positionals, flags }
}

function readStdinAll() {
  return new Promise((resolve, reject) => {
    const chunks = []
    process.stdin.on('data', (c) => chunks.push(c))
    process.stdin.on('end', () => resolve(Buffer.concat(chunks).toString('utf-8')))
    process.stdin.on('error', reject)
  })
}

function printResult(result, asJson) {
  if (asJson) {
    process.stdout.write(`${JSON.stringify(result, null, 2)}\n`)
  } else {
    const text = result.output || result.summary || (result.ok ? 'OK' : 'Failed')
    process.stdout.write(`${text}\n`)
  }
  if (!result.ok) {
    process.exitCode = 1
  }
}

function printHelp() {
  const help = `Arko Browser CLI — Control live Arko tabs, Spaces, Split View, and DOM for AI Agents

Usage:
  arko <command> [arguments] [options]

Core Commands:
  status [--json]                          Show Arko connection status, active Space, and active tab
  spaces                                   List all Arko Spaces (Profiles) and tab counts
  space switch <id-or-name>                Switch active Space
  tabs [--json]                            List open tabs in the active Space
  open <url-or-query> [--target <mode>]    Open URL or search (new-tab | current-tab | split-right | background-tab)
  inspect [--filter <kw>] [--scope full]   Scan interactive page elements [e1]..[e95] (supports --tab <id>)
  click <ref> [--double] [--tab <id>]      Click interactive element ref (e.g. e3) from inspect
  fill <ref> <text> [--enter] [--append]   Fill input/textarea/editor ref; --enter submits after typing
  select <ref> <option> [--tab <id>]       Select <select> option by value or visible label
  check <ref> [--uncheck] [--tab <id>]     Check/uncheck checkbox, radio, or switch
  hover <ref> [--tab <id>]                 Hover element to reveal menus/tooltips
  press <key> [--ref <ref>] [--tab <id>]   Send native key press (Enter, Escape, Tab, ArrowDown, etc.)
  scroll [down|up|top|bottom] [--ref <id>] Scroll viewport or scrollable container
  wait [text-or-selector] [--ms <ms>]      Wait for text/CSS selector or fixed delay (200..8000ms)
  read [tabId] [--tab <id>]                Extract clean Markdown article, headings, and selection
  extract <links|tables|forms|selector>    Extract structured page data (--selector <css>, --filter <kw>)
  eval <js-expr | -> [--tab <id>]          Evaluate JS expression in target tab ("-" reads from stdin)
  console [tabId] [--tab <id>]             Read captured console.error/warn and HTTP 4xx/5xx logs
  screenshot [-o <file.jpg>] [--tab <id>]  Save live tab screenshot to disk and print file path
  tab <action> [--tab <id>] [--match <q>]  Manage tabs: switch|close|close_others|clear_unpinned|reopen_closed|
                                           duplicate|pin|unpin|favorite|mute|group|organize_ai
  view <action> [--tab <id>]               Control view: go_back|go_forward|reload|open_split|close_split|
                                           swap_split|zoom_in|zoom_out|zoom_reset|find_in_page|clear_find
  connected <toolId> [query]               Read logged-in app context (github, gmail, google-calendar, linear, notion...)
  history <query>                          Search local browsing history
  bookmarks [list|add|remove] [query/url]  List, add, or remove bookmarks
  tools [--json]                           List all raw JSON-Schema tool definitions
  call <tool_name> ['{"arg":1}']           Invoke any tool directly with JSON arguments
  policy [--json]                          Show the external-agent permission policy and pending approvals
  audit [--limit <n>] [--json]              Show the external-agent audit trail (what agents did, how it resolved)
  install                                  Install 'arko' launcher into ~/.local/bin and Agent Skill
  agent-setup [claude|codex|all] [--run]   Print (or run) MCP registration for Claude Code / Codex
  mcp                                      Run stdio Model Context Protocol (MCP) server bridge

Global Options:
  --tab <tabId>      Target a specific tab ID (defaults to active web tab or Split View web pane)
  --json             Print raw JSON execution result
  --no-launch        Do not auto-launch Arko Browser if it is not running
`
  process.stdout.write(help)
}

function installCliLocally() {
  const home = os.homedir()
  const binDir = path.join(ARKO_HOME, 'bin')
  const runtimeCli = path.join(binDir, 'arko-cli.cjs')
  fs.mkdirSync(binDir, { recursive: true, mode: 0o700 })

  const selfPath = path.resolve(__filename)
  if (selfPath !== path.resolve(runtimeCli)) {
    fs.copyFileSync(selfPath, runtimeCli)
    if (process.platform !== 'win32') fs.chmodSync(runtimeCli, 0o755)
  }

  const launcherPath =
    process.platform === 'win32'
      ? path.join(
          process.env.LOCALAPPDATA || path.join(home, 'AppData', 'Local'),
          'Microsoft',
          'WindowsApps',
          'arko.cmd'
        )
      : path.join(home, '.local', 'bin', 'arko')

  fs.mkdirSync(path.dirname(launcherPath), { recursive: true })
  if (fs.existsSync(launcherPath)) {
    const existing = fs.readFileSync(launcherPath, 'utf-8')
    if (!existing.includes(LAUNCHER_MARKER)) {
      throw new Error(`Refusing to overwrite non-Arko binary at ${launcherPath}`)
    }
  }

  if (process.platform === 'win32') {
    const cmd = [
      '@echo off',
      `REM ${LAUNCHER_MARKER}`,
      'where node >nul 2>nul',
      'if %ERRORLEVEL% EQU 0 (',
      `  node "${runtimeCli}" %*`,
      '  exit /b %ERRORLEVEL%',
      ')',
      `if exist "${process.execPath}" (`,
      `  "${process.execPath}" "${runtimeCli}" %*`,
      '  exit /b %ERRORLEVEL%',
      ')',
      'echo Error: Node.js runtime not found. 1>&2',
      'exit /b 1'
    ].join('\r\n')
    fs.writeFileSync(launcherPath, `${cmd}\r\n`, 'utf-8')
  } else {
    const sh = [
      '#!/usr/bin/env sh',
      `# ${LAUNCHER_MARKER}`,
      `CLI_SCRIPT="${runtimeCli}"`,
      'if command -v node >/dev/null 2>&1; then',
      '  exec node "$CLI_SCRIPT" "$@"',
      'fi',
      `if [ -x "${process.execPath}" ]; then`,
      `  exec "${process.execPath}" "$CLI_SCRIPT" "$@"`,
      'fi',
      'for NODE_CANDIDATE in /opt/homebrew/bin/node /usr/local/bin/node; do',
      '  if [ -x "$NODE_CANDIDATE" ]; then',
      '    exec "$NODE_CANDIDATE" "$CLI_SCRIPT" "$@"',
      '  fi',
      'done',
      'echo "Error: Could not locate Node.js runtime for arko CLI." >&2',
      'exit 1'
    ].join('\n')
    fs.writeFileSync(launcherPath, `${sh}\n`, { encoding: 'utf-8', mode: 0o755 })
    fs.chmodSync(launcherPath, 0o755)
  }

  // Copy bundled SKILL.md if available nearby
  const skillCandidates = [
    path.join(path.dirname(selfPath), '..', 'skills', 'arko-browser', 'SKILL.md'),
    path.join(ARKO_HOME, 'skills', 'arko-browser', 'SKILL.md')
  ]
  const srcSkill = skillCandidates.find((p) => fs.existsSync(p))
  let installedSkillPath = null
  if (srcSkill) {
    installedSkillPath = path.join(home, '.agents', 'skills', 'arko-browser', 'SKILL.md')
    fs.mkdirSync(path.dirname(installedSkillPath), { recursive: true })
    fs.copyFileSync(srcSkill, installedSkillPath)

    const claudeDir = path.join(home, '.claude')
    if (fs.existsSync(claudeDir)) {
      const claudeSkill = path.join(claudeDir, 'skills', 'arko-browser', 'SKILL.md')
      fs.mkdirSync(path.dirname(claudeSkill), { recursive: true })
      fs.copyFileSync(srcSkill, claudeSkill)
    }
  }

  process.stdout.write(
    `Installed CLI launcher: ${launcherPath}\n` +
      (installedSkillPath ? `Installed Agent Skill: ${installedSkillPath}\n` : '')
  )
}

// Minimal fallback tool schemas when MCP client initializes before Arko window is opened
const OFFLINE_FALLBACK_MCP_TOOLS = [
  {
    name: 'list_open_tabs',
    description: 'List all open tabs in the active Arko Space.',
    inputSchema: { type: 'object', properties: {} }
  },
  {
    name: 'open_or_navigate_tab',
    description: 'Open a URL or search query in Arko Browser.',
    inputSchema: {
      type: 'object',
      properties: {
        urlOrQuery: { type: 'string' },
        target: {
          type: 'string',
          enum: ['new-tab', 'current-tab', 'split-right', 'background-tab']
        },
        tabId: { type: 'string' }
      },
      required: ['urlOrQuery']
    }
  },
  {
    name: 'inspect_page_elements',
    description: 'Scan interactive elements [e1]..[e95] on the webpage.',
    inputSchema: {
      type: 'object',
      properties: {
        tabId: { type: 'string' },
        filter: { type: 'string' },
        scope: { type: 'string', enum: ['viewport', 'full'] }
      }
    }
  },
  {
    name: 'interact_with_page',
    description:
      'Interact with webpage elements by ref (click, double_click, hover, fill, select, check, press_key, scroll, wait).',
    inputSchema: {
      type: 'object',
      properties: {
        action: {
          type: 'string',
          enum: [
            'click',
            'double_click',
            'hover',
            'fill',
            'select',
            'check',
            'press_key',
            'scroll',
            'wait'
          ]
        },
        ref: { type: 'string' },
        value: { type: 'string' },
        pressEnter: { type: 'boolean' },
        clearFirst: { type: 'boolean' },
        checked: { type: 'boolean' },
        key: { type: 'string' },
        scrollDirection: { type: 'string', enum: ['down', 'up', 'top', 'bottom'] },
        waitMs: { type: 'number' },
        tabId: { type: 'string' }
      },
      required: ['action']
    }
  },
  {
    name: 'read_tab_content',
    description: 'Extract clean Markdown content and headings from a tab.',
    inputSchema: { type: 'object', properties: { tabId: { type: 'string' } } }
  },
  {
    name: 'capture_page_screenshot',
    description: 'Capture live viewport screenshot of the target webpage tab.',
    inputSchema: { type: 'object', properties: { tabId: { type: 'string' } } }
  },
  {
    name: 'read_browser_console',
    description: 'Read console.error/warn and HTTP 4xx/5xx logs from the target tab.',
    inputSchema: { type: 'object', properties: { tabId: { type: 'string' } } }
  },
  {
    name: 'evaluate_page_script',
    description: 'Evaluate a JavaScript expression inside the target webpage tab.',
    inputSchema: {
      type: 'object',
      properties: {
        expression: { type: 'string' },
        tabId: { type: 'string' }
      },
      required: ['expression']
    }
  },
  {
    name: 'get_agent_permission_policy',
    description:
      'Read the external-agent permission policy (ask | readOnly | allowAll), scoped always-allow grants, and pending approval requests.',
    inputSchema: { type: 'object', properties: {} }
  },
  {
    name: 'read_agent_audit_log',
    description:
      'Read the audit trail of external-agent actions and how each was resolved (allow, approved, denied, timeout, blocked).',
    inputSchema: { type: 'object', properties: { limit: { type: 'number' } } }
  }
]

async function handleMcpJsonRpcMessage(msg, allowAutoLaunch) {
  const hasId = msg && Object.prototype.hasOwnProperty.call(msg, 'id') && msg.id !== undefined
  if (!hasId) return null

  const method = String(msg.method || '')
  const id = msg.id

  if (method === 'initialize') {
    const live = await probeLiveEndpoint()
    const clientProto =
      msg.params && typeof msg.params.protocolVersion === 'string'
        ? msg.params.protocolVersion
        : '2024-11-05'
    return {
      jsonrpc: '2.0',
      id,
      result: {
        protocolVersion: clientProto,
        capabilities: { tools: {} },
        serverInfo: {
          name: 'arko-browser',
          version: (live && live.status && live.status.version) || '0.6.1'
        }
      }
    }
  }

  if (method === 'ping') {
    return { jsonrpc: '2.0', id, result: {} }
  }

  if (method === 'tools/list') {
    const live = await probeLiveEndpoint()
    if (live) {
      const res = await httpRequestJson(live.endpoint, 'POST', '/v1/mcp', msg, 10000)
      if (res.data) return res.data
    }
    return {
      jsonrpc: '2.0',
      id,
      result: { tools: OFFLINE_FALLBACK_MCP_TOOLS }
    }
  }

  // For tools/call and any other RPCs, connect (and auto-launch Arko if needed)
  try {
    const { endpoint } = await ensureConnected(allowAutoLaunch)
    const toolName = msg && msg.params ? msg.params.name : undefined
    const res = await httpRequestJson(endpoint, 'POST', '/v1/mcp', msg, timeoutForTool(toolName, 40000))
    if (res.data) return res.data
    return null
  } catch (err) {
    return {
      jsonrpc: '2.0',
      id,
      result: {
        content: [{ type: 'text', text: err.message || String(err) }],
        isError: true
      }
    }
  }
}

function runMcpStdioBridge(allowAutoLaunch) {
  let framingMode = null // 'newline' | 'content-length'
  let rawBuffer = Buffer.alloc(0)

  const writeResponse = (obj) => {
    if (!obj) return
    const json = JSON.stringify(obj)
    if (framingMode === 'content-length') {
      const byteLen = Buffer.byteLength(json, 'utf-8')
      process.stdout.write(`Content-Length: ${byteLen}\r\n\r\n${json}`)
    } else {
      process.stdout.write(`${json}\n`)
    }
  }

  const dispatchParsed = async (parsed) => {
    try {
      if (Array.isArray(parsed)) {
        const out = []
        for (const item of parsed) {
          const r = await handleMcpJsonRpcMessage(item, allowAutoLaunch)
          if (r) out.push(r)
        }
        if (out.length > 0) writeResponse(out)
      } else {
        const r = await handleMcpJsonRpcMessage(parsed, allowAutoLaunch)
        if (r) writeResponse(r)
      }
    } catch (err) {
      if (parsed && parsed.id !== undefined) {
        writeResponse({
          jsonrpc: '2.0',
          id: parsed.id,
          error: { code: -32603, message: err.message || String(err) }
        })
      }
    }
  }

  const drainBuffer = () => {
    while (rawBuffer.length > 0) {
      if (!framingMode) {
        const preview = rawBuffer.toString('utf-8', 0, Math.min(rawBuffer.length, 32)).trimStart()
        if (!preview) return
        framingMode = /^content-length:/i.test(preview) ? 'content-length' : 'newline'
      }

      if (framingMode === 'content-length') {
        const sepIdx = rawBuffer.indexOf('\r\n\r\n')
        if (sepIdx === -1) return
        const headerStr = rawBuffer.toString('utf-8', 0, sepIdx)
        const m = headerStr.match(/Content-Length:\s*(\d+)/i)
        if (!m) {
          rawBuffer = rawBuffer.subarray(sepIdx + 4)
          continue
        }
        const len = Number(m[1])
        const bodyStart = sepIdx + 4
        if (rawBuffer.length < bodyStart + len) return
        const bodyStr = rawBuffer.toString('utf-8', bodyStart, bodyStart + len)
        rawBuffer = rawBuffer.subarray(bodyStart + len)
        try {
          void dispatchParsed(JSON.parse(bodyStr))
        } catch {
          // ignore malformed frame
        }
      } else {
        const nlIdx = rawBuffer.indexOf('\n')
        if (nlIdx === -1) return
        const line = rawBuffer.toString('utf-8', 0, nlIdx).trim()
        rawBuffer = rawBuffer.subarray(nlIdx + 1)
        if (!line) continue
        try {
          void dispatchParsed(JSON.parse(line))
        } catch {
          // ignore malformed line
        }
      }
    }
  }

  process.stdin.on('data', (chunk) => {
    rawBuffer = Buffer.concat([rawBuffer, chunk])
    drainBuffer()
  })
  process.stdin.resume()
}

function shellQuote(value) {
  return /^[w@%+=:,./-]+$/.test(value) ? value : `'${String(value).replace(/'/g, "'\\''")}'`
}

function resolveMcpLauncher() {
  const home = os.homedir()
  const launcherPath =
    process.platform === 'win32'
      ? path.join(
          process.env.LOCALAPPDATA || path.join(home, 'AppData', 'Local'),
          'Microsoft',
          'WindowsApps',
          'arko.cmd'
        )
      : path.join(home, '.local', 'bin', 'arko')

  if (fs.existsSync(launcherPath)) {
    return { command: launcherPath, args: ['mcp'] }
  }
  // Fall back to this script so the printed command always works.
  return { command: process.execPath, args: [path.resolve(__filename), 'mcp'] }
}

function buildAgentSetupPlan() {
  const { command, args } = resolveMcpLauncher()
  const serverArgv = [command, ...args]
  const serverShell = serverArgv.map(shellQuote).join(' ')
  return {
    claude: {
      label: 'Claude Code',
      bin: 'claude',
      argv: ['mcp', 'add', '--scope', 'user', 'arko', '--', ...serverArgv],
      shell: `claude mcp add --scope user arko -- ${serverShell}`,
      verify: 'claude mcp list'
    },
    codex: {
      label: 'Codex',
      bin: 'codex',
      argv: ['mcp', 'add', 'arko', '--', ...serverArgv],
      shell: `codex mcp add arko -- ${serverShell}`,
      verify: 'codex mcp list'
    }
  }
}

function runAgentSetup(positionals, flags) {
  const which = (positionals[1] || flags.agent || 'all').toString().toLowerCase()
  if (!['claude', 'codex', 'all'].includes(which)) {
    throw new Error('Usage: arko agent-setup [claude|codex|all] [--run]')
  }
  const plan = buildAgentSetupPlan()
  const targets = which === 'all' ? ['claude', 'codex'] : [which]
  const shouldRun = Boolean(flags.run)
  const lines = []

  for (const key of targets) {
    const entry = plan[key]
    lines.push(`${entry.label}:`)
    lines.push(`  ${entry.shell}`)
    if (!shouldRun) {
      lines.push(`  verify with: ${entry.verify}`)
      continue
    }
    const probe = spawnSync(entry.bin, ['--version'], { stdio: 'ignore' })
    if (probe.error) {
      lines.push(`  skipped: ${entry.bin} not found on PATH — run the command above yourself`)
      continue
    }
    const res = spawnSync(entry.bin, entry.argv, { stdio: 'pipe', encoding: 'utf-8' })
    if (res.status === 0) {
      lines.push('  registered (already present is fine — re-run after removing it to update)')
      lines.push(`  verify with: ${entry.verify}`)
    } else {
      const errText = (res.stderr || res.stdout || '').trim().split('\n').slice(-3).join(' | ')
      lines.push(`  failed (exit ${res.status}): ${errText || 'no output'}`)
    }
  }

  process.stdout.write(lines.join('\n') + '\n')
}

async function main() {
  const { positionals, flags } = parseCliArgs(process.argv.slice(2))
  const cmd = (positionals[0] || '').toLowerCase()
  const allowAutoLaunch = !flags['no-launch']
  const asJson = Boolean(flags.json)

  if (!cmd || cmd === 'help' || (flags.help && cmd !== 'mcp')) {
    printHelp()
    return
  }

  if (cmd === 'mcp') {
    runMcpStdioBridge(allowAutoLaunch)
    return
  }

  if (cmd === 'install') {
    installCliLocally()
    return
  }

  if (cmd === 'agent-setup' || cmd === 'agent') {
    runAgentSetup(positionals, flags)
    return
  }

  if (cmd === 'policy') {
    const res = await callTool('get_agent_permission_policy', {}, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'audit') {
    const res = await callTool(
      'read_agent_audit_log',
      { limit: flags.limit !== undefined ? Number(flags.limit) : 50 },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'status') {
    const { status, endpoint } = await ensureConnected(allowAutoLaunch)
    if (asJson) {
      process.stdout.write(`${JSON.stringify(status, null, 2)}\n`)
      return
    }
    const prof = status.activeProfile
      ? `${status.activeProfile.emoji} ${status.activeProfile.name} (${status.activeProfile.id})`
      : status.activeProfileId
    const activeTab = status.activeTab
      ? `[${status.activeTab.id}] ${status.activeTab.title} (${status.activeTab.url})`
      : 'None'
    const endpointDisplay = endpoint.socketPath
      ? `unix://${endpoint.socketPath}`
      : `http://${endpoint.host}:${endpoint.port}`
    process.stdout.write(
      [
        `Arko Browser v${status.version} (PID ${status.pid})`,
        `Control Endpoint: ${endpointDisplay}`,
        `Active Space:     ${prof}`,
        `Open Tabs:        ${status.tabCount}`,
        `Active Tab:       ${activeTab}`,
        `Split View:       ${status.splitView && status.splitView.enabled ? `Enabled (${status.splitView.leftTabId} | ${status.splitView.rightTabId})` : 'Off'}`
      ].join('\n') + '\n'
    )
    return
  }

  if (cmd === 'tools') {
    const { endpoint } = await ensureConnected(allowAutoLaunch)
    const res = await httpRequestJson(endpoint, 'GET', '/v1/tools')
    if (asJson) {
      process.stdout.write(`${JSON.stringify(res.data, null, 2)}\n`)
    } else {
      const list = (res.data && res.data.tools) || []
      for (const t of list) {
        process.stdout.write(`- ${t.name}: ${t.description}\n`)
      }
    }
    return
  }

  if (cmd === 'spaces' || cmd === 'space') {
    const sub = (positionals[1] || 'list').toLowerCase()
    if (sub === 'switch' || (cmd === 'space' && sub !== 'list')) {
      const targetSpace = sub === 'switch' ? positionals.slice(2).join(' ') : positionals.slice(1).join(' ')
      const res = await callTool(
        'manage_spaces',
        { action: 'switch', space: targetSpace },
        { allowAutoLaunch }
      )
      printResult(res, asJson)
      return
    }
    const res = await callTool('manage_spaces', { action: 'list' }, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'tabs') {
    const res = await callTool('list_open_tabs', {}, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'open' || cmd === 'goto' || cmd === 'navigate') {
    const urlOrQuery = positionals.slice(1).join(' ').trim()
    if (!urlOrQuery) {
      throw new Error('Usage: arko open <url-or-query> [--target new-tab|current-tab|split-right|background-tab]')
    }
    const res = await callTool(
      'open_or_navigate_tab',
      {
        urlOrQuery,
        target: typeof flags.target === 'string' ? flags.target : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'inspect' || cmd === 'elements' || cmd === 'snapshot') {
    const res = await callTool(
      'inspect_page_elements',
      {
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined,
        filter:
          typeof flags.filter === 'string'
            ? flags.filter
            : positionals[1]
              ? positionals.slice(1).join(' ')
              : undefined,
        scope: flags.scope === 'full' ? 'full' : 'viewport'
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'click' || cmd === 'dblclick') {
    const ref = positionals[1] || flags.ref
    if (!ref) throw new Error('Usage: arko click <ref> [--double] [--tab <tabId>]')
    const res = await callTool(
      'interact_with_page',
      {
        action: cmd === 'dblclick' || flags.double ? 'double_click' : 'click',
        ref: String(ref),
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'fill' || cmd === 'type') {
    const ref = positionals[1] || flags.ref
    const value = positionals.slice(2).join(' ') || (typeof flags.value === 'string' ? flags.value : '')
    if (!ref) throw new Error('Usage: arko fill <ref> <text> [--enter] [--append] [--tab <tabId>]')
    const res = await callTool(
      'interact_with_page',
      {
        action: 'fill',
        ref: String(ref),
        value,
        pressEnter: Boolean(flags.enter),
        clearFirst: !flags.append,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'select') {
    const ref = positionals[1] || flags.ref
    const value = positionals.slice(2).join(' ') || (typeof flags.value === 'string' ? flags.value : '')
    if (!ref) throw new Error('Usage: arko select <ref> <option> [--tab <tabId>]')
    const res = await callTool(
      'interact_with_page',
      {
        action: 'select',
        ref: String(ref),
        value,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'check') {
    const ref = positionals[1] || flags.ref
    if (!ref) throw new Error('Usage: arko check <ref> [--uncheck] [--tab <tabId>]')
    const res = await callTool(
      'interact_with_page',
      {
        action: 'check',
        ref: String(ref),
        checked: flags.uncheck ? false : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'hover') {
    const ref = positionals[1] || flags.ref
    if (!ref) throw new Error('Usage: arko hover <ref> [--tab <tabId>]')
    const res = await callTool(
      'interact_with_page',
      {
        action: 'hover',
        ref: String(ref),
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'press' || cmd === 'key') {
    const key = positionals[1] || (typeof flags.key === 'string' ? flags.key : 'Enter')
    const res = await callTool(
      'interact_with_page',
      {
        action: 'press_key',
        key,
        ref: typeof flags.ref === 'string' ? flags.ref : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'scroll') {
    const dir = positionals[1] || (typeof flags.dir === 'string' ? flags.dir : 'down')
    const res = await callTool(
      'interact_with_page',
      {
        action: 'scroll',
        scrollDirection: dir,
        ref: typeof flags.ref === 'string' ? flags.ref : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'wait') {
    const value = positionals.slice(1).join(' ').trim() || undefined
    const waitMs = flags.ms !== undefined ? Number(flags.ms) : undefined
    const res = await callTool(
      'interact_with_page',
      {
        action: 'wait',
        value,
        waitMs,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'act') {
    const action = positionals[1]
    if (!action) {
      throw new Error('Usage: arko act <click|double_click|hover|fill|select|check|press_key|scroll|wait> [ref] [value]')
    }
    const res = await callTool(
      'interact_with_page',
      {
        action,
        ref: positionals[2] || (typeof flags.ref === 'string' ? flags.ref : undefined),
        value:
          positionals.slice(3).join(' ') ||
          (typeof flags.value === 'string' ? flags.value : undefined),
        pressEnter: Boolean(flags.enter),
        clearFirst: !flags.append,
        checked: flags.uncheck ? false : undefined,
        key: typeof flags.key === 'string' ? flags.key : undefined,
        scrollDirection: typeof flags.dir === 'string' ? flags.dir : undefined,
        waitMs: flags.ms !== undefined ? Number(flags.ms) : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'read') {
    const tabId = positionals[1] || (typeof flags.tab === 'string' ? flags.tab : undefined)
    const res = await callTool('read_tab_content', { tabId }, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'extract') {
    const mode = positionals[1] || 'links'
    const selector =
      typeof flags.selector === 'string'
        ? flags.selector
        : mode === 'selector'
          ? positionals[2]
          : undefined
    const res = await callTool(
      'extract_page_data',
      {
        mode,
        selector,
        filter: typeof flags.filter === 'string' ? flags.filter : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'eval' || cmd === 'js') {
    const rawArg = positionals.slice(1).join(' ').trim()
    const expression = rawArg === '-' || !rawArg ? (await readStdinAll()).trim() : rawArg
    if (!expression) {
      throw new Error('Usage: arko eval "<js-expression>" [--tab <tabId>]  (or pipe via stdin with `arko eval -`)')
    }
    const res = await callTool(
      'evaluate_page_script',
      {
        expression,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'console' || cmd === 'logs') {
    const tabId = positionals[1] || (typeof flags.tab === 'string' ? flags.tab : undefined)
    const res = await callTool('read_browser_console', { tabId }, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'screenshot' || cmd === 'shot') {
    const outPathArg =
      (typeof flags.out === 'string' ? flags.out : '') || positionals[1] || ''
    const tabId = typeof flags.tab === 'string' ? flags.tab : undefined
    const res = await callTool('capture_page_screenshot', { tabId }, { allowAutoLaunch })
    if (!res.ok || !res.imageDataUrl) {
      printResult(res, asJson)
      return
    }
    const m = String(res.imageDataUrl).match(/^data:image\/([a-z0-9.+-]+);base64,([\s\S]+)$/i)
    if (!m) {
      throw new Error('Invalid screenshot data URL returned by Arko')
    }
    const ext = m[1].toLowerCase().includes('png') ? 'png' : 'jpg'
    const finalPath = path.resolve(
      outPathArg || path.join(os.tmpdir(), `arko-screenshot-${Date.now()}.${ext}`)
    )
    fs.mkdirSync(path.dirname(finalPath), { recursive: true })
    fs.writeFileSync(finalPath, Buffer.from(m[2], 'base64'))

    if (asJson) {
      process.stdout.write(
        `${JSON.stringify({ ok: true, path: finalPath, summary: res.summary, referencedUrl: res.newReferencedUrl }, null, 2)}\n`
      )
    } else {
      process.stdout.write(`${finalPath}\n`)
    }
    return
  }

  if (cmd === 'tab') {
    const action = positionals[1]
    if (!action) {
      throw new Error(
        'Usage: arko tab <switch|close|close_others|clear_unpinned|reopen_closed|duplicate|pin|unpin|favorite|mute|group|organize_ai> [tabId]'
      )
    }
    const tabId = positionals[2] || (typeof flags.tab === 'string' ? flags.tab : undefined)
    const tabIds =
      typeof flags.tabs === 'string'
        ? flags.tabs
            .split(',')
            .map((s) => s.trim())
            .filter(Boolean)
        : undefined
    const res = await callTool(
      'manage_tabs',
      {
        action,
        tabId,
        tabIds,
        matchQuery: typeof flags.match === 'string' ? flags.match : undefined,
        groupTitle: typeof flags.title === 'string' ? flags.title : undefined,
        groupColor: typeof flags.color === 'string' ? flags.color : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'view') {
    const action = positionals[1]
    if (!action) {
      throw new Error(
        'Usage: arko view <go_back|go_forward|reload|open_split|close_split|swap_split|zoom_in|zoom_out|zoom_reset|find_in_page|clear_find>'
      )
    }
    const res = await callTool(
      'control_browser_view',
      {
        action,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined,
        keepSide: typeof flags.keep === 'string' ? flags.keep : undefined,
        findText:
          typeof flags.text === 'string' ? flags.text : positionals.slice(2).join(' ') || undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'connected') {
    const toolId = positionals[1]
    if (!toolId) {
      throw new Error(
        'Usage: arko connected <github|gmail|google-calendar|google-drive|linear|notion|atlassian|figma|slack|...> [query]'
      )
    }
    const query = positionals.slice(2).join(' ').trim() || undefined
    const res = await callTool('read_connected_tool', { toolId, query }, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'history') {
    const query = positionals.slice(1).join(' ').trim()
    if (!query) throw new Error('Usage: arko history <query>')
    const res = await callTool('search_browsing_history', { query }, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  if (cmd === 'bookmarks' || cmd === 'bookmark') {
    const action = positionals[1] || 'list'
    const arg2 = positionals.slice(2).join(' ').trim()
    const isUrl = /^https?:\/\//i.test(arg2)
    const res = await callTool(
      'manage_bookmarks',
      {
        action,
        url: isUrl ? arg2 : typeof flags.url === 'string' ? flags.url : undefined,
        query: !isUrl && arg2 ? arg2 : typeof flags.query === 'string' ? flags.query : undefined,
        title: typeof flags.title === 'string' ? flags.title : undefined,
        tabId: typeof flags.tab === 'string' ? flags.tab : undefined
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'shadow') {
    const urls = positionals.slice(1).filter((u) => u && u.trim().length > 0)
    if (urls.length === 0) {
      throw new Error('Usage: arko shadow <url1> [url2 ...] [--mode full|ax|apis|webmcp|reader] [--promote]')
    }
    const res = await callTool(
      'run_shadow_task',
      {
        urls,
        extractMode: typeof flags.mode === 'string' ? flags.mode : 'full',
        promoteToTab: Boolean(flags.promote)
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'apis') {
    const res = await callTool(
      'capture_network_apis',
      {
        tabId: positionals[1] || (typeof flags.tab === 'string' ? flags.tab : undefined)
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'oplog') {
    const res = await callTool(
      'read_workspace_oplog',
      {
        sinceSeq: flags.since !== undefined ? Number(flags.since) : 0,
        limit: flags.limit !== undefined ? Number(flags.limit) : 50
      },
      { allowAutoLaunch }
    )
    printResult(res, asJson)
    return
  }

  if (cmd === 'call') {
    const toolName = positionals[1]
    if (!toolName) throw new Error('Usage: arko call <tool_name> [json_args]')
    const rawJson = positionals.slice(2).join(' ').trim()
    const parsedArgs = rawJson ? JSON.parse(rawJson) : {}
    const res = await callTool(toolName, parsedArgs, { allowAutoLaunch })
    printResult(res, asJson)
    return
  }

  throw new Error(`Unknown command "${cmd}". Run \`arko --help\` for available commands.`)
}

main().catch((err) => {
  process.stderr.write(`Error: ${err && err.message ? err.message : String(err)}\n`)
  process.exit(1)
})
