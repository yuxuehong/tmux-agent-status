#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
LOG_FILE="$TMP_DIR/tmux.log"
mkdir -p "$FAKE_BIN" "$TEST_HOME"

cat > "$FAKE_BIN/tmux" <<EOF
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "\$*" >> "$LOG_FILE"

case "\${1:-}" in
    list-panes)
        case "\${3:-}" in
            codex:2)
                printf '%%1\n%%2\n'
                ;;
            codex)
                printf '%%1\n%%2\n%%3\n'
                ;;
        esac
        ;;
    send-keys)
        exit 0
        ;;
    display-message)
        case "\$*" in
            *'#{window_name}'*) echo "work" ;;
            *'#{window_index}'*) echo "2" ;;
        esac
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

assert_log_contains() {
    local needle="$1"
    local message="$2"

    if ! grep -Fq "$needle" "$LOG_FILE"; then
        echo "Assertion failed: $message" >&2
        echo "Missing: $needle" >&2
        echo "Log:" >&2
        cat "$LOG_FILE" >&2
        exit 1
    fi
}

PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/interrupt-target.sh" "codex:%9" "P"
assert_log_contains "send-keys -t %9 C-c" "pane interrupt should send Ctrl-C to selected pane"

: > "$LOG_FILE"
PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/interrupt-target.sh" "codex:w2" "P"
assert_log_contains "list-panes -t codex:2 -F #{pane_id}" "window interrupt should enumerate panes in the selected window"
assert_log_contains "send-keys -t %1 C-c" "window interrupt should interrupt first pane"
assert_log_contains "send-keys -t %2 C-c" "window interrupt should interrupt second pane"
if grep -Fq "send-keys -t %3 C-c" "$LOG_FILE"; then
    echo "Assertion failed: window interrupt should not touch panes outside the window" >&2
    exit 1
fi

: > "$LOG_FILE"
PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/interrupt-target.sh" "codex" "S"
assert_log_contains "list-panes -t codex -F #{pane_id}" "session interrupt should enumerate session panes"
assert_log_contains "send-keys -t %1 C-c" "session interrupt should interrupt first pane"
assert_log_contains "send-keys -t %2 C-c" "session interrupt should interrupt second pane"
assert_log_contains "send-keys -t %3 C-c" "session interrupt should interrupt third pane"

echo "interrupt target checks passed"
