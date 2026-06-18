#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
ENTRY_FILE="$TMP_DIR/entry.json"
NOTIFY_LOG="$TMP_DIR/notify.log"
SOUND_LOG="$TMP_DIR/sound.log"

mkdir -p "$FAKE_BIN" "$STATUS_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    show-option)
        case "${3:-}" in
            "@agent-pane-done-notify") echo "on" ;;
            "@agent-notification-sound") echo "chime" ;;
        esac
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/osascript" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$NOTIFY_LOG"
EOF
chmod +x "$FAKE_BIN/osascript"

cat > "$FAKE_BIN/afplay" <<'EOF'
#!/usr/bin/env bash
printf 'sound\n' >> "$SOUND_LOG"
EOF
chmod +x "$FAKE_BIN/afplay"

cat > "$ENTRY_FILE" <<'JSON'
{"id":"1","session":"repo","pane":"%9","label":"repo:2.1","agent":"claude","title":"done","done_at":1}
JSON

PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
NOTIFY_LOG="$NOTIFY_LOG" \
SOUND_LOG="$SOUND_LOG" \
ENTRY_FILE="$ENTRY_FILE" \
REPO_DIR="$REPO_DIR" \
/opt/homebrew/bin/bash -c 'source "$REPO_DIR/scripts/lib/done-inbox.sh"; done_inbox_notify "$ENTRY_FILE"'

for _ in {1..30}; do
    [ -f "$SOUND_LOG" ] && break
    sleep 0.1
done

if [ ! -f "$NOTIFY_LOG" ]; then
    echo "Assertion failed: desktop notification should be sent" >&2
    exit 1
fi

if [ ! -f "$SOUND_LOG" ]; then
    echo "Assertion failed: pane completion should play the plugin sound even when desktop notification succeeds" >&2
    exit 1
fi

sound_count="$(wc -l < "$SOUND_LOG" | tr -d ' ')"
if [ "$sound_count" != "1" ]; then
    echo "Assertion failed: pane completion should play exactly one plugin sound" >&2
    cat "$SOUND_LOG" >&2
    exit 1
fi

echo "done inbox single-sound notification regression checks passed"
