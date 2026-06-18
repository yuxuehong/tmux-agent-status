#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
INBOX_DIR="$STATUS_DIR/done-inbox/unread"
NOTIFY_LOG="$TMP_DIR/notify.log"

mkdir -p "$FAKE_BIN" "$STATUS_DIR" "$PANE_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    display-message)
        if [ "${2:-}" = "-p" ] && [ "${3:-}" = "#{session_name}" ]; then
            echo "repo"
            exit 0
        fi
        if [ "${2:-}" = "-p" ] && [ "${3:-}" = "-t" ]; then
            case "${5:-}" in
                *pane_title*) printf '2\t3\tFix VXLAN flow\t/repo/a\tclaude\n' ;;
                *) echo "" ;;
            esac
            exit 0
        fi
        ;;
    show-option)
        case "${3:-}" in
            "@agent-pane-done-notify") echo "on" ;;
            "@agent-notification-sound") echo "none" ;;
        esac
        exit 0
        ;;
esac

exit 1
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/osascript" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TMUX_AGENT_STATUS_NOTIFY_LOG"
EOF
chmod +x "$FAKE_BIN/osascript"

json_value() {
    local file="$1"
    local key="$2"
    python3 - "$file" "$key" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    data = json.load(fh)
print(data.get(sys.argv[2], ""))
PY
}

run_hook() {
    local hook_name="$1"
    local payload="$2"

    printf '%s\n' "$payload" | \
        PATH="$FAKE_BIN:$PATH" \
        HOME="$TEST_HOME" \
        TMUX="/tmp/tmux-test,4242,0" \
        TMUX_PANE="%9" \
        TMUX_AGENT_STATUS_NOTIFY_LOG="$NOTIFY_LOG" \
        "$REPO_DIR/hooks/claude-hook.sh" "$hook_name"
}

run_hook "SessionStart" '{"hook_event_name":"SessionStart","cwd":"/repo/a"}'
if compgen -G "$INBOX_DIR/*.json" >/dev/null; then
    echo "Assertion failed: starting an idle session must not create a done inbox entry" >&2
    exit 1
fi

run_hook "UserPromptSubmit" '{"hook_event_name":"UserPromptSubmit","cwd":"/repo/a","prompt":"secret"}'
run_hook "Stop" '{"hook_event_name":"Stop","cwd":"/repo/a"}'

entry_count="$(find "$INBOX_DIR" -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' ')"
if [ "$entry_count" != "1" ]; then
    echo "Assertion failed: active->done transition should create exactly one unread done entry" >&2
    find "$STATUS_DIR" -maxdepth 4 -type f -print >&2
    exit 1
fi

entry_file="$(find "$INBOX_DIR" -type f -name '*.json' | head -1)"
[ -n "$entry_file" ] || { echo "Assertion failed: inbox entry should exist" >&2; exit 1; }

[ "$(json_value "$entry_file" "session")" = "repo" ] || { echo "Assertion failed: entry should include session" >&2; exit 1; }
[ "$(json_value "$entry_file" "pane")" = "%9" ] || { echo "Assertion failed: entry should include pane" >&2; exit 1; }
[ "$(json_value "$entry_file" "label")" = "repo:2.3" ] || { echo "Assertion failed: entry should include pane label" >&2; exit 1; }
[ "$(json_value "$entry_file" "agent")" = "claude" ] || { echo "Assertion failed: entry should include agent" >&2; exit 1; }
[ "$(json_value "$entry_file" "title")" = "Fix VXLAN flow" ] || { echo "Assertion failed: entry should include title" >&2; exit 1; }
[ "$(json_value "$entry_file" "cwd")" = "/repo/a" ] || { echo "Assertion failed: entry should include cwd" >&2; exit 1; }

if ! grep -Fq "Agent done: repo:2.3" "$NOTIFY_LOG"; then
    echo "Assertion failed: macOS notification should include completed pane label" >&2
    cat "$NOTIFY_LOG" >&2 || true
    exit 1
fi

run_hook "Stop" '{"hook_event_name":"Stop","cwd":"/repo/a"}'
entry_count_after_duplicate_stop="$(find "$INBOX_DIR" -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' ')"
[ "$entry_count_after_duplicate_stop" = "1" ] || {
    echo "Assertion failed: repeated done state should not create duplicate inbox entries" >&2
    exit 1
}

run_hook "UserPromptSubmit" '{"hook_event_name":"UserPromptSubmit","cwd":"/repo/a","prompt":"second task"}'
run_hook "Stop" '{"hook_event_name":"Stop","cwd":"/repo/a","turn_id":"turn-2"}'
entry_count_after_second_task="$(find "$INBOX_DIR" -type f -name '*.json' 2>/dev/null | wc -l | tr -d ' ')"
[ "$entry_count_after_second_task" = "1" ] || {
    echo "Assertion failed: unread done inbox should keep only the latest item per pane" >&2
    find "$INBOX_DIR" -type f -name '*.json' -print >&2
    exit 1
}
latest_entry_file="$(find "$INBOX_DIR" -type f -name '*.json' | head -1)"
[ "$(json_value "$latest_entry_file" "turn_id")" = "turn-2" ] || {
    echo "Assertion failed: latest same-pane task should replace older unread done entry" >&2
    exit 1
}

echo "done inbox hook regression checks passed"
