#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
INBOX_DIR="$STATUS_DIR/done-inbox/unread"
SOUND_LOG="$TMP_DIR/sound.log"

mkdir -p "$FAKE_BIN" "$STATUS_DIR" "$INBOX_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    list-sessions)
        echo "repo"
        ;;
    list-panes)
        exit 0
        ;;
    show-option)
        case "${3:-}" in
            "@agent-pane-done-notify") echo "on" ;;
            "@agent-notification-sound") echo "chime" ;;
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

cat > "$FAKE_BIN/afplay" <<'EOF'
#!/usr/bin/env bash
echo "sound" >> "$SOUND_LOG"
EOF
chmod +x "$FAKE_BIN/afplay"

echo "0:0:0:0" > "$STATUS_DIR/.status-line-counts"
echo "done" > "$STATUS_DIR/repo.status"
cat > "$INBOX_DIR/200_repo_%9.json" <<'JSON'
{"id":"200_repo_%9","session":"repo","pane":"%9","label":"repo:2.1","agent":"claude","title":"done","done_at":200}
JSON

PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
SOUND_LOG="$SOUND_LOG" \
    "$REPO_DIR/scripts/status-line.sh" >/dev/null

sleep 0.3

if [ -f "$SOUND_LOG" ]; then
    echo "Assertion failed: status-line legacy done sound should be suppressed when pane done notifications already created unread inbox items" >&2
    cat "$SOUND_LOG" >&2
    exit 1
fi

echo "status-line pane notification duplicate-sound regression checks passed"
