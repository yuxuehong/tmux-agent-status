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

## Restore Codex Sessions with tmux-resurrect

Codex conversation restore is an optional integration with
[tmux-resurrect](https://github.com/tmux-plugins/tmux-resurrect). It requires
Python 3 and is `off` by default. Install and load tmux-resurrect, then add this
setting before TPM loads the plugins:

```tmux
set -g @plugin 'tmux-plugins/tmux-resurrect'
set -g @agent-codex-session-restore 'on'
```

Reload the tmux configuration, then use tmux-resurrect normally. Its default
keys are `prefix + Ctrl-s` to save and `prefix + Ctrl-r` to restore. Saving a
snapshot does not itself arrange a later restore: after restarting tmux, you
must still invoke tmux-resurrect restore. You can configure tmux-continuum
separately if you want automatic saves or restores; enabling this option does
not enable continuum.

At save time, the plugin adds a `tmux_agent_status_v1` mapping only for panes
that have all of the following:

- a hook-written `.agent` marker exactly equal to `codex`
- metadata whose `session` and `pane` owners match the live pane and whose
  `session_id` is a valid UUID
- a live Codex process below the pane shell in the process tree

The snapshot stores stable session/window/pane coordinates, cwd, and the Codex
session UUID. It does not store a prompt or shell command. Restore therefore
requires the same machine's local Codex session store to still contain that
UUID; copying only the tmux-resurrect snapshot to another machine is not
enough.

Resume is intentionally fail-closed. A pane is skipped unless there is fresh
pre-restore state for the exact same snapshot, the pane was newly created by
that restore and still matches the saved stable coordinates and canonical cwd,
the pane is alive at a supported shell, and it has no existing Codex descendant.
Invalid or conflicting snapshot records and UUIDs are also skipped. The final
`codex resume <UUID>` text is passed to `tmux send-keys` as a literal argument;
snapshot values are not evaluated as shell code.

Do not add `codex` to `@resurrect-processes` while using this integration.
tmux-resurrect could otherwise start an ordinary Codex process first, causing
the exact-session resume to take the safety path and skip a pane that already
has a Codex descendant.

This feature restores Codex conversations only. It does not replay wait or
park timers/modes, and it does not recreate the persistent done inbox from the
snapshot. Those states continue to be managed by the live plugin files and
hooks.

### Automatic restores with tmux-continuum

The [automatic restore configuration example](examples/tmux-auto-restore.conf)
enables automatic restores, saves every five minutes, and allows plugins to
initialize within 60 seconds of tmux server startup. This is a startup cutoff,
not a 60-second wait before every restore. It also disables Oh My Tmux's plugin
updates on startup and configuration reload, since updates can delay loading
tmux-continuum past its restore window.

Keep the plugin declarations in your main configuration, with tmux-resurrect
before tmux-continuum, and load the example before TPM loads the plugins:

```tmux
set -g @plugin 'tmux-plugins/tmux-resurrect'
set -g @plugin 'tmux-plugins/tmux-continuum'
source-file /absolute/path/to/tmux-agent-status/examples/tmux-auto-restore.conf
```

With Oh My Tmux, put these lines in `~/.tmux.conf.local` and use its existing
plugin loader. Update plugins manually with its `prefix + u` binding. The
`tmux_conf_update_plugins_on_*` settings apply only to Oh My Tmux.

After reboot, start tmux manually; the example does not enable OS-level tmux
startup. Changing these settings in an already-running server does not itself
restore a snapshot. Use `prefix + Ctrl-r` for a manual restore. If auto-saving
has already made a new session the latest snapshot, select the desired older
snapshot first, following the [tmux-resurrect recovery instructions](https://github.com/tmux-plugins/tmux-resurrect/blob/master/docs/restoring_previously_saved_environment.md).

### Hook-slot conflicts and manual chaining

The integration owns these three tmux-resurrect option slots:

- `@resurrect-hook-post-save-layout`
- `@resurrect-hook-pre-restore-all`
- `@resurrect-hook-post-restore-all`

If all three are unset, the plugin creates them with tmux's no-overwrite option
and verifies all three values. An option explicitly set to an empty string is
occupied and is never overwritten. If all three already equal the plugin
commands, reload is a no-op. For every non-empty conflicting combination,
including one occupied slot or a partial previous registration, the plugin
displays one conflict message and changes none of them. It never appends text
to an existing hook.

If an atomic create or verification fails, the plugin rolls back only the slots
created by that load and verifies the cleanup. A failed cleanup is reported as
`rollback incomplete; manual cleanup required` rather than claiming a complete
rollback.

With `/absolute/path/to/tmux-agent-status` replaced by the actual plugin path,
the three handler command strings are:

```bash
"/absolute/path/to/tmux-agent-status/scripts/codex-resurrect.sh" save
"/absolute/path/to/tmux-agent-status/scripts/codex-resurrect.sh" pre-restore
"/absolute/path/to/tmux-agent-status/scripts/codex-resurrect.sh" post-restore
```

Do not suffix these command strings with `|| true`. tmux-resurrect appends the
snapshot path to the end of the complete post-save hook command. The handler
wrapper already logs failures and returns zero in hook modes so optional Codex
metadata cannot break tmux-resurrect.

To keep existing hook logic, use one wrapper script that accepts the hook mode
and every argument tmux-resurrect appends, then runs the existing logic and the
Codex handler in sequence. For example:

```bash
#!/usr/bin/env bash
set -u

mode="${1:?missing hook mode}"
shift
codex_handler="/absolute/path/to/tmux-agent-status/scripts/codex-resurrect.sh"

run_chain() {
    local previous_handler="$1"
    local codex_mode="$2"
    shift 2
    local previous_status=0
    local codex_status=0

    "$previous_handler" "$@" || previous_status=$?
    "$codex_handler" "$codex_mode" "$@"
    codex_status=$?

    if [ "$previous_status" -ne 0 ]; then
        return "$previous_status"
    fi
    return "$codex_status"
}

case "$mode" in
    post-save-layout)
        run_chain "/absolute/path/to/existing-post-save" save "$@"
        ;;
    pre-restore-all)
        run_chain "/absolute/path/to/existing-pre-restore" pre-restore "$@"
        ;;
    post-restore-all)
        run_chain "/absolute/path/to/existing-post-restore" post-restore "$@"
        ;;
    *)
        printf 'unknown hook mode: %s\n' "$mode" >&2
        exit 2
        ;;
esac
```

Replace each `existing-*` path with an executable containing the previous hook
logic; use `true` as the previous handler for a slot that had none. The wrapper
captures its exit status, always runs the Codex handler, and then returns the
previous handler's non-zero status in preference to the Codex status; when the
previous handler succeeds, it returns the Codex status. Thus the Codex
handler's fail-soft behavior does not hide an existing hook failure. The
example intentionally does not enable `set -e`, so the Codex handler still runs
after an existing handler fails. The `"$@"` forwarding in the save branch is
essential: it passes the snapshot path to both handlers. Point all three
options at the same executable wrapper:

```tmux
set -g @resurrect-hook-post-save-layout '"/absolute/path/to/resurrect-chain.sh" post-save-layout'
set -g @resurrect-hook-pre-restore-all '"/absolute/path/to/resurrect-chain.sh" pre-restore-all'
set -g @resurrect-hook-post-restore-all '"/absolute/path/to/resurrect-chain.sh" post-restore-all'
```

When you configure this wrapper manually, leave
`@agent-codex-session-restore` off (or omit it). The wrapper invokes the Codex
handlers directly and leaving automatic registration off avoids a conflict
message on each plugin reload.

For diagnostics, inspect the registered strings with `tmux show-option -gqv`
for each option above and look for `tmux_agent_status_v1` lines in the current
tmux-resurrect `last` snapshot. You can also run a handler command manually;
Python, tmux, process-scan, snapshot, or metadata errors are printed concisely
to stderr even though supported hook modes deliberately return success.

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

- `Ctrl-F` toggles between **Tree** and **Agents** views
- **Tree** is the default hierarchical session/window/pane view and includes the persistent `RECENTLY READY` inbox
- **Agents** is a flat list of panes with a non-empty `.agent` marker; it excludes the sidebar pane and shows tracked panes even when their status is idle or unknown
- Agents are ordered by `waiting-approval`/`ask`, `done`, `tool-running`, `working`, `wait`, `parked`, then other/idle status, preserving tmux pane order within each group
- Agents does not duplicate inbox event rows or consume unread records; selecting its live pane row still marks that pane's events read
- Unread completed panes are shown first under `RECENTLY READY`
- `Enter` on a recently-ready row jumps to that pane and marks it read
- `Enter` switches to the selected session, window, or pane
- In Tree, `Tab` on a session expands or collapses all child windows and panes; `Tab` on a window toggles that window only
- In popup Agents, `Tab` shows or hides the pane preview; the visible preview uses a larger `75% x 60%` popup, while Tree and hidden-preview mode keep the compact `60 x 14` popup
- `Ctrl-C` sends a confirmed soft interrupt (`C-c`) to the selected pane, window, or session
- `Ctrl-X` closes the selected pane immediately
- `Ctrl-X` on a window closes that window and all child panes after confirmation
- `Ctrl-X` on a session closes that session and all child windows and panes after confirmation
- `Ctrl-P` parks or unparks the selected session, window, or pane
- `Ctrl-W` opens wait mode for the selected target, or cancels an existing wait
- `Ctrl-R` resets tracked state and reloads the current view without changing its mode

With `@agent-status-display-method "window"`, the switcher stays in a tmux
window instead of nesting popups. `Ctrl-F` reloads the selected mode in place;
Tree-style Tab remains a safe expand/no-op reload in this fallback.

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
set -g @agent-switcher-default-mode "tree"  # tree | agents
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
