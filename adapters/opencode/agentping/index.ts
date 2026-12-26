import { Plugin } from "@opencode/plugin"
import { appendFile, readFile, chmod } from "node:fs/promises"
import { homedir } from "node:os"
import { join } from "node:path"

const PORT_FILE = join(homedir(), ".agentping", "port")
const TOKEN_FILE = join(homedir(), ".agentping", "token")
const PID_FILE = join(homedir(), ".agentping", "pid")
const DEBUG_FILE = join(homedir(), ".agentping", "opencode-plugin.log")
const FALLBACK_PORT = 45731

type Payload = Record<string, unknown>
type AnyEvent = {
  type?: string
  data?: any
  properties?: any
  location?: any
}

// OpenCode may run setup for more than one location in the same process and
// each subscription sees the same global stream, so keep it to one. The flag
// lives on globalThis because the loader can instantiate this module twice.
const SUBSCRIBED_KEY = "__agentpingSubscribed"

function alreadySubscribed(): boolean {
  return Boolean((globalThis as any)[SUBSCRIBED_KEY])
}

function setSubscribed(value: boolean): void {
  ;(globalThis as any)[SUBSCRIBED_KEY] = value
}

// Tracks the last completed assistant text part per session, so the "finished"
// notification can quote the answer.
const lastAnswerBySession = new Map<string, string>()

async function debug(message: string): Promise<void> {
  try {
    await appendFile(DEBUG_FILE, `${new Date().toISOString()} ${message}\n`, { mode: 0o600 })
    // The log can contain transcript text; keep it private to this user.
    await chmod(DEBUG_FILE, 0o600)
  } catch {}
}

async function resolvePort(): Promise<number> {
  try {
    const value = (await readFile(PORT_FILE, "utf8")).trim()
    const parsed = Number.parseInt(value, 10)
    if (Number.isFinite(parsed) && parsed > 0) return parsed
  } catch {}
  return FALLBACK_PORT
}

async function resolveToken(): Promise<string> {
  try {
    return (await readFile(TOKEN_FILE, "utf8")).trim()
  } catch {
    return ""
  }
}

// If AgentPing crashed and left a stale port file, don't hand the token to
// whatever process now owns that port. Skip when the app isn't running.
async function isAgentPingAlive(): Promise<boolean> {
  try {
    const raw = (await readFile(PID_FILE, "utf8")).trim()
    const pid = Number.parseInt(raw, 10)
    if (!Number.isFinite(pid) || pid <= 0) return true // no pid file -> assume alive
    try {
      process.kill(pid, 0)
      return true
    } catch (err: any) {
      if (err?.code === "ESRCH") return false
      return true // EPERM (not ours) or other -> don't block
    }
  } catch {
    return true
  }
}

function terminalInfo(): Payload {
  return {
    termProgram: process.env.TERM_PROGRAM,
    bundleID: process.env.__CFBundleIdentifier,
    itermSessionID: process.env.ITERM_SESSION_ID,
    tty: process.env.TTY,
    warpFocusURL: process.env.WARP_FOCUS_URL,
    weztermPane: process.env.WEZTERM_PANE,
    kittyWindowID: process.env.KITTY_WINDOW_ID,
    kittyListenOn: process.env.KITTY_LISTEN_ON,
    tmuxPane: process.env.TMUX_PANE,
    tmuxSocket: process.env.TMUX ? process.env.TMUX.split(",")[0] : undefined,
    zellijPane: process.env.ZELLIJ_PANE_ID,
    zellijSession: process.env.ZELLIJ_SESSION_NAME,
  }
}

async function notify(payload: Payload): Promise<void> {
  try {
    if (!(await isAgentPingAlive())) return
    const port = await resolvePort()
    const token = await resolveToken()
    await fetch(`http://127.0.0.1:${port}/notify`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-agentping-source": "OpenCode",
        "x-agentping-token": token,
      },
      body: JSON.stringify({ source: "OpenCode", ...terminalInfo(), ...payload }),
      signal: AbortSignal.timeout(800),
    })
  } catch {
    // AgentPing is probably not running; never break the session.
  }
}

function text(value: unknown): string | undefined {
  if (typeof value === "string" && value.trim() !== "") return value.trim()
  return undefined
}

function body(event: AnyEvent): any {
  if (event?.data && typeof event.data === "object") return event.data
  if (event?.properties && typeof event.properties === "object") return event.properties
  return {}
}

function sessionIDOf(event: AnyEvent): string | undefined {
  const data = body(event)
  return (
    data.sessionID ??
    data.session?.id ??
    data.info?.sessionID ??
    data.permission?.sessionID
  )
}

function cwdOf(event: AnyEvent, directory?: string): string | undefined {
  const data = body(event)
  return (
    text(data.cwd) ??
    text(data.directory) ??
    text(data.session?.directory) ??
    text(directory)
  )
}

function permissionMessage(data: any): string {
  const permission = data.permission
  const name =
    text(permission) ??
    text(permission?.title) ??
    text(permission?.description) ??
    text(data.title)

  const patterns: string[] = Array.isArray(data.patterns)
    ? data.patterns.filter((p: unknown) => typeof p === "string" && p.trim() !== "")
    : []

  if (name && patterns.length > 0) return `${name} — ${patterns.join(", ")}`
  if (name) return `Permission requested for ${name}.`
  return "A tool call is waiting for your approval."
}

function isChildSession(info: any): boolean {
  return Boolean(info?.parentID ?? info?.parentId ?? info?.parent?.id)
}

async function lookupSession(ctx: any, sessionID?: string): Promise<any | undefined> {
  if (!sessionID || typeof ctx?.session?.get !== "function") return undefined
  try {
    return await ctx.session.get({ sessionID })
  } catch {
    return undefined
  }
}

async function handle(event: AnyEvent, ctx: any, directory?: string): Promise<void> {
  const type = event?.type ?? ""
  const data = body(event)

  const interesting = /^(permission\.|session\.execution\.|session\.status$|session\.idle$|form\.|question\.|session\.form\.)/
  if (interesting.test(type)) {
    await debug(`event ${type} ${JSON.stringify(event).slice(0, 1200)}`)
  }

  switch (type) {
    case "permission.asked":
    case "permission.updated":
      await notify({
        kind: "permission",
        title: "Permission needed",
        message: permissionMessage(data),
        sessionID: sessionIDOf(event),
        cwd: cwdOf(event, directory),
      })
      return

    case "session.execution.succeeded": {
      // OpenCode v2 never emits session.idle; this is the real "turn done" event.
      const sessionID = sessionIDOf(event)
      const info = await lookupSession(ctx, sessionID)
      if (isChildSession(info)) return // subagent finished; the root session is still working
      const answer = lastAnswerBySession.get(sessionID ?? "") ?? ""
      lastAnswerBySession.delete(sessionID ?? "")
      // Send the raw answer; the app formats it (first line or summary).
      const clipped = answer.length > 2000 ? answer.slice(0, 2000) : answer
      await notify({
        kind: "idle",
        title: "Waiting for your input",
        message: clipped || "OpenCode finished its turn and is waiting for you.",
        sessionID,
        cwd: text(info?.directory) ?? cwdOf(event, directory),
      })
      return
    }

    case "session.execution.started": {
      lastAnswerBySession.delete(sessionIDOf(event) ?? "")
      return
    }

    case "session.text.ended": {
      const sessionID = sessionIDOf(event) ?? data.sessionID
      const part = typeof data.text === "string" ? data.text : ""
      if (sessionID && part) lastAnswerBySession.set(sessionID, part)
      return
    }

    case "session.execution.failed": {
      const sessionID = sessionIDOf(event)
      const info = await lookupSession(ctx, sessionID)
      if (isChildSession(info)) return
      const error =
        text(data.error?.message) ??
        text(data.error) ??
        text(data.message) ??
        "The run ended with an error."
      await notify({
        kind: "info",
        title: "OpenCode stopped",
        message: error,
        sessionID,
        cwd: text(info?.directory) ?? cwdOf(event, directory),
      })
      return
    }

    case "session.execution.interrupted":
      return

    case "session.idle": {
      const sessionID = sessionIDOf(event)
      const info = await lookupSession(ctx, sessionID)
      if (isChildSession(info)) return
      await notify({
        kind: "idle",
        title: "Waiting for your input",
        message: "OpenCode is waiting for you.",
        sessionID,
        cwd: text(info?.directory) ?? cwdOf(event, directory),
      })
      return
    }

    case "session.status":
      if (data.status?.type === "idle") {
        const sessionID = sessionIDOf(event)
        const info = await lookupSession(ctx, sessionID)
        if (isChildSession(info)) return
        await notify({
          kind: "idle",
          title: "Waiting for your input",
          message: "OpenCode is waiting for you.",
          sessionID,
          cwd: text(info?.directory) ?? cwdOf(event, directory),
        })
      }
      return

    case "form.created":
    case "question.asked":
    case "session.form.created": {
      const message =
        text(data.title) ??
        text(data.message) ??
        text(data.description) ??
        "OpenCode has a question for you."
      await notify({
        kind: "question",
        title: "Question from OpenCode",
        message,
        sessionID: sessionIDOf(event),
        cwd: cwdOf(event, directory),
      })
      return
    }

    default:
      return
  }
}

export default Plugin.define({
  id: "agentping",
  setup(ctx) {
    void debug(`setup called; already subscribed=${alreadySubscribed()}`)
    if (alreadySubscribed()) return () => {}

    setSubscribed(true)
    const controller = new AbortController()
    const directory = (ctx as any)?.location?.directory

    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
          void handle(event as AnyEvent, ctx, directory)
        }
      } catch (error) {
        setSubscribed(false)
        await debug(`subscription error: ${String(error)}`)
        if (!controller.signal.aborted) {
          console.error("[agentping] event subscription stopped:", error)
        }
      }
    })()

    return () => {
      controller.abort()
      setSubscribed(false)
    }
  },
})
