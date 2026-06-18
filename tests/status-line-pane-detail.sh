#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
WAIT_DIR="$STATUS_DIR/wait"

mkdir -p "$FAKE_BIN" "$STATUS_DIR" "$PANE_DIR" "$WAIT_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    list-sessions)
        printf '%s\n' "repo"
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ]; then
            printf 'repo\t%%0\t1\t1\n'
            [ "${SINGLE_PANE:-0}" = "1" ] && exit 0
            printf 'repo\t%%1\t1\t2\n'
        fi
        ;;
    show-option)
        case "${3:-}" in
            "@agent-status-line-detail") echo "on" ;;
            "@agent-status-line-detail-limit") echo "3" ;;
        esac
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/pgrep" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$FAKE_BIN/pgrep"

echo "working" > "$STATUS_DIR/repo.status"
echo "working" > "$PANE_DIR/repo_%0.status"
echo "claude" > "$PANE_DIR/repo_%0.agent"
echo "wait" > "$PANE_DIR/repo_%1.status"
echo "claude" > "$PANE_DIR/repo_%1.agent"
echo $(( $(date +%s) + 600 )) > "$WAIT_DIR/repo_%1.wait"

output="$(PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/status-line.sh")"

case "$output" in
    *"work:repo:1.1"* ) ;;
    *)
        echo "Assertion failed: status line should include working pane detail" >&2
        echo "$output" >&2
        exit 1
        ;;
esac

case "$output" in
    *"wait:repo:1.2"* ) ;;
    *)
        echo "Assertion failed: status line should include waiting pane detail" >&2
        echo "$output" >&2
        exit 1
        ;;
esac

rm -f "$PANE_DIR/repo_%0.status" "$PANE_DIR/repo_%1.status"
fallback_output="$(PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" SINGLE_PANE=1 "$REPO_DIR/scripts/status-line.sh")"
case "$fallback_output" in
    *"work:repo:1.1"* ) ;;
    *)
        echo "Assertion failed: status line should include single-pane session fallback detail" >&2
        echo "$fallback_output" >&2
        exit 1
        ;;
esac

echo "status-line pane detail regression checks passed"
