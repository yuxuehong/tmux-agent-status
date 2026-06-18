#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
META_DIR="$STATUS_DIR/meta"

mkdir -p "$FAKE_BIN" "$STATUS_DIR" "$PANE_DIR" "$META_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    display-message)
        if [ "${2:-}" = "-p" ] && [ "${3:-}" = "#{session_name}" ]; then
            echo "codex-advanced"
            exit 0
        fi
        ;;
esac

exit 1
EOF
chmod +x "$FAKE_BIN/tmux"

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

json_value() {
    local file="$1"
    local key="$2"
    python3 - "$file" "$key" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    data = json.load(fh)
print(data.get(sys.argv[2], ""))
PY
}

run_hook() {
    local hook_name="$1"
    local payload="$2"

    printf '%s\n' "$payload" | \
        PATH="$FAKE_BIN:$PATH" \
        HOME="$TEST_HOME" \
        TMUX="/tmp/tmux-test,4242,0" \
        TMUX_PANE="%9" \
        "$REPO_DIR/hooks/codex-hook.sh" "$hook_name"
}

run_hook "UserPromptSubmit" '{"hook_event_name":"UserPromptSubmit","session_id":"sess-1","turn_id":"turn-1","cwd":"/repo/a","model":"gpt-5.5","permission_mode":"default","prompt":"secret prompt text"}'
assert_eq "working" "$(cat "$PANE_DIR/codex-advanced_%9.status")" "UserPromptSubmit should mark pane working"

meta_file="$META_DIR/codex-advanced_%9.json"
[ -f "$meta_file" ] || { echo "Assertion failed: hook should write pane metadata" >&2; exit 1; }
assert_eq "codex-advanced" "$(json_value "$meta_file" "session")" "metadata should include tmux session"
assert_eq "%9" "$(json_value "$meta_file" "pane")" "metadata should include tmux pane"
assert_eq "working" "$(json_value "$meta_file" "status")" "metadata should include status"
assert_eq "UserPromptSubmit" "$(json_value "$meta_file" "hook_event_name")" "metadata should include hook event"
assert_eq "sess-1" "$(json_value "$meta_file" "session_id")" "metadata should include Codex session id"
assert_eq "turn-1" "$(json_value "$meta_file" "turn_id")" "metadata should include Codex turn id"
assert_eq "/repo/a" "$(json_value "$meta_file" "cwd")" "metadata should include cwd"
assert_eq "gpt-5.5" "$(json_value "$meta_file" "model")" "metadata should include model"
assert_eq "18" "$(json_value "$meta_file" "prompt_length")" "metadata should store prompt length rather than prompt text"
if grep -q "secret prompt text" "$meta_file"; then
    echo "Assertion failed: metadata should not persist raw user prompts" >&2
    exit 1
fi

run_hook "PreToolUse" '{"hook_event_name":"PreToolUse","session_id":"sess-1","turn_id":"turn-1","cwd":"/repo/a","model":"gpt-5.5","tool_name":"Bash","tool_input":{"command":"make test"}}'
assert_eq "tool-running" "$(cat "$PANE_DIR/codex-advanced_%9.status")" "PreToolUse should mark pane tool-running"
assert_eq "tool-running" "$(json_value "$meta_file" "status")" "metadata should capture tool-running status"
assert_eq "Bash" "$(json_value "$meta_file" "tool_name")" "metadata should include tool name"
if grep -q "make test" "$meta_file"; then
    echo "Assertion failed: metadata should not persist shell commands" >&2
    exit 1
fi

run_hook "PermissionRequest" '{"hook_event_name":"PermissionRequest","session_id":"sess-1","turn_id":"turn-1","cwd":"/repo/a","model":"gpt-5.5","tool_name":"Bash","tool_input":{"description":"Need network"}}'
assert_eq "waiting-approval" "$(cat "$PANE_DIR/codex-advanced_%9.status")" "PermissionRequest should mark pane waiting-approval"
assert_eq "waiting-approval" "$(json_value "$meta_file" "status")" "metadata should capture approval status"

run_hook "PostToolUse" '{"hook_event_name":"PostToolUse","session_id":"sess-1","turn_id":"turn-1","cwd":"/repo/a","model":"gpt-5.5","tool_name":"Bash"}'
assert_eq "working" "$(cat "$PANE_DIR/codex-advanced_%9.status")" "PostToolUse should return pane to working"

run_hook "Stop" '{"hook_event_name":"Stop","session_id":"sess-1","turn_id":"turn-1","cwd":"/repo/a","model":"gpt-5.5","last_assistant_message":"done"}'
assert_eq "done" "$(cat "$PANE_DIR/codex-advanced_%9.status")" "Stop should mark pane done"
assert_eq "done" "$(json_value "$meta_file" "status")" "metadata should capture done status"

echo "tool-running" > "$PANE_DIR/codex-advanced_%10.status"
run_hook "Stop" '{"hook_event_name":"Stop","session_id":"sess-1","turn_id":"turn-2","cwd":"/repo/a","model":"gpt-5.5","last_assistant_message":"done"}'
assert_eq "tool-running" "$(cat "$STATUS_DIR/codex-advanced.status")" "session should keep another pane's tool-running status after current pane stops"

echo "waiting-approval" > "$PANE_DIR/codex-advanced_%10.status"
run_hook "Stop" '{"hook_event_name":"Stop","session_id":"sess-1","turn_id":"turn-3","cwd":"/repo/a","model":"gpt-5.5","last_assistant_message":"done"}'
assert_eq "waiting-approval" "$(cat "$STATUS_DIR/codex-advanced.status")" "session should keep another pane's waiting-approval status after current pane stops"

echo "Codex advanced state checks passed"
