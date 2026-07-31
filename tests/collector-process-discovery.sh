#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
PS_LOG="$TMP_DIR/ps.log"

mkdir -p "$FAKE_BIN" "$PANE_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    list-sessions)
        exit 0
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ]; then
            cat <<'OUT'
process-discovery	%1	/home/test/project	100	0	main
process-discovery	%2	/home/test/project	200	0	main
OUT
            exit 0
        fi
        exit 1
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

cat > "$FAKE_BIN/ps" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$PS_LOG"

if [ "$#" -ne 2 ] || [ "$1" != "-eo" ] || [ "$2" != "pid=,ppid=,args=" ]; then
    exit 1
fi

cat <<'OUT'
  100     1 -zsh
  101   100 /opt/homebrew/bin/codex --model gpt-5
  200     1 -zsh
  201   200 /usr/local/bin/codex --model gpt-5
OUT
EOF
chmod +x "$FAKE_BIN/ps"

assert_contains() {
    local pattern="$1"
    local file="$2"
    local message="$3"

    if ! grep -Fq "$pattern" "$file"; then
        echo "Assertion failed: $message" >&2
        echo "Missing pattern: $pattern" >&2
        echo "In file: $file" >&2
        sed -n '1,120p' "$file" >&2
        exit 1
    fi
}

run_collector() {
    : > "$PS_LOG"
    PATH="$FAKE_BIN:$PATH" \
    HOME="$TEST_HOME" \
    PS_LOG="$PS_LOG" \
    "$REPO_DIR/scripts/sidebar-collector.sh" --once >/dev/null
}

assert_single_full_ps_scan() {
    local expected='-eo pid=,ppid=,args='
    local actual
    actual="$(cat "$PS_LOG")"

    if [ "$actual" != "$expected" ]; then
        echo "Assertion failed: collector should use one full ps snapshot" >&2
        echo "Expected: $expected" >&2
        echo "Actual:   $actual" >&2
        exit 1
    fi
}

run_collector

CACHE_FILE="$STATUS_DIR/.sidebar-cache"
assert_contains 'R:P|process-discovery|%1|codex|' "$CACHE_FILE" \
    "Codex should be discovered from ps when pgrep fails"
assert_contains 'R:P|process-discovery|%2|codex|' "$CACHE_FILE" \
    "each Codex descendant should be attributed to its pane"
assert_single_full_ps_scan

echo "claude" > "$PANE_DIR/process-discovery_%1.agent"
run_collector

assert_contains 'R:P|process-discovery|%1|claude|' "$CACHE_FILE" \
    "process discovery must not overwrite a hook-written Claude identity"
assert_contains 'R:P|process-discovery|%2|codex|' "$CACHE_FILE" \
    "process discovery should still identify unmarked Codex panes"
assert_single_full_ps_scan

echo "agent" > "$PANE_DIR/process-discovery_%1.agent"
run_collector

assert_contains 'R:P|process-discovery|%1|codex|' "$CACHE_FILE" \
    "process discovery should upgrade a generic agent identity"
assert_single_full_ps_scan

echo "collector process discovery regression checks passed"
