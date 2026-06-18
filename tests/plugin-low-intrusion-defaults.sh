#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

FAKE_BIN="$TMP_DIR/bin"
LOG_FILE="$TMP_DIR/tmux.log"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/tmux" <<EOF
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "\$*" >> "$LOG_FILE"

case "\${1:-}" in
    show-option)
        case "\${3:-}" in
            status-right) echo "base-right" ;;
        esac
        ;;
    display-message)
        echo "0"
        ;;
    list-sessions)
        echo "codex"
        ;;
    list-panes)
        exit 0
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

PATH="$FAKE_BIN:$PATH" \
HOME="$TMP_DIR/home" \
TMUX_AGENT_STATUS_TEST_STARTUP=1 \
    "$REPO_DIR/tmux-agent-status.tmux"

if grep -Fq "bind-key o " "$LOG_FILE"; then
    echo "Assertion failed: default setup should not steal prefix+o" >&2
    cat "$LOG_FILE" >&2
    exit 1
fi

if grep -Fq "bind-key p " "$LOG_FILE"; then
    echo "Assertion failed: default setup should not steal prefix+p" >&2
    cat "$LOG_FILE" >&2
    exit 1
fi

if grep -Fq "set-option -g status-interval 1" "$LOG_FILE"; then
    echo "Assertion failed: default setup should preserve the user's status-interval" >&2
    cat "$LOG_FILE" >&2
    exit 1
fi

if grep -Fq "sidebar-toggle.sh" "$LOG_FILE"; then
    echo "Assertion failed: default setup should not auto-create sidebars" >&2
    cat "$LOG_FILE" >&2
    exit 1
fi

grep -Fq "bind-key S display-popup" "$LOG_FILE" || {
    echo "Assertion failed: default setup should keep prefix+S popup manager" >&2
    cat "$LOG_FILE" >&2
    exit 1
}

grep -Fq "status-line.sh" "$LOG_FILE" || {
    echo "Assertion failed: default setup should still append status-line summary" >&2
    cat "$LOG_FILE" >&2
    exit 1
}

echo "plugin low-intrusion default checks passed"
