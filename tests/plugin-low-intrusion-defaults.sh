#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

FAKE_BIN="$TMP_DIR/bin"
LOG_FILE="$TMP_DIR/tmux.log"
WINDOW_LOG_FILE="$TMP_DIR/tmux-window.log"
INVALID_LOG_FILE="$TMP_DIR/tmux-invalid.log"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$FAKE_TMUX_LOG"

case "${1:-}" in
    show-option)
        case "${3:-}" in
            status-right) echo "base-right" ;;
            @agent-status-display-method) printf '%s\n' "${FAKE_DISPLAY_METHOD:-}" ;;
            @agent-switcher-default-mode) printf '%s\n' "${FAKE_DEFAULT_MODE:-}" ;;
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
FAKE_TMUX_LOG="$LOG_FILE" \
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

grep -Fq "bind-key S run-shell -b env TMUX_AGENT_SWITCHER_MODE=tree" "$LOG_FILE" || {
    echo "Assertion failed: default setup should launch the popup wrapper in Tree mode" >&2
    cat "$LOG_FILE" >&2
    exit 1
}
grep -Fq "switcher-popup-loop.sh" "$LOG_FILE" || {
    echo "Assertion failed: default popup binding should use the relaunch wrapper" >&2
    cat "$LOG_FILE" >&2
    exit 1
}
if grep -Fq "bind-key S display-popup" "$LOG_FILE"; then
    echo "Assertion failed: plugin should delegate popup geometry to the wrapper" >&2
    cat "$LOG_FILE" >&2
    exit 1
fi

grep -Fq "status-line.sh" "$LOG_FILE" || {
    echo "Assertion failed: default setup should still append status-line summary" >&2
    cat "$LOG_FILE" >&2
    exit 1
}

PATH="$FAKE_BIN:$PATH" \
HOME="$TMP_DIR/window-home" \
FAKE_TMUX_LOG="$WINDOW_LOG_FILE" \
FAKE_DISPLAY_METHOD="window" \
FAKE_DEFAULT_MODE="agents" \
TMUX_AGENT_STATUS_TEST_STARTUP=1 \
    "$REPO_DIR/tmux-agent-status.tmux"

grep -Fq "bind-key S new-window -n agent-status env TMUX_AGENT_SWITCHER_MODE=agents" "$WINDOW_LOG_FILE" || {
    echo "Assertion failed: window display should launch the inner switcher in configured Agents mode" >&2
    cat "$WINDOW_LOG_FILE" >&2
    exit 1
}
grep -Fq "hook-based-switcher.sh" "$WINDOW_LOG_FILE" || {
    echo "Assertion failed: window display should continue to use the inner switcher" >&2
    cat "$WINDOW_LOG_FILE" >&2
    exit 1
}
if grep -Fq "switcher-popup-loop.sh" "$WINDOW_LOG_FILE"; then
    echo "Assertion failed: window display should not invoke the popup wrapper" >&2
    cat "$WINDOW_LOG_FILE" >&2
    exit 1
fi

PATH="$FAKE_BIN:$PATH" \
HOME="$TMP_DIR/invalid-home" \
FAKE_TMUX_LOG="$INVALID_LOG_FILE" \
FAKE_DEFAULT_MODE="invalid" \
TMUX_AGENT_STATUS_TEST_STARTUP=1 \
    "$REPO_DIR/tmux-agent-status.tmux"

grep -Fq "bind-key S run-shell -b env TMUX_AGENT_SWITCHER_MODE=tree" "$INVALID_LOG_FILE" || {
    echo "Assertion failed: invalid default mode should fall back to Tree" >&2
    cat "$INVALID_LOG_FILE" >&2
    exit 1
}

echo "plugin low-intrusion default checks passed"
