import assert from 'node:assert/strict'
import test from 'node:test'
import {
  LOCAL_CLI_SPECS,
  buildLocalCliEnv,
  normalizedLocalModelArg,
  parseClaudeLine,
  parseCodexLine,
  parseCursorLine,
  parseGeminiLine,
  parseGrokLine
} from '../src/main/local-cli'

test('local CLI specs cover claude, codex, grok, gemini and cursor', () => {
  const byId = new Map(LOCAL_CLI_SPECS.map((spec) => [spec.id, spec]))
  assert.deepEqual(
    LOCAL_CLI_SPECS.map((spec) => spec.id),
    ['claude', 'codex', 'grok', 'gemini', 'cursor']
  )
  assert.equal(byId.get('claude')?.executable, 'claude')
  assert.equal(byId.get('codex')?.executable, 'codex')
  assert.equal(byId.get('grok')?.executable, 'grok')
  assert.equal(byId.get('gemini')?.executable, 'gemini')
  assert.equal(byId.get('cursor')?.executable, 'cursor-agent')
})

test('local CLI environment strips nested session markers', () => {
  process.env.CLAUDECODE = '1'
  process.env.CLAUDE_CODE_ENTRYPOINT = 'cli'
  const env = buildLocalCliEnv()
  assert.equal(env.CLAUDECODE, undefined)
  assert.equal(env.CLAUDE_CODE_ENTRYPOINT, undefined)
  assert.equal(env.NO_COLOR, '1')
  assert.ok((env.PATH || '').length > 0)
})

test('placeholder model ids are not forwarded to the CLI', () => {
  assert.equal(normalizedLocalModelArg('claude-default'), undefined)
  assert.equal(normalizedLocalModelArg('gemini-default'), undefined)
  assert.equal(normalizedLocalModelArg('cursor-default'), undefined)
  assert.equal(normalizedLocalModelArg('auto'), undefined)
  assert.equal(normalizedLocalModelArg('  '), undefined)
  assert.equal(normalizedLocalModelArg('gemini-2.5-pro'), 'gemini-2.5-pro')
})

test('claude JSONL parser streams deltas and surfaces auth errors', () => {
  const delta =
    '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"你好"}}}'
  assert.deepEqual(parseClaudeLine(delta, false), { kind: 'delta', text: '你好', partial: true })

  const authErr =
    '{"type":"assistant","is_api_error_message":true,"error":"authentication_failed","message":{"content":[{"type":"text","text":"OAuth session expired"}]}}'
  assert.deepEqual(parseClaudeLine(authErr, false), {
    kind: 'error',
    message: 'OAuth session expired'
  })
})

test('codex JSONL parser reads completed agent messages', () => {
  const completed =
    '{"type":"item.completed","item":{"type":"agent_message","text":"Codex 回复"}}'
  assert.deepEqual(parseCodexLine(completed, false), {
    kind: 'delta',
    text: 'Codex 回复',
    partial: false
  })
  assert.deepEqual(parseCodexLine(completed, true), { kind: 'ignore' })
})

test('grok parser treats plain unauthenticated output as an error', () => {
  assert.deepEqual(parseGrokLine('You are not authenticated.', false), {
    kind: 'error',
    message: 'You are not authenticated.'
  })
})

test('gemini headless parser streams plain text and flags missing auth', () => {
  assert.deepEqual(parseGeminiLine('Gemini 本地订阅回答'), {
    kind: 'delta',
    text: 'Gemini 本地订阅回答\n',
    partial: true
  })
  const authLine =
    'Please set an Auth method in your /Users/test/.gemini/settings.json OR specify GEMINI_API_KEY env variable file before running'
  assert.deepEqual(parseGeminiLine(authLine), { kind: 'error', message: authLine })
})

test('cursor stream-json parser only accepts timestamped deltas without model_call_id', () => {
  const delta =
    '{"type":"assistant","timestamp_ms":1730000000000,"message":{"role":"assistant","content":[{"type":"text","text":"增量"}]}}'
  assert.deepEqual(parseCursorLine(delta, false), { kind: 'delta', text: '增量', partial: true })

  // Duplicate flush before a tool call: carries model_call_id, must be skipped.
  const flush =
    '{"type":"assistant","model_call_id":"call_1","message":{"role":"assistant","content":[{"type":"text","text":"增量"}]}}'
  assert.deepEqual(parseCursorLine(flush, true), { kind: 'ignore' })

  // Non-partial builds emit whole messages: accepted once, ignored afterwards.
  const full =
    '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"完整回答"}]}}'
  assert.deepEqual(parseCursorLine(full, false), {
    kind: 'delta',
    text: '完整回答',
    partial: false
  })
  assert.deepEqual(parseCursorLine(full, true), { kind: 'ignore' })

  const result =
    '{"type":"result","subtype":"success","is_error":false,"result":"最终答案"}'
  assert.deepEqual(parseCursorLine(result, false), {
    kind: 'delta',
    text: '最终答案',
    partial: false
  })
  assert.deepEqual(parseCursorLine(result, true), { kind: 'ignore' })

  const failure =
    '{"type":"result","subtype":"error","is_error":true,"result":"Authentication required"}'
  assert.deepEqual(parseCursorLine(failure, false), {
    kind: 'error',
    message: 'Authentication required'
  })

  assert.deepEqual(
    parseCursorLine("Error: Authentication required. Please run 'agent login' first.", false),
    {
      kind: 'error',
      message: "Error: Authentication required. Please run 'agent login' first."
    }
  )
})
