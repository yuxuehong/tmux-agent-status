#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

FAKE_BIN="$TMP_DIR/bin"
mkdir -p "$FAKE_BIN"

cat > "$FAKE_BIN/ps" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "${FAKE_PSIDEBAR_PPID:-999}"
EOF
chmod +x "$FAKE_BIN/ps"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    list-panes)
        printf '%s' "${FAKE_TMUX_PANES:-}"
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

PATH="$FAKE_BIN:$PATH"

source "$REPO_DIR/scripts/lib/sidebar-lifecycle.sh"

assert_true() {
    local message="$1"
    shift

    if ! "$@"; then
        echo "Assertion failed: $message" >&2
        exit 1
    fi
}

assert_false() {
    local message="$1"
    shift

    if "$@"; then
        echo "Assertion failed: $message" >&2
        exit 1
    fi
}

assert_eq() {
    local actual="$1"
    local expected="$2"
    local message="$3"

    if [[ "$actual" != "$expected" ]]; then
        echo "Assertion failed: $message" >&2
        echo "Expected: $expected" >&2
        echo "Actual:   $actual" >&2
        exit 1
    fi
}

assert_false "lifecycle checks should stay gated before five seconds" \
    sidebar_lifecycle_should_check 14 10

assert_true "lifecycle checks should run every five seconds" \
    sidebar_lifecycle_should_check 15 10

export FAKE_PSIDEBAR_PPID=1
assert_eq \
    "$(sidebar_lifecycle_parent_pid "$$")" \
    "1" \
    "parent lookup should read the live parent pid through ps"

export FAKE_TMUX_PANES=$'%1\n%2\n'
assert_false "sidebar should stay alive while its pane still exists" \
    sidebar_lifecycle_should_exit 0 "%2" "$$"

assert_true "sidebar should exit once its pane disappears" \
    sidebar_lifecycle_should_exit 0 "%9" "$$"

export FAKE_PSIDEBAR_PPID=42
assert_false "preview mode should stay alive when reparenting has not happened" \
    sidebar_lifecycle_should_exit 1 "" "$$"

export FAKE_PSIDEBAR_PPID=1
assert_true "preview mode should exit once the live parent becomes init" \
    sidebar_lifecycle_should_exit 1 "" "$$"

echo "sidebar lifecycle helper regression checks passed"
