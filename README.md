# AgentPing

A tiny native macOS menu bar app that tells you when a terminal AI agent is
waiting for you — a permission prompt, a question, or simply a finished turn.

It lives in the menu bar, shows a floating banner (with sound) when the agent's
terminal is **not** frontmost, and can jump back to the exact terminal tab when
you click the alert.

Built with Swift + SwiftUI. No Xcode required, no Electron, no background
service beyond the app itself.

```
┌──────────────────────────────────────────┐
│  🤖 CLAUDE CODE · just now               │
│  Permission needed                       │
│  Claude needs your permission to use Bash│
│  ~/Repos/my-project                      │
└──────────────────────────────────────────┘
```

## How it works

AgentPing runs a small HTTP listener on `127.0.0.1` (default port `45731`).
The CLIs are configured with "notification" hooks that POST to it:

| CLI | Integration point |
| --- | --- |
| Claude Code | `Notification` hook in `~/.claude/settings.json` |
| GitHub Copilot CLI | `notification` hook in `~/.copilot/hooks/agentping.json` |
| OpenCode | plugin in `~/.config/opencode/plugins/agentping/` |

The hook payload carries the terminal identity (`TERM_PROGRAM`,
`__CFBundleIdentifier`, iTerm session id, tty), so AgentPing knows which app
and tab to focus later.

Behavior:

- Banner + sound only when the terminal is not the frontmost app.
  Turn this off in the menu with **Only Alert When Terminal Isn't Focused**.
- The banner height fits its content: a short message gives a compact card and
  a long one grows to at most two lines, instead of a fixed empty area.
- A thin countdown bar shows time until auto-dismiss and pauses while your
  pointer is over the banner.
- New alerts while a banner is on screen are grouped into a “+N more” pill
  instead of queueing, and each banner has explicit **Open** / **Dismiss** buttons.
- “Finished” notifications show the agent's answer — the first line, or an
  offline extractive summary (choose in the menu under **Answer Preview**).
  Captured from the stream for OpenCode, and from the transcript for Claude Code
  (`Stop`) and Copilot CLI (`agentStop`).
- The menu bar icon changes to the logo of the CLI that is waiting
  (Claude, Copilot or OpenCode), with a count when several are pending.
- Each banner and menu row uses that CLI's logo, with a small badge for the
  alert kind (permission, question, finished, …).
- Clicking an alert (banner or menu) focuses the terminal, and for Terminal.app
  / iTerm2 selects the exact tab that produced it.
- Returning to the terminal clears that terminal's pending alerts.
- Alerts expire on their own after 15 minutes.

### Icons

Bundled logos: `Resources/logos/claude.png`, `copilot.png`, `opencode.png`.
Sources that have no logo (custom `--source` values, other CLIs) fall back to a
terminal symbol or the alert-kind symbol.

You can override any logo without rebuilding by dropping a square PNG at
`~/.agentping/icons/claude.png` (or `copilot.png`, `opencode.png`). Use a PNG
with a **transparent background** — the menu bar treats icons as template
images, so an opaque image would render as a solid block.

Logos are from [Simple Icons](https://simpleicons.org) (CC0); the marks belong
to their respective owners.

## Requirements

- macOS 13 or newer (tested on macOS 27 / Apple silicon)
- Swift 5.9+ toolchain (`swift --version`). The Xcode command line tools are
  enough — the full Xcode IDE is not required.

## Install

```bash
cd ~/Repos/AgentPing
./scripts/install.sh
```

This builds the app, copies it to `~/Applications/AgentPing.app`, installs the
hooks for every CLI it finds, and launches it. Restart any running CLI sessions
afterwards.

Other scripts:

```bash
./scripts/build.sh          # build only -> build/AgentPing.app
./scripts/install-hooks.sh  # install/refresh just the CLI hooks
./scripts/doctor.sh         # health check (add --test to send a test alert)
./scripts/uninstall.sh      # remove the app and the hooks
```

The installer edits `~/.claude/settings.json` (after making a timestamped
backup) and writes a separate file for Copilot/OpenCode. It is idempotent.

## Manual configuration

### Claude Code

```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "permission_prompt|idle_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|agent_completed",
        "hooks": [
          {
            "type": "command",
            "command": "\"$HOME/.agentping/bin/agentping-hook\" claude",
            "timeout": 5
          }
        ]
      }
    ]
  }
}
```

### Copilot CLI

`~/.copilot/hooks/agentping.json`:

```json
{
  "version": 1,
  "hooks": {
    "notification": [
      {
        "type": "command",
        "matcher": "permission_prompt|elicitation_dialog|agent_idle|agent_completed",
        "bash": "\"$HOME/.agentping/bin/agentping-hook\" copilot",
        "timeoutSec": 5
      }
    ]
  }
}
```

### OpenCode

Copy `adapters/opencode/agentping/` to `~/.config/opencode/plugins/agentping/`.
OpenCode discovers plugins in that folder automatically.

> OpenCode 2.x declares `session.idle` in its event schema but never emits it
> (upstream issue). The plugin listens to the real completion events instead:
> `session.execution.succeeded` / `session.execution.failed`, plus
> `permission.asked`, and reads payloads from `event.data`.

### Anything else

```bash
~/.agentping/bin/agentping "Build finished"
~/.agentping/bin/agentping --kind permission --source "Deploy" "Approve production?"
```

## Menu

- Pending alert list (click to focus that terminal)
- Clear All
- Test Alert
- Play Sound
- Only Alert When Terminal Isn't Focused
- Launch at Login
- Banner Duration (5 / 10 / 20 seconds)
- Answer Preview (First line / Summary)
- Listener status / Setup Instructions

Settings are stored in `UserDefaults` (`com.agentping.app`).

## HTTP API

Used by the hooks; also handy for scripts. Bound to loopback only.

```http
POST /notify
POST /hook        # CLI hook payload (JSON on stdin)
POST /test        # show a test banner
POST /clear       # dismiss all pending alerts
GET  /status      # JSON list of pending alerts
GET  /health
```

Header overrides: `X-AgentPing-Source`, `X-AgentPing-Kind`,
`X-AgentPing-TermProgram`, `X-AgentPing-BundleID`,
`X-AgentPing-ITermSession`, `X-AgentPing-TTY`.

**Authentication.** Every endpoint except `GET /health` requires an
`X-AgentPing-Token` header matching the shared secret in `~/.agentping/token`
(mode `0600`, generated on first launch). Requests that carry a browser
`Origin`/`Referer` header are rejected, which blocks cross-site requests to
localhost from web pages. The bundled hooks and the `agentping` CLI read the
token automatically.

The current port is written to `~/.agentping/port`; hooks read it and fall back
to `45731`. The app tries ports `45731`–`45740`.

## Troubleshooting

**No banner appears.** Check the menu bar bell and `~/.agentping/agentping.log`.
Make sure the app is running and the terminal is not frontmost (or disable
*Only Alert When Terminal Isn't Focused*). OpenCode events are also logged to
`~/.agentping/opencode-plugin.log`.

**Clicking an alert opens the wrong tab/app.** The first click that uses
AppleScript triggers a macOS Automation prompt. Allow AgentPing to control
Terminal/iTerm2 in System Settings → Privacy & Security → Automation. Without
it, AgentPing falls back to activating the whole terminal app.

**Claude Code hook isn't firing.** Run `claude` with `--debug` to see hook
activity, and check that `~/.claude/settings.json` is valid JSON.

**Port already in use.** AgentPing automatically tries the next port; the hooks
read `~/.agentping/port`, so no configuration is needed.

## Security

The listener binds to `127.0.0.1` only and accepts small JSON/plain-text
requests. Hook payloads and transcripts are treated as display text, never
executed. No data leaves the machine, and the app has no third-party
dependencies.

The local endpoint is authenticated with a per-install random token
(`~/.agentping/token`, mode `0600`) and rejects requests carrying a browser
`Origin`/`Referer` header, so web pages can't forge alerts against it. The app
is ad-hoc signed locally, not notarized.
