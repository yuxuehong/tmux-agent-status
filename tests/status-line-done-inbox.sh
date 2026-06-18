#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
INBOX_DIR="$STATUS_DIR/done-inbox/unread"

mkdir -p "$FAKE_BIN" "$INBOX_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    list-sessions)
        echo "repo"
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ]; then
            printf 'repo\t%%9\t2\t3\n'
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

cat > "$INBOX_DIR/200_repo_%9.json" <<'JSON'
{"id":"200_repo_%9","session":"repo","pane":"%9","label":"repo:2.3","agent":"claude","title":"Fix VXLAN flow","cwd":"/repo/a","done_at":200}
JSON
cat > "$INBOX_DIR/100_repo_%8.json" <<'JSON'
{"id":"100_repo_%8","session":"repo","pane":"%8","label":"repo:1.1","agent":"codex","title":"Older task","cwd":"/repo/b","done_at":100}
JSON
cat > "$INBOX_DIR/150_repo_%9.json" <<'JSON'
{"id":"150_repo_%9","session":"repo","pane":"%9","label":"repo:2.3","agent":"claude","title":"Duplicate older task","cwd":"/repo/a","done_at":150}
JSON

output="$(PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/status-line.sh")"

case "$output" in
    *"ready:repo:2.3"* ) ;;
    *)
        echo "Assertion failed: status line should show the most recent unread done pane" >&2
        echo "$output" >&2
        exit 1
        ;;
esac

case "$output" in
    *"ready:repo:1.1"* ) ;;
    *)
        echo "Assertion failed: status line should include multiple unread done panes" >&2
        echo "$output" >&2
        exit 1
        ;;
esac

ready_repo_23_count="$(printf '%s\n' "$output" | grep -o 'ready:repo:2.3' | wc -l | tr -d ' ')"
if [ "$ready_repo_23_count" != "1" ]; then
    echo "Assertion failed: status line should collapse multiple unread entries for the same pane" >&2
    echo "$output" >&2
    exit 1
fi

if printf '%s\n' "$output" | grep -Fq "+1"; then
    echo "Assertion failed: duplicate unread entries for the same pane should not inflate the unread count" >&2
    echo "$output" >&2
    exit 1
fi

echo "status-line done inbox regression checks passed"
