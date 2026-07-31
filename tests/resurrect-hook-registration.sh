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
FAKE_BARRIER_ROOT="$TMP_DIR/barrier"
PLUGIN_DIR="$TMP_DIR/plugin path with 'quote"
TEST_HOME="$TMP_DIR/home"

mkdir -p "$FAKE_BIN" "$FAKE_STATE_DIR" "$FAKE_BARRIER_ROOT" "$PLUGIN_DIR/scripts" "$TEST_HOME"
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
    local line="${1:-}"
    shift || true
    for argument in "$@"; do
        line="$line"$'\t'"$argument"
    done
    printf '%s\tinstance=%s\n' "$line" "${FAKE_INSTANCE_ID:-main}" >> "$FAKE_TMUX_LOG"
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

read_counter_file() {
    case "$1" in
        @resurrect-hook-post-save-layout) printf '%s\n' "$FAKE_STATE_DIR/read-count-post-save-layout" ;;
        @resurrect-hook-pre-restore-all) printf '%s\n' "$FAKE_STATE_DIR/read-count-pre-restore-all" ;;
        @resurrect-hook-post-restore-all) printf '%s\n' "$FAKE_STATE_DIR/read-count-post-restore-all" ;;
        *) return 1 ;;
    esac
}

maybe_fail_read() {
    local option="$1"
    local count=0
    local counter_file=""

    [ -n "${FAKE_FAIL_READ_OPTION:-}" ] || return 0
    [ "$option" = "$FAKE_FAIL_READ_OPTION" ] || return 0
    counter_file=$(read_counter_file "$option") || return 0
    if [ -f "$counter_file" ]; then
        count=$(cat "$counter_file")
    fi
    count=$((count + 1))
    printf '%s' "$count" > "$counter_file"
    if [ "$count" -eq "${FAKE_FAIL_READ_CALL:-0}" ]; then
        return 1
    fi
    return 0
}

atomic_create_option() {
    local file="$1"
    local value="$2"
    (set -o noclobber; printf '%s' "$value" > "$file") 2>/dev/null
}

wait_at_forward_barrier() {
    local option="$1"
    local attempts=0

    [ -n "${FAKE_BARRIER_DIR:-}" ] || return 0
    [ "$option" = "@resurrect-hook-post-save-layout" ] || return 0
    mkdir -p "$FAKE_BARRIER_DIR"
    : > "$FAKE_BARRIER_DIR/${FAKE_INSTANCE_ID:?missing instance id}.ready"
    if [ -f "$FAKE_BARRIER_DIR/A.ready" ] && [ -f "$FAKE_BARRIER_DIR/B.ready" ]; then
        : > "$FAKE_BARRIER_DIR/release"
    fi
    while [ ! -f "$FAKE_BARRIER_DIR/release" ]; do
        attempts=$((attempts + 1))
        [ "$attempts" -le 1000 ] || return 1
        sleep 0.01
    done
}

maybe_inject_foreign_option() {
    local option="$1"
    local file="$2"

    [ -n "${FAKE_INJECT_FOREIGN_OPTION:-}" ] || return 0
    [ "$option" = "$FAKE_INJECT_FOREIGN_OPTION" ] || return 0
    [ ! -e "$FAKE_STATE_DIR/foreign-injected" ] || return 0
    : > "$FAKE_STATE_DIR/foreign-injected"
    if ! atomic_create_option "$file" "${FAKE_INJECT_FOREIGN_VALUE:-foreign}"; then
        return 1
    fi
}

log_command "$@"

case "${1:-}" in
    show-option)
        option="${3:-}"
        maybe_fail_read "$option" || exit 74
        if file=$(option_file "$option"); then
            [ ! -f "$file" ] || cat "$file"
        fi
        ;;
    set-option)
        option="${3:-}"
        if [ "${2:-}" = "-gu" ]; then
            : > "$FAKE_STATE_DIR/rollback-started"
            if [ -n "${FAKE_FAIL_UNSET_OPTION:-}" ] && [ "$option" = "$FAKE_FAIL_UNSET_OPTION" ]; then
                exit 75
            fi
            if file=$(option_file "$option"); then
                rm -f "$file"
            fi
        else
            value="${4:-}"
            if file=$(option_file "$option"); then
                case "$option" in
                    @resurrect-hook-*)
                        : > "$FAKE_STATE_DIR/forward-started"
                        wait_at_forward_barrier "$option" || exit 76
                        maybe_inject_foreign_option "$option" "$file" || exit 77
                        if [ -n "${FAKE_FAIL_FORWARD_OPTION:-}" ] && [ "$option" = "$FAKE_FAIL_FORWARD_OPTION" ]; then
                            exit 78
                        fi
                        ;;
                esac
                if [ "${2:-}" = "-go" ]; then
                    atomic_create_option "$file" "$value" || exit 79
                else
                    printf '%s' "$value" > "$file"
                fi
                if [ "$option" = "@resurrect-hook-post-restore-all" ]; then
                    : > "$FAKE_STATE_DIR/forward-complete"
                fi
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
        "$FAKE_STATE_DIR/read-count-post-save-layout" \
        "$FAKE_STATE_DIR/read-count-pre-restore-all" \
        "$FAKE_STATE_DIR/read-count-post-restore-all" \
        "$FAKE_STATE_DIR/forward-started" \
        "$FAKE_STATE_DIR/forward-complete" \
        "$FAKE_STATE_DIR/rollback-started" \
        "$FAKE_STATE_DIR/foreign-injected" \
        "$FAKE_BARRIER_ROOT/A.ready" \
        "$FAKE_BARRIER_ROOT/B.ready" \
        "$FAKE_BARRIER_ROOT/release" \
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
    PATH="$FAKE_BIN:$PATH" \
    HOME="$TEST_HOME" \
    FAKE_STATE_DIR="$FAKE_STATE_DIR" \
    FAKE_TMUX_LOG="$FAKE_TMUX_LOG" \
    FAKE_FAIL_FORWARD_OPTION="${FAKE_FAIL_FORWARD_OPTION:-}" \
    FAKE_FAIL_UNSET_OPTION="${FAKE_FAIL_UNSET_OPTION:-}" \
    FAKE_FAIL_READ_OPTION="${FAKE_FAIL_READ_OPTION:-}" \
    FAKE_FAIL_READ_CALL="${FAKE_FAIL_READ_CALL:-}" \
    FAKE_INJECT_FOREIGN_OPTION="${FAKE_INJECT_FOREIGN_OPTION:-}" \
    FAKE_INJECT_FOREIGN_VALUE="${FAKE_INJECT_FOREIGN_VALUE:-}" \
    FAKE_BARRIER_DIR="${FAKE_BARRIER_DIR:-}" \
    FAKE_INSTANCE_ID="${FAKE_INSTANCE_ID:-main}" \
    FAKE_CONTROL_MODE="${FAKE_CONTROL_MODE:-0}" \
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

assert_set_empty() {
    local file=""
    file=$(option_file "$1")
    [ -f "$file" ] || fail "$2: option was unset"
    [ ! -s "$file" ] || fail "$2: option value was overwritten"
}

expected_for_option() {
    case "$1" in
        @resurrect-hook-post-save-layout) printf '%s\n' "$EXPECTED_POST_SAVE" ;;
        @resurrect-hook-pre-restore-all) printf '%s\n' "$EXPECTED_PRE_RESTORE" ;;
        @resurrect-hook-post-restore-all) printf '%s\n' "$EXPECTED_POST_RESTORE" ;;
        *) return 1 ;;
    esac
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
        assert_option_no_set "$option" "$1"
    done
}

assert_option_no_set() {
    local option="$1"
    local message="$2"
    local flag=""
    for flag in -g -go -gu; do
        if grep -Fq $'set-option\t'"$flag"$'\t'"$option" "$FAKE_TMUX_LOG"; then
            fail "$message: plugin changed $option with $flag"
        fi
    done
}

assert_single_status_message() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status:' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one plugin message, got $count"
}

assert_one_conflict() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook conflict' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one conflict message, got $count"
    assert_single_status_message "$1"
}

assert_one_registration_rolled_back() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook registration failed; changes rolled back' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one rolled-back message, got $count"
    assert_single_status_message "$1"
}

assert_one_registration_no_changes() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook registration failed; no changes made' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one no-changes message, got $count"
    assert_single_status_message "$1"
}

assert_one_rollback_incomplete() {
    local count=0
    count=$(grep -Fc $'display-message\ttmux-agent-status: Codex restore hook rollback incomplete; manual cleanup required' "$FAKE_TMUX_LOG" || true)
    [ "$count" -eq 1 ] || fail "$1: expected exactly one incomplete-rollback message, got $count"
    assert_single_status_message "$1"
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

# Enabled registration atomically creates all previously unset slots with safely
# quoted handler commands.
reset_case
write_option "@agent-codex-session-restore" "on"
run_plugin
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "post-save hook mismatch"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "pre-restore hook mismatch"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "post-restore hook mismatch"

for option in "${HOOK_OPTIONS[@]}"; do
    grep -Fq $'set-option\t-go\t'"$option" "$FAKE_TMUX_LOG" || fail "$option was not created with set-option -go"
    if grep -Fq $'set-option\t-g\t'"$option" "$FAKE_TMUX_LOG"; then
        fail "$option used an overwriting set-option -g"
    fi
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
FAKE_CONTROL_MODE=1 run_plugin
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "control mode skipped post-save registration"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "control mode skipped pre-restore registration"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "control mode skipped post-restore registration"

# A tmux option explicitly set to an empty string is occupied: -go must not
# overwrite it, and any earlier slots created by this attempt are rolled back.
for empty_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    write_option "$empty_option" ""
    run_plugin
    assert_set_empty "$empty_option" "$empty_option explicit empty value"
    for option in "${HOOK_OPTIONS[@]}"; do
        if [ "$option" != "$empty_option" ]; then
            assert_unset "$option" "$empty_option explicit empty left $option registered"
        fi
    done
    assert_one_registration_rolled_back "$empty_option explicit empty"
done

# Any initial option read failure is fail-closed before the first hook write.
for failed_read_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    FAKE_FAIL_READ_OPTION="$failed_read_option" FAKE_FAIL_READ_CALL=1 run_plugin
    for option in "${HOOK_OPTIONS[@]}"; do
        assert_unset "$option" "$failed_read_option initial read failure wrote $option"
    done
    assert_no_hook_set "$failed_read_option initial read failure"
    assert_one_registration_no_changes "$failed_read_option initial read failure"
done

# A foreign writer that wins between preflight and the first atomic create is
# preserved, even when it wrote exactly the same command we expected.
for injected_value in "$EXPECTED_POST_SAVE" 'foreign writer "$@" ; keep-byte-for-byte'; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    FAKE_INJECT_FOREIGN_OPTION="@resurrect-hook-post-save-layout" \
    FAKE_INJECT_FOREIGN_VALUE="$injected_value" \
        run_plugin
    assert_equal "$injected_value" "$(read_option "@resurrect-hook-post-save-layout")" "foreign writer value was changed"
    assert_unset "@resurrect-hook-pre-restore-all" "foreign writer race wrote pre-restore"
    assert_unset "@resurrect-hook-post-restore-all" "foreign writer race wrote post-restore"
    assert_option_no_set "@resurrect-hook-pre-restore-all" "foreign writer race"
    assert_option_no_set "@resurrect-hook-post-restore-all" "foreign writer race"
    if grep -Fq $'set-option\t-gu\t@resurrect-hook-post-save-layout' "$FAKE_TMUX_LOG"; then
        fail "foreign writer race removed a value this process did not create"
    fi
    assert_one_registration_rolled_back "foreign writer race"
done

# Two plugin loads pass preflight together. Atomic create chooses one winner;
# the loser owns no slots and must not roll back the winner's successful set.
reset_case
write_option "@agent-codex-session-restore" "on"
FAKE_BARRIER_DIR="$FAKE_BARRIER_ROOT" FAKE_INSTANCE_ID=A run_plugin > "$TMP_DIR/concurrent-A.out" 2>&1 &
pid_a=$!
FAKE_BARRIER_DIR="$FAKE_BARRIER_ROOT" FAKE_INSTANCE_ID=B run_plugin > "$TMP_DIR/concurrent-B.out" 2>&1 &
pid_b=$!
wait "$pid_a" || fail "concurrent plugin A failed"
wait "$pid_b" || fail "concurrent plugin B failed"
assert_equal "$EXPECTED_POST_SAVE" "$(read_option "@resurrect-hook-post-save-layout")" "concurrent loads lost post-save hook"
assert_equal "$EXPECTED_PRE_RESTORE" "$(read_option "@resurrect-hook-pre-restore-all")" "concurrent loads lost pre-restore hook"
assert_equal "$EXPECTED_POST_RESTORE" "$(read_option "@resurrect-hook-post-restore-all")" "concurrent loads lost post-restore hook"
if grep -Fq $'set-option\t-gu\t@resurrect-hook-' "$FAKE_TMUX_LOG"; then
    fail "concurrent loser rolled back the winning registration"
fi
assert_one_registration_rolled_back "concurrent loser"

# A failed atomic create at any position rolls back only slots this process
# created, instead of leaving a partial registration behind.
for failed_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    FAKE_FAIL_FORWARD_OPTION="$failed_option" run_plugin
    for option in "${HOOK_OPTIONS[@]}"; do
        assert_unset "$option" "$failed_option failure left $option partially registered"
    done
    assert_one_registration_rolled_back "$failed_option failure"
done

# A failed post-create readback cannot report success; all three owned slots are
# removed and verified before the clean rollback message is displayed.
for failed_read_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    FAKE_FAIL_READ_OPTION="$failed_read_option" FAKE_FAIL_READ_CALL=2 run_plugin
    for option in "${HOOK_OPTIONS[@]}"; do
        assert_unset "$option" "$failed_read_option final read failure left $option registered"
    done
    assert_one_registration_rolled_back "$failed_read_option final read failure"
done

# Failed unsets are reported as incomplete and leave the exact residual slot for
# manual cleanup; they must never be described as a completed rollback.
for failed_unset_option in "${HOOK_OPTIONS[@]}"; do
    reset_case
    write_option "@agent-codex-session-restore" "on"
    FAKE_FAIL_READ_OPTION="@resurrect-hook-post-save-layout" \
    FAKE_FAIL_READ_CALL=2 \
    FAKE_FAIL_UNSET_OPTION="$failed_unset_option" \
        run_plugin
    assert_equal "$(expected_for_option "$failed_unset_option")" "$(read_option "$failed_unset_option")" "$failed_unset_option unset failure lost residual value"
    for option in "${HOOK_OPTIONS[@]}"; do
        if [ "$option" != "$failed_unset_option" ]; then
            assert_unset "$option" "$failed_unset_option unset failure left $option registered"
        fi
    done
    assert_one_rollback_incomplete "$failed_unset_option unset failure"
done

# Even if every unset succeeds, inability to verify the final state is an
# incomplete rollback and requires manual inspection.
reset_case
write_option "@agent-codex-session-restore" "on"
FAKE_FAIL_FORWARD_OPTION="@resurrect-hook-post-restore-all" \
FAKE_FAIL_READ_OPTION="@resurrect-hook-post-save-layout" \
FAKE_FAIL_READ_CALL=3 \
    run_plugin
assert_unset "@resurrect-hook-post-save-layout" "rollback verification failure left post-save registered"
assert_unset "@resurrect-hook-pre-restore-all" "rollback verification failure left pre-restore registered"
assert_unset "@resurrect-hook-post-restore-all" "rollback verification failure created post-restore"
assert_one_rollback_incomplete "rollback final read failure"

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
