#!/usr/bin/env bash

# Status line script for tmux status bar
# Shows agent status across all sessions

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/session-status.sh
source "$SCRIPT_DIR/lib/session-status.sh"
# shellcheck source=lib/status-summary.sh
source "$SCRIPT_DIR/lib/status-summary.sh"
# shellcheck source=lib/done-inbox.sh
source "$SCRIPT_DIR/lib/done-inbox.sh"

LAST_STATUS_FILE="$STATUS_LINE_COUNTS_FILE"
COLLECTOR_PID_FILE="$STATUS_DIR/.sidebar-collector.pid"
DETAIL_CONFIG_FILE="$STATUS_DIR/.status-line-detail-enabled"
DETAIL_LIMIT_CONFIG_FILE="$STATUS_DIR/.status-line-detail-limit"

status_line_detail_enabled() {
    local value=""

    value=$(cat "$DETAIL_CONFIG_FILE" 2>/dev/null || true)
    [ -z "$value" ] && value=$(tmux show-option -gqv "@agent-status-line-detail" 2>/dev/null || true)
    [ -z "$value" ] && value=$(tmux show-option -gqv "@agent-status-line-details" 2>/dev/null || true)

    case "$value" in
        on|true|yes|1|compact) return 0 ;;
        *) return 1 ;;
    esac
}

status_line_detail_limit() {
    local value=""

    value=$(cat "$DETAIL_LIMIT_CONFIG_FILE" 2>/dev/null || true)
    [ -z "$value" ] && value=$(tmux show-option -gqv "@agent-status-line-detail-limit" 2>/dev/null || true)
    if [[ "$value" =~ ^[0-9]+$ ]] && [ "$value" -gt 0 ]; then
        printf '%s\n' "$value"
    else
        printf '3\n'
    fi
}

detail_label_for_status() {
    case "$1" in
        tool-running) printf '#[fg=yellow,bold]tool:%s#[default]' "$2" ;;
        working) printf '#[fg=yellow,bold]work:%s#[default]' "$2" ;;
        waiting-approval|ask) printf '#[fg=red,bold]ask:%s#[default]' "$2" ;;
        wait) printf '#[fg=cyan,bold]wait:%s#[default]' "$2" ;;
    esac
}

collect_status_details() {
    local limit="$1"
    local tab=$'\t'
    local session="" pane_id="" window_index="" pane_index=""
    local pane_key="" label=""
    local details=()
    local extra=0

    declare -A pane_labels=()
    declare -A session_first_label=()
    declare -A session_pane_count=()
    declare -A detail_sessions=()

    while IFS=$'\t' read -r session pane_id window_index pane_index; do
        [ -z "$session" ] && continue
        [ -z "$pane_id" ] && continue
        pane_labels["${session}${tab}${pane_id}"]="${session}:${window_index}.${pane_index}"
        [ -z "${session_first_label[$session]:-}" ] && session_first_label[$session]="${session}:${window_index}.${pane_index}"
        session_pane_count[$session]=$(( ${session_pane_count[$session]:-0} + 1 ))
    done < <(tmux list-panes -a -F "#{session_name}${tab}#{pane_id}${tab}#{window_index}${tab}#{pane_index}" 2>/dev/null)

    add_detail() {
        local status="$1"
        local label="$2"
        local detail=""

        detail=$(detail_label_for_status "$status" "$label")
        [ -n "$detail" ] || return 0

        if [ "${#details[@]}" -lt "$limit" ]; then
            details+=("$detail")
        else
            extra=$((extra + 1))
        fi
    }

    local pane_file="" base="" status="" detail=""
    for pane_file in "$PANE_DIR/"*.status; do
        [ -f "$pane_file" ] || continue

        base=$(basename "$pane_file" .status)
        pane_id="${base##*_}"
        session="${base%_${pane_id}}"
        status=$(cat "$pane_file" 2>/dev/null || echo "")

        case "$status" in
            tool-running|working|waiting-approval|ask|wait) ;;
            *) continue ;;
        esac

        pane_key="${session}${tab}${pane_id}"
        label="${pane_labels[$pane_key]:-${session}:${pane_id}}"
        add_detail "$status" "$label"
        detail_sessions[$session]=1
    done

    local status_file=""
    for status_file in "$STATUS_DIR/"*.status; do
        [ -f "$status_file" ] || continue

        session=$(basename "$status_file" .status)
        [[ "$session" == *-remote ]] && continue
        [ -n "${detail_sessions[$session]:-}" ] && continue

        status=$(cat "$status_file" 2>/dev/null || echo "")
        case "$status" in
            tool-running|working|waiting-approval|ask|wait) ;;
            *) continue ;;
        esac

        if [ "${session_pane_count[$session]:-0}" -eq 1 ]; then
            label="${session_first_label[$session]}"
        else
            label="$session"
        fi

        add_detail "$status" "$label"
    done

    if [ "${#details[@]}" -eq 0 ]; then
        return 0
    fi

    printf '%s' "${details[*]}"
    if [ "$extra" -gt 0 ]; then
        printf ' #[fg=colour244]+%s#[default]' "$extra"
    fi
}

collector_running=0
if [ -f "$COLLECTOR_PID_FILE" ]; then
    collector_pid=$(cat "$COLLECTOR_PID_FILE" 2>/dev/null || echo "")
    if [ -n "$collector_pid" ] && kill -0 "$collector_pid" 2>/dev/null; then
        collector_running=1
    fi
fi

detail_enabled=0
detail_config_value=$(cat "$DETAIL_CONFIG_FILE" 2>/dev/null || true)
case "$detail_config_value" in
    on|true|yes|1|compact) detail_enabled=1 ;;
esac

if (( ! detail_enabled )) && [ "$(done_inbox_unread_count)" -eq 0 ] && (( collector_running )) && [ -f "$STATUS_LINE_CACHE_FILE" ]; then
    cat "$STATUS_LINE_CACHE_FILE"
    exit 0
fi

if (( ! detail_enabled )); then
    status_line_detail_enabled && detail_enabled=1
fi

session_has_pane_status() {
    local session="$1"
    local pane_file

    for pane_file in "$PANE_DIR/${session}_"*.status; do
        [ -f "$pane_file" ] && return 0
    done

    return 1
}

# Check for agent processes (Codex) via process polling.
# Hook-managed sessions write per-pane status files, and those files are the
# authoritative source once they exist. Polling is only a bootstrap fallback
# for legacy or first-seen Codex sessions that do not have pane-level state yet.
# We detect active work by checking whether the deepest codex runner has
# spawned subprocesses for sandbox/tool execution.
find_session_codex_pid() {
    find_session_agent_pid "$1" "codex"
}

get_deepest_codex_pid() {
    local codex_pid="$1"
    local child_codex_pid=""

    while :; do
        child_codex_pid=$(pgrep -P "$codex_pid" -f "codex" 2>/dev/null | head -1)
        [ -z "$child_codex_pid" ] && break
        codex_pid="$child_codex_pid"
    done

    echo "$codex_pid"
}

codex_session_is_working() {
    local codex_pid="$1"
    [ -z "$codex_pid" ] && return 1

    local worker_pid
    worker_pid=$(get_deepest_codex_pid "$codex_pid")
    [ -z "$worker_pid" ] && return 1

    pgrep -P "$worker_pid" >/dev/null 2>&1
}

session_title_indicates_ready() {
    local session="$1"
    local title=""
    local saw_ready=1

    while IFS= read -r title; do
        [ -z "$title" ] && continue
        case "$title" in
            *Ready*|*ready*|*Idle*|*idle*)
                saw_ready=0
                ;;
            *Working*|*working*|*Running*|*running*|*Thinking*|*thinking*)
                return 1
                ;;
        esac
    done < <(tmux list-panes -t "$session" -F "#{pane_title}" 2>/dev/null)

    return "$saw_ready"
}

check_agent_processes() {
    while IFS= read -r session; do
        [ -z "$session" ] && continue
        local status_file="$STATUS_DIR/${session}.status"
        local wait_file="$STATUS_DIR/wait/${session}.wait"
        local parked_file="$PARKED_DIR/${session}.parked"
        local current_status=""
        local codex_pid=""

        # Parking is an explicit user decision — never auto-unpark.
        # Unparking only happens via user interaction (hook in better-hook.sh).
        if session_is_fully_parked "$session"; then
            continue
        fi

        current_status=$(cat "$status_file" 2>/dev/null)
        if session_has_pane_status "$session"; then
            continue
        fi

        codex_pid=$(find_session_codex_pid "$session" 2>/dev/null)

        if [ -n "$codex_pid" ]; then
            if session_title_indicates_ready "$session"; then
                echo "done" > "$status_file"
                continue
            fi

            if [ -z "$current_status" ]; then
                # No status file yet — headless session or first detection
                echo "working" > "$status_file"
            elif codex_session_is_working "$codex_pid"; then
                case "$current_status" in
                    "done")
                        echo "working" > "$status_file"
                        ;;
                    "wait")
                        rm -f "$wait_file"
                        echo "working" > "$status_file"
                        ;;
                esac
            fi
        fi
    done < <(tmux list-sessions -F "#{session_name}" 2>/dev/null)
}

expire_wait_timers >/dev/null
check_agent_processes

# Count agent sessions by status
count_agent_status() {
    local working=0
    local waiting=0
    local done=0
    local total_agents=0

    # Check all tmux sessions including SSH remote status
    while IFS= read -r session; do
        [ -z "$session" ] && continue

        if session_is_fully_parked "$session"; then
            continue
        fi

        # Check for SSH remote status file (e.g., reachgpu-remote.status)
        local remote_status_file="$STATUS_DIR/${session}-remote.status"
        local status_file="$STATUS_DIR/${session}.status"

        # Check if we have any status for this session
        if [ -f "$remote_status_file" ] && is_ssh_session "$session"; then
            # SSH session with remote status
            local status=$(cat "$remote_status_file" 2>/dev/null)
            if [ -n "$status" ]; then
                case "$status" in
                    "working"|"tool-running") ((working++)); ((total_agents++)) ;;
                    "done") ((done++)); ((total_agents++)) ;;
                    "wait"|"waiting-approval"|"ask") ((waiting++)); ((total_agents++)) ;;
                esac
            fi
        elif [ -f "$remote_status_file" ] && ! is_ssh_session "$session"; then
            # A remote cache for a non-SSH session is stale and should not override
            # the local session status.
            rm -f "$remote_status_file" 2>/dev/null
            normalize_local_wait_status "$session"
            if [ -f "$status_file" ]; then
                local status=$(cat "$status_file" 2>/dev/null)
                if [ -n "$status" ]; then
                    case "$status" in
                        "working"|"tool-running") ((working++)); ((total_agents++)) ;;
                        "done") ((done++)); ((total_agents++)) ;;
                        "wait"|"waiting-approval"|"ask") ((waiting++)); ((total_agents++)) ;;
                    esac
                fi
            fi
        elif [ -f "$status_file" ]; then
            # Local session status
            normalize_local_wait_status "$session"
            local status=$(cat "$status_file" 2>/dev/null)
            if [ -n "$status" ]; then
                case "$status" in
                    "working"|"tool-running") ((working++)); ((total_agents++)) ;;
                    "done") ((done++)); ((total_agents++)) ;;
                    "wait"|"waiting-approval"|"ask") ((waiting++)); ((total_agents++)) ;;
                esac
            fi
        fi
    done < <(tmux list-sessions -F "#{session_name}" 2>/dev/null)

    echo "$working:$waiting:$done:$total_agents"
}

# Get current status
IFS=':' read -r working waiting done total_agents <<< "$(count_agent_status)"

# Load previous status. Older versions stored only the working count; skip
# notification diffing until we've written the new multi-count format once.
prev_done=""
if [ -f "$LAST_STATUS_FILE" ]; then
    prev_status=$(cat "$LAST_STATUS_FILE" 2>/dev/null || echo "")
    if [[ "$prev_status" == *:* ]]; then
        IFS=':' read -r _ _ prev_done _ <<< "$prev_status"
    fi
fi

# Save current status counts
echo "$working:$waiting:$done:$total_agents" > "$LAST_STATUS_FILE"

# Check if any agent just finished (done count increased)
if [ -n "$prev_done" ] && [ "$done" -gt "$prev_done" ] && ! done_inbox_should_suppress_legacy_done_sound; then
    "$SCRIPT_DIR/play-sound.sh" </dev/null >/dev/null 2>&1 &
    disown 2>/dev/null || true
fi

summary="$(render_status_summary "$working" "$waiting" "$done" "$total_agents")"
if (( detail_enabled )); then
    detail_limit="$(status_line_detail_limit)"
    detail="$(collect_status_details "$detail_limit")"
    ready_detail="$(done_inbox_status_details "$detail_limit")"
    if [ -n "$detail" ] && [ -n "$ready_detail" ]; then
        detail="$detail $ready_detail"
    elif [ -z "$detail" ]; then
        detail="$ready_detail"
    fi

    if [ -n "$detail" ]; then
        if [ -n "$summary" ]; then
            printf '%s %s\n' "$summary" "$detail"
        else
            printf '%s\n' "$detail"
        fi
        exit 0
    fi
fi

printf '%s\n' "$summary"
