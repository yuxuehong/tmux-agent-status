#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
PARKED_DIR="$STATUS_DIR/parked"
INBOX_UNREAD="$STATUS_DIR/done-inbox/unread"
INBOX_READ="$STATUS_DIR/done-inbox/read"
STATE_DIR="$TMP_DIR/state"
MISSING_MODE_STATE_DIR="$TMP_DIR/missing-mode-state"

mkdir -p \
    "$FAKE_BIN" \
    "$PANE_DIR" \
    "$PARKED_DIR" \
    "$INBOX_UNREAD" \
    "$INBOX_READ" \
    "$STATE_DIR" \
    "$MISSING_MODE_STATE_DIR"

tab=$'\t'
cat > "$FAKE_BIN/tmux" <<EOF
#!/usr/bin/env bash
set -euo pipefail

case "\${1:-}" in
    list-panes)
        case "\${2:-}" in
            -a)
                format=""
                for arg in "\$@"; do format="\$arg"; done
                if [[ "\$format" == *'#{pane_index}'* ]]; then
                    printf 'alpha${tab}%%1${tab}7${tab}0${tab}main${tab}bash${tab}\n'
                    printf 'alpha${tab}%%2${tab}8${tab}0${tab}main${tab}codex${tab}\n'
                    printf 'alpha${tab}%%3${tab}9${tab}0${tab}main${tab}claude${tab}\n'
                    printf 'alpha${tab}%%4${tab}5${tab}1${tab}later${tab}bash${tab}\n'
                    printf 'alpha${tab}%%5${tab}6${tab}1${tab}later${tab}codex${tab}\n'
                    printf 'alpha${tab}%%6${tab}7${tab}1${tab}later${tab}claude${tab}\n'
                    printf 'alpha${tab}%%7${tab}8${tab}2${tab}wait${tab}bash${tab}\n'
                    printf 'beta${tab}%%8${tab}4${tab}0${tab}misc${tab}bash${tab}\n'
                    printf 'beta${tab}%%9${tab}5${tab}0${tab}misc${tab}bash${tab}\n'
                    printf 'alpha${tab}%%10${tab}9${tab}2${tab}wait${tab}codex${tab}\n'
                    printf 'alpha${tab}%%11${tab}3${tab}3${tab}shell${tab}bash${tab}\n'
                    printf 'alpha${tab}%%12${tab}4${tab}3${tab}empty${tab}bash${tab}\n'
                    printf 'alpha${tab}%%13${tab}1${tab}4${tab}side${tab}bash${tab}agent-sidebar\n'
                    printf 'alpha${tab}%%14${tab}2${tab}4${tab}review${tab}codex${tab}\n'
                else
                    printf 'alpha${tab}%%1${tab}0${tab}main${tab}bash${tab}\n'
                    printf 'alpha${tab}%%2${tab}0${tab}main${tab}codex${tab}\n'
                    printf 'alpha${tab}%%3${tab}0${tab}main${tab}claude${tab}\n'
                    printf 'alpha${tab}%%4${tab}1${tab}later${tab}bash${tab}\n'
                    printf 'alpha${tab}%%5${tab}1${tab}later${tab}codex${tab}\n'
                    printf 'alpha${tab}%%6${tab}1${tab}later${tab}claude${tab}\n'
                    printf 'alpha${tab}%%7${tab}2${tab}wait${tab}bash${tab}\n'
                    printf 'beta${tab}%%8${tab}0${tab}misc${tab}bash${tab}\n'
                    printf 'beta${tab}%%9${tab}0${tab}misc${tab}bash${tab}\n'
                    printf 'alpha${tab}%%10${tab}2${tab}wait${tab}codex${tab}\n'
                    printf 'alpha${tab}%%11${tab}3${tab}shell${tab}bash${tab}\n'
                    printf 'alpha${tab}%%12${tab}3${tab}empty${tab}bash${tab}\n'
                    printf 'alpha${tab}%%13${tab}4${tab}side${tab}bash${tab}agent-sidebar\n'
                    printf 'alpha${tab}%%14${tab}4${tab}review${tab}codex${tab}\n'
                fi
                ;;
            -t)
                exit 0
                ;;
            *)
                exit 1
                ;;
        esac
        ;;
    show-option)
        exit 0
        ;;
    display-message|switch-client|select-window|select-pane|run-shell|confirm-before)
        exit 0
        ;;
    *)
        exit 1
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/ps" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$FAKE_BIN/ps"

cat > "$FAKE_BIN/pkill" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$FAKE_BIN/pkill"

# Missing mode commands currently fall through to the interactive picker.
# Keep the RED run bounded; once dispatch exists this stub is never reached.
cat > "$FAKE_BIN/fzf" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$FAKE_BIN/fzf"

printf 'working\n' > "$STATUS_DIR/alpha.status"
printf 'working\n' > "$PANE_DIR/alpha_%1.status"
printf 'done\n' > "$PANE_DIR/alpha_%2.status"
printf 'waiting-approval\n' > "$PANE_DIR/alpha_%3.status"
printf 'done\n' > "$PANE_DIR/alpha_%4.status"
: > "$PARKED_DIR/alpha_%4.parked"
printf 'tool-running\n' > "$PANE_DIR/alpha_%5.status"
printf 'ask\n' > "$PANE_DIR/alpha_%6.status"
printf 'wait\n' > "$PANE_DIR/alpha_%7.status"
printf 'mystery\n' > "$PANE_DIR/beta_%8.status"
printf 'done\n' > "$PANE_DIR/alpha_%10.status"
printf 'waiting-approval\n' > "$PANE_DIR/alpha_%11.status"
printf 'done\n' > "$PANE_DIR/alpha_%12.status"
printf 'waiting-approval\n' > "$PANE_DIR/alpha_%13.status"
printf 'waiting-approval\n' > "$PANE_DIR/alpha_%14.status"

for pane in 1 2 3 4 5 6 7 10 13 14; do
    printf 'codex\n' > "$PANE_DIR/alpha_%${pane}.agent"
done
printf 'claude\n' > "$PANE_DIR/beta_%8.agent"
printf 'codex\n' > "$PANE_DIR/beta_%9.agent"
: > "$PANE_DIR/alpha_%12.agent"

cat > "$INBOX_UNREAD/200_alpha_%2.json" <<'JSON'
{"id":"200_alpha_%2","session":"alpha","pane":"%2","label":"alpha:0.2","agent":"codex","title":"Done turn","cwd":"/tmp/alpha","done_at":200}
JSON

run_switcher() {
    PATH="$FAKE_BIN:$PATH" HOME="$TEST_HOME" \
        "$REPO_DIR/scripts/hook-based-switcher.sh" "$@"
}

assert_contains() {
    local needle="$1"
    local haystack="$2"
    local message="$3"

    if ! printf '%s\n' "$haystack" | grep -Fq -- "$needle"; then
        echo "Assertion failed: $message" >&2
        printf '%s\n' "$haystack" >&2
        exit 1
    fi
}

assert_not_contains() {
    local needle="$1"
    local haystack="$2"
    local message="$3"

    if printf '%s\n' "$haystack" | grep -Fq -- "$needle"; then
        echo "Assertion failed: $message" >&2
        printf '%s\n' "$haystack" >&2
        exit 1
    fi
}

missing_mode_rows="$(run_switcher --state-dir "$MISSING_MODE_STATE_DIR" --rows)"
assert_contains $'S\talpha\t' "$missing_mode_rows" "missing mode should fall back to Tree rows"
assert_contains "RECENTLY READY" "$missing_mode_rows" "missing mode Tree fallback should retain the done inbox"

printf 'invalid\n' > "$STATE_DIR/mode"
invalid_mode_rows="$(run_switcher --state-dir "$STATE_DIR" --rows)"
assert_contains $'S\talpha\t' "$invalid_mode_rows" "invalid mode should fall back to Tree rows"

run_switcher --state-dir "$STATE_DIR" --set-mode agents
if [ "$(cat "$STATE_DIR/mode")" != "agents" ]; then
    echo "Assertion failed: --set-mode should persist agents mode" >&2
    exit 1
fi

agents_rows="$(run_switcher --state-dir "$STATE_DIR" --rows)"
forced_agents_rows="$(run_switcher --state-dir "$STATE_DIR" --rows-agents)"
if [ "$agents_rows" != "$forced_agents_rows" ]; then
    echo "Assertion failed: current Agents mode and --rows-agents should emit the same rows" >&2
    exit 1
fi

assert_contains $'P\talpha:%3\t' "$agents_rows" "Agents targets should keep the literal session:pane target"
assert_contains 'alpha:0.9 [codex]' "$agents_rows" "Agents display labels should use pane_index instead of pane_id"
assert_not_contains 'alpha:0.3 [codex]' "$agents_rows" "Agents display labels must not derive pane indexes from pane IDs"
assert_contains $'P\tbeta:%8\t' "$agents_rows" "Agents should include marker panes with unknown status"
assert_contains $'P\tbeta:%9\t' "$agents_rows" "Agents should include idle marker panes"
assert_not_contains "alpha:%11" "$agents_rows" "Agents should exclude ordinary panes even when session state is active"
assert_not_contains "alpha:%12" "$agents_rows" "Agents should exclude empty marker files"
assert_not_contains "alpha:%13" "$agents_rows" "Agents should exclude the sidebar pane"
assert_not_contains "RECENTLY READY" "$agents_rows" "Agents should not duplicate Tree done-inbox rows"
assert_not_contains $'D\t' "$agents_rows" "Agents should emit only live pane rows"

actual_order="$(printf '%s\n' "$agents_rows" | cut -f2 | paste -sd ' ' -)"
expected_order="alpha:%3 alpha:%6 alpha:%14 alpha:%2 alpha:%10 alpha:%5 alpha:%1 alpha:%7 alpha:%4 beta:%8 beta:%9"
if [ "$actual_order" != "$expected_order" ]; then
    echo "Assertion failed: Agents should use local priority groups and preserve tmux order within each group" >&2
    echo "expected: $expected_order" >&2
    echo "actual:   $actual_order" >&2
    exit 1
fi

if [ ! -f "$INBOX_UNREAD/200_alpha_%2.json" ]; then
    echo "Assertion failed: rendering Agents rows must not move or delete unread inbox JSON" >&2
    exit 1
fi

forced_tree_rows="$(run_switcher --state-dir "$STATE_DIR" --rows-tree)"
assert_contains $'S\talpha\t' "$forced_tree_rows" "--rows-tree should force Tree regardless of current mode"
assert_contains "RECENTLY READY" "$forced_tree_rows" "forced Tree rows should retain the done inbox"

list_output="$(run_switcher --state-dir "$STATE_DIR" --list)"
assert_contains "[session] alpha" "$list_output" "--list should remain the legacy Tree API in Agents mode"
assert_contains "RECENTLY READY" "$list_output" "--list should continue to include Tree inbox rows"

reset_agents_rows="$(run_switcher --state-dir "$STATE_DIR" --reset-rows)"
assert_contains $'P\talpha:%2\t' "$reset_agents_rows" "--reset-rows should remain in Agents mode"
assert_not_contains $'S\talpha\t' "$reset_agents_rows" "--reset-rows must not fall back to Tree"
if [ "$(cat "$STATE_DIR/mode")" != "agents" ]; then
    echo "Assertion failed: --reset-rows should preserve Agents mode state" >&2
    exit 1
fi

reset_list_output="$(run_switcher --state-dir "$STATE_DIR" --reset)"
assert_contains "[session] alpha" "$reset_list_output" "--reset should remain the legacy Tree API"
if [ "$(cat "$STATE_DIR/mode")" != "agents" ]; then
    echo "Assertion failed: legacy --reset should not erase the persisted mode" >&2
    exit 1
fi

run_switcher --state-dir "$STATE_DIR" --toggle-mode
if [ "$(cat "$STATE_DIR/mode")" != "tree" ]; then
    echo "Assertion failed: --toggle-mode should persist Tree after Agents" >&2
    exit 1
fi

tree_rows_again="$(run_switcher --state-dir "$STATE_DIR" --rows)"
assert_contains "RECENTLY READY" "$tree_rows_again" "switching back to Tree should still show unread inbox rows"
if [ ! -f "$INBOX_UNREAD/200_alpha_%2.json" ]; then
    echo "Assertion failed: switching views should leave unread inbox JSON intact" >&2
    exit 1
fi

run_switcher --state-dir "$STATE_DIR" --toggle-mode
if [ "$(cat "$STATE_DIR/mode")" != "agents" ]; then
    echo "Assertion failed: --toggle-mode should persist Agents after Tree" >&2
    exit 1
fi

echo "switcher Agents mode regression checks passed"
