#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASH_BIN="${BASH:-bash}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

FAKE_BIN="$TMP_DIR/bin"
FAKE_STATE_DIR="$TMP_DIR/tmux-state"
FAKE_TMUX_LOG="$TMP_DIR/tmux.log"
FAKE_HOOK_ARGS_LOG="$TMP_DIR/hook-args.log"
PLUGIN_DIR="$TMP_DIR/plugin path with 'quote"
TEST_HOME="$TMP_DIR/home"

mkdir -p "$FAKE_BIN" "$FAKE_STATE_DIR" "$PLUGIN_DIR/scripts" "$TEST_HOME"
cp "$REPO_DIR/tmux-agent-status.tmux" "$PLUGIN_DIR/tmux-agent-status.tmux"

cat > "$PLUGIN_DIR/scripts/codex-resurrect.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" > "$FAKE_HOOK_ARGS_LOG"
EOF
chmod +x "$PLUGIN_DIR/scripts/codex-resurrect.sh"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

log_command() {
    local argument=""
    printf '%s' "${1:-}" >> "$FAKE_TMUX_LOG"
    shift || true
    for argument in "$@"; do
        printf '\t%s' "$argument" >> "$FAKE_TMUX_LOG"
    done
    printf '\n' >> "$FAKE_TMUX_LOG"
}

option_file() {
    case "$1" in
        @agent-codex-session-restore) printf '%s\n' "$FAKE_STATE_DIR/restore-enabled" ;;
        @resurrect-hook-post-save-layout) printf '%s\n' "$FAKE_STATE_DIR/post-save-layout" ;;
        @resurrect-hook-pre-restore-all) printf '%s\n' "$FAKE_STATE_DIR/pre-restore-all" ;;
        @resurrect-hook-post-restore-all) printf '%s\n' "$FAKE_STATE_DIR/post-restore-all" ;;
        status-right) printf '%s\n' "$FAKE_STATE_DIR/status-right" ;;
        *) return 1 ;;
    esac
}

log_command "$@"

case "${1:-}" in
    show-option)
        option="${3:-}"
        if file=$(option_file "$option"); then
            [ ! -f "$file" ] || cat "$file"
        fi
        ;;
    set-option)
        option="${3:-}"
        if [ "${2:-}" = "-gu" ]; then
            if file=$(option_file "$option"); then
                rm -f "$file"
            fi
        else
            value="${4:-}"
            if [ -n "${FAKE_FAIL_SET_OPTION:-}" ] && [ "$option" = "$FAKE_FAIL_SET_OPTION" ]; then
                exit 72
            fi
            if file=$(option_file "$option"); then
                printf '%s' "$value" > "$file"
            fi
        fi
        ;;
    display-message)
        if [ "${2:-}" = "-p" ]; then
            printf '%s\n' "${FAKE_CONTROL_MODE:-0}"
        fi
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

HOOK_OPTIONS=(
    "@resurrect-hook-post-save-layout"
    "@resurrect-hook-pre-restore-all"
    "@resurrect-hook-post-restore-all"
)

option_file() {
    case "$1" in
        @agent-codex-session-restore) printf '%s\n' "$FAKE_STATE_DIR/restore-enabled" ;;
        @resurrect-hook-post-save-layout) printf '%s\n' "$FAKE_STATE_DIR/post-save-layout" ;;
        @resurrect-hook-pre-restore-all) printf '%s\n' "$FAKE_STATE_DIR/pre-restore-all" ;;
        @resurrect-hook-post-restore-all) printf '%s\n' "$FAKE_STATE_DIR/post-restore-all" ;;
        *) return 1 ;;
    esac
}

reset_case() {
    rm -f \
        "$FAKE_STATE_DIR/restore-enabled" \
        "$FAKE_STATE_DIR/post-save-layout" \
        "$FAKE_STATE_DIR/pre-restore-all" \
        "$FAKE_STATE_DIR/post-restore-all" \
        "$FAKE_STATE_DIR/status-right" \
        "$FAKE_HOOK_ARGS_LOG"
    : > "$FAKE_TMUX_LOG"
}

clear_log() {
    : > "$FAKE_TMUX_LOG"
}

write_option() {
    local file=""
    file=$(option_file "$1")
    printf '%s' "$2" > "$file"
}

read_option() {
    local file=""
    file=$(option_file "$1")
    [ ! -f "$file" ] || cat "$file"
}

run_plugin() {
    local fail_set_option="${1:-}"
    local control_mode="${2:-0}"
    PATH="$FAKE_BIN:$PATH" \
    HOME="$TEST_HOME" \
    FAKE_STATE_DIR="$FAKE_STATE_DIR" \
    FAKE_TMUX_LOG="$FAKE_TMUX_LOG" \
    FAKE_FAIL_SET_OPTION="$fail_set_option" \
    FAKE_CONTROL_MODE="$control_mode" \
    TMUX_AGENT_STATUS_TEST_STARTUP=1 \
        "$BASH_BIN" "$PLUGIN_DIR/tmux-agent-status.tmux"
}

fail() {
    printf 'Assertion failed: %s\n' "$1" >&2
    printf '%s\n' '--- fake tmux log ---' >&2
    cat "$FAKE_TMUX_LOG" >&2
    exit 1
}

assert_equal() {
    local expected="$1"
    local actual="$2"
    local message="$3"
    [ "$actual" = "$expected" ] || {
        printf 'Expected: <%s>\nActual:   <%s>\n' "$expected" "$actual" >&2
        fail "$message"
    }
}

assert_unset() {
    local file=""
    file=$(option_file "$1")
    [ ! -e "$file" ] || fail "$2"
}

assert_no_hook_access() {
    local option=""
    for option in "${HOOK_OPTIONS[@]}"; do
        if grep -Fq "$option" "$FAKE_TMUX_LOG"; then
            fail "$1: plugin accessed $option"
        fi
    done
}

assert_no_hook_set() {
    local option=""
    for option in "${HOOK_OPTIONS[@]}"; do
        if grep -Fq $'set-option\t-g\t'"$option" "$FAKE_TMUX_LOG"; then
            fail "$1: plugin changed $option"
        fi
    done
}

assert_one_conflict() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook conflict' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one conflict message, got $count"
}

assert_one_registration_failure() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook registration failed' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one registration failure message, got $count"
}

printf -v HANDLER_PATH_Q '%q' "$PLUGIN_DIR/scripts/codex-resurrect.sh"
EXPECTED_POST_SAVE="$HANDLER_PATH_Q save"
EXPECTED_PRE_RESTORE="$HANDLER_PATH_Q pre-restore"
EXPECTED_POST_RESTORE="$HANDLER_PATH_Q post-restore"

# Default and explicit off must not even inspect tmux-resurrect's hook slots.
reset_case
run_plugin
assert_no_hook_access "default restore setting"

reset_case
write_option "@agent-codex-session-restore" "off"
run_plugin
assert_no_hook_access "explicit off restore setting"

reset_case
write_option "@agent-codex-session-restore" "yes"
run_plugin
assert_no_hook_access "unsupported restore setting"

# Enabled registration fills all empty slots with safely quoted handler commands.
reset_case
write_option "@agent-codex-session-restore" "on"
for option in "${HOOK_OPTIONS[@]}"; do
    write_option "$option" ""
done
run_plugin
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "post-save hook mismatch"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "pre-restore hook mismatch"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "post-restore hook mismatch"

for option in "${HOOK_OPTIONS[@]}"; do
    value=$(read_option "$option")
    case "$value" in
        *"|| true"*) fail "$option must not end with || true" ;;
    esac
done

# Reproduce resurrect's eval "$hook $args": the appended snapshot remains the
# save handler's second argument even when the plugin path and snapshot need quoting.
snapshot_path="$TMP_DIR/snapshot path; still literal"
printf -v snapshot_path_q '%q' "$snapshot_path"
export FAKE_HOOK_ARGS_LOG
eval "$(read_option "@resurrect-hook-post-save-layout") $snapshot_path_q"
expected_hook_args=$(printf 'save\n%s' "$snapshot_path")
assert_equal "$expected_hook_args" "$(cat "$FAKE_HOOK_ARGS_LOG")" "post-save snapshot argument was not forwarded literally"

# Reloading with the exact three plugin commands is an idempotent no-op.
clear_log
run_plugin
assert_no_hook_set "exact reload"
conflict_count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook conflict' "$FAKE_TMUX_LOG" || true)
[ "$conflict_count" -eq 0 ] || fail "exact reload displayed a conflict"
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "reload changed post-save hook"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "reload changed pre-restore hook"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "reload changed post-restore hook"

# The documented true alias enables the same registration behavior.
reset_case
write_option "@agent-codex-session-restore" "true"
run_plugin
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "true did not enable post-save registration"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "true did not enable pre-restore registration"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "true did not enable post-restore registration"

# Control-mode clients still need the server-wide restore options even though
# the plugin continues to skip status polling and daemon startup for that client.
reset_case
write_option "@agent-codex-session-restore" "on"
run_plugin "" "1"
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "control mode skipped post-save registration"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "control mode skipped pre-restore registration"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "control mode skipped post-restore registration"

# A failed tmux write at any position rolls back earlier writes instead of
# leaving a partial registration behind.
for failed_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    run_plugin "$failed_option"
    for option in "${HOOK_OPTIONS[@]}"; do
        assert_unset "$option" "$failed_option failure left $option partially registered"
    done
    assert_one_registration_failure "$failed_option failure"
done

# Any one occupied slot blocks all registration and preserves every original.
for occupied_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    occupied_value="existing wrapper for $occupied_option \"\$@\" ; \$HOME && quote's"
    write_option "$occupied_option" "$occupied_value"
    run_plugin

    assert_equal "$occupied_value" "$(read_option "$occupied_option")" "$occupied_option was not preserved byte-for-byte"
    for option in "${HOOK_OPTIONS[@]}"; do
        if [ "$option" != "$occupied_option" ]; then
            assert_unset "$option" "$option was partially registered while $occupied_option was occupied"
        fi
    done
    assert_no_hook_set "$occupied_option occupied"
    assert_one_conflict "$occupied_option occupied"
done

# A subset of our own commands is still a conflict; missing slots stay missing.
reset_case
write_option "@agent-codex-session-restore" "on"
write_option "@resurrect-hook-post-save-layout" "$EXPECTED_POST_SAVE"
run_plugin
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "partial plugin hook changed"
assert_unset "@resurrect-hook-pre-restore-all" "partial plugin hooks filled pre-restore"
assert_unset "@resurrect-hook-post-restore-all" "partial plugin hooks filled post-restore"
assert_no_hook_set "partial plugin registration"
assert_one_conflict "partial plugin registration"

# Mixed plugin/foreign/empty values are likewise preserved without duplication.
reset_case
write_option "@agent-codex-session-restore" "on"
write_option "@resurrect-hook-post-save-layout" "$EXPECTED_POST_SAVE"
mixed_foreign='foreign restore wrapper "$@" ; keep-this-exactly'
write_option "@resurrect-hook-pre-restore-all" "$mixed_foreign"
run_plugin
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "mixed post-save value changed"
assert_equal "$mixed_foreign" "$(read_option "@resurrect-hook-pre-restore-all")" "mixed foreign value changed"
assert_unset "@resurrect-hook-post-restore-all" "mixed empty slot was partially registered"
assert_no_hook_set "mixed hook registration"
assert_one_conflict "mixed hook registration"

echo "resurrect hook registration checks passed"
