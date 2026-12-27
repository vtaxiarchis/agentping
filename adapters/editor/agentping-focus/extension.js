'use strict'

// AgentPing Focus companion extension.
//
// AgentPing writes a small request file containing the shell TTY of the
// terminal that raised an alert. Every VS Code-family window (VS Code, Cursor,
// VSCodium, Windsurf, Insiders) runs this extension; the window that owns a
// terminal whose shell TTY matches focuses that exact terminal with
// terminal.show(false) and writes a response file plus a state snapshot.
//
// Only Node's standard library is used so the extension works without an
// install/build step and inside restricted workspaces.

const vscode = require('vscode')
const fs = require('fs')
const os = require('os')
const path = require('path')
const { execFile } = require('child_process')

const ROOT = path.join(os.homedir(), '.agentping')
const REQUESTS_DIR = path.join(ROOT, 'editor-requests')
const RESPONSES_DIR = path.join(ROOT, 'editor-responses')
const STATE_DIR = path.join(ROOT, 'editor-state')
const LOG_FILE = path.join(ROOT, 'editor-extension.log')
const ID_RE = /^[0-9a-fA-F-]{8,64}$/
const TTY_RE = /^\/dev\/[A-Za-z0-9._-]{1,64}$/
const POLL_MS = 100

let active = true
let busy = false
let pollTimer = null
let writeStateTimer = null
let lastStateJSON = ''
const handled = new Set()
const ttyCache = new Map()

function fallbackBundleID() {
  const byName = {
    'Visual Studio Code': 'com.microsoft.VSCode',
    'Visual Studio Code - Insiders': 'com.microsoft.VSCodeInsiders',
    Cursor: 'com.todesktop.230313mzl4w4u92',
    VSCodium: 'com.vscodium',
    Windsurf: 'com.exafunction.windsurf',
  }
  return byName[vscode.env.appName] || undefined
}

const appBundleIDPromise = new Promise(resolve => {
  const appRoot = vscode.env.appRoot || ''
  const match = appRoot.match(/^(.*\.app)\//)
  if (!match) return resolve(fallbackBundleID())
  const plist = path.join(match[1], 'Contents', 'Info.plist')
  execFile('/usr/libexec/PlistBuddy', ['-c', 'Print :CFBundleIdentifier', plist], { timeout: 1000 }, (error, stdout) => {
    if (error) return resolve(fallbackBundleID())
    const value = String(stdout).trim()
    resolve(value || fallbackBundleID())
  })
})

function log(message) {
  try {
    fs.mkdirSync(ROOT, { recursive: true, mode: 0o700 })
    fs.appendFileSync(LOG_FILE, `${new Date().toISOString()} ${message}\n`, { mode: 0o600 })
  } catch {}
}

function ensureDir(dir) {
  try {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 })
  } catch {}
}

function normalizeTTY(raw) {
  if (typeof raw !== 'string') return undefined
  let value = raw.trim()
  if (value.startsWith('/dev/')) value = value.slice(5)
  if (!value || value.length > 64 || value.includes('/') || value.includes('..')) return undefined
  if (!/^[A-Za-z0-9._-]+$/.test(value)) return undefined
  return `/dev/${value}`
}

function stateFile() {
  return path.join(STATE_DIR, `${process.pid}.json`)
}

function atomicWrite(file, object) {
  const temp = `${file}.${process.pid}.tmp`
  fs.writeFileSync(temp, JSON.stringify(object), { mode: 0o600 })
  fs.renameSync(temp, file)
}

function psTTY(pid) {
  return new Promise(resolve => {
    execFile('/bin/ps', ['-o', 'tty=', '-p', String(pid)], { timeout: 800 }, (error, stdout) => {
      if (error) return resolve(undefined)
      const first = String(stdout).trim().split(/\s+/)[0]
      if (!first || first === '??' || first.startsWith('?')) return resolve(undefined)
      resolve(normalizeTTY(first))
    })
  })
}

async function terminalTTY(terminal) {
  if (ttyCache.has(terminal)) return ttyCache.get(terminal)
  let pid
  try {
    pid = await terminal.processId
  } catch {}
  if (!pid) return undefined
  const tty = await psTTY(pid)
  if (tty) ttyCache.set(terminal, tty)
  return tty
}

async function findTerminalForTTY(tty) {
  for (const terminal of vscode.window.terminals) {
    if ((await terminalTTY(terminal)) === tty) return terminal
  }
  return undefined
}

async function writeState() {
  if (!active) return
  try {
    const appBundleID = await appBundleIDPromise
    const terminal = vscode.window.activeTerminal
    const tty = terminal ? await terminalTTY(terminal) : undefined
    const terminals = []
    for (const item of vscode.window.terminals.slice(0, 32)) {
      const itemTTY = await terminalTTY(item)
      if (itemTTY) terminals.push({ tty: itemTTY, name: item.name })
    }
    const state = {
      pid: process.pid,
      appName: vscode.env.appName,
      appBundleID: appBundleID || '',
      uriScheme: vscode.env.uriScheme,
      windowTitle: (vscode.workspace && vscode.workspace.name) || '',
      activeTerminalTty: tty || '',
      activeTerminalName: terminal ? terminal.name : '',
      windowFocused: Boolean(vscode.window.state.focused),
      terminals,
      updatedAt: Date.now() / 1000,
    }
    const json = JSON.stringify({ ...state, updatedAt: 0 })
    if (json === lastStateJSON) return
    lastStateJSON = json
    ensureDir(STATE_DIR)
    atomicWrite(stateFile(), state)
  } catch (error) {
    log(`state write failed: ${String(error)}`)
  }
}

function scheduleStateWrite() {
  if (writeStateTimer) clearTimeout(writeStateTimer)
  writeStateTimer = setTimeout(() => {
    writeStateTimer = null
    void writeState()
  }, 20)
}

function removeState() {
  try {
    fs.rmSync(stateFile(), { force: true })
  } catch {}
}

function cleanup(file) {
  try {
    fs.rmSync(file, { force: true })
  } catch {}
}

function cleanupOld(dir, maxAgeMs) {
  try {
    const now = Date.now()
    for (const name of fs.readdirSync(dir)) {
      if (!name.endsWith('.json')) continue
      const file = path.join(dir, name)
      try {
        const stat = fs.statSync(file)
        if (now - stat.mtimeMs > maxAgeMs) cleanup(file)
      } catch {}
    }
  } catch {}
}

async function handleRequest(name) {
  const id = name.slice(0, -5)
  if (!ID_RE.test(id) || handled.has(id)) return
  handled.add(id)
  const requestPath = path.join(REQUESTS_DIR, name)
  let request
  try {
    const stat = fs.statSync(requestPath)
    if (Date.now() - stat.mtimeMs > 30000) {
      cleanup(requestPath)
      return
    }
    request = JSON.parse(fs.readFileSync(requestPath, 'utf8'))
  } catch {
    return
  }
  const tty = normalizeTTY(request && request.tty)
  if (!tty) return
  const terminal = await findTerminalForTTY(tty)
  if (!terminal) return // another editor window owns this terminal

  try {
    terminal.show(false)
  } catch (error) {
    log(`terminal.show failed: ${String(error)}`)
    return
  }
  lastStateJSON = ''
  await writeState()
  let shellPid = null
  try {
    shellPid = await terminal.processId
  } catch {}
  try {
    ensureDir(RESPONSES_DIR)
    atomicWrite(path.join(RESPONSES_DIR, `${id}.json`), {
      id,
      ok: true,
      tty,
      shellPid,
      terminalName: terminal.name,
      hostPid: process.pid,
      appName: vscode.env.appName,
      appBundleID: (await appBundleIDPromise) || '',
      timestamp: Date.now() / 1000,
    })
  } catch (error) {
    log(`response write failed: ${String(error)}`)
  }
  cleanup(requestPath)
  log(`focused ${tty} (${terminal.name}) for request ${id}`)
}

function poll() {
  if (!active || busy) return
  busy = true
  void (async () => {
    try {
      ensureDir(REQUESTS_DIR)
      ensureDir(RESPONSES_DIR)
      let names = []
      try {
        names = fs.readdirSync(REQUESTS_DIR).filter(name => name.endsWith('.json'))
      } catch {}
      for (const name of names) {
        await handleRequest(name)
      }
      cleanupOld(RESPONSES_DIR, 60000)
      cleanupOld(REQUESTS_DIR, 60000)
    } catch (error) {
      log(`poll failed: ${String(error)}`)
    } finally {
      busy = false
    }
  })()
}

function activate(context) {
  active = true
  ensureDir(REQUESTS_DIR)
  ensureDir(RESPONSES_DIR)
  ensureDir(STATE_DIR)
  if (pollTimer) clearInterval(pollTimer)
  pollTimer = setInterval(poll, POLL_MS)
  // Kick off an initial poll and state write immediately.
  poll()
  scheduleStateWrite()

  context.subscriptions.push(
    vscode.window.onDidChangeActiveTerminal(() => scheduleStateWrite()),
    vscode.window.onDidChangeWindowState(() => scheduleStateWrite()),
    vscode.window.onDidOpenTerminal(() => scheduleStateWrite()),
    vscode.window.onDidCloseTerminal(terminal => {
      ttyCache.delete(terminal)
      scheduleStateWrite()
    })
  )
  log(`activated in ${vscode.env.appName} (pid ${process.pid})`)
}

function deactivate() {
  active = false
  if (pollTimer) clearInterval(pollTimer)
  if (writeStateTimer) clearTimeout(writeStateTimer)
  pollTimer = null
  writeStateTimer = null
  removeState()
  log(`deactivated (pid ${process.pid})`)
}

module.exports = { activate, deactivate }
