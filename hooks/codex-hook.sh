#!/usr/bin/env bash

# Codex hook for tmux-agent-status.
# Hook events are passed as the first argument by the configured Codex command
# hook. The JSON payload is captured once so allowlisted, non-sensitive metadata
# can be extracted; raw prompts and shell commands are not persisted.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

STATUS_DIR="$HOME/.cache/tmux-agent-status"
WAIT_DIR="$STATUS_DIR/wait"
PARKED_DIR="$STATUS_DIR/parked"
PANE_DIR="$STATUS_DIR/panes"
META_DIR="$STATUS_DIR/meta"
REFRESH_FILE="$STATUS_DIR/.sidebar-refresh"
AGENT_NAME="${AGENT_NAME:-codex}"
mkdir -p "$STATUS_DIR" "$WAIT_DIR" "$PARKED_DIR" "$PANE_DIR" "$META_DIR"
[ -f "$REFRESH_FILE" ] || : > "$REFRESH_FILE"

# shellcheck source=../scripts/lib/done-inbox.sh
source "$SCRIPT_DIR/../scripts/lib/done-inbox.sh"

PAYLOAD_FILE="$STATUS_DIR/.codex-hook-payload.$$"
trap 'rm -f "$PAYLOAD_FILE"' EXIT

# Capture the JSON payload once. Metadata writing uses only non-sensitive fields.
cat > "$PAYLOAD_FILE" 2>/dev/null || true

in_remote_session() {
    [ -n "${SSH_CONNECTION:-}" ] || [ -n "${SSH_TTY:-}" ]
}

get_tmux_session() {
    local tmux_session=""

    if [ -n "${TMUX:-}" ] || in_remote_session; then
        tmux_session=$(tmux display-message -p '#{session_name}' 2>/dev/null)

        if [ -z "$tmux_session" ]; then
            if in_remote_session; then
                case "$(hostname -s 2>/dev/null)" in
                    instance-*) tmux_session="reachgpu" ;;
                    keen-schrodinger) tmux_session="sd1" ;;
                    sam-l4-workstation-image) tmux_session="l4-workstation" ;;
                    persistent-faraday) tmux_session="tig" ;;
                    instance-20250620-122051) tmux_session="reachgpu" ;;
                    *) tmux_session=$(hostname -s 2>/dev/null) ;;
                esac
            elif [ -n "${TMUX:-}" ]; then
                local socket_path="${TMUX%%,*}"
                tmux_session=$(basename "$socket_path")
            fi
        fi
    fi

    [ -n "$tmux_session" ] || return 1
    printf '%s\n' "$tmux_session"
}

set_status() {
    local tmux_session="$1"
    local requested_status="$2"
    local session_status="$requested_status"
    local session_priority=0
    local status_file="$STATUS_DIR/${tmux_session}.status"
    local remote_status_file="$STATUS_DIR/${tmux_session}-remote.status"

    if [ -n "${TMUX_PANE:-}" ]; then
        local pane_file="$PANE_DIR/${tmux_session}_${TMUX_PANE}.status"
        local agent_file="$PANE_DIR/${tmux_session}_${TMUX_PANE}.agent"
        local previous_pane_status=""
        previous_pane_status=$(cat "$pane_file" 2>/dev/null || echo "")
        echo "$requested_status" > "$pane_file"
        echo "$AGENT_NAME" > "$agent_file"
        done_inbox_record_transition "$tmux_session" "$TMUX_PANE" "$AGENT_NAME" "$previous_pane_status" "$requested_status" "$PAYLOAD_FILE"

        session_status="done"
        session_priority=$(status_priority "done")
        local existing_pane_file=""
        for existing_pane_file in "$PANE_DIR/${tmux_session}_"*.status; do
            [ -f "$existing_pane_file" ] || continue

            local pane_status=""
            local pane_priority=0
            pane_status=$(cat "$existing_pane_file" 2>/dev/null || echo "")
            pane_priority=$(status_priority "$pane_status")
            if [ "$pane_priority" -gt "$session_priority" ]; then
                session_status="$pane_status"
                session_priority="$pane_priority"
            fi
        done
    fi

    echo "$session_status" > "$status_file"
    if in_remote_session; then
        echo "$session_status" > "$remote_status_file" 2>/dev/null
    fi
}

status_priority() {
    case "$1" in
        tool-running) echo 6 ;;
        working) echo 5 ;;
        waiting-approval|ask) echo 4 ;;
        wait) echo 3 ;;
        done) echo 2 ;;
        parked) echo 1 ;;
        *) echo 0 ;;
    esac
}

write_metadata() {
    local tmux_session="$1"
    local requested_status="$2"

    [ -n "${TMUX_PANE:-}" ] || return 0
    command -v python3 >/dev/null 2>&1 || return 0

    local meta_file="$META_DIR/${tmux_session}_${TMUX_PANE}.json"
    local tmp_file="${meta_file}.tmp.$$"

    python3 - "$PAYLOAD_FILE" "$tmp_file" "$tmux_session" "$TMUX_PANE" "$requested_status" "$HOOK_TYPE" <<'PY' || return 0
import json
import os
import sys
import time

payload_path, output_path, tmux_session, tmux_pane, status, hook_type = sys.argv[1:7]

try:
    with open(payload_path, encoding="utf-8") as fh:
        payload = json.load(fh)
except Exception:
    payload = {}

prompt = payload.get("prompt")
tool_input = payload.get("tool_input")
tool_name = payload.get("tool_name")

metadata = {
    "session": tmux_session,
    "pane": tmux_pane,
    "status": status,
    "hook_event_name": payload.get("hook_event_name") or hook_type,
    "updated_at": int(time.time()),
}

for key in ("session_id", "turn_id", "cwd", "model", "permission_mode"):
    value = payload.get(key)
    if value not in (None, ""):
        metadata[key] = value

if tool_name not in (None, ""):
    metadata["tool_name"] = tool_name

if isinstance(prompt, str):
    metadata["prompt_length"] = len(prompt)

if isinstance(tool_input, dict) and isinstance(tool_input.get("description"), str):
    metadata["approval_description_length"] = len(tool_input["description"])

os.makedirs(os.path.dirname(output_path), exist_ok=True)
with open(output_path, "w", encoding="utf-8") as fh:
    json.dump(metadata, fh, sort_keys=True, separators=(",", ":"))
    fh.write("\n")
PY

    mv -f "$tmp_file" "$meta_file" 2>/dev/null || rm -f "$tmp_file"
}

update_status() {
    local tmux_session="$1"
    local requested_status="$2"

    set_status "$tmux_session" "$requested_status"
    write_metadata "$tmux_session" "$requested_status"
    mark_refresh
}

clear_interaction_overrides() {
    local tmux_session="$1"
    local session_wait_file="$WAIT_DIR/${tmux_session}.wait"
    local session_parked_file="$PARKED_DIR/${tmux_session}.parked"

    if [ -f "$session_wait_file" ]; then
        rm -f "$session_wait_file" "$WAIT_DIR/${tmux_session}_"*.wait 2>/dev/null
    elif [ -n "${TMUX_PANE:-}" ]; then
        rm -f "$WAIT_DIR/${tmux_session}_${TMUX_PANE}.wait"
    fi

    if [ -f "$session_parked_file" ]; then
        rm -f "$session_parked_file" "$PARKED_DIR/${tmux_session}_"*.parked 2>/dev/null
    elif [ -n "${TMUX_PANE:-}" ]; then
        rm -f "$PARKED_DIR/${tmux_session}_${TMUX_PANE}.parked"
    fi
}

mark_refresh() {
    touch "$REFRESH_FILE" 2>/dev/null || true
}

TMUX_SESSION=$(get_tmux_session) || exit 0
HOOK_TYPE="${1:-}"
WAIT_FILE="$WAIT_DIR/${TMUX_SESSION}.wait"
PARKED_FILE="$PARKED_DIR/${TMUX_SESSION}.parked"

case "$HOOK_TYPE" in
    SessionStart)
        if [ ! -f "$WAIT_FILE" ] && [ ! -f "$PARKED_FILE" ]; then
            update_status "$TMUX_SESSION" "done"
        fi
        ;;
    UserPromptSubmit)
        clear_interaction_overrides "$TMUX_SESSION"
        update_status "$TMUX_SESSION" "working"
        ;;
    PreToolUse)
        rm -f "$WAIT_FILE"
        if [ ! -f "$PARKED_FILE" ]; then
            update_status "$TMUX_SESSION" "tool-running"
        else
            mark_refresh
        fi
        ;;
    PermissionRequest)
        rm -f "$WAIT_FILE"
        if [ ! -f "$PARKED_FILE" ]; then
            update_status "$TMUX_SESSION" "waiting-approval"
        else
            mark_refresh
        fi
        ;;
    PostToolUse)
        rm -f "$WAIT_FILE"
        if [ ! -f "$PARKED_FILE" ]; then
            update_status "$TMUX_SESSION" "working"
        else
            mark_refresh
        fi
        ;;
    Stop)
        update_status "$TMUX_SESSION" "done"
        ;;
esac

exit 0
