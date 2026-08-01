#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
plugin_pid=""
collector_pid=""
monitor_pid=""
smart_monitor_pid=""

wait_for_pid_exit() {
    local pid="$1"

    [ -n "$pid" ] || return 0
    for _ in {1..50}; do
        if ! kill -0 "$pid" 2>/dev/null; then
            return 0
        fi
        sleep 0.1
    done

    return 1
}

stop_pid() {
    local pid="$1"

    [ -n "$pid" ] || return 0
    kill "$pid" 2>/dev/null || true
    wait_for_pid_exit "$pid" || true
}

cleanup() {
    # Stop the process that can restart smart-monitor before reading its
    # latest PID. Wait for every detached process before deleting TEST_HOME.
    stop_pid "$monitor_pid"

    if [ -f "$STATUS_DIR/smart-monitor.pid" ]; then
        smart_monitor_pid="$(cat "$STATUS_DIR/smart-monitor.pid" 2>/dev/null || true)"
    fi

    stop_pid "$smart_monitor_pid"
    stop_pid "$collector_pid"
    stop_pid "$plugin_pid"

    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
LOG_FILE="$TMP_DIR/tmux.log"
mkdir -p "$FAKE_BIN" "$STATUS_DIR"

wait_for_live_pid() {
    local pid_file="$1"
    local message="$2"
    local pid=""

    for _ in {1..50}; do
        pid="$(cat "$pid_file" 2>/dev/null || true)"
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            printf '%s\n' "$pid"
            return 0
        fi
        sleep 0.1
    done

    echo "Assertion failed: $message" >&2
    return 1
}

cat > "$FAKE_BIN/tmux" <<EOF
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "\$*" >> "$LOG_FILE"

case "\${1:-}" in
    show-option)
        case "\${3:-}" in
            @agent-daemon-enabled) echo "on" ;;
            @agent-auto-sidebar) echo "off" ;;
            @agent-sidebar-key) echo "off" ;;
            @agent-park-key) echo "off" ;;
            status-right) echo "base-right" ;;
        esac
        ;;
    display-message)
        echo "0"
        ;;
    list-sessions)
        if [ "\${2:-}" = "-F" ]; then
            echo "codex"
        fi
        exit 0
        ;;
    list-panes)
        exit 0
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/tmux-agent-status.tmux" &
plugin_pid=$!

exited=0
for _ in {1..50}; do
    if ! kill -0 "$plugin_pid" 2>/dev/null; then
        exited=1
        break
    fi
    sleep 0.1
done

if [ "$exited" -ne 1 ]; then
    echo "Assertion failed: plugin startup should detach daemons and return promptly" >&2
    exit 1
fi
wait "$plugin_pid"
plugin_pid=""

collector_pid="$(wait_for_live_pid "$STATUS_DIR/.sidebar-collector.pid" "sidebar collector PID file should point to a running process")"
monitor_pid="$(wait_for_live_pid "$STATUS_DIR/daemon-monitor.pid" "daemon monitor PID file should point to a running process")"

echo "daemon startup detach checks passed"
