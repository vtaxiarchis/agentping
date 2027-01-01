# <img src="docs/logo.png?v=5" width="32" height="32" align="absmiddle" alt=""> AgentPing

> A tiny native macOS menu bar app that pings you when a terminal AI agent is
> waiting for you — a permission prompt, a question, or a finished turn.

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2013%2B-blue)
[![CI](https://github.com/vtaxiarchis/agentping/actions/workflows/ci.yml/badge.svg)](https://github.com/vtaxiarchis/agentping/actions/workflows/ci.yml)

Works with **Claude Code**, **GitHub Copilot CLI**, and **OpenCode** — no
Electron, no background service, no account. Just a Swift app and small hooks
that tell it when something needs your attention.

<p align="center">
  <img src="docs/native-notification.svg?v=5" alt="AgentPing native macOS notification: Claude Code — Permission needed" width="460">
  <br>
  <sub><b>Native macOS notification</b> — the default. Click it to jump straight to the terminal tab.</sub>
</p>

<p align="center">
  <img src="docs/banner-claude.svg?v=2" alt="Floating banner: Claude Code needs permission to use Bash" width="430"><br>
  <img src="docs/banner-copilot.svg?v=2" alt="Floating banner: Copilot CLI is waiting for an answer about the deploy" width="430"><br>
  <img src="docs/banner-opencode.svg?v=2" alt="Floating banner: OpenCode finished and added dark-mode support" width="430"><br>
  <sub><b>Floating banner</b> — optional glass card, one look per CLI (Claude Code, Copilot CLI, OpenCode)</sub>
</p>

<p align="center">
  <img src="docs/settings.png?v=3" alt="AgentPing Settings window" width="340">
  <br>
  <sub><b>Settings</b> — every preference in one native window: notification style, sounds, banner, quiet hours, hotkey, icons and updates.</sub>
</p>

**Choose your style** from the menu bar: **Notification Style ▸ Notification Center / Floating banner / Both**.

---

## Contents

- [What it does](#what-it-does)
- [Requirements](#requirements)
- [Quick start](#quick-start)
- [How it works](#how-it-works)
- [The menu](#the-menu)
- [Customization](#customization)
- [HTTP API & security](#http-api--security)
- [Troubleshooting](#troubleshooting)
- [Building from source](#building-from-source)
- [License](#license)

---

## What it does

- **Your choice of notification** — a native **Notification Center** alert
  (default), the richer **Floating banner**, or **Both**. Click either one to
  focus the terminal.
- **Only when the terminal tab isn't focused** for permission/question prompts —
  it detects the exact tab (Terminal, iTerm2, Ghostty, WezTerm, kitty), so a
  prompt in a background tab still fires while one on screen doesn't. "Finished"
  notifications always fire.
- **Quotes the answer** — the first line, or an offline extractive summary
  (choose in the menu).
- **Menu bar** shows the waiting CLI's logo with a count, or your chosen idle
  icon (AgentPing mark, terminal, bolt, …).
- **Click to focus** the exact terminal tab/session/pane where supported:
  Terminal.app, iTerm2, Ghostty, Warp release channels, WezTerm, kitty,
  **tmux** and **Zellij** panes, plus **VS Code, Cursor, VSCodium, Windsurf
  and Insiders** integrated terminals via the bundled **AgentPing Focus**
  companion extension (install it from Setup). For **OpenCode**, AgentPing
  resolves the live TUI process and its current terminal identity from the
  process list, so alerts follow the TUI even when OpenCode's long-lived
  service carries stale terminal environment variables. For **Zed**, AgentPing
  uses `zed --focus-terminal` automatically when the installed Zed CLI
  supports it; until then Zed gets window-level focus and replies stay disabled
  there. Alacritty is best-effort per window.
- **Global hotkey** — press **⌃⌥A** (default) from any app to jump straight to
  the newest waiting agent. Rebind it in Settings by clicking the shortcut and
  pressing a new key combination; a collision is reported instead of failing
  silently.
- **Smart details**: a glassy card with a glowing source badge, colored kind pill,
  folder chip, gradient countdown bar that pauses on hover (with a **Paused**
  chip), grouped "+N more" alerts, explicit **Open** / **Dismiss** /
  **Snooze 1h** buttons, and a snappy slide-in.
- **Reply from a banner** — for question and idle alerts, type a short reply
  directly in the banner and press Return or **Send**. OpenCode replies are
  delivered through OpenCode's own API to the exact session that raised the
  alert; Claude Code / Copilot CLI alerts focus the exact terminal tab, paste
  the reply and press Return. Can be turned off under **Reply from Banner** or
  in Settings.
- **Native notification actions** — **Reply**, **Open**, **Dismiss** and
  **Snooze agent 1h** right on Notification Center alerts. Question and idle
  alerts accept a text reply from Notification Center without opening the
  banner, using the same routing as banner replies.
- **Per-agent snooze** — **Snooze 1h** on a banner or notification silences only
  that agent/session for an hour. The menu bar's **Snooze all 1 hour** still
  silences everything globally.
- **One-click hook setup** — the Setup window detects Claude Code, Copilot CLI
  and OpenCode, shows whether each CLI and its hooks are installed, and can
  install, reinstall or uninstall them (or **Install All**) without
  copy-pasting anything. It also installs the **AgentPing Focus** extension
  into detected VS Code-family editors for exact integrated-terminal tabs.
- **Shortcuts & Spotlight actions** — App Intents for **Test Alert**, **Jump to
  Latest Alert**, **Toggle Do Not Disturb** and **Mute CLI**.
- **Native Settings window** — grouped preferences with live **Notification**
  and **Accessibility** permission status (with Grant / Settings buttons), a
  live sound preview, minute-precision quiet hours, snooze, reply toggle, live
  idle-icon preview, and a rebindable global hotkey.

---

## Requirements

- macOS **13+** (tested on macOS 27, Apple silicon)
- **Swift 5.9+** toolchain. The Xcode *Command Line Tools* are enough — no
  full Xcode needed:

  ```bash
  xcode-select --install   # if `swift --version` fails
  ```

- `jq` (optional, only used to patch the Claude Code settings file). Install
  with `brew install jq` if you use Claude Code.

---

## Quick start

**Homebrew** (installs the app):

```bash
brew tap vtaxiarchis/homebrew-agentping
brew install --cask agentping
```

or **download the app** from the
[latest release](https://github.com/vtaxiarchis/agentping/releases/latest), unzip
it, and move `AgentPing.app` into `~/Applications`.

or **build from source** (builds + installs the app *and* the hooks):

```bash
git clone https://github.com/vtaxiarchis/agentping.git
cd AgentPing
./scripts/install.sh
```

The app only listens; your agents won't reach it until the hooks are in place.
If you installed via Homebrew or a downloaded build, open
**Setup Instructions…** in the menu bar and use the one-click **Install All** /
per-CLI **Install** buttons, or run:

```bash
cd path/to/AgentPing && ./scripts/install-hooks.sh
```

The hooks live under `~/.claude`, `~/.copilot`, and `~/.config/opencode`.

`./scripts/install.sh` does all of that in one go:

1. Builds the app and copies it to `~/Applications/AgentPing.app`.
2. Installs the hooks for every CLI it finds (Claude Code, Copilot CLI, OpenCode).
3. Launches the app — look for the icon in your menu bar.

Restart any already-open CLI sessions so they pick up the hooks.

> The app is ad-hoc signed, so Gatekeeper prompts the first time you open it —
> right-click → **Open**. (Developer ID notarization is on the roadmap.)

---

## How it works

AgentPing runs a tiny HTTP listener on `127.0.0.1` (default port `45731`).
Each CLI is configured with a "notification" hook that POSTs to it:

| CLI | Integration point |
| --- | --- |
| Claude Code | `Notification` + `Stop` hooks in `~/.claude/settings.json` |
| GitHub Copilot CLI | `notification` + `agentStop` hooks in `~/.copilot/hooks/agentping.json` |
| OpenCode | plugin in `~/.config/opencode/plugins/agentping/` |

The payload carries the terminal identity (`TERM_PROGRAM`,
`__CFBundleIdentifier`, iTerm session id, tty, Warp focus link, WezTerm pane
id, kitty window id and socket), so AgentPing knows which app and tab to focus
when you click **Open**.

`scripts/install-hooks.sh` does all of this automatically (and idempotently,
with a timestamped backup of `settings.json`). See below for the exact snippets
if you'd rather do it by hand.

### Manual configuration

**Claude Code** — `~/.claude/settings.json`:

```json
{
  "hooks": {
    "Notification": [
      {
        "matcher": "permission_prompt|agent_needs_input|elicitation_dialog|elicitation_url_dialog|agent_completed",
        "hooks": [
          { "type": "command", "command": "\"$HOME/.agentping/bin/agentping-hook\" claude", "timeout": 5 }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          { "type": "command", "command": "\"$HOME/.agentping/bin/agentping-hook\" claude", "timeout": 5 }
        ]
      }
    ]
  }
}
```

**Copilot CLI** — `~/.copilot/hooks/agentping.json`:

```json
{
  "version": 1,
  "hooks": {
    "notification": [
      {
        "type": "command",
        "matcher": "permission_prompt|elicitation_dialog",
        "bash": "\"$HOME/.agentping/bin/agentping-hook\" copilot",
        "timeoutSec": 5
      }
    ],
    "agentStop": [
      {
        "type": "command",
        "bash": "\"$HOME/.agentping/bin/agentping-hook\" copilot",
        "timeoutSec": 5
      }
    ]
  }
}
```

**OpenCode** — copy the plugin folder:

```bash
mkdir -p ~/.config/opencode/plugins/agentping
cp adapters/opencode/agentping/index.ts ~/.config/opencode/plugins/agentping/
```

> OpenCode 2.x declares `session.idle` in its event schema but never emits it.
> The plugin listens to `session.execution.succeeded` / `.failed` instead.

**Anything else** — send an alert from any script:

```bash
~/.agentping/bin/agentping "Build finished"
~/.agentping/bin/agentping --kind permission --source "Deploy" "Approve production?"
```

---

## The menu

Click the menu bar icon to:

- See pending alerts (click one to focus its terminal)
- **Settings…** — a native window with every preference, grouped: live permission
  status, notifications, sound preview, floating banner, do not disturb, idle
  icon preview, rebindable global hotkey, mute, updates
- **History** — the last 20 alerts (persisted in `~/.agentping/history.json`, 0600); click one to jump back to its terminal, or **Clear History**
- **Clear All**
- **Test Alert** (cycles Claude → Copilot → OpenCode)
- **Play Sound**
- **Alert Sound** (Distinct per kind / Same for all)
- **Only Alert When Terminal Isn't Focused**
- **Notification Style** (Floating banner / Notification Center / Both)
- **Do Not Disturb** (minute-precision quiet hours) · **Snooze all 1 hour** (both also in Settings)
- **Mute** (per CLI: Claude / Copilot / OpenCode)
- **Launch at Login**
- **Banner Duration** (5 / 10 / 20 s)
- **Idle Icon** (AgentPing / Terminal / Bolt / Radiowaves / Bell / Eye / Waveform)
- **Answer Preview** (First line / Summary)
- **Reply from Banner** (turn inline replies on/off)
- **Setup Instructions…** (one-click hook installer, plus copy-paste setup snippets)
- **Check for Updates…** (manual) · **Check for Updates Automatically** (daily on launch)

Settings are stored in `UserDefaults` (`com.vtaxiarchis.agentping`).

---

## Customization

### Reply from banner

For **question** and **idle** alerts the floating banner shows a reply field.
Type a short answer and press Return (or click **Send**):

- **OpenCode** — replies are sent with `opencode api session.prompt` using the
  alert's session ID, so they always land in the session that raised the alert
  even when several OpenCode sessions are open. Clicking Open refreshes the
  alert from the live OpenCode TUI process (`ps` + `lsof` cwd/TTY/terminal env),
  fixing stale service environments in iTerm2, VS Code-family editors,
  Terminal.app and tmux/Zellij; if several TUIs share the same directory it
  distinguishes by reported TTY and avoids guessing when ambiguous.
- **Claude Code / Copilot CLI** — AgentPing focuses the exact terminal tab,
  pastes the reply and presses Return. Inside **tmux** it selects the target
  window/pane (`tmux select-window` / `select-pane`) and resolves the hosting
  terminal tab through the attached tmux client's tty. Inside **Zellij** it
  switches to the pane's tab and runs `zellij action focus-pane-id`. Inside
  **VS Code / Cursor / VSCodium / Windsurf / Insiders** the bundled AgentPing
  Focus extension selects the terminal whose shell tty matches the alert and
  confirms the selection before AgentPing pastes. **Zed** replies stay disabled
  until its CLI provides `--focus-terminal`. On macOS 27.3+ this needs permission
  under **System Settings → Privacy & Security → System & App Protection
  Override** (either **Choose Apps** limited to your terminal apps, or
  **Override System Protections**). With a limited grant, set the terminal to
  **At Any Time** to avoid repeat prompts. Earlier macOS versions use the
  **Accessibility** pane.
- Replies are single-line (newlines are folded into spaces) and the previous
  clipboard contents are restored afterwards.
- **Native Notification Center replies** — question and idle alerts also get a
  text-input **Reply** action (type an answer and press **Send**). It uses the
  same `ReplySender` routing as the banner: OpenCode API by session ID, or
  exact-tab focus + paste for Claude Code / Copilot CLI. The action is not
  shown on notifications posted while replies are disabled.
- To disable reply fields entirely, uncheck **Reply from Banner** in the menu or
  **Settings → Floating banner → Reply from banner**.

### Notification style

**Notification Style** in the menu switches between:

- **Notification Center** (default) — a standard macOS alert that respects Focus
  modes; clicking it focuses the terminal.
- **Floating banner** — the polished in-app glass card with the CLI logo,
  kind pill, answer preview, folder chip, gradient countdown bar, and
  **Open** / **Snooze 1h** / **Dismiss** buttons.
- **Both** — the banner plus a Notification Center entry.

### Icons

Bundled logos live in `Resources/logos/`. Override any without rebuilding by
dropping a square PNG at:

```
~/.agentping/icons/claude.png
~/.agentping/icons/copilot.png
~/.agentping/icons/opencode.png
```

Use a **transparent** background — the menu bar treats icons as template images,
so an opaque image renders as a block. (Logos from
[Simple Icons](https://simpleicons.org), CC0.)

### Answer preview

"Finished" notifications show either the **first line** of the answer or an
**offline extractive summary** (Apple NaturalLanguage). Apple's sentence model
downloads once the first time you pick Summary; after that it's fully offline.

### Shortcuts & App Intents

Four actions are exposed to Shortcuts, Spotlight and Siri:
**Test Alert**, **Jump to Latest Alert**, **Toggle Do Not Disturb**, and
**Mute CLI** (Claude Code / Copilot CLI / OpenCode). They run in the background
without opening the app.

---

## HTTP API & security

The listener binds to `127.0.0.1` only. Endpoints:

```http
POST /notify     # send an alert (JSON or text)
POST /hook       # CLI hook payload (JSON on stdin)
POST /test       # show a test banner
POST /clear      # dismiss all pending alerts
GET  /status     # JSON list of pending alerts
GET  /health     # liveness probe (no auth)
```

Header overrides: `X-AgentPing-Source`, `X-AgentPing-Kind`,
`X-AgentPing-TermProgram`, `X-AgentPing-BundleID`, `X-AgentPing-ITermSession`,
`X-AgentPing-TTY`, `X-AgentPing-Warp-Focus-URL`, `X-AgentPing-WezTerm-Pane`,
`X-AgentPing-Kitty-Window`, `X-AgentPing-Kitty-Listen-On`,
`X-AgentPing-Tmux-Pane`, `X-AgentPing-Tmux-Socket`,
`X-AgentPing-Zellij-Pane`, `X-AgentPing-Zellij-Session`.

**Authentication.** Every endpoint except `GET /health` requires an
`X-AgentPing-Token` header matching the secret in `~/.agentping/token` (mode
`0600`, generated on first launch). Requests carrying a browser
`Origin`/`Referer` header are rejected, blocking cross-site requests from web
pages. The hooks and `agentping` CLI read the token automatically.

The current port is written to `~/.agentping/port`; the app tries ports
`45731`–`45740`.

**Privacy.** No telemetry. Hook payloads and transcripts are treated as display
text, never executed. The only network calls are Apple's sentence-embedding
model (one-time, on demand) and an update check against the GitHub Releases API
(a plain `GET`, no data sent) — manually via **Check for Updates…**, or once a
day on launch when **Check for Updates Automatically** is enabled (turn it off
in the menu if you prefer).

---

## Troubleshooting

**An old blue icon still appears in notifications after upgrading.** macOS
resolves the notification icon by bundle ID (`com.vtaxiarchis.agentping`), so it can
keep showing the icon from an older cached entry or from another registered
copy of `AgentPing.app`. First find every copy:

```bash
mdfind "kMDItemCFBundleIdentifier == 'com.vtaxiarchis.agentping'"
ls -d /Applications/AgentPing.app ~/Applications/AgentPing.app 2>/dev/null
```

Remove any old copies (such as an earlier Homebrew install in
`/Applications`, stale clones, or `build/` folders), then run
`./scripts/install.sh` from the latest checkout (it warns about duplicates)
and log out and back in. If it persists, turn AgentPing's notifications off
and on in *System Settings → Notifications*, or run
`killall NotificationCenter usernoted Dock`. When building from source, always
launch the installed app bundle — do not run the bare
`.build/release/AgentPing` binary directly.

**No banner appears.** Check the menu bar icon and `~/.agentping/agentping.log`.
Make sure the app is running, and the terminal isn't frontmost (or disable
*Only Alert When Terminal Isn't Focused*). OpenCode events are also logged to
`~/.agentping/opencode-plugin.log`.

**VS Code / Cursor integrated terminal opens the wrong tab or can't reply.**
Open **Setup Instructions…** and install (or reinstall) the **AgentPing Focus**
extension for your editor, then restart the editor or reload its window. The
extension only focuses the terminal whose shell tty matches the alert; if it
isn't running, AgentPing raises the project window and refuses to paste replies
rather than guessing. Zed exact-tab focus needs a Zed CLI with
`--focus-terminal`; on Zed 1.33 AgentPing raises the matching window and replies
are disabled.

**Clicking an alert opens the wrong tab/app.** For Terminal, iTerm2 and Ghostty,
the first AppleScript click triggers a macOS Automation prompt — allow AgentPing
to control the terminal in *System Settings → Privacy & Security → Automation*.
Without it (or on Ghostty older than 1.3), AgentPing falls back to activating
the whole app. WezTerm uses `wezterm cli` and kitty needs remote control enabled
(`allow_remote_control yes`, which exports `KITTY_LISTEN_ON`). Warp needs a
recent version that exports `WARP_FOCUS_URL`. Alacritty has no scripting API:
per-window focus is best-effort and needs Accessibility access; otherwise the
app is activated.

**Claude Code hook isn't firing.** Run `claude --debug` and check that
`~/.claude/settings.json` is valid JSON.

**Port already in use.** AgentPing picks the next free port; the hooks read
`~/.agentping/port`, so no config needed.

**Diagnostics:**

```bash
./scripts/doctor.sh          # health check
./scripts/doctor.sh --test   # + send a test alert
```

---

## Building from source

For native notifications, launch `build/AgentPing.app` after `./scripts/build.sh`.
The standalone `swift build` binary lacks the app bundle and its icon.

```bash
swift build -c release        # binary in .build/release/
swift test                    # unit tests (needs Xcode locally; CI runs them)
./scripts/build.sh            # full universal .app in build/AgentPing.app
./scripts/install.sh          # build + install to ~/Applications + hooks
./scripts/uninstall.sh        # remove the app and hooks
```

The code is split into two targets: `AgentPingCore` (pure parsing/formatting
logic) and the `AgentPing` app (UI + server). Tests target `AgentPingCore`.

CI runs `swift test` and packages a universal `.app` on every push and PR
(`.github/workflows/ci.yml`).

### Releasing

Push a `v*` tag and CI builds, tests, and publishes the release automatically
(`.github/workflows/release.yml`):

```bash
git tag v1.8.1
git push origin v1.8.1
```

The release ships `AgentPing-macOS-universal.zip` (ad-hoc signed). If you set a
`CODE_SIGN_IDENTITY` repository secret, it's re-signed with a Developer ID and
hardened runtime instead.

---

## Security

The listener binds to `127.0.0.1` only, is authenticated with a per-install
random token (`~/.agentping/token`, mode `0600`), rejects browser-originated
requests (Origin/Referer) and non-loopback `Host` headers, and compares the
token in constant time. Hooks also check the app is still running (a PID guard)
before sending the token, so a stale port file after a crash can't leak it. Hook
payloads and transcripts are treated as display text, never executed. Logs and
the `~/.agentping` directory are private to your user (`0600`/`0700`). No user
data leaves the machine, and the app has no third-party dependencies.

Trust model: the token blocks remote hosts, other users, and web pages. A
process already running *as your user* could read the token file, but it could
already read your files directly — that boundary can't be raised by an app.

The app is ad-hoc signed and **not notarized**. Distribute as source, or use a
Developer ID + notarization for a hardened binary release.

---

## License

[MIT](LICENSE) © 2026 Vaios Taxiarchis
