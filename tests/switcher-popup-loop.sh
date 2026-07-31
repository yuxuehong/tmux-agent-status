#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WRAPPER="$REPO_DIR/scripts/switcher-popup-loop.sh"
INNER="$REPO_DIR/scripts/hook-based-switcher.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
TEST_TMP="$TMP_DIR/tmp"
TMUX_LOG="$TMP_DIR/tmux.log"
FZF_LOG="$TMP_DIR/fzf.log"
PREVIEW_LOG="$TMP_DIR/preview.log"
STATE_LOG="$TMP_DIR/state.log"
MKTEMP_LOG="$TMP_DIR/mktemp.log"
FZF_COUNT_FILE="$TMP_DIR/fzf.count"

mkdir -p \
    "$FAKE_BIN" \
    "$TEST_TMP" \
    "$TEST_HOME/.cache/tmux-agent-status/panes"

printf 'done\n' > "$TEST_HOME/.cache/tmux-agent-status/panes/repo_%1.status"
printf 'codex\n' > "$TEST_HOME/.cache/tmux-agent-status/panes/repo_%1.agent"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    display-popup)
        {
            printf 'display-popup'
            for arg in "$@"; do
                [ "$arg" = "display-popup" ] && continue
                printf '|%s' "$arg"
            done
            printf '\n'
        } >> "$TMUX_LOG"

        command=""
        for arg in "$@"; do
            command="$arg"
        done
        /bin/bash -c "$command"
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ]; then
            printf 'repo\t%%1\t0\tmain\tbash\t\n'
            exit 0
        fi
        exit 0
        ;;
    capture-pane)
        target=""
        while [ $# -gt 0 ]; do
            if [ "$1" = "-t" ] && [ $# -ge 2 ]; then
                target="$2"
                break
            fi
            shift
        done
        printf 'capture-pane|%s\n' "$target" >> "$PREVIEW_LOG"
        exit 0
        ;;
    show-option|display-message|switch-client|select-window|select-pane|run-shell|confirm-before)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/fzf" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

call=1
if [ -f "$FZF_COUNT_FILE" ]; then
    call=$(( $(cat "$FZF_COUNT_FILE") + 1 ))
fi
printf '%s\n' "$call" > "$FZF_COUNT_FILE"

preview_command=""
for arg in "$@"; do
    printf 'FZF|%s|%s\n' "$call" "$arg" >> "$FZF_LOG"
    case "$arg" in
        --preview=*) preview_command="${arg#--preview=}" ;;
    esac
done
fzf_input=$(cat)

if [ "${FAKE_FZF_EXEC_PREVIEW:-0}" = "1" ]; then
    raw_target=$(printf '%s\n' "$fzf_input" | awk -F '\t' '$1 == "P" { print $2; exit }')
    printf 'raw-target|%s\n' "$raw_target" >> "$PREVIEW_LOG"
    preview_command="${preview_command/\{2\}/$raw_target}"
    /bin/bash -c "$preview_command" || true
fi

state_dir="${TMUX_AGENT_SWITCHER_STATE_DIR:-}"
if [ -n "$state_dir" ]; then
    printf 'STATE|%s|%s|%s|%s\n' \
        "$call" "$state_dir" \
        "$(cat "$state_dir/mode")" \
        "$(cat "$state_dir/preview-hidden")" >> "$STATE_LOG"
fi

if [ "$call" = "1" ]; then
    case "${FAKE_FZF_ACTION:-}" in
        toggle-mode)
            bash "$TEST_INNER" --state-dir "$state_dir" --request-relaunch toggle-mode
            ;;
        toggle-preview)
            bash "$TEST_INNER" --state-dir "$state_dir" --request-relaunch toggle-preview
            ;;
    esac
fi
EOF
chmod +x "$FAKE_BIN/fzf"

cat > "$FAKE_BIN/mktemp" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'mktemp|%s\n' "$*" >> "$MKTEMP_LOG"
exec /usr/bin/mktemp "$@"
EOF
chmod +x "$FAKE_BIN/mktemp"

cat > "$FAKE_BIN/ps" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$FAKE_BIN/ps"

reset_logs() {
    : > "$TMUX_LOG"
    : > "$FZF_LOG"
    : > "$PREVIEW_LOG"
    : > "$STATE_LOG"
    : > "$MKTEMP_LOG"
    rm -f "$FZF_COUNT_FILE"
}

run_wrapper() {
    local mode="$1"
    local action="${2:-}"

    PATH="$FAKE_BIN:$PATH" \
    HOME="$TEST_HOME" \
    TMPDIR="$TEST_TMP" \
    TMUX_LOG="$TMUX_LOG" \
    FZF_LOG="$FZF_LOG" \
    PREVIEW_LOG="$PREVIEW_LOG" \
    STATE_LOG="$STATE_LOG" \
    MKTEMP_LOG="$MKTEMP_LOG" \
    FZF_COUNT_FILE="$FZF_COUNT_FILE" \
    TEST_INNER="$INNER" \
    FAKE_FZF_ACTION="$action" \
    FAKE_FZF_EXEC_PREVIEW="${FAKE_FZF_EXEC_PREVIEW:-0}" \
    TMUX_AGENT_SWITCHER_MODE="$mode" \
        /bin/bash "$WRAPPER"
}

assert_contains() {
    local needle="$1"
    local file="$2"
    local message="$3"

    if ! grep -Fq -- "$needle" "$file"; then
        echo "Assertion failed: $message" >&2
        echo "Missing: $needle" >&2
        cat "$file" >&2
        exit 1
    fi
}

assert_not_contains() {
    local needle="$1"
    local file="$2"
    local message="$3"

    if grep -Fq -- "$needle" "$file"; then
        echo "Assertion failed: $message" >&2
        cat "$file" >&2
        exit 1
    fi
}

assert_single_state_dir_cleaned() {
    local expected_calls="$1"
    local state_dir=""
    local state_dir_count=""

    state_dir="$(awk -F'|' 'NR == 1 { print $3 }' "$STATE_LOG")"
    state_dir_count="$(cut -d'|' -f3 "$STATE_LOG" | sort -u | wc -l | tr -d ' ')"

    if [ "$state_dir_count" != "1" ]; then
        echo "Assertion failed: every popup round should reuse one state directory" >&2
        cat "$STATE_LOG" >&2
        exit 1
    fi
    if [ -e "$state_dir" ]; then
        echo "Assertion failed: wrapper-owned state directory should be removed on exit" >&2
        exit 1
    fi
    if [ "$(wc -l < "$MKTEMP_LOG" | tr -d ' ')" != "1" ]; then
        echo "Assertion failed: one wrapper invocation should call mktemp exactly once" >&2
        cat "$MKTEMP_LOG" >&2
        exit 1
    fi
    if [ "$(wc -l < "$STATE_LOG" | tr -d ' ')" != "$expected_calls" ]; then
        echo "Assertion failed: unexpected popup round count" >&2
        cat "$STATE_LOG" >&2
        exit 1
    fi
}

# Default Tree: compact popup and hidden preview.
reset_logs
run_wrapper tree
assert_contains 'display-popup|-E|-w|60|-h|14|' "$TMUX_LOG" "Tree should use the compact 60x14 popup"
assert_contains '|tree|1' "$STATE_LOG" "Tree should initialize hidden preview state"
assert_contains '--preview-window=right,65%,border-left,wrap,hidden' "$FZF_LOG" "Tree preview should be hidden"
assert_contains '--bind=ctrl-f:execute-silent(' "$FZF_LOG" "popup should bind ctrl-f"
assert_contains '--request-relaunch toggle-mode)+abort' "$FZF_LOG" "popup ctrl-f should request relaunch then abort"
assert_contains '--bind=tab:execute-silent(' "$FZF_LOG" "Tree Tab should use a static execute binding"
assert_contains '--toggle-expand {2} {1})+reload(' "$FZF_LOG" "Tree Tab should expand and reload"
assert_contains '--bind=ctrl-c:execute-silent(' "$FZF_LOG" "popup should retain ctrl-c"
assert_contains '--popup-interrupt {2} {1})+abort' "$FZF_LOG" "ctrl-c should retain popup interrupt routing"
assert_contains '--bind=ctrl-r:reload(' "$FZF_LOG" "popup should retain manual ctrl-r reload"
assert_contains '--reset-rows)' "$FZF_LOG" "ctrl-r should remain mode-aware reset/reload"
assert_single_state_dir_cleaned 1

# Default Agents: larger popup with visible literal-target preview.
reset_logs
FAKE_FZF_EXEC_PREVIEW=1 run_wrapper agents
assert_contains 'display-popup|-E|-w|75%|-h|60%|' "$TMUX_LOG" "Agents preview should use the expanded popup"
assert_contains '|agents|0' "$STATE_LOG" "Agents should initialize visible preview state"
assert_contains 'raw-target|repo:%1' "$PREVIEW_LOG" "Agents rows should retain session:pane in raw field two"
assert_contains 'capture-pane|%1' "$PREVIEW_LOG" "Agents preview should pass only the pane id to tmux capture-pane"
assert_contains '--preview-window=right,65%,border-left,wrap' "$FZF_LOG" "Agents preview should be visible"
assert_not_contains '--preview-window=right,65%,border-left,wrap,hidden' "$FZF_LOG" "Agents preview must not start hidden"
assert_contains '--request-relaunch toggle-preview)+abort' "$FZF_LOG" "Agents Tab should request preview relaunch"
assert_single_state_dir_cleaned 1

# Ctrl-F sentinel: same state directory survives Tree -> Agents relaunch.
reset_logs
run_wrapper tree toggle-mode
assert_contains 'STATE|1|' "$STATE_LOG" "first relaunch round should run"
assert_contains '|tree|1' "$STATE_LOG" "first relaunch round should retain Tree state"
assert_contains 'STATE|2|' "$STATE_LOG" "sentinel should trigger a second popup round"
assert_contains '|agents|0' "$STATE_LOG" "second round should retain toggled mode and visible preview"
assert_contains 'display-popup|-E|-w|60|-h|14|' "$TMUX_LOG" "first relaunch round should be compact"
assert_contains 'display-popup|-E|-w|75%|-h|60%|' "$TMUX_LOG" "second relaunch round should expand"
assert_single_state_dir_cleaned 2

# Agents Tab sentinel: mode survives while preview toggles and geometry shrinks.
reset_logs
run_wrapper agents toggle-preview
assert_contains '|agents|0' "$STATE_LOG" "first Agents round should show preview"
assert_contains 'STATE|2|' "$STATE_LOG" "preview sentinel should trigger a second round"
assert_contains '|agents|1' "$STATE_LOG" "preview relaunch should keep Agents mode and hide preview"
assert_contains 'display-popup|-E|-w|60|-h|14|' "$TMUX_LOG" "hidden Agents preview should use compact geometry"
assert_single_state_dir_cleaned 2

# Window fallback owns its state and changes mode in-place without a popup.
reset_logs
PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
TMPDIR="$TEST_TMP" \
TMUX_LOG="$TMUX_LOG" \
FZF_LOG="$FZF_LOG" \
STATE_LOG="$STATE_LOG" \
MKTEMP_LOG="$MKTEMP_LOG" \
FZF_COUNT_FILE="$FZF_COUNT_FILE" \
TEST_INNER="$INNER" \
TMUX_AGENT_SWITCHER_MODE="agents" \
    bash "$INNER"

assert_contains '--bind=ctrl-f:execute-silent(' "$FZF_LOG" "window fallback should bind ctrl-f"
assert_contains '--toggle-mode)+reload(' "$FZF_LOG" "window ctrl-f should toggle mode and reload rows"
assert_not_contains '--request-relaunch toggle-mode' "$FZF_LOG" "window ctrl-f must not nest popup relaunch"
assert_contains '--bind=tab:execute-silent(' "$FZF_LOG" "window Tab should retain safe Tree expand/no-op behavior"
assert_contains '--toggle-expand {2} {1})+reload(' "$FZF_LOG" "window Tab should safely reload after expand/no-op"
if grep -Fq 'display-popup' "$TMUX_LOG"; then
    echo "Assertion failed: window fallback should not open a nested popup" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

# Missing relaunch arguments must fail closed instead of opening fzf.
reset_logs
PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
TMPDIR="$TEST_TMP" \
TMUX_LOG="$TMUX_LOG" \
FZF_LOG="$FZF_LOG" \
STATE_LOG="$STATE_LOG" \
MKTEMP_LOG="$MKTEMP_LOG" \
FZF_COUNT_FILE="$FZF_COUNT_FILE" \
TEST_INNER="$INNER" \
    bash "$INNER" --request-relaunch && {
        echo "Assertion failed: missing --request-relaunch argument should return non-zero" >&2
        exit 1
    }
if [ -s "$FZF_LOG" ] || [ -s "$MKTEMP_LOG" ]; then
    echo "Assertion failed: missing --request-relaunch argument should fail closed before interactive setup" >&2
    cat "$FZF_LOG" >&2
    cat "$MKTEMP_LOG" >&2
    exit 1
fi

reset_logs
PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
TMPDIR="$TEST_TMP" \
TMUX_LOG="$TMUX_LOG" \
FZF_LOG="$FZF_LOG" \
STATE_LOG="$STATE_LOG" \
MKTEMP_LOG="$MKTEMP_LOG" \
FZF_COUNT_FILE="$FZF_COUNT_FILE" \
TEST_INNER="$INNER" \
    bash "$INNER" --request-relaunch toggle-mode && {
        echo "Assertion failed: relaunch request without --state-dir should return non-zero" >&2
        exit 1
    }
if [ -s "$FZF_LOG" ] || [ -s "$MKTEMP_LOG" ]; then
    echo "Assertion failed: relaunch request without state should fail before interactive setup" >&2
    cat "$FZF_LOG" >&2
    cat "$MKTEMP_LOG" >&2
    exit 1
fi

echo "switcher popup loop regression checks passed"
