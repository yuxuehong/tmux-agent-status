#!/usr/bin/env bash

# fzf target switcher — hierarchical session/window/pane list with management actions.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATUS_DIR="$HOME/.cache/tmux-agent-status"
PARKED_DIR="$STATUS_DIR/parked"
PANE_DIR="$STATUS_DIR/panes"
WAIT_DIR="$STATUS_DIR/wait"

# shellcheck source=lib/session-status.sh
source "$SCRIPT_DIR/lib/session-status.sh"
# shellcheck source=lib/selection-targets.sh
source "$SCRIPT_DIR/lib/selection-targets.sh"
# shellcheck source=lib/done-inbox.sh
source "$SCRIPT_DIR/lib/done-inbox.sh"

status_icon() {
    case "$1" in
        tool-running) printf '\033[1;33m⚙\033[0m' ;;
        working) printf '\033[1;33m⣾\033[0m' ;;
        waiting-approval) printf '\033[1;31m!\033[0m' ;;
        done) printf '\033[1;32m✓\033[0m' ;;
        ask) printf '\033[1;31m?\033[0m' ;;
        wait) printf '\033[1;36m⏸\033[0m' ;;
        parked) printf '\033[1;35mP\033[0m' ;;
        *) printf '\033[90m·\033[0m' ;;
    esac
}

status_label() {
    case "$1" in
        tool-running) echo "tool" ;;
        working) echo "working" ;;
        waiting-approval) echo "approval" ;;
        done) echo "done" ;;
        ask) echo "ask" ;;
        wait) echo "wait" ;;
        parked) echo "parked" ;;
        *) echo "idle" ;;
    esac
}

switcher_pane_has_tracking() {
    local session="$1"
    local pane_id="$2"

    [ -f "$PANE_DIR/${session}_${pane_id}.status" ] ||
        [ -s "$PANE_DIR/${session}_${pane_id}.agent" ] ||
        [ -f "$WAIT_DIR/${session}_${pane_id}.wait" ] ||
        [ -f "$PARKED_DIR/${session}_${pane_id}.parked" ]
}

get_switcher_pane_status() {
    local session="$1"
    local pane_id="$2"

    if switcher_pane_has_tracking "$session" "$pane_id"; then
        get_pane_status "$session" "$pane_id"
    fi
}

best_status_for_panes() {
    local session="$1"
    shift

    local best_status=""
    local best_priority=0
    local pane_id=""
    for pane_id in "$@"; do
        [ -n "$pane_id" ] || continue

        local pane_status pane_priority
        pane_status=$(get_switcher_pane_status "$session" "$pane_id")
        pane_priority=$(status_priority "$pane_status")
        if [ "$pane_priority" -gt "$best_priority" ]; then
            best_priority="$pane_priority"
            best_status="$pane_status"
        fi
    done

    printf '%s\n' "$best_status"
}

pane_agent_badge() {
    local session="$1"
    local pane_id="$2"
    local agent=""

    [ -f "$PANE_DIR/${session}_${pane_id}.agent" ] && agent=$(< "$PANE_DIR/${session}_${pane_id}.agent")
    [ -n "$agent" ] && printf '  \033[2m(%s)\033[0m' "$agent"
}

SWITCHER_STATE_DIR=""
EXPANDED_SESSIONS_FILE=""
EXPANDED_WINDOWS_FILE=""
MODE_FILE=""

configure_state_dir() {
    SWITCHER_STATE_DIR="$1"
    [ -n "$SWITCHER_STATE_DIR" ] || return 2

    mkdir -p "$SWITCHER_STATE_DIR" || return 2
    EXPANDED_SESSIONS_FILE="$SWITCHER_STATE_DIR/expanded_sessions"
    EXPANDED_WINDOWS_FILE="$SWITCHER_STATE_DIR/expanded_windows"
    MODE_FILE="$SWITCHER_STATE_DIR/mode"
    touch "$EXPANDED_SESSIONS_FILE" "$EXPANDED_WINDOWS_FILE"
}

current_mode() {
    local mode=""

    if [ -n "$MODE_FILE" ] && [ -f "$MODE_FILE" ]; then
        mode=$(< "$MODE_FILE")
    fi

    case "$mode" in
        agents) printf 'agents\n' ;;
        *) printf 'tree\n' ;;
    esac
}

set_mode() {
    local mode="$1"

    [ -n "$MODE_FILE" ] || return 0
    case "$mode" in
        tree|agents) printf '%s\n' "$mode" > "$MODE_FILE" ;;
    esac
}

toggle_mode() {
    if [ "$(current_mode)" = "agents" ]; then
        set_mode tree
    else
        set_mode agents
    fi
}

agents_mode_priority() {
    case "$1" in
        waiting-approval|ask) printf '0\n' ;;
        done) printf '1\n' ;;
        tool-running) printf '2\n' ;;
        working) printf '3\n' ;;
        wait) printf '4\n' ;;
        parked) printf '5\n' ;;
        *) printf '6\n' ;;
    esac
}

state_has_line() {
    local file="$1"
    local needle="$2"

    [ -f "$file" ] && grep -Fxq -- "$needle" "$file"
}

state_add_line() {
    local file="$1"
    local needle="$2"

    [ -n "$file" ] || return 0
    state_has_line "$file" "$needle" && return 0
    printf '%s\n' "$needle" >> "$file"
}

state_remove_line() {
    local file="$1"
    local needle="$2"
    local tmp_file=""

    [ -f "$file" ] || return 0
    tmp_file="${file}.tmp.$$"
    awk -v needle="$needle" '$0 != needle { print }' "$file" > "$tmp_file"
    mv -f "$tmp_file" "$file"
}

state_remove_prefixed_lines() {
    local file="$1"
    local prefix="$2"
    local tmp_file=""

    [ -f "$file" ] || return 0
    tmp_file="${file}.tmp.$$"
    awk -v prefix="$prefix" 'index($0, prefix) != 1 { print }' "$file" > "$tmp_file"
    mv -f "$tmp_file" "$file"
}

session_expanded() {
    [ -n "$EXPANDED_SESSIONS_FILE" ] && state_has_line "$EXPANDED_SESSIONS_FILE" "$1"
}

window_expanded() {
    [ -n "$EXPANDED_WINDOWS_FILE" ] && state_has_line "$EXPANDED_WINDOWS_FILE" "$1"
}

toggle_expand() {
    local sel_name="$1"
    local sel_type="$2"
    local scope=""

    scope=$(selection_scope "$sel_name" "$sel_type") || return 0

    case "$scope" in
        session)
            if session_expanded "$sel_name"; then
                state_remove_line "$EXPANDED_SESSIONS_FILE" "$sel_name"
                state_remove_prefixed_lines "$EXPANDED_WINDOWS_FILE" "${sel_name}:w"
            else
                state_add_line "$EXPANDED_SESSIONS_FILE" "$sel_name"
                local pane_session="" window_index=""
                while IFS=$'\t' read -r pane_session window_index; do
                    [ "$pane_session" = "$sel_name" ] || continue
                    [ -n "$window_index" ] || continue
                    state_add_line "$EXPANDED_WINDOWS_FILE" "${sel_name}:w${window_index}"
                done < <(tmux list-panes -a -F "#{session_name}"$'\t'"#{window_index}" 2>/dev/null)
            fi
            ;;
        window)
            if window_expanded "$sel_name"; then
                state_remove_line "$EXPANDED_WINDOWS_FILE" "$sel_name"
            else
                state_add_line "$EXPANDED_SESSIONS_FILE" "${sel_name%%:*}"
                state_add_line "$EXPANDED_WINDOWS_FILE" "$sel_name"
            fi
            ;;
    esac
}

get_switcher_rows() {
    local tab=$'\t'
    declare -A session_seen=()
    declare -A session_windows=()
    declare -A window_seen=()
    declare -A window_name=()
    declare -A window_panes=()
    declare -A pane_cmd=()
    local session_order=()
    local session="" pane_id="" win_idx="" win_name="" cmd="" pane_title=""

    while IFS=$'\t' read -r session pane_id win_idx win_name cmd pane_title; do
        [ -z "$session" ] && continue

        if [ -z "${session_seen[$session]:-}" ]; then
            session_seen[$session]=1
            session_order+=("$session")
        fi

        [ "$pane_title" = "agent-sidebar" ] && continue

        local window_key="${session}:${win_idx}"
        if [ -z "${window_seen[$window_key]:-}" ]; then
            window_seen[$window_key]=1
            session_windows[$session]+="${win_idx} "
            window_name[$window_key]="$win_name"
        fi

        window_panes[$window_key]+="${pane_id} "
        pane_cmd[$pane_id]="$cmd"
    done < <(tmux list-panes -a -F \
        "#{session_name}${tab}#{pane_id}${tab}#{window_index}${tab}#{window_name}${tab}#{pane_current_command}${tab}#{pane_title}" 2>/dev/null)

    done_inbox_switcher_rows

    for session in "${session_order[@]}"; do
        local win_list="${session_windows[$session]:-}"
        local session_panes=()
        local window_index=""
        for window_index in $win_list; do
            local session_window_key="${session}:${window_index}"
            local session_panes_string="${window_panes[$session_window_key]:-}"
            local session_pane=""
            for session_pane in $session_panes_string; do
                session_panes+=("$session_pane")
            done
        done

        local session_status session_icon
        session_status=$(best_status_for_panes "$session" "${session_panes[@]}")
        [ -z "$session_status" ] && session_status=$(get_agent_status "$session")
        session_icon=$(status_icon "$session_status")

        local session_marker="•"
        if [ -n "$win_list" ]; then
            if session_expanded "$session"; then
                session_marker="▾"
            else
                session_marker="▸"
            fi
        fi
        printf 'S\t%s\t%b  %s [session] %s\n' \
            "$session" "$session_icon" "$session_marker" "$session"

        session_expanded "$session" || continue

        for window_index in $win_list; do
            local window_key="${session}:${window_index}"
            local panes_string="${window_panes[$window_key]:-}"
            local panes=()
            local pane=""
            for pane in $panes_string; do
                panes+=("$pane")
            done

            local window_status window_icon
            window_status=$(best_status_for_panes "$session" "${panes[@]}")
            window_icon=$(status_icon "$window_status")
            local window_token="${session}:w${window_index}"
            local window_marker="•"
            if [ -n "$panes_string" ]; then
                if window_expanded "$window_token"; then
                    window_marker="▾"
                else
                    window_marker="▸"
                fi
            fi
            printf 'P\t%s:w%s\t%b    %s [window] %s / %s\n' \
                "$session" "$window_index" "$window_icon" "$window_marker" "$session" "${window_name[$window_key]}"

            window_expanded "$window_token" || continue

            for pane in "${panes[@]}"; do
                local pane_status pane_icon badge
                pane_status=$(get_switcher_pane_status "$session" "$pane")
                pane_icon=$(status_icon "$pane_status")
                badge=$(pane_agent_badge "$session" "$pane")
                printf 'P\t%s:%s\t%b      • [pane] %s / %s : %s [%s]%b\n' \
                    "$session" "$pane" "$pane_icon" "$session" "${window_name[$window_key]}" \
                    "${pane_cmd[$pane]:-shell}" "$(status_label "$pane_status")" "$badge"
            done
        done
    done
}

get_agents_rows() {
    local tab=$'\t'

    {
        local session="" pane_id="" pane_index="" win_idx="" win_name="" cmd="" pane_title=""
        local sequence=0

        while IFS=$'\t' read -r session pane_id pane_index win_idx win_name cmd pane_title; do
            [ -n "$session" ] || continue
            [ -n "$pane_id" ] || continue
            [ "$pane_title" = "agent-sidebar" ] && continue

            local marker_file="$PANE_DIR/${session}_${pane_id}.agent"
            local agent=""
            [ -s "$marker_file" ] || continue
            IFS= read -r agent < "$marker_file" || true
            agent=${agent//$'\r'/}
            agent=${agent//$'\t'/ }
            [ -n "$agent" ] || continue

            local pane_status pane_priority pane_icon
            pane_status=$(get_pane_status "$session" "$pane_id")
            pane_priority=$(agents_mode_priority "$pane_status")
            pane_icon=$(status_icon "$pane_status")

            printf '%d\t%010d\tP\t%s:%s\t%b  %-8s %s:%s.%s [%s] %s\n' \
                "$pane_priority" "$sequence" \
                "$session" "$pane_id" \
                "$pane_icon" "$(status_label "$pane_status")" \
                "$session" "$win_idx" "$pane_index" "$agent" "$win_name"
            sequence=$((sequence + 1))
        done < <(tmux list-panes -a -F \
            "#{session_name}${tab}#{pane_id}${tab}#{pane_index}${tab}#{window_index}${tab}#{window_name}${tab}#{pane_current_command}${tab}#{pane_title}" 2>/dev/null)
    } | LC_ALL=C sort -k1,1n -k2,2n | cut -f3-
}

emit_rows_for_mode() {
    if [ "$(current_mode)" = "agents" ]; then
        get_agents_rows
    else
        get_switcher_rows
    fi
}

get_switcher_list() {
    get_switcher_rows | cut -f3-
}

dispatch_close_job() {
    local sel_name="$1"
    local sel_type="$2"
    local close_cmd=""

    printf -v close_cmd '%q ' "$SCRIPT_DIR/close-target.sh" "$sel_name" "$sel_type"
    tmux run-shell -b "$close_cmd"
}

perform_close() {
    local sel_name="$1"
    local sel_type="$2"

    if selection_requires_confirmation "$sel_name" "$sel_type"; then
        local prompt close_cmd confirm_cmd
        prompt=$(selection_close_prompt "$sel_name" "$sel_type")
        printf -v close_cmd '%q ' "$SCRIPT_DIR/close-target.sh" "$sel_name" "$sel_type"
        printf -v confirm_cmd 'run-shell -b %q' "$close_cmd"
        tmux confirm-before -p "$prompt" "$confirm_cmd"
        sleep 0.2
    else
        dispatch_close_job "$sel_name" "$sel_type"
        sleep 0.1
    fi
}

perform_popup_close() {
    local sel_name="$1"
    local sel_type="$2"

    if selection_requires_confirmation "$sel_name" "$sel_type"; then
        local prompt close_cmd confirm_cmd
        prompt=$(selection_close_prompt "$sel_name" "$sel_type")
        printf -v close_cmd '%q ' "$SCRIPT_DIR/close-target.sh" "$sel_name" "$sel_type"
        printf -v confirm_cmd 'run-shell -b %q' "$close_cmd"
        tmux confirm-before -b -p "$prompt" "$confirm_cmd"
    else
        dispatch_close_job "$sel_name" "$sel_type"
    fi
}

perform_popup_interrupt() {
    local sel_name="$1"
    local sel_type="$2"
    local prompt interrupt_cmd confirm_cmd

    prompt=$(selection_interrupt_prompt "$sel_name" "$sel_type")
    printf -v interrupt_cmd '%q ' "$SCRIPT_DIR/interrupt-target.sh" "$sel_name" "$sel_type"
    printf -v confirm_cmd 'run-shell -b %q' "$interrupt_cmd"
    tmux confirm-before -b -p "$prompt" "$confirm_cmd"
}

emit_close_fzf_actions() {
    local sel_name="$1"
    local sel_type="$2"

    if selection_requires_confirmation "$sel_name" "$sel_type"; then
        printf 'execute-silent(bash %q --popup-close %q %q)+abort\n' \
            "$0" "$sel_name" "$sel_type"
    else
        printf 'execute-silent(bash %q --state-dir %q --close %q %q)+reload(bash %q --state-dir %q --rows)\n' \
            "$0" "$SWITCHER_STATE_DIR" "$sel_name" "$sel_type" "$0" "$SWITCHER_STATE_DIR"
    fi
}

emit_interrupt_fzf_actions() {
    local sel_name="$1"
    local sel_type="$2"

    printf 'execute-silent(bash %q --popup-interrupt %q %q)+abort\n' \
        "$0" "$sel_name" "$sel_type"
}

mark_selection_done_read() {
    local sel_name="$1"
    local sel_type="$2"
    local session pane_id

    session=$(selection_session "$sel_name" "$sel_type")
    while IFS= read -r pane_id; do
        [ -n "$pane_id" ] || continue
        done_inbox_mark_pane_read "$session" "$pane_id"
    done < <(selection_list_panes "$sel_name" "$sel_type")
}

parse_args() {
    SWITCHER_COMMAND=""
    SWITCHER_ARG1=""
    SWITCHER_ARG2=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --state-dir)
                [ $# -ge 2 ] || return 1
                configure_state_dir "$2"
                shift 2
                ;;
            --rows|--rows-tree|--rows-agents|--list|--reset|--reset-rows|--toggle-mode)
                SWITCHER_COMMAND="$1"
                shift
                ;;
            --set-mode|--request-relaunch)
                [ $# -ge 2 ] || return 1
                SWITCHER_COMMAND="$1"
                SWITCHER_ARG1="${2:-}"
                shift 2
                ;;
            --close|--popup-close|--popup-interrupt|--toggle-expand|--close-fzf-actions|--interrupt-fzf-actions|--open-done|--mark-done-target)
                case "$1" in
                    --open-done) [ $# -ge 2 ] || return 1 ;;
                    *) [ $# -ge 3 ] || return 1 ;;
                esac
                SWITCHER_COMMAND="$1"
                SWITCHER_ARG1="${2:-}"
                SWITCHER_ARG2="${3:-}"
                case "$1" in
                    --open-done) shift 2 ;;
                    *) shift 3 ;;
                esac
                ;;
            *)
                return 1
                ;;
        esac
    done
}

request_relaunch() {
    local request="$1"
    local preview_file=""
    local preview_hidden="0"

    [ -n "$SWITCHER_STATE_DIR" ] || return 2
    [ -d "$SWITCHER_STATE_DIR" ] || return 2
    preview_file="$SWITCHER_STATE_DIR/preview-hidden"

    case "$request" in
        toggle-mode)
            toggle_mode
            if [ "$(current_mode)" = "agents" ]; then
                printf '0\n' > "$preview_file"
            else
                printf '1\n' > "$preview_file"
            fi
            ;;
        toggle-preview)
            if [ -f "$preview_file" ]; then
                preview_hidden=$(< "$preview_file")
            fi
            if [ "$preview_hidden" = "1" ]; then
                printf '0\n' > "$preview_file"
            else
                printf '1\n' > "$preview_file"
            fi
            ;;
        *)
            return 2
            ;;
    esac

    : > "$SWITCHER_STATE_DIR/relaunch"
}

# ─── Full reset (shared with sidebar.sh) ──────────────────────────
perform_full_reset() {
    pkill -f "daemon-monitor.sh" 2>/dev/null
    pkill -f "smart-monitor.sh" 2>/dev/null

    # Clear PID files
    find "$STATUS_DIR" -type f -name "*.pid" -delete 2>/dev/null

    # Clear wait files and normalize matching wait statuses back to done
    for wait_file in "$STATUS_DIR/wait"/*.wait; do
        [ ! -f "$wait_file" ] && continue
        session_name=$(basename "$wait_file" .wait)
        [ -f "$STATUS_DIR/${session_name}.status" ] && echo "done" > "$STATUS_DIR/${session_name}.status" 2>/dev/null
        [ -f "$STATUS_DIR/${session_name}-remote.status" ] && echo "done" > "$STATUS_DIR/${session_name}-remote.status" 2>/dev/null
        rm -f "$wait_file" 2>/dev/null
    done

    # Clear temp files
    rm -f "$STATUS_DIR"/.*.status.tmp 2>/dev/null

    # Check each status file and only remove if no agent is running in that session
    for status_file in "$STATUS_DIR"/*.status; do
        [ ! -f "$status_file" ] && continue
        session_name=$(basename "$status_file" .status)
        [[ "$session_name" == *"-remote" ]] && continue

        if [ -f "$STATUS_DIR/wait/${session_name}.wait" ]; then
            continue
        fi

        if session_is_fully_parked "$session_name"; then
            if ! session_has_agent_process "$session_name"; then
                rm -f "$PARKED_DIR/${session_name}_"*.parked 2>/dev/null
                rm -f "$status_file"
            fi
            continue
        fi

        status_value=$(cat "$status_file" 2>/dev/null)
        if [ "$status_value" = "wait" ]; then
            echo "done" > "$status_file" 2>/dev/null
        fi

        if ! session_has_agent_process "$session_name"; then
            rm -f "$status_file"
        fi
    done

    # Restart daemons
    "$SCRIPT_DIR/../smart-monitor.sh" stop >/dev/null 2>&1
    "$SCRIPT_DIR/../smart-monitor.sh" start >/dev/null 2>&1
    "$SCRIPT_DIR/daemon-monitor.sh" </dev/null >/dev/null 2>&1 &
    disown
}

# ─── Flag dispatch ────────────────────────────────────────────────
parse_args "$@" || exit 2

case "${SWITCHER_COMMAND:-}" in
    --rows)
        emit_rows_for_mode
        exit 0
        ;;
    --rows-tree)
        get_switcher_rows
        exit 0
        ;;
    --rows-agents)
        get_agents_rows
        exit 0
        ;;
    --list)
        get_switcher_list
        exit 0
        ;;
    --set-mode)
        set_mode "$SWITCHER_ARG1"
        exit 0
        ;;
    --toggle-mode)
        toggle_mode
        exit 0
        ;;
    --request-relaunch)
        request_relaunch "$SWITCHER_ARG1"
        exit $?
        ;;
    --close)
        perform_close "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --popup-close)
        perform_popup_close "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --popup-interrupt)
        perform_popup_interrupt "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --toggle-expand)
        toggle_expand "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --close-fzf-actions)
        emit_close_fzf_actions "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --interrupt-fzf-actions)
        emit_interrupt_fzf_actions "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --open-done)
        done_inbox_open "$SWITCHER_ARG1"
        exit 0
        ;;
    --mark-done-target)
        mark_selection_done_read "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --reset)
        perform_full_reset
        get_switcher_list
        exit 0
        ;;
    --reset-rows)
        perform_full_reset
        emit_rows_for_mode
        exit 0
        ;;
esac

# ─── Main: fzf picker ────────────────────────────────────────────
if [ -n "${TMUX_AGENT_SWITCHER_STATE_DIR:-}" ]; then
    state_dir="$TMUX_AGENT_SWITCHER_STATE_DIR"
    own_state_dir=0
else
    state_dir=$(mktemp -d "${TMPDIR:-/tmp}/tmux-agent-status-switcher.XXXXXX")
    own_state_dir=1
fi
configure_state_dir "$state_dir"

initial_mode=""
if [ -f "$MODE_FILE" ]; then
    initial_mode=$(< "$MODE_FILE")
fi
case "$initial_mode" in
    tree|agents) ;;
    *)
        initial_mode="${TMUX_AGENT_SWITCHER_MODE:-tree}"
        case "$initial_mode" in
            tree|agents) ;;
            *) initial_mode="tree" ;;
        esac
        set_mode "$initial_mode"
        ;;
esac

preview_file="$state_dir/preview-hidden"
preview_hidden=""
if [ -f "$preview_file" ]; then
    preview_hidden=$(< "$preview_file")
fi
case "$preview_hidden" in
    0|1) ;;
    *)
        if [ "$(current_mode)" = "agents" ]; then
            preview_hidden=0
        else
            preview_hidden=1
        fi
        printf '%s\n' "$preview_hidden" > "$preview_file"
        ;;
esac
if [ "$(current_mode)" = "tree" ]; then
    preview_hidden=1
    printf '1\n' > "$preview_file"
fi

if [ "$own_state_dir" -eq 1 ]; then
    trap 'rm -rf "$state_dir"' EXIT
fi

printf -v switcher_q '%q' "$0"
printf -v state_dir_q '%q' "$state_dir"

tree_tab_bind="execute-silent(bash $switcher_q --state-dir $state_dir_q --toggle-expand {2} {1})+reload(bash $switcher_q --state-dir $state_dir_q --rows)"
if [ -n "${TMUX_AGENT_SWITCHER_STATE_DIR:-}" ]; then
    ctrl_f_bind="execute-silent(bash $switcher_q --state-dir $state_dir_q --request-relaunch toggle-mode)+abort"
    if [ "$(current_mode)" = "agents" ]; then
        tab_bind="execute-silent(bash $switcher_q --state-dir $state_dir_q --request-relaunch toggle-preview)+abort"
    else
        tab_bind="$tree_tab_bind"
    fi
else
    ctrl_f_bind="execute-silent(bash $switcher_q --state-dir $state_dir_q --toggle-mode)+reload(bash $switcher_q --state-dir $state_dir_q --rows)+toggle-preview"
    tab_bind="$tree_tab_bind"
fi

preview_window="right,65%,border-left,wrap"
if [ "$preview_hidden" = "1" ]; then
    preview_window="$preview_window,hidden"
fi

selected=$(emit_rows_for_mode | fzf \
    --ansi \
    --delimiter=$'\t' \
    --with-nth=3.. \
    --no-sort \
    --preview='target={2}; tmux capture-pane -p -e -S -120 -t "${target##*:}" 2>/dev/null' \
    --preview-window="$preview_window" \
    --prompt="  " \
    --header=$'\033[90mctrl-f mode  ctrl-j/k scroll  tab expand/preview  ctrl-c interrupt  ctrl-x close  ctrl-p park  ctrl-w wait  ctrl-r reset\033[0m' \
    --header-first \
    --bind="ctrl-j:down,ctrl-k:up" \
    --bind="tab:$tab_bind" \
    --bind="ctrl-f:$ctrl_f_bind" \
    --bind="ctrl-p:execute-silent(bash '$SCRIPT_DIR/park-target.sh' {2} {1})+reload(bash '$0' --state-dir '$state_dir' --rows)" \
    --bind="ctrl-w:execute-silent(bash '$SCRIPT_DIR/wait-target.sh' {2} {1})+abort" \
    --bind="ctrl-r:reload(bash '$0' --state-dir '$state_dir' --reset-rows)" \
    --bind="ctrl-c:execute-silent(bash '$0' --popup-interrupt {2} {1})+abort" \
    --bind="ctrl-x:execute-silent(bash '$0' --popup-close {2} {1})+abort" \
    --layout=reverse \
    --info=hidden \
    --no-separator \
    --height=100% \
    --margin=0 \
    --padding=0)

# ─── Switch to selected target ────────────────────────────────────
if [ -n "$selected" ]; then
    IFS=$'\t' read -r sel_type sel_name _ <<< "$selected"
    if [ "$sel_type" = "D" ]; then
        done_inbox_open "$sel_name"
    elif [ "$sel_type" != "G" ]; then
        selection_switch_client "$sel_name" "$sel_type"
        mark_selection_done_read "$sel_name" "$sel_type"
    fi
fi
