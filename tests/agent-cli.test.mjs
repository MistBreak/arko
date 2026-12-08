import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..')
const cliPath = path.join(repoRoot, 'resources', 'cli', 'arko-cli.cjs')

function makeSandbox() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'arko-agent-cli-'))
  const home = path.join(dir, 'home')
  const bin = path.join(dir, 'bin')
  fs.mkdirSync(home, { recursive: true })
  fs.mkdirSync(bin, { recursive: true })
  return { dir, home, bin }
}

function writeFakeAgent(binDir, name) {
  const script = [
    '#!/bin/sh',
    'if [ "$1" = "--version" ]; then echo "9.9.9"; exit 0; fi',
    'printf "%s\\n" "$@" > "$ARKO_TEST_ARGS_FILE"',
    'exit 0'
  ].join('\n')
  const file = path.join(binDir, name)
  fs.writeFileSync(file, script, { mode: 0o755 })
  fs.chmodSync(file, 0o755)
  return file
}

function runCli(args, { home, bin, argsFile, isolatedPath = false } = {}) {
  const env = { ...process.env }
  if (home) env.HOME = home
  if (bin) env.PATH = isolatedPath ? bin : bin + path.delimiter + env.PATH
  if (argsFile) env.ARKO_TEST_ARGS_FILE = argsFile
  env.ARKO_HOME = path.join(home || os.tmpdir(), '.arko')
  return spawnSync(process.execPath, [cliPath, ...args], { encoding: 'utf-8', env })
}

test('agent-setup prints Claude Code and Codex registration commands without side effects', () => {
  const sandbox = makeSandbox()
  const argsFile = path.join(sandbox.dir, 'args.txt')
  writeFakeAgent(sandbox.bin, 'claude')

  const res = runCli(['agent-setup', 'all'], { ...sandbox, argsFile })
  assert.equal(res.status, 0, res.stderr)
  assert.match(res.stdout, /claude mcp add --scope user arko -- /)
  assert.match(res.stdout, /codex mcp add arko -- /)
  // Printing must never execute the agent CLI.
  assert.equal(fs.existsSync(argsFile), false)
})

test('agent-setup --run registers with the agent CLI using the documented argv', () => {
  const sandbox = makeSandbox()
  const argsFile = path.join(sandbox.dir, 'args.txt')
  writeFakeAgent(sandbox.bin, 'claude')

  const res = runCli(['agent-setup', 'claude', '--run'], { ...sandbox, argsFile, isolatedPath: true })
  assert.equal(res.status, 0, res.stderr)
  assert.match(res.stdout, /registered/)

  const argv = fs.readFileSync(argsFile, 'utf-8').trim().split('\n')
  assert.deepEqual(argv.slice(0, 6), ['mcp', 'add', '--scope', 'user', 'arko', '--'])
  assert.equal(argv[argv.length - 1], 'mcp')
})

test('agent-setup --run reports a missing agent binary instead of failing', () => {
  const sandbox = makeSandbox()
  const emptyBin = path.join(sandbox.dir, 'empty-bin')
  fs.mkdirSync(emptyBin, { recursive: true })

  const res = runCli(['agent-setup', 'codex', '--run'], { ...sandbox, bin: emptyBin, isolatedPath: true })
  assert.equal(res.status, 0, res.stderr)
  assert.match(res.stdout, /skipped: codex not found on PATH/)
})

test('agent-setup rejects an unknown target', () => {
  const sandbox = makeSandbox()
  const res = runCli(['agent-setup', 'gemini'], sandbox)
  assert.notEqual(res.status, 0)
  assert.match(res.stderr, /Usage: arko agent-setup/)
})

test('offline MCP tools/list exposes the permission and audit tools', () => {
  const sandbox = makeSandbox()
  const rpc = [
    JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2024-11-05' } }),
    JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'tools/list' })
  ].join('\n')

  const res = spawnSync(process.execPath, [cliPath, 'mcp', '--no-launch'], {
    encoding: 'utf-8',
    input: rpc + '\n',
    env: { ...process.env, HOME: sandbox.home, ARKO_HOME: path.join(sandbox.home, '.arko') }
  })
  assert.equal(res.status, 0, res.stderr)
  const names = [...res.stdout.matchAll(/"name":"([a-z_]+)"/g)].map((m) => m[1])
  assert.ok(names.includes('get_agent_permission_policy'), names.join(','))
  assert.ok(names.includes('read_agent_audit_log'), names.join(','))
})

test('help documents the new agent commands', () => {
  const sandbox = makeSandbox()
  const res = runCli(['--help'], sandbox)
  assert.equal(res.status, 0, res.stderr)
  assert.match(res.stdout, /agent-setup/)
  assert.match(res.stdout, /policy/)
  assert.match(res.stdout, /audit/)
})
