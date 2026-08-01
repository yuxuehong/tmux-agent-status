#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
WAIT_DIR="$STATUS_DIR/wait"
PANE_DIR="$STATUS_DIR/panes"
PID_FILE="$STATUS_DIR/smart-monitor.pid"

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

cleanup() {
    local monitor_pid=""

    if [ -f "$PID_FILE" ]; then
        monitor_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
    fi
    if [ -n "$monitor_pid" ]; then
        kill "$monitor_pid" 2>/dev/null || true
        wait_for_pid_exit "$monitor_pid" || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

mkdir -p "$FAKE_BIN" "$WAIT_DIR" "$PANE_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    list-sessions)
        echo "local-session"
        ;;
    list-panes)
        if [ -n "${TEST_SESSION_WAIT_FILE:-}" ] && \
           [ ! -f "$TEST_SESSION_WAIT_FILE" ] && \
           [ -n "${TEST_RECOMPUTE_DELAY_MARKER:-}" ] && \
           [ ! -f "$TEST_RECOMPUTE_DELAY_MARKER" ]; then
            : > "$TEST_RECOMPUTE_DELAY_MARKER"
            sleep 2
        fi
        echo "zsh"
        ;;
    show-option)
        echo "none"
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

assert_eq() {
    local expected="$1"
    local actual="$2"
    local message="$3"

    if [ "$expected" != "$actual" ]; then
        echo "Assertion failed: $message" >&2
        echo "Expected: $expected" >&2
        echo "Actual:   $actual" >&2
        exit 1
    fi
}

expiry_time=$(( $(date +%s) - 1 ))
echo "$expiry_time" > "$WAIT_DIR/local-session.wait"
echo "$expiry_time" > "$WAIT_DIR/local-session_%1.wait"
echo "wait" > "$STATUS_DIR/local-session.status"
echo "wait" > "$PANE_DIR/local-session_%1.status"

PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
TEST_SESSION_WAIT_FILE="$WAIT_DIR/local-session.wait" \
TEST_RECOMPUTE_DELAY_MARKER="$TMP_DIR/recompute-delay-used" \
    "$REPO_DIR/smart-monitor.sh" start

expiry_complete=0
for _ in {1..100}; do
    session_status="$(cat "$STATUS_DIR/local-session.status" 2>/dev/null || true)"
    pane_status="$(cat "$PANE_DIR/local-session_%1.status" 2>/dev/null || true)"
    if [ ! -f "$WAIT_DIR/local-session.wait" ] && \
       [ ! -f "$WAIT_DIR/local-session_%1.wait" ] && \
       [ "$session_status" = "done" ] && \
       [ "$pane_status" = "done" ]; then
        expiry_complete=1
        break
    fi
    sleep 0.1
done

if [ "$expiry_complete" -ne 1 ]; then
    echo "Assertion failed: smart monitor should finish expiring session and pane wait state" >&2
    printf 'session_wait=%s pane_wait=%s session_status=%s pane_status=%s\n' \
        "$([ -f "$WAIT_DIR/local-session.wait" ] && echo present || echo absent)" \
        "$([ -f "$WAIT_DIR/local-session_%1.wait" ] && echo present || echo absent)" \
        "$session_status" "$pane_status" >&2
    exit 1
fi

status_value="$(cat "$STATUS_DIR/local-session.status")"
assert_eq "done" "$status_value" "expired wait timers should move sessions back to done"

pane_status_value="$(cat "$PANE_DIR/local-session_%1.status")"
assert_eq "done" "$pane_status_value" "expired pane wait timers should move panes back to done"

if [ -f "$WAIT_DIR/local-session_%1.wait" ]; then
    echo "Assertion failed: smart monitor should expire pane wait timers too" >&2
    exit 1
fi

for _ in {1..100}; do
    if [ ! -f "$PID_FILE" ]; then
        break
    fi
    sleep 0.1
done

if [ -f "$PID_FILE" ]; then
    echo "Assertion failed: smart monitor should exit once no SSH sessions or wait timers remain" >&2
    exit 1
fi

echo "smart-monitor wait expiry regression checks passed"
