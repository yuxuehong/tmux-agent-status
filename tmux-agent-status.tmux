#!/usr/bin/env bash

CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default key bindings
default_switcher_key="S"
default_next_done_key="N"
default_wait_key="W"
default_park_key=""

# Get user configuration or use defaults.
switcher_key=$(tmux show-option -gqv "@agent-status-key")
next_done_key=$(tmux show-option -gqv "@agent-next-done-key")
wait_key=$(tmux show-option -gqv "@agent-wait-key")
park_key=$(tmux show-option -gqv "@agent-park-key")

[ -z "$switcher_key" ] && switcher_key="$default_switcher_key"
[ -z "$next_done_key" ] && next_done_key="$default_next_done_key"
[ -z "$wait_key" ] && wait_key="$default_wait_key"
[ -z "$park_key" ] && park_key="$default_park_key"

# Default switcher view: hierarchical Tree or flat Agents.
switcher_default_mode=$(tmux show-option -gqv "@agent-switcher-default-mode")
case "$switcher_default_mode" in
    tree|agents) ;;
    *) switcher_default_mode="tree" ;;
esac

# Switcher style: "popup" (fzf only), "sidebar" (sidebar only), or "both" (default)
switcher_style=$(tmux show-option -gqv "@agent-switcher-style")
[ -z "$switcher_style" ] && switcher_style="popup"

# Display method: "popup" (default, requires tmux 3.2+) or "window" (fallback)
display_method=$(tmux show-option -gqv "@agent-status-display-method")
[ -z "$display_method" ] && display_method="popup"

# Sidebar key (used in "both" mode; in "sidebar" mode the main switcher key is used)
sidebar_key=$(tmux show-option -gqv "@agent-sidebar-key")
[ -z "$sidebar_key" ] && sidebar_key=""

auto_sidebar=$(tmux show-option -gqv "@agent-auto-sidebar")
[ -z "$auto_sidebar" ] && auto_sidebar="off"

status_line_enabled=$(tmux show-option -gqv "@agent-status-line-enabled")
[ -z "$status_line_enabled" ] && status_line_enabled="on"

status_line_detail=$(tmux show-option -gqv "@agent-status-line-detail")
[ -z "$status_line_detail" ] && status_line_detail=$(tmux show-option -gqv "@agent-status-line-details")
[ -z "$status_line_detail" ] && status_line_detail="off"

status_line_detail_limit=$(tmux show-option -gqv "@agent-status-line-detail-limit")
[ -z "$status_line_detail_limit" ] && status_line_detail_limit="3"

status_cache_dir="$HOME/.cache/tmux-agent-status"
mkdir -p "$status_cache_dir"
printf '%s\n' "$status_line_detail" > "$status_cache_dir/.status-line-detail-enabled"
printf '%s\n' "$status_line_detail_limit" > "$status_cache_dir/.status-line-detail-limit"

poll_interval=$(tmux show-option -gqv "@agent-status-poll-interval")

daemon_enabled=$(tmux show-option -gqv "@agent-daemon-enabled")
[ -z "$daemon_enabled" ] && daemon_enabled="on"

hook_index=$(tmux show-option -gqv "@agent-hook-index")
[ -z "$hook_index" ] && hook_index="90"

key_enabled() {
    [ -n "$1" ] && [ "$1" != "off" ] && [ "$1" != "none" ] && [ "$1" != "disabled" ]
}

rollback_codex_resurrect_hook_slot() {
    local did_set="$1"
    local option="$2"
    local expected="$3"
    local current=""
    local incomplete=0

    [ "$did_set" = "1" ] || return 0

    if current=$(tmux show-option -gqv "$option" 2>/dev/null); then
        if [ "$current" = "$expected" ]; then
            if ! tmux set-option -gu "$option" >/dev/null 2>&1; then
                incomplete=1
            fi
        fi
    else
        incomplete=1
    fi

    if current=$(tmux show-option -gqv "$option" 2>/dev/null); then
        if [ "$current" = "$expected" ]; then
            incomplete=1
        fi
    else
        incomplete=1
    fi

    [ "$incomplete" -eq 0 ]
}

register_codex_resurrect_hooks() {
    local restore_enabled=""
    restore_enabled=$(tmux show-option -gqv "@agent-codex-session-restore")
    case "$restore_enabled" in
        on|true) ;;
        *) return 0 ;;
    esac

    local handler_path_q=""
    local expected_post_save=""
    local expected_pre_restore=""
    local expected_post_restore=""
    printf -v handler_path_q '%q' "$CURRENT_DIR/scripts/codex-resurrect.sh"
    expected_post_save="$handler_path_q save"
    expected_pre_restore="$handler_path_q pre-restore"
    expected_post_restore="$handler_path_q post-restore"

    local current_post_save=""
    local current_pre_restore=""
    local current_post_restore=""
    local initial_read_failed=0
    if ! current_post_save=$(tmux show-option -gqv "@resurrect-hook-post-save-layout" 2>/dev/null); then
        initial_read_failed=1
    fi
    if ! current_pre_restore=$(tmux show-option -gqv "@resurrect-hook-pre-restore-all" 2>/dev/null); then
        initial_read_failed=1
    fi
    if ! current_post_restore=$(tmux show-option -gqv "@resurrect-hook-post-restore-all" 2>/dev/null); then
        initial_read_failed=1
    fi
    if [ "$initial_read_failed" -ne 0 ]; then
        tmux display-message "tmux-agent-status: Codex restore hook registration failed; no changes made"
        return 0
    fi

    if [ "$current_post_save" = "$expected_post_save" ] && \
       [ "$current_pre_restore" = "$expected_pre_restore" ] && \
       [ "$current_post_restore" = "$expected_post_restore" ]; then
        return 0
    fi
    if [ -n "$current_post_save" ] || [ -n "$current_pre_restore" ] || [ -n "$current_post_restore" ]; then
        tmux display-message "tmux-agent-status: Codex restore hook conflict; registration skipped"
        return 0
    fi

    local did_set_post_save=0
    local did_set_pre_restore=0
    local did_set_post_restore=0
    local registration_failed=0

    if tmux set-option -go "@resurrect-hook-post-save-layout" "$expected_post_save" 2>/dev/null; then
        did_set_post_save=1
    else
        registration_failed=1
    fi
    if [ "$registration_failed" -eq 0 ]; then
        if tmux set-option -go "@resurrect-hook-pre-restore-all" "$expected_pre_restore" 2>/dev/null; then
            did_set_pre_restore=1
        else
            registration_failed=1
        fi
    fi
    if [ "$registration_failed" -eq 0 ]; then
        if tmux set-option -go "@resurrect-hook-post-restore-all" "$expected_post_restore" 2>/dev/null; then
            did_set_post_restore=1
        else
            registration_failed=1
        fi
    fi

    if [ "$registration_failed" -eq 0 ]; then
        local final_read_failed=0
        if ! current_post_save=$(tmux show-option -gqv "@resurrect-hook-post-save-layout" 2>/dev/null); then
            final_read_failed=1
        fi
        if ! current_pre_restore=$(tmux show-option -gqv "@resurrect-hook-pre-restore-all" 2>/dev/null); then
            final_read_failed=1
        fi
        if ! current_post_restore=$(tmux show-option -gqv "@resurrect-hook-post-restore-all" 2>/dev/null); then
            final_read_failed=1
        fi
        if [ "$final_read_failed" -eq 0 ] && \
           [ "$current_post_save" = "$expected_post_save" ] && \
           [ "$current_pre_restore" = "$expected_pre_restore" ] && \
           [ "$current_post_restore" = "$expected_post_restore" ]; then
            return 0
        fi
    fi

    local rollback_incomplete=0
    if ! rollback_codex_resurrect_hook_slot "$did_set_post_save" "@resurrect-hook-post-save-layout" "$expected_post_save"; then
        rollback_incomplete=1
    fi
    if ! rollback_codex_resurrect_hook_slot "$did_set_pre_restore" "@resurrect-hook-pre-restore-all" "$expected_pre_restore"; then
        rollback_incomplete=1
    fi
    if ! rollback_codex_resurrect_hook_slot "$did_set_post_restore" "@resurrect-hook-post-restore-all" "$expected_post_restore"; then
        rollback_incomplete=1
    fi

    if [ "$rollback_incomplete" -eq 0 ]; then
        tmux display-message "tmux-agent-status: Codex restore hook registration failed; changes rolled back"
    else
        tmux display-message "tmux-agent-status: Codex restore hook rollback incomplete; manual cleanup required"
    fi
}

# Helper to bind the fzf switcher using the configured display method
bind_fzf_switcher() {
    local key="$1"
    local launch=""

    case "$display_method" in
        "window")
            printf -v launch 'env TMUX_AGENT_SWITCHER_MODE=%q %q' \
                "$switcher_default_mode" "$CURRENT_DIR/scripts/hook-based-switcher.sh"
            tmux bind-key "$key" new-window -n "agent-status" "$launch"
            ;;
        "popup"|*)
            printf -v launch 'env TMUX_AGENT_SWITCHER_MODE=%q %q' \
                "$switcher_default_mode" "$CURRENT_DIR/scripts/switcher-popup-loop.sh"
            tmux bind-key "$key" run-shell -b "$launch"
            ;;
    esac
}

case "$switcher_style" in
    popup)
        key_enabled "$switcher_key" && bind_fzf_switcher "$switcher_key"
        ;;
    sidebar)
        key_enabled "$switcher_key" && tmux bind-key "$switcher_key" run-shell "$CURRENT_DIR/scripts/sidebar-toggle.sh"
        ;;
    both|*)
        key_enabled "$switcher_key" && bind_fzf_switcher "$switcher_key"
        key_enabled "$sidebar_key" && tmux bind-key "$sidebar_key" run-shell "$CURRENT_DIR/scripts/sidebar-toggle.sh"
        ;;
esac

# Set up keybinding to switch to next done project
key_enabled "$next_done_key" && tmux bind-key "$next_done_key" run-shell "$CURRENT_DIR/scripts/next-done-project.sh"

# Set up keybinding to put session in wait mode
key_enabled "$wait_key" && tmux bind-key "$wait_key" run-shell "$CURRENT_DIR/scripts/wait-session.sh"

# Set up keybinding to park a session for later
key_enabled "$park_key" && tmux bind-key "$park_key" run-shell "$CURRENT_DIR/scripts/park-session.sh"

register_codex_resurrect_hooks

# Detect iTerm2 Control Mode (tmux -CC) and skip status polling / daemons
# to avoid interfering with the control protocol. Keybindings above are fine.
control_mode=$(tmux display-message -p '#{client_control_mode}' 2>/dev/null)
if [ "$control_mode" = "1" ]; then
    exit 0
fi

# Set up tmux status line integration
if [ -n "$poll_interval" ]; then
    tmux set-option -g status-interval "$poll_interval"
fi

# Check if our status is already in the status-right
if [ "$status_line_enabled" != "off" ] && [ "$status_line_enabled" != "false" ]; then
    current_status_right=$(tmux show-option -gqv status-right)
    if ! echo "$current_status_right" | grep -q "status-line.sh"; then
        tmux set-option -ag status-right " #($CURRENT_DIR/scripts/status-line.sh)"
    fi
fi

if [ "${TMUX_AGENT_STATUS_TEST_STARTUP:-0}" = "1" ]; then
    exit 0
fi

# Set up daemon monitor to ensure smart-monitor is always running
# Start daemon monitor on session created
if [ "$daemon_enabled" != "off" ] && [ "$daemon_enabled" != "false" ]; then
    tmux set-hook -g "session-created[$hook_index]" "run-shell '$CURRENT_DIR/scripts/daemon-monitor.sh'"
fi

# Sidebars are event-driven: wake them when tmux client focus changes so they
# can refresh ACTIVE markers without polling in the pane process.
tmux set-hook -g "client-attached[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh refresh'"
tmux set-hook -g "client-session-changed[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh refresh'"
tmux set-hook -g "after-select-pane[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh refresh'"
tmux set-hook -g "after-select-window[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh refresh'"
tmux set-hook -g "session-window-changed[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh refresh'"
tmux set-hook -g "window-pane-changed[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh refresh'"

# Nudge the collector when tmux structure or names change so cache rebuilds stay
# event-driven instead of waiting for a fallback poll.
collect_hook_index=$((hook_index + 1))
tmux set-hook -g "session-created[$collect_hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "after-kill-pane[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "after-resize-pane[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "after-select-layout[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "after-split-window[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "after-new-window[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "after-rename-window[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "window-linked[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"
tmux set-hook -g "window-unlinked[$hook_index]" "run-shell -b '$CURRENT_DIR/scripts/sidebar-signal.sh collect'"

# Auto-create sidebar in new sessions when explicitly enabled.
if [ "$auto_sidebar" = "on" ] || [ "$auto_sidebar" = "true" ]; then
    sidebar_hook_index=$((hook_index + 2))
    tmux set-hook -g "session-created[$sidebar_hook_index]" "run-shell -b 'sleep 0.5 && $CURRENT_DIR/scripts/sidebar-toggle.sh'"
fi

# Start sidebar data collector daemon (one per tmux server)
if [ "$daemon_enabled" != "off" ] && [ "$daemon_enabled" != "false" ]; then
    "$CURRENT_DIR/scripts/sidebar-collector.sh" </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
fi

# Also start it now if tmux is already running
if tmux list-sessions >/dev/null 2>&1; then
    if [ "$daemon_enabled" != "off" ] && [ "$daemon_enabled" != "false" ]; then
        "$CURRENT_DIR/scripts/daemon-monitor.sh" >/dev/null 2>&1
    fi

    # Create sidebar in all existing sessions that don't have one
    if [ "$auto_sidebar" = "on" ] || [ "$auto_sidebar" = "true" ]; then
        for sess in $(tmux list-sessions -F '#{session_name}' 2>/dev/null); do
            has_sidebar=$(tmux list-panes -t "$sess" -F '#{pane_title}' 2>/dev/null | grep -c "agent-sidebar")
            if [ "$has_sidebar" -eq 0 ]; then
                tmux run-shell -t "$sess" -b "$CURRENT_DIR/scripts/sidebar-toggle.sh" 2>/dev/null
            fi
        done
    fi
fi
