#!/usr/bin/env bash

[[ -n "${_SIDEBAR_SELECTION_LOADED:-}" ]] && return 0
_SIDEBAR_SELECTION_LOADED=1

sidebar_active_selection_index() {
    local current_session="${1:-}"
    local current_pane="${2:-}"
    local current_window="${3:-}"
    local idx
    local window_match=""
    local session_match=""

    for ((idx = SESS_START; idx < SEL_COUNT; idx++)); do
        local sel_name="${SEL_NAMES[$idx]:-}"
        local sel_type="${SEL_TYPES[$idx]:-}"

        case "$sel_type" in
            P)
                local pane_session="${sel_name%%:*}"
                local pane_target="${sel_name#*:}"
                [[ "$pane_session" == "$current_session" ]] || continue
                [[ "$pane_target" == "$current_pane" ]] && {
                    printf '%s\n' "$idx"
                    return 0
                }
                if [[ -z "$window_match" && "$pane_target" == "w${current_window}" ]]; then
                    window_match="$idx"
                fi
                ;;
            S|W)
                if [[ -z "$session_match" && "$sel_name" == "$current_session" ]]; then
                    session_match="$idx"
                fi
                ;;
        esac
    done

    if [[ -n "$window_match" ]]; then
        printf '%s\n' "$window_match"
        return 0
    fi

    if [[ -n "$session_match" ]]; then
        printf '%s\n' "$session_match"
        return 0
    fi

    return 1
}
