#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
TEST_HOME="$TMP_DIR/home"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
SIDEBAR_CLIENT_DIR="$STATUS_DIR/sidebar-clients"
LEAKED_PID=""
LEAKED_PID_MATCH=""
TMUX_SOCKET="$TMP_DIR/tmux.sock"

mkdir -p "$TEST_HOME"

cleanup() {
    if [[ -n "$LEAKED_PID" ]] && kill -0 "$LEAKED_PID" 2>/dev/null; then
        leaked_command="$(ps -o command= -p "$LEAKED_PID" 2>/dev/null || true)"
        if [[ -n "$LEAKED_PID_MATCH" && "$leaked_command" == *"$LEAKED_PID_MATCH"* ]]; then
            kill -KILL "$LEAKED_PID" 2>/dev/null || true
        fi
    fi

    env HOME="$TEST_HOME" tmux -S "$TMUX_SOCKET" kill-server >/dev/null 2>&1 || true
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

tmux_cmd() {
    env HOME="$TEST_HOME" tmux -S "$TMUX_SOCKET" "$@"
}

wait_for_file() {
    local path="$1"
    local attempts="${2:-50}"
    local i

    for ((i = 0; i < attempts; i++)); do
        [[ -f "$path" ]] && return 0
        sleep 0.1
    done

    return 1
}

tmux_cmd new-session -d -s lifecycle 'sleep 30'
sidebar_pane="$(tmux_cmd split-window -d -h -PF '#{pane_id}' -t lifecycle "$REPO_DIR/scripts/sidebar.sh")"

registration_file="$SIDEBAR_CLIENT_DIR/${sidebar_pane}.pid"
wait_for_file "$registration_file" 50 || {
    echo "FAIL: sidebar did not register client file for $sidebar_pane" >&2
    exit 1
}

sidebar_pid="$(cat "$registration_file")"
[[ -n "$sidebar_pid" ]] || {
    echo "FAIL: sidebar registration file for $sidebar_pane was empty" >&2
    exit 1
}

kill -0 "$sidebar_pid" 2>/dev/null || {
    echo "FAIL: sidebar PID $sidebar_pid was not alive after registration" >&2
    exit 1
}
LEAKED_PID="$sidebar_pid"
LEAKED_PID_MATCH="$REPO_DIR/scripts/sidebar.sh"

tmux_cmd kill-pane -t "$sidebar_pane"

for ((i = 0; i < 70; i++)); do
    pid_alive=0
    reg_exists=0

    kill -0 "$sidebar_pid" 2>/dev/null && pid_alive=1
    [[ -e "$registration_file" ]] && reg_exists=1

    if (( pid_alive == 0 && reg_exists == 0 )); then
        LEAKED_PID=""
        LEAKED_PID_MATCH=""
        echo "sidebar pane lifecycle checks passed"
        exit 0
    fi

    sleep 0.1
done

if kill -0 "$sidebar_pid" 2>/dev/null; then
    echo "FAIL: sidebar PID $sidebar_pid survived pane teardown" >&2
    exit 1
fi

echo "FAIL: sidebar registration file persisted after pane teardown" >&2
exit 1
