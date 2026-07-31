#!/usr/bin/env bash

[[ -n "${_SIDEBAR_LIFECYCLE_LOADED:-}" ]] && return 0
_SIDEBAR_LIFECYCLE_LOADED=1

sidebar_lifecycle_should_check() {
    local now="${1:-0}"
    local last_check="${2:-0}"

    (( now - last_check >= 5 ))
}

sidebar_lifecycle_parent_pid() {
    local shell_pid="${1:-$$}"

    ps -o ppid= -p "$shell_pid" 2>/dev/null | tr -d '[:space:]'
}

sidebar_lifecycle_should_exit() {
    local preview_mode="${1:-0}"
    local self_pane="${2:-}"
    local shell_pid="${3:-$$}"

    if [[ -n "$self_pane" ]]; then
        tmux list-panes -a -F '#{pane_id}' 2>/dev/null | grep -Fxq "$self_pane" || return 0
        return 1
    fi

    if (( preview_mode )) && [[ "$(sidebar_lifecycle_parent_pid "$shell_pid")" == "1" ]]; then
        return 0
    fi

    return 1
}
