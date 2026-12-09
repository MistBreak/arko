import { spawn } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import readline from 'node:readline'
import type { LocalCliId, LocalCliStatus } from '@shared/types'

/**
 * Local subscription CLI bridge.
 *
 * Streams chat turns through the CLIs the user already has signed in (Claude, Codex, Grok, Gemini, Cursor)
 * so no API key is required. Argument shapes mirror the native macOS implementation in
 * native/Sources/ArkoBrowserCore/ArkoAIService.swift so both platforms behave the same.
 */

export interface LocalCliSpec {
  id: LocalCliId
  name: string
  executable: string
  loginArgs: string[]
  desktopApps: string[]
}

export const LOCAL_CLI_SPECS: LocalCliSpec[] = [
  {
    id: 'claude',
    name: 'Claude',
    executable: 'claude',
    loginArgs: ['auth', 'login'],
    desktopApps: ['Claude.app']
  },
  {
    id: 'codex',
    name: 'Codex · ChatGPT',
    executable: 'codex',
    loginArgs: ['login'],
    desktopApps: ['Codex.app', 'ChatGPT.app']
  },
  {
    id: 'grok',
    name: 'Grok',
    executable: 'grok',
    loginArgs: ['login'],
    desktopApps: ['Grok.app']
  },
  {
    id: 'gemini',
    name: 'Gemini',
    executable: 'gemini',
    // Gemini CLI signs in through its interactive /auth flow; launching it is the entry point.
    loginArgs: [],
    desktopApps: ['Gemini.app']
  },
  {
    id: 'cursor',
    name: 'Cursor',
    executable: 'cursor-agent',
    loginArgs: ['login'],
    desktopApps: ['Cursor.app']
  }
]

const MODEL_PLACEHOLDERS = new Set([
  'default',
  'auto',
  'claude-default',
  'codex-default',
  'grok-default',
  'gemini-default',
  'cursor-default'
])

/** Payloads larger than this are handed to cursor-agent as a file reference instead of an argv entry. */
const MAX_ARGV_PROMPT_BYTES = 96_000

export function getLocalCliSpec(id: LocalCliId): LocalCliSpec {
  const spec = LOCAL_CLI_SPECS.find((s) => s.id === id)
  if (!spec) throw new Error('Unknown local CLI: ' + id)
  return spec
}

export function localCliSearchDirectories(): string[] {
  const home = os.homedir()
  const dirs = [
    path.join(home, '.local/bin'),
    path.join(home, '.grok/bin'),
    path.join(home, '.codex/bin'),
    path.join(home, '.gemini/bin'),
    '/opt/homebrew/bin',
    '/usr/local/bin',
    path.join(home, '.npm-global/bin'),
    path.join(home, '.bun/bin'),
    path.join(home, '.cargo/bin'),
    '/usr/bin',
    '/bin'
  ]
  const envPath = process.env.PATH || ''
  for (const part of envPath.split(':')) {
    if (part && !dirs.includes(part)) dirs.push(part)
  }
  return dirs
}

export function buildLocalCliEnv(): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = { ...process.env }
  // Strip nested session markers so `claude -p` never refuses to start inside an app child process.
  delete env.CLAUDECODE
  delete env.CLAUDE_CODE_ENTRYPOINT
  env.PATH = localCliSearchDirectories().join(':')
  env.NO_COLOR = '1'
  env.TERM = 'dumb'
  return env
}

function isExecutableFile(candidate: string): boolean {
  try {
    if (!fs.statSync(candidate).isFile()) return false
    fs.accessSync(candidate, fs.constants.X_OK)
    return true
  } catch {
    return false
  }
}

export function resolveLocalCliExecutable(id: LocalCliId, customPath = ''): string | null {
  const spec = getLocalCliSpec(id)
  const raw = (customPath || '').trim()
  if (raw) {
    const expanded = raw.startsWith('~') ? path.join(os.homedir(), raw.slice(1)) : raw
    if (isExecutableFile(expanded)) return expanded
  }
  for (const dir of localCliSearchDirectories()) {
    const candidate = path.join(dir, spec.executable)
    if (isExecutableFile(candidate)) return candidate
  }
  return null
}

function shellQuote(value: string): string {
  return /\s/.test(value) ? '"' + value + '"' : value
}

export function loginShellCommand(id: LocalCliId, customPath = ''): string {
  const spec = getLocalCliSpec(id)
  const exe = resolveLocalCliExecutable(id, customPath) || spec.executable
  const quoted = shellQuote(exe)
  return spec.loginArgs.length ? quoted + ' ' + spec.loginArgs.join(' ') : quoted
}

async function runQuick(
  executable: string,
  args: string[],
  timeoutMs: number
): Promise<{ code: number; output: string }> {
  return await new Promise((resolve) => {
    const child = spawn(executable, args, {
      env: buildLocalCliEnv(),
      stdio: ['ignore', 'pipe', 'pipe']
    })
    let output = ''
    child.stdout?.on('data', (chunk) => {
      output += String(chunk)
    })
    child.stderr?.on('data', (chunk) => {
      output += String(chunk)
    })
    const timer = setTimeout(() => {
      child.kill('SIGKILL')
    }, timeoutMs)
    child.on('error', (err) => {
      clearTimeout(timer)
      resolve({ code: -1, output: err.message })
    })
    child.on('close', (code) => {
      clearTimeout(timer)
      resolve({ code: code ?? -1, output })
    })
  })
}

function extractJsonObject(raw: string): Record<string, any> | null {
  const start = raw.indexOf('{')
  const end = raw.lastIndexOf('}')
  if (start === -1 || end === -1 || start > end) return null
  try {
    const parsed = JSON.parse(raw.slice(start, end + 1))
    return parsed && typeof parsed === 'object' ? (parsed as Record<string, any>) : null
  } catch {
    return null
  }
}

function firstNonEmptyLine(raw: string): string {
  return (
    raw
      .split('\n')
      .map((line) => line.trim())
      .find((line) => line.length > 0) || ''
  )
}

function capitalize(value: string): string {
  return value ? value.charAt(0).toUpperCase() + value.slice(1) : value
}

export async function inspectLocalCliStatus(
  id: LocalCliId,
  customPath = ''
): Promise<LocalCliStatus> {
  const spec = getLocalCliSpec(id)
  const loginCommand = loginShellCommand(id, customPath)
  const exe = resolveLocalCliExecutable(id, customPath)
  if (!exe) {
    return {
      id,
      name: spec.name,
      installed: false,
      authenticated: false,
      detail: 'CLI not installed',
      loginCommand
    }
  }

  const versionRes = await runQuick(exe, ['--version'], 4000)
  const version = firstNonEmptyLine(versionRes.output) || undefined

  switch (id) {
    case 'claude': {
      const res = await runQuick(exe, ['auth', 'status'], 5000)
      const json = extractJsonObject(res.output)
      if (json && typeof json.loggedIn === 'boolean') {
        const parts = [
          typeof json.subscriptionType === 'string' ? capitalize(json.subscriptionType) : '',
          typeof json.email === 'string' ? json.email : ''
        ].filter(Boolean)
        return {
          id,
          name: spec.name,
          installed: true,
          authenticated: json.loggedIn,
          binaryPath: exe,
          version,
          detail: json.loggedIn
            ? parts.join(' · ') || 'Subscription connected'
            : 'Not signed in (run claude auth login)',
          loginCommand
        }
      }
      return {
        id,
        name: spec.name,
        installed: true,
        authenticated: res.code === 0,
        binaryPath: exe,
        version,
        detail: 'Claude CLI detected',
        loginCommand
      }
    }

    case 'codex': {
      const res = await runQuick(exe, ['login', 'status'], 5000)
      const lower = res.output.toLowerCase()
      const authed =
        res.code === 0 &&
        (lower.includes('logged in') || lower.includes('authenticated')) &&
        !lower.includes('not logged in')
      return {
        id,
        name: spec.name,
        installed: true,
        authenticated: authed,
        binaryPath: exe,
        version,
        detail: authed
          ? firstNonEmptyLine(res.output) || 'Logged in via ChatGPT'
          : 'Not signed in (run codex login)',
        loginCommand
      }
    }

    case 'grok': {
      const res = await runQuick(exe, ['models'], 5000)
      const lower = res.output.toLowerCase()
      const notAuthed =
        lower.includes('not authenticated') ||
        lower.includes('not logged in') ||
        lower.includes('unauthorized')
      const authed = !notAuthed && res.code === 0
      return {
        id,
        name: spec.name,
        installed: true,
        authenticated: authed,
        binaryPath: exe,
        version,
        detail: authed ? 'Grok subscription active' : 'Not authenticated (run grok login)',
        loginCommand
      }
    }

    case 'gemini': {
      const hasKey = Boolean(process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY)
      const credsPath = path.join(os.homedir(), '.gemini', 'oauth_creds.json')
      const hasCreds = fs.existsSync(credsPath)
      const authed = hasKey || hasCreds
      return {
        id,
        name: spec.name,
        installed: true,
        authenticated: authed,
        binaryPath: exe,
        version,
        detail: hasKey
          ? 'Connected via GEMINI_API_KEY'
          : hasCreds
            ? 'Google account credentials detected'
            : 'Not signed in (run gemini once to sign in)',
        loginCommand
      }
    }

    case 'cursor': {
      const hasKey = Boolean(process.env.CURSOR_API_KEY)
      const res = await runQuick(exe, ['status'], 6000)
      const lower = res.output.toLowerCase()
      const notAuthed =
        lower.includes('not logged in') ||
        lower.includes('authentication required') ||
        lower.includes('unauthorized')
      const authed = hasKey || (res.code === 0 && !notAuthed)
      return {
        id,
        name: spec.name,
        installed: true,
        authenticated: authed,
        binaryPath: exe,
        version,
        detail: authed
          ? firstNonEmptyLine(res.output) || 'Cursor subscription active'
          : 'Not signed in (run cursor-agent login)',
        loginCommand
      }
    }
  }
}

export async function inspectAllLocalClis(
  customPaths: Partial<Record<LocalCliId, string>> = {}
): Promise<LocalCliStatus[]> {
  return await Promise.all(
    LOCAL_CLI_SPECS.map((spec) => inspectLocalCliStatus(spec.id, customPaths[spec.id] || ''))
  )
}

export function normalizedLocalModelArg(rawModel: string | undefined): string | undefined {
  const trimmed = (rawModel || '').trim()
  if (!trimmed) return undefined
  if (MODEL_PLACEHOLDERS.has(trimmed.toLowerCase())) return undefined
  return trimmed
}

// MARK: - Deterministic line parsers

export type LocalCliLineOutcome =
  | { kind: 'ignore' }
  | { kind: 'delta'; text: string; partial: boolean }
  | { kind: 'error'; message: string }

function parseJsonLine(rawLine: string): Record<string, any> | null {
  const trimmed = rawLine.trim()
  if (!trimmed.startsWith('{')) return null
  try {
    const parsed = JSON.parse(trimmed)
    return parsed && typeof parsed === 'object' ? (parsed as Record<string, any>) : null
  } catch {
    return null
  }
}

function joinTextBlocks(content: unknown): string {
  if (!Array.isArray(content)) return ''
  return content
    .filter((block: any) => block?.type === 'text' && typeof block?.text === 'string')
    .map((block: any) => block.text as string)
    .join('')
}

export function parseClaudeLine(rawLine: string, emittedSoFar: boolean): LocalCliLineOutcome {
  const obj = parseJsonLine(rawLine)
  if (!obj) return { kind: 'ignore' }
  const type = typeof obj.type === 'string' ? obj.type : ''

  if (
    type === 'stream_event' &&
    obj.event?.type === 'content_block_delta' &&
    obj.event?.delta?.type === 'text_delta' &&
    typeof obj.event.delta.text === 'string' &&
    obj.event.delta.text.length > 0
  ) {
    return { kind: 'delta', text: obj.event.delta.text, partial: true }
  }

  if (type === 'assistant') {
    const isApiErr = obj.is_api_error_message === true
    const errCode = typeof obj.error === 'string' ? obj.error : ''
    const fullText = joinTextBlocks(obj.message?.content)
    if (isApiErr || errCode) {
      return { kind: 'error', message: fullText || errCode || 'Claude authentication error' }
    }
    if (!emittedSoFar && fullText) {
      return { kind: 'delta', text: fullText, partial: false }
    }
    return { kind: 'ignore' }
  }

  if (type === 'result') {
    const resultText = typeof obj.result === 'string' ? obj.result : ''
    if (obj.is_error === true) {
      return { kind: 'error', message: resultText || 'Claude CLI execution failed' }
    }
    if (!emittedSoFar && resultText) {
      return { kind: 'delta', text: resultText, partial: false }
    }
    return { kind: 'ignore' }
  }

  return { kind: 'ignore' }
}

export function parseCodexLine(rawLine: string, emittedSoFar: boolean): LocalCliLineOutcome {
  const obj = parseJsonLine(rawLine)
  if (!obj) return { kind: 'ignore' }
  const type = typeof obj.type === 'string' ? obj.type : ''

  if (type === 'error') {
    return {
      kind: 'error',
      message: typeof obj.message === 'string' ? obj.message : 'Codex CLI error'
    }
  }
  if (type === 'turn.failed') {
    const msg = obj.error?.message
    return { kind: 'error', message: typeof msg === 'string' ? msg : 'Codex turn failed' }
  }

  if (type.endsWith('.delta') || type === 'text_delta') {
    if (typeof obj.delta === 'string' && obj.delta) {
      return { kind: 'delta', text: obj.delta, partial: true }
    }
    if (obj.delta && typeof obj.delta.text === 'string' && obj.delta.text) {
      return { kind: 'delta', text: obj.delta.text, partial: true }
    }
  }

  if ((type === 'item.completed' || type === 'message.completed') && obj.item && !emittedSoFar) {
    const itemType = typeof obj.item.type === 'string' ? obj.item.type : ''
    if (itemType === 'agent_message' || itemType === 'assistant_message' || itemType === 'message') {
      if (typeof obj.item.text === 'string' && obj.item.text) {
        return { kind: 'delta', text: obj.item.text, partial: false }
      }
      const joined = joinTextBlocks(obj.item.content)
      if (joined) return { kind: 'delta', text: joined, partial: false }
    }
  }

  return { kind: 'ignore' }
}

export function parseGrokLine(rawLine: string, emittedSoFar: boolean): LocalCliLineOutcome {
  const trimmed = rawLine.trim()
  if (!trimmed) return { kind: 'ignore' }

  const obj = parseJsonLine(trimmed)
  if (obj) {
    if (obj.is_error === true) {
      const msg = obj.result ?? obj.error ?? 'Grok CLI error'
      return { kind: 'error', message: typeof msg === 'string' ? msg : 'Grok CLI error' }
    }
    if (typeof obj.error === 'string' && obj.error) {
      return { kind: 'error', message: obj.error }
    }
    if (obj.error && typeof obj.error.message === 'string') {
      return { kind: 'error', message: obj.error.message }
    }

    const type = typeof obj.type === 'string' ? obj.type : ''
    if (
      type === 'stream_event' &&
      typeof obj.event?.delta?.text === 'string' &&
      obj.event.delta.text
    ) {
      return { kind: 'delta', text: obj.event.delta.text, partial: true }
    }
    if (typeof obj.delta === 'string' && obj.delta) {
      return { kind: 'delta', text: obj.delta, partial: true }
    }
    if (obj.delta && typeof obj.delta.text === 'string' && obj.delta.text) {
      return { kind: 'delta', text: obj.delta.text, partial: true }
    }
    if ((type === 'text_delta' || type === 'chunk') && (obj.text || obj.content)) {
      return { kind: 'delta', text: String(obj.text ?? obj.content), partial: true }
    }
    if (type === 'assistant' && !emittedSoFar) {
      const joined = joinTextBlocks(obj.message?.content)
      if (joined) return { kind: 'delta', text: joined, partial: false }
    }
    if ((type === 'result' || type === 'done' || type === 'message' || type === '') && !emittedSoFar) {
      const text = obj.result ?? obj.text ?? obj.content ?? obj.response
      if (typeof text === 'string' && text) return { kind: 'delta', text, partial: false }
    }
    return { kind: 'ignore' }
  }

  const lower = trimmed.toLowerCase()
  if (lower.includes('you are not authenticated') || lower.includes('not logged in')) {
    return { kind: 'error', message: trimmed }
  }
  return { kind: 'delta', text: rawLine + '\n', partial: true }
}

/**
 * Gemini CLI headless mode (`gemini -p`) prints the answer as plain text on builds without
 * `--output-format`, so each line is streamed as a delta and sign-in failures surface as errors.
 */
export function parseGeminiLine(rawLine: string): LocalCliLineOutcome {
  const trimmed = rawLine.trim()
  if (!trimmed) return { kind: 'ignore' }
  const lower = trimmed.toLowerCase()
  if (
    lower.includes('please set an auth method') ||
    lower.includes('gemini_api_key') ||
    lower.includes('not authenticated') ||
    lower.includes('not logged in') ||
    (lower.includes('please run') && lower.includes('login'))
  ) {
    return { kind: 'error', message: trimmed }
  }
  return { kind: 'delta', text: rawLine + '\n', partial: true }
}

/**
 * Cursor Agent NDJSON (`cursor-agent -p --output-format stream-json --stream-partial-output`).
 *
 * With partial output enabled only assistant events that carry `timestamp_ms` **and** no `model_call_id`
 * contain new text; every other assistant event is a duplicate flush and must be skipped.
 */
export function parseCursorLine(rawLine: string, emittedSoFar: boolean): LocalCliLineOutcome {
  const trimmed = rawLine.trim()
  const obj = parseJsonLine(trimmed)
  if (!obj) {
    const lower = trimmed.toLowerCase()
    if (lower.includes('authentication required') || lower.includes('not logged in')) {
      return { kind: 'error', message: trimmed }
    }
    return { kind: 'ignore' }
  }

  const type = typeof obj.type === 'string' ? obj.type : ''

  if (type === 'error') {
    const msg = obj.message ?? obj.error ?? 'Cursor Agent error'
    return { kind: 'error', message: typeof msg === 'string' ? msg : 'Cursor Agent error' }
  }

  if (type === 'assistant') {
    const joined = joinTextBlocks(obj.message?.content)
    if (!joined) return { kind: 'ignore' }
    const hasTimestamp = obj.timestamp_ms !== undefined && obj.timestamp_ms !== null
    const hasModelCallId = obj.model_call_id !== undefined && obj.model_call_id !== null
    if (hasTimestamp && !hasModelCallId) {
      return { kind: 'delta', text: joined, partial: true }
    }
    if (!emittedSoFar) {
      return { kind: 'delta', text: joined, partial: false }
    }
    return { kind: 'ignore' }
  }

  if (type === 'result') {
    const resultText = typeof obj.result === 'string' ? obj.result : ''
    if (obj.is_error === true) {
      return { kind: 'error', message: resultText || 'Cursor Agent execution failed' }
    }
    if (!emittedSoFar && resultText) {
      return { kind: 'delta', text: resultText, partial: false }
    }
    return { kind: 'ignore' }
  }

  return { kind: 'ignore' }
}

function parseLineFor(
  cliId: LocalCliId,
  rawLine: string,
  emittedSoFar: boolean
): LocalCliLineOutcome {
  switch (cliId) {
    case 'claude':
      return parseClaudeLine(rawLine, emittedSoFar)
    case 'codex':
      return parseCodexLine(rawLine, emittedSoFar)
    case 'grok':
      return parseGrokLine(rawLine, emittedSoFar)
    case 'gemini':
      return parseGeminiLine(rawLine)
    case 'cursor':
      return parseCursorLine(rawLine, emittedSoFar)
  }
}

export function formatLocalCliError(
  cliId: LocalCliId,
  rawMessage: string,
  customPath = ''
): string {
  const spec = getLocalCliSpec(cliId)
  const lower = rawMessage.toLowerCase()
  const loginCmd = loginShellCommand(cliId, customPath)
  const isAuth =
    lower.includes('not authenticated') ||
    lower.includes('authentication_failed') ||
    lower.includes('authentication required') ||
    lower.includes('oauth session expired') ||
    lower.includes('not logged in') ||
    lower.includes('please set an auth method') ||
    lower.includes('gemini_api_key') ||
    (lower.includes('please run') && lower.includes('login')) ||
    lower.includes('401')
  if (isAuth) {
    return [
      '🔐 **' + spec.name + ' requires sign-in or token refresh**',
      '',
      'Open **Settings (⌘,)** → **AI Engine** and sign in through the terminal, or run:',
      '```bash',
      loginCmd,
      '```',
      'Once signed in, Arko streams directly through your local subscription with zero API keys.'
    ].join('\n')
  }
  return spec.name + ' error: ' + rawMessage
}

export interface StreamLocalCliParams {
  cliId: LocalCliId
  modelId?: string
  customPath?: string
  systemPrompt: string
  history: Array<{ role: 'user' | 'assistant'; content: string }>
  userMessage: string
  signal?: AbortSignal
  onDelta: (delta: string) => void
}

export async function streamLocalCli(params: StreamLocalCliParams): Promise<string> {
  const { cliId, systemPrompt, onDelta } = params
  const exe = resolveLocalCliExecutable(cliId, params.customPath || '')
  if (!exe) {
    const spec = getLocalCliSpec(cliId)
    throw new Error(
      spec.name +
        ' CLI was not found. Install it or set its path in **Settings (⌘,)** → **AI Engine**.'
    )
  }

  const historyBlocks = params.history
    .slice(-10)
    .filter((m) => m.content.trim().length > 0)
    .map((m) => '[' + (m.role === 'assistant' ? 'Assistant' : 'User') + ']:\n' + m.content)
  const userPayload =
    historyBlocks.length > 0
      ? '<conversation_history>\n' +
        historyBlocks.join('\n\n') +
        '\n</conversation_history>\n\n' +
        params.userMessage
      : params.userMessage

  const sandboxDir = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-local-ai-'))
  const codexLastMessageFile = path.join(sandboxDir, 'codex-last-' + Date.now() + '.txt')
  const grokPromptFile = path.join(sandboxDir, 'grok-prompt-' + Date.now() + '.txt')
  const cursorPromptFile = path.join(sandboxDir, 'cursor-prompt-' + Date.now() + '.txt')

  const cleanup = (): void => {
    for (const file of [codexLastMessageFile, grokPromptFile, cursorPromptFile]) {
      try {
        fs.rmSync(file, { force: true })
      } catch {
        // best effort
      }
    }
    try {
      fs.rmSync(sandboxDir, { recursive: true, force: true })
    } catch {
      // best effort
    }
  }

  const model = normalizedLocalModelArg(params.modelId)
  let args: string[] = []
  let stdinPayload: string | null = null

  switch (cliId) {
    case 'claude': {
      args = [
        '-p',
        '--output-format',
        'stream-json',
        '--verbose',
        '--include-partial-messages',
        '--tools',
        '',
        '--strict-mcp-config',
        '--no-session-persistence',
        '--disable-slash-commands',
        '--system-prompt',
        systemPrompt
      ]
      if (model) args.push('--model', model)
      stdinPayload = userPayload
      break
    }
    case 'codex': {
      args = [
        'exec',
        '--json',
        '--ephemeral',
        '--skip-git-repo-check',
        '-s',
        'read-only',
        '-C',
        sandboxDir,
        '-o',
        codexLastMessageFile
      ]
      if (model) args.push('-m', model)
      args.push('-')
      stdinPayload = '[System Instructions]\n' + systemPrompt + '\n\n' + userPayload
      break
    }
    case 'grok': {
      fs.writeFileSync(grokPromptFile, userPayload, 'utf8')
      args = [
        '--prompt-file',
        grokPromptFile,
        '--output-format',
        'streaming-json',
        '--system-prompt-override',
        systemPrompt,
        '--no-memory',
        '--no-subagents',
        '--disable-web-search',
        '--tools',
        ''
      ]
      if (model) args.push('-m', model)
      break
    }
    case 'gemini': {
      // `-p` forces headless mode; the request itself is piped on stdin.
      args = ['-p', 'Follow the request provided on standard input and answer it directly.']
      if (model) args.push('-m', model)
      stdinPayload = '[System Instructions]\n' + systemPrompt + '\n\n' + userPayload
      break
    }
    case 'cursor': {
      // `--mode ask` keeps Cursor Agent read-only: print mode otherwise exposes write and shell tools.
      args = ['-p', '--output-format', 'stream-json', '--stream-partial-output', '--mode', 'ask', '--trust']
      if (model) args.push('--model', model)
      const combined = '[System Instructions]\n' + systemPrompt + '\n\n' + userPayload
      if (Buffer.byteLength(combined, 'utf8') <= MAX_ARGV_PROMPT_BYTES) {
        args.push(combined)
      } else {
        fs.writeFileSync(cursorPromptFile, combined, 'utf8')
        args.push('Read the full request from ' + cursorPromptFile + ' and answer it directly.')
      }
      break
    }
  }

  try {
    return await new Promise<string>((resolve, reject) => {
      const child = spawn(exe, args, {
        cwd: sandboxDir,
        env: buildLocalCliEnv(),
        stdio: ['pipe', 'pipe', 'pipe']
      })

      let stderr = ''
      let acc = ''
      let emittedPartial = false
      let structuredError: string | null = null

      const onAbort = (): void => {
        child.kill('SIGTERM')
      }
      params.signal?.addEventListener('abort', onAbort, { once: true })

      child.stderr?.on('data', (chunk) => {
        stderr += String(chunk)
      })

      if (child.stdin) {
        if (stdinPayload) child.stdin.write(stdinPayload)
        child.stdin.end()
      }

      const rl = readline.createInterface({ input: child.stdout })
      rl.on('line', (line) => {
        const outcome = parseLineFor(cliId, line, emittedPartial || acc.length > 0)
        if (outcome.kind === 'ignore') return
        if (outcome.kind === 'error') {
          structuredError = outcome.message
          return
        }
        if (outcome.partial) emittedPartial = true
        acc += outcome.text
        onDelta(outcome.text)
      })

      child.on('error', (err) => {
        params.signal?.removeEventListener('abort', onAbort)
        rl.close()
        reject(new Error(formatLocalCliError(cliId, err.message, params.customPath || '')))
      })

      child.on('close', (code) => {
        params.signal?.removeEventListener('abort', onAbort)
        rl.close()

        // Codex `-o` fallback when JSONL events changed shape.
        if (!acc.trim() && cliId === 'codex' && fs.existsSync(codexLastMessageFile)) {
          const fallback = fs.readFileSync(codexLastMessageFile, 'utf8').trim()
          if (fallback) {
            acc = fallback
            onDelta(fallback)
          }
        }

        if (!acc.trim()) {
          const raw = structuredError || stderr.trim() || 'Exit code ' + (code ?? -1)
          reject(new Error(formatLocalCliError(cliId, raw, params.customPath || '')))
          return
        }
        resolve(acc)
      })
    })
  } finally {
    cleanup()
  }
}
