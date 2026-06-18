#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
INBOX_UNREAD="$STATUS_DIR/done-inbox/unread"
INBOX_READ="$STATUS_DIR/done-inbox/read"

mkdir -p "$FAKE_BIN" "$INBOX_UNREAD" "$INBOX_READ"

tab=$'\t'
cat > "$FAKE_BIN/tmux" <<EOF
#!/usr/bin/env bash
set -euo pipefail

case "\${1:-}" in
    list-panes)
        if [ "\${2:-}" = "-a" ]; then
            printf 'repo${tab}%%9${tab}2${tab}review${tab}claude${tab}Fix VXLAN flow\n'
            exit 0
        fi
        exit 1
        ;;
    display-message|switch-client|select-window|select-pane)
        exit 0
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$INBOX_UNREAD/200_repo_%9.json" <<'JSON'
{"id":"200_repo_%9","session":"repo","pane":"%9","label":"repo:2.1","agent":"claude","title":"Fix VXLAN flow","cwd":"/repo/a","done_at":200}
JSON
cat > "$INBOX_UNREAD/150_repo_%9.json" <<'JSON'
{"id":"150_repo_%9","session":"repo","pane":"%9","label":"repo:2.1","agent":"claude","title":"Older duplicate","cwd":"/repo/a","done_at":150}
JSON

list_output="$(PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/hook-based-switcher.sh" --list)"

if ! printf '%s\n' "$list_output" | grep -Fq "RECENTLY READY"; then
    echo "Assertion failed: switcher should show a recently-ready group for unread done panes" >&2
    echo "$list_output" >&2
    exit 1
fi

if ! printf '%s\n' "$list_output" | grep -Fq "repo:2.1"; then
    echo "Assertion failed: switcher should show unread done pane labels" >&2
    echo "$list_output" >&2
    exit 1
fi
ready_label_count="$(printf '%s\n' "$list_output" | grep -o 'repo:2.1' | wc -l | tr -d ' ')"
if [ "$ready_label_count" != "1" ]; then
    echo "Assertion failed: switcher should collapse duplicate unread done items for the same pane" >&2
    echo "$list_output" >&2
    exit 1
fi

PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/hook-based-switcher.sh" --open-done "200_repo_%9"

if [ -f "$INBOX_UNREAD/200_repo_%9.json" ]; then
    echo "Assertion failed: opening a done inbox item should mark it read" >&2
    exit 1
fi
if [ -f "$INBOX_UNREAD/150_repo_%9.json" ]; then
    echo "Assertion failed: opening the latest same-pane done item should also mark hidden duplicates read" >&2
    exit 1
fi

if [ ! -f "$INBOX_READ/200_repo_%9.json" ]; then
    echo "Assertion failed: read done inbox item should be retained in read history" >&2
    exit 1
fi
if [ ! -f "$INBOX_READ/150_repo_%9.json" ]; then
    echo "Assertion failed: hidden duplicate done inbox item should be retained in read history" >&2
    exit 1
fi

cat > "$INBOX_UNREAD/201_repo_%9.json" <<'JSON'
{"id":"201_repo_%9","session":"repo","pane":"%9","label":"repo:2.1","agent":"claude","title":"Fix VXLAN flow again","cwd":"/repo/a","done_at":201}
JSON

PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" "$REPO_DIR/scripts/hook-based-switcher.sh" --mark-done-target "repo:%9" "P"

if [ -f "$INBOX_UNREAD/201_repo_%9.json" ]; then
    echo "Assertion failed: opening a normal pane row should also mark matching done inbox items read" >&2
    exit 1
fi

echo "switcher done inbox regression checks passed"
