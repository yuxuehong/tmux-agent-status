#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
WORK_ROOT="$TMP_DIR/work"
REAL_APP_DIR="$WORK_ROOT/real-app"
LINKED_APP_DIR="$WORK_ROOT/linked-app"
RESURRECT_ROOT="$TEST_HOME/custom-resurrect-testhost"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
LAST_LINK="$RESURRECT_ROOT/last"
SNAPSHOT_REAL="$RESURRECT_ROOT/snapshot-001.txt"
PRESTATE_FILE="$RESURRECT_ROOT/.tmux-agent-status-restore-v1.json"
FAKE_PANES_FILE="$TMP_DIR/panes.txt"
FAKE_PS_FILE="$TMP_DIR/ps.txt"
TMUX_LOG="$TMP_DIR/tmux.log"
PS_LOG="$TMP_DIR/ps.log"

mkdir -p "$FAKE_BIN" "$RESURRECT_ROOT" "$STATUS_DIR" "$REAL_APP_DIR"
ln -s "$REAL_APP_DIR" "$LINKED_APP_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$TMUX_LOG"

case "${1:-}" in
    show-option)
        if [ "${2:-}" = "-gqv" ] && [ "${3:-}" = "@resurrect-dir" ]; then
            printf '%s\n' "${FAKE_RESURRECT_DIR_OPTION:-}"
            exit 0
        fi
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ] && [ "${3:-}" = "-F" ]; then
            cat "$FAKE_PANES_FILE"
            exit 0
        fi
        ;;
    send-keys)
        exit 0
        ;;
esac

exit 1
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/ps" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$PS_LOG"

if [ "$#" -ne 2 ] || [ "$1" != "-eo" ] || [ "$2" != "pid=,ppid=,args=" ]; then
    exit 1
fi

cat "$FAKE_PS_FILE"
EOF
chmod +x "$FAKE_BIN/ps"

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

assert_contains() {
    local pattern="$1"
    local file="$2"
    local message="$3"

    if ! grep -Fq "$pattern" "$file"; then
        echo "Assertion failed: $message" >&2
        echo "Missing pattern: $pattern" >&2
        sed -n '1,120p' "$file" >&2
        exit 1
    fi
}

assert_not_contains() {
    local pattern="$1"
    local file="$2"
    local message="$3"

    if grep -Fq "$pattern" "$file"; then
        echo "Assertion failed: $message" >&2
        sed -n '1,120p' "$file" >&2
        exit 1
    fi
}

run_hook() {
    local mode="$1"
    shift || true

    PATH="$FAKE_BIN:$PATH" \
    HOME="$TEST_HOME" \
    HOSTNAME="testhost" \
    SHELL="/bin/zsh" \
    TMUX_LOG="$TMUX_LOG" \
    PS_LOG="$PS_LOG" \
    FAKE_PANES_FILE="$FAKE_PANES_FILE" \
    FAKE_PS_FILE="$FAKE_PS_FILE" \
    FAKE_RESURRECT_DIR_OPTION='${HOME}/custom-resurrect-${HOSTNAME}' \
    "$REPO_DIR/scripts/codex-resurrect.sh" "$mode" "$@"
}

set_panes() {
    python3 - "$FAKE_PANES_FILE" "$@" <<'PY'
from pathlib import Path
import sys

rows = sys.argv[2:]
Path(sys.argv[1]).write_text("".join(f"{row}\n" for row in rows), encoding="utf-8")
PY
}

set_ps() {
    python3 - "$FAKE_PS_FILE" "$@" <<'PY'
from pathlib import Path
import sys

rows = sys.argv[2:]
Path(sys.argv[1]).write_text("".join(f"{row}\n" for row in rows), encoding="utf-8")
PY
}

python3 - "$SNAPSHOT_REAL" "$LINKED_APP_DIR" <<'PY'
from pathlib import Path
import sys

record_type = "tmux_agent_status_v1"
linked_app_dir = Path(sys.argv[2])
payload = (
    "pane\t%legacy\tignored\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"0\",\"session\":\"proj\",\"session_id\":\"11111111-1111-1111-1111-111111111111\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"0\",\"session\":\"proj\",\"session_id\":\"11111111-1111-1111-1111-111111111111\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"1\",\"session\":\"proj\",\"session_id\":\"22222222-2222-2222-2222-222222222222\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"2\",\"session\":\"proj\",\"session_id\":\"33333333-3333-3333-3333-333333333333\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"3\",\"session\":\"proj\",\"session_id\":\"44444444-4444-4444-4444-444444444444\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"4\",\"session\":\"proj\",\"session_id\":\"55555555-5555-5555-5555-555555555555\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"5\",\"session\":\"proj\",\"session_id\":\"66666666-6666-6666-6666-666666666666\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"6\",\"session\":\"proj\",\"session_id\":\"77777777-7777-7777-7777-777777777777\",\"window_index\":\"1\"}}\n"
    f"{record_type}\t{{\"cwd\":\"{linked_app_dir}\",\"pane_index\":\"7\",\"session\":\"proj\",\"session_id\":\"not-a-uuid\",\"window_index\":\"1\"}}\n"
)
Path(sys.argv[1]).write_text(payload, encoding="utf-8")
PY
ln -s "$(basename "$SNAPSHOT_REAL")" "$LAST_LINK"

set_panes \
    $'proj\x1f9\x1f9\x1f%1\x1f100\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0' \
    $'proj\x1f9\x1f8\x1f%2\x1f200\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0'
set_ps \
    "  100     1 -zsh" \
    "  200     1 -zsh"

: > "$TMUX_LOG"
: > "$PS_LOG"
run_hook pre-restore

[ -f "$PRESTATE_FILE" ] || { echo "Assertion failed: pre-restore should persist state" >&2; exit 1; }

python3 - "$PRESTATE_FILE" "$SNAPSHOT_REAL" <<'PY'
import json
from pathlib import Path
import sys

prestate = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
expected_real = str(Path(sys.argv[2]).resolve())

assert prestate["schema"] == 1, prestate
assert prestate["snapshot"]["real_path"] == expected_real, prestate
assert prestate["pane_ids"] == ["%1", "%2"], prestate
assert "timestamp" in prestate, prestate
assert prestate["snapshot"]["fingerprint"]["size"] > 0, prestate
PY

assert_contains "show-option -gqv @resurrect-dir" "$TMUX_LOG" "pre-restore should read @resurrect-dir through tmux"

set_panes \
    $'proj\x1f1\x1f0\x1f%9\x1f900\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0' \
    $'proj\x1f1\x1f1\x1f%1\x1f100\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0' \
    $'proj\x1f1\x1f3\x1f%10\x1f1000\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f1' \
    $'proj\x1f1\x1f4\x1f%11\x1f1100\x1f'"$WORK_ROOT"'/elsewhere\x1fzsh\x1f0' \
    $'proj\x1f1\x1f5\x1f%12\x1f1200\x1f'"$REAL_APP_DIR"$'\x1fpython\x1f0' \
    $'proj\x1f1\x1f6\x1f%13\x1f1300\x1f'"$REAL_APP_DIR"$'\x1fbash\x1f0' \
    $'proj\x1f1\x1f7\x1f%14\x1f1400\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0'
set_ps \
    "  900     1 -zsh" \
    " 1000     1 -zsh" \
    " 1100     1 -zsh" \
    " 1200     1 python worker.py" \
    " 1300     1 -bash" \
    " 1301  1300 /opt/homebrew/bin/codex --model gpt-5" \
    " 1400     1 -zsh"

: > "$TMUX_LOG"
: > "$PS_LOG"
run_hook post-restore

assert_contains "send-keys -t %9 -l -- codex resume 11111111-1111-1111-1111-111111111111" "$TMUX_LOG" \
    "post-restore should send a literal resume command to the new pane"
assert_contains "send-keys -t %9 C-m" "$TMUX_LOG" \
    "post-restore should send Enter separately"

if [ "$(grep -Fc 'send-keys -t %9 -l -- codex resume 11111111-1111-1111-1111-111111111111' "$TMUX_LOG")" != "1" ]; then
    echo "Assertion failed: duplicate snapshot records must only resume once" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

assert_not_contains "send-keys -t %1 " "$TMUX_LOG" "old pane ids must not receive resume"
assert_not_contains "send-keys -t %10 " "$TMUX_LOG" "dead panes must not receive resume"
assert_not_contains "send-keys -t %11 " "$TMUX_LOG" "cwd mismatches must not receive resume"
assert_not_contains "send-keys -t %12 " "$TMUX_LOG" "non-shell panes must not receive resume"
assert_not_contains "send-keys -t %13 " "$TMUX_LOG" "panes with live Codex descendants must not receive resume"
assert_not_contains "send-keys -t %14 " "$TMUX_LOG" "invalid UUID records must not resume even when a matching live shell pane exists"

if [ -e "$PRESTATE_FILE" ]; then
    echo "Assertion failed: post-restore should consume prestate after use" >&2
    exit 1
fi

assert_eq "-eo pid=,ppid=,args=" "$(cat "$PS_LOG")" "post-restore should use one ps snapshot"

: > "$TMUX_LOG"
run_hook post-restore
if [ -s "$TMUX_LOG" ] && grep -Fq "send-keys" "$TMUX_LOG"; then
    echo "Assertion failed: second post-restore should not replay resumes" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

python3 - "$PRESTATE_FILE" "$SNAPSHOT_REAL" <<'PY'
import json
import os
from pathlib import Path
import sys

snapshot = Path(sys.argv[2]).resolve()
stat_result = snapshot.stat()
payload = {
    "schema": 1,
    "timestamp": 1,
    "pane_ids": ["%1", "%2"],
    "snapshot": {
        "real_path": str(snapshot),
        "fingerprint": {
            "device": stat_result.st_dev,
            "inode": stat_result.st_ino,
            "mtime_ns": stat_result.st_mtime_ns,
            "size": stat_result.st_size,
        },
    },
}
Path(sys.argv[1]).write_text(json.dumps(payload), encoding="utf-8")
PY

: > "$TMUX_LOG"
run_hook post-restore
if [ -s "$TMUX_LOG" ] && grep -Fq "send-keys" "$TMUX_LOG"; then
    echo "Assertion failed: stale prestate must not trigger resume" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

if [ -e "$PRESTATE_FILE" ]; then
    echo "Assertion failed: stale post-restore should still consume prestate" >&2
    exit 1
fi

python3 - "$PRESTATE_FILE" "$SNAPSHOT_REAL" <<'PY'
import json
import time
from pathlib import Path
import sys

snapshot = Path(sys.argv[2]).resolve()
stat_result = snapshot.stat()
payload = {
    "schema": 1,
    "timestamp": int(time.time()) + 600,
    "pane_ids": ["%1", "%2"],
    "snapshot": {
        "real_path": str(snapshot),
        "fingerprint": {
            "device": stat_result.st_dev,
            "inode": stat_result.st_ino,
            "mtime_ns": stat_result.st_mtime_ns,
            "size": stat_result.st_size,
        },
    },
}
Path(sys.argv[1]).write_text(json.dumps(payload), encoding="utf-8")
PY

set_panes \
    $'proj\x1f1\x1f0\x1f%9\x1f900\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0' \
    $'proj\x1f1\x1f1\x1f%1\x1f100\x1f'"$REAL_APP_DIR"$'\x1fzsh\x1f0'
set_ps \
    "  900     1 -zsh"

: > "$TMUX_LOG"
run_hook post-restore
if [ -s "$TMUX_LOG" ] && grep -Fq "send-keys" "$TMUX_LOG"; then
    echo "Assertion failed: future prestate timestamps must not trigger resume" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

if [ -e "$PRESTATE_FILE" ]; then
    echo "Assertion failed: future timestamp post-restore should still consume prestate" >&2
    exit 1
fi

python3 - "$PRESTATE_FILE" "$SNAPSHOT_REAL" <<'PY'
import json
import time
from pathlib import Path
import sys

snapshot = Path(sys.argv[2]).resolve()
stat_result = snapshot.stat()
payload = {
    "schema": 1,
    "timestamp": int(time.time()),
    "pane_ids": ["%1", "%2"],
    "snapshot": {
        "real_path": str(snapshot),
        "fingerprint": {
            "device": stat_result.st_dev,
            "inode": stat_result.st_ino,
            "mtime_ns": stat_result.st_mtime_ns,
            "size": stat_result.st_size,
        },
    },
}
Path(sys.argv[1]).write_text(json.dumps(payload), encoding="utf-8")
PY

rm -f "$LAST_LINK"
: > "$TMUX_LOG"
run_hook post-restore
if [ -s "$TMUX_LOG" ] && grep -Fq "send-keys" "$TMUX_LOG"; then
    echo "Assertion failed: missing last snapshot must not send resume commands" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

if [ -e "$PRESTATE_FILE" ]; then
    echo "Assertion failed: missing last snapshot should still consume prestate" >&2
    exit 1
fi

: > "$TMUX_LOG"
run_hook post-restore
if [ -s "$TMUX_LOG" ] && grep -Fq "send-keys" "$TMUX_LOG"; then
    echo "Assertion failed: post-restore after missing last should not replay anything" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

echo "resurrect restore session map checks passed"
