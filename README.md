# tmux-agent-status

Sidebar-first AI agent session manager for tmux. It gives each tmux session a persistent status sidebar, keeps a compact summary in the status line, and adds a hierarchical `fzf` target switcher for fast jumps and cleanup across agent sessions, windows, and panes.

Claude Code and Codex CLI are both integrated through hooks, so their states come from agent lifecycle events rather than fragile process polling. Custom agents can still integrate through status files or collector extensions.

[![tmux-agent-status demo screenshot](demo/full.png)](demo/full.mp4)

Demo video: [`demo/full.mp4`](demo/full.mp4)

## Features

- Persistent sidebar in every tmux session
- Hierarchical `fzf` target switcher for quick jumps and close actions
- Hook-based Claude Code and Codex tracking
- Pane-level completion notifications with an unread done inbox
- Wait and park modes for triaging work
- Compact status-line summary with finish notifications
- Works across multi-pane sessions, worktrees, and remote tmux sessions

## Supported Agents

| Agent | Integration | Status |
|-------|-------------|--------|
| [Claude Code](https://docs.anthropic.com/en/docs/claude-code) | Hook-based via `hooks/claude-hook.sh` or `hooks/better-hook.sh` | Stable |
| [Codex CLI](https://github.com/openai/codex) | Hook-based via `hooks/codex-hook.sh` | Stable in plugin, hooks still experimental upstream |
| Custom (Aider, Cline, Copilot CLI, etc.) | Status files or collector extensions | Stable |

All agent sessions can run simultaneously across tmux sessions and panes, each tracked independently.

## Install

With [TPM](https://github.com/tmux-plugins/tpm):

```bash
set -g @plugin 'samleeney/tmux-agent-status'
```

Then press `prefix + I` to install.

On macOS, install a modern Bash before using the sidebar:

```bash
brew install bash
```

The plugin auto-detects Homebrew Bash at `/opt/homebrew/bin/bash` or `/usr/local/bin/bash` when macOS launches scripts with the system Bash 3.2.
If Bash is installed somewhere else, set `TMUX_AGENT_STATUS_BASH` to that path.

By default the plugin:

- Appends the live summary to `status-right`
- Starts the sidebar collector daemon
- Leaves existing tmux panes alone; sidebars are opt-in
- Preserves your existing `status-interval` unless you configure one
- Binds the popup switcher, wait, and next-ready actions
- Does not bind `prefix + o` or `prefix + p` unless you opt into sidebar/park keys

For a local checkout instead of TPM, source the plugin directly from tmux:

```tmux
run-shell ~/yuxhGitHub/tmux-agent-status/tmux-agent-status.tmux
```

## Claude Code Setup

Add hooks to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/.config/tmux/plugins/tmux-agent-status/hooks/better-hook.sh UserPromptSubmit"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/.config/tmux/plugins/tmux-agent-status/hooks/better-hook.sh PreToolUse"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/.config/tmux/plugins/tmux-agent-status/hooks/better-hook.sh Stop"
          }
        ]
      }
    ],
    "Notification": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "~/.config/tmux/plugins/tmux-agent-status/hooks/better-hook.sh Notification"
          }
        ]
      }
    ]
  }
}
```

Claude Code state is tracked entirely through hooks, so the plugin gets precise working/done transitions directly from the agent. If a turn ends while a background task is still running (e.g. a `run_in_background` Bash command), the `Stop` payload's `background_tasks` array keeps the session marked `working` until a later `Stop` reports the task finished — so backgrounded work doesn't show a premature green checkmark.

## Codex CLI Setup

tmux-agent-status supports official [Codex hooks](https://developers.openai.com/codex/hooks).

Enable hooks in `~/.codex/config.toml`:

```toml
[features]
hooks = true
```

For a one-off session, you can also start Codex with `codex --enable hooks`.

To enable Codex tracking globally, add `~/.codex/hooks.json`:

```json
{
  "hooks": {
    "SessionStart": [
      {
        "matcher": "startup|resume",
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.config/tmux/plugins/tmux-agent-status/hooks/codex-hook.sh SessionStart"
          }
        ]
      }
    ],
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.config/tmux/plugins/tmux-agent-status/hooks/codex-hook.sh UserPromptSubmit"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.config/tmux/plugins/tmux-agent-status/hooks/codex-hook.sh PreToolUse"
          }
        ]
      }
    ],
    "PermissionRequest": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.config/tmux/plugins/tmux-agent-status/hooks/codex-hook.sh PermissionRequest"
          }
        ]
      }
    ],
    "PostToolUse": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.config/tmux/plugins/tmux-agent-status/hooks/codex-hook.sh PostToolUse"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash ~/.config/tmux/plugins/tmux-agent-status/hooks/codex-hook.sh Stop"
          }
        ]
      }
    ]
  }
}
```

Restart Codex, then run `/hooks` in the CLI and trust the new command hooks if Codex marks them as pending review. Non-managed command hooks must be trusted before Codex will run them.

Codex state is also hook-based. The handler marks the tmux session or pane `working` on `UserPromptSubmit`, `tool-running` on `PreToolUse`, `waiting-approval` on `PermissionRequest`, returns to `working` on `PostToolUse`, resets to `done` on `Stop`, and seeds resumed sessions on `SessionStart`.

Pane metadata is written to `~/.cache/tmux-agent-status/meta/*.json` with non-sensitive fields such as `session_id`, `turn_id`, `cwd`, `model`, `tool_name`, status, and update time. Raw prompts and shell commands are not persisted; prompt and approval descriptions are stored as lengths only.

For repo-local tracking while working on this plugin, put the same hook shape in `<repo>/.codex/hooks.json`. Codex loads project-local hooks once the project `.codex/` layer is trusted.

## Custom Agent Integration

Integrate any AI coding tool with either of these approaches:

1. Write `working`, `done`, or `wait` to `~/.cache/tmux-agent-status/<session>.status`
2. For pane-level parking or per-pane state, write to `~/.cache/tmux-agent-status/panes/<session>_<pane>.status` and `~/.cache/tmux-agent-status/parked/<session>_<pane>.parked`
3. Extend the collector scan in [`scripts/lib/collect.sh`](scripts/lib/collect.sh) if you want automatic process-based tracking

## Usage

Default mode is popup-first and low-intrusion:

- `prefix + S` opens the hierarchical `fzf` target switcher
- No sidebar is created unless `@agent-auto-sidebar` or a sidebar key is configured

| Key | Action |
|-----|--------|
| `prefix + S` | Open the hierarchical `fzf` target switcher |
| `prefix + N` | Jump to the next inbox item in inbox order |
| `prefix + W` | Put the current session or pane into timed wait mode |

The status bar shows live activity:

- `⚡ agent working`
- `⚡ 3 working ⏸ 1 waiting`
- `✓ All agents ready`
- `✓ All agents ready ready:sonic:2.1 ready:puppy:1.1`
- `⚡ 2 working work:sonic:1.1 work:puppy:1.1`

Parked sessions stay visible in the sidebar and switcher, but are excluded from the status-line summary.

Done panes are tracked separately from generic ready sessions. When a pane moves
from `working`, `tool-running`, `waiting-approval`, `ask`, or `wait` to `done`,
the plugin writes an unread record under
`~/.cache/tmux-agent-status/done-inbox/unread/`, sends a desktop notification
with the pane label, and keeps the item visible in the status line until you
open it. Unread completion records are collapsed by pane, so repeated completed
turns in the same pane keep one visible item and the newest completion replaces
the older one.

Inside the popup switcher:

- Unread completed panes are shown first under `RECENTLY READY`
- `Enter` on a recently-ready row jumps to that pane and marks it read
- `Enter` switches to the selected session, window, or pane
- `Tab` on a session expands or collapses all child windows and panes; `Tab` on a window toggles that window only
- `Ctrl-C` sends a confirmed soft interrupt (`C-c`) to the selected pane, window, or session
- `Ctrl-X` closes the selected pane immediately
- `Ctrl-X` on a window closes that window and all child panes after confirmation
- `Ctrl-X` on a session closes that session and all child windows and panes after confirmation
- `Ctrl-P` parks or unparks the selected session, window, or pane
- `Ctrl-W` opens wait mode for the selected target, or cancels an existing wait
- `Ctrl-R` resets tracked state

Inside the sidebar:

- `x`, `p`, and `w` perform the same close, park, and wait actions without interfering with popup search input

`prefix + N` follows the same top-to-bottom order as the `INBOX` section. The inbox is ordered by session name, then by tmux window order within each session.

Parking, waiting, and closing always apply to the selected scope only:

- selecting a session row affects the whole session
- selecting a window row affects only that window
- selecting a pane row affects only that pane

In multi-window sessions, sidebar and inbox rows labeled with a window name operate on that window, not just the first pane inside it.

## Configuration

```tmux
set -g @agent-status-key "S"
set -g @agent-sidebar-key "off"
set -g @agent-next-done-key "N"
set -g @agent-wait-key "W"
set -g @agent-park-key "off"

set -g @agent-switcher-style "popup"       # popup | sidebar | both
set -g @agent-status-display-method "popup" # popup | window
set -g @agent-sidebar-width "42"
set -g @agent-auto-sidebar "off"           # off | on
set -g @agent-status-line-enabled "on"      # on | off
set -g @agent-status-line-detail "on"       # on | off; show pane labels for active/unread work
set -g @agent-status-line-detail-limit "3"  # max pane labels per status-line segment
set -g @agent-done-inbox "on"               # on | off; persist unread completed panes
set -g @agent-pane-done-notify "on"         # on | off; desktop notification for pane completion
set -g @agent-pane-done-sound "on"          # on | off; play one plugin sound for pane completion
set -g @agent-status-poll-interval ""       # empty preserves your current tmux status-interval
set -g @agent-daemon-enabled "on"           # on | off
set -g @agent-hook-index "90"               # fixed tmux hook array index for reload-safe hooks
```

`@agent-switcher-style "popup"` is the default. It keeps `prefix + S` as the lightweight manager and avoids creating or focusing sidebar panes unless you ask for them. Set `@agent-switcher-style "both"`, `@agent-sidebar-key "o"`, and `@agent-auto-sidebar "on"` to restore the original sidebar-first behavior.

## Notification Sounds

Play a sound when an agent finishes:

```tmux
set -g @agent-notification-sound "chime"
set -g @agent-pane-done-sound "on"
```

Sound options: `chime` (default), `bell`, `fanfare`, `frog`, `speech`, `none`.
Pane completion sound can be disabled separately with `@agent-pane-done-sound "off"`.

## Multi-Agent Deploy

Launch parallel AI coding sessions with isolated git worktrees:

```bash
bash ~/.config/tmux/plugins/tmux-agent-status/scripts/deploy-sessions.sh manifest.json
```

Each session gets a `deploy/<name>` branch, and the plugin tracks the spawned sessions automatically.

## SSH Remote Sessions

Monitor AI agents on remote machines:

```bash
./setup-server.sh <session-name> <ssh-host>
```

Works with cloud VMs, GPU boxes, and any SSH-accessible tmux host.

## How It Works

```text
┌──────────────┐    hooks     ┌──────────────────────────┐
│ Claude Code  ├─────────────►│ ~/.cache/tmux-agent-     │
└──────────────┘              │ status/                  │
                              │ <session>.status         │
┌──────────────┐    hooks     │ panes/*.status           │
│ Codex CLI    ├─────────────►│ wait/*.wait              │
└──────────────┘              │ parked/*.parked          │
                              └─────────────┬────────────┘
┌──────────────┐ status files               │
│ Custom agent ├────────────────────────────┘
└──────────────┘
                                            ▼
                              ┌──────────────────────────┐
                              │ sidebar-collector.sh     │
                              │ writes shared cache and  │
                              │ status summary           │
                              └─────────────┬────────────┘
                                            │
                         ┌──────────────────┼──────────────────┐
                         ▼                  ▼                  ▼
                 ┌──────────────┐   ┌──────────────┐   ┌──────────────┐
                 │ sidebar pane │   │ status line  │   │ fzf switcher │
                 └──────────────┘   └──────────────┘   └──────────────┘
```

- Claude Code support is hook-based
- Codex CLI support is hook-based
- Custom agents can be file-based or process-detected
- The sidebar is the main live view; the `fzf` switcher is the quick jump and close tool

## License

MIT
