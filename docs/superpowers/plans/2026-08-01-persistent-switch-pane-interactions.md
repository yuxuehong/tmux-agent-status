# Persistent Switch Pane Interactions Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep Switch Pane open for activation and target actions, make `Enter` expand groups or activate panes contextually, and reserve `Esc` as the only normal exit.

**Architecture:** Add a scope-aware activation command to `hook-based-switcher.sh`, bind fzf 0.44 events to `execute`/`execute-silent` plus `reload`, and perform interactive confirmation/input inside fzf's popup terminal. Reuse the existing close, interrupt, wait, selection, and done-inbox helpers so target semantics stay unchanged while only the picker lifecycle changes.

**Tech Stack:** Bash 4+, tmux 3.4, fzf 0.44.1 actions, Python 3 used by the existing done inbox, standalone shell regression tests.

---

## File Structure

- Modify `scripts/lib/selection-targets.sh`: add exact session/window/pane existence validation used before activation.
- Modify `scripts/lib/done-inbox.sh`: mark stale inbox entries read without switching the client to their former session.
- Modify `scripts/hook-based-switcher.sh`: add activation dispatch, popup-local prompts, persistent fzf bindings, and new internal action flags.
- Modify `scripts/wait-target.sh`: expose the existing state lookup and cancellation logic as internal command modes while preserving its current tmux prompt entry point.
- Create `tests/switcher-activation.sh`: cover expansion, exact-pane activation, mark-read behavior, done-inbox activation, and stale/group rows.
- Modify `tests/switcher-action-bindings.sh`: enforce explicit Enter, mouse, exit, and persistent-action bindings.
- Modify `tests/switcher-close-actions.sh`: replace the obsolete dynamic close-action expectations with the persistent Ctrl-X binding contract.
- Modify `tests/switcher-popup-close-confirmation.sh`: prove in-popup close confirmation accepts `y`, rejects other input, and never opens tmux confirmation UI.
- Create `tests/switcher-popup-interactive-actions.sh`: cover interrupt confirmation and wait input/cancellation without leaving fzf.
- Modify `tests/switcher-popup-loop.sh`: verify the popup wrapper receives only non-terminating activation/action bindings while preserving intentional mode relaunch.
- Modify `README.md`: document `Enter`, persistent actions, and `Esc` using the generic tmux prefix notation.

### Task 1: Add a Scope-Aware Activation Dispatcher

**Files:**
- Modify: `scripts/lib/selection-targets.sh:1-220`
- Modify: `scripts/lib/done-inbox.sh:395-425`
- Modify: `scripts/hook-based-switcher.sh:198-229,457-509,607-676`
- Create: `tests/switcher-activation.sh`

- [ ] **Step 1: Write the failing activation regression test**

Create `tests/switcher-activation.sh` with this complete fixture:

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATE_DIR="$TMP_DIR/state"
TMUX_LOG="$TMP_DIR/tmux.log"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
INBOX_UNREAD="$STATUS_DIR/done-inbox/unread"
INBOX_READ="$STATUS_DIR/done-inbox/read"

mkdir -p "$FAKE_BIN" "$STATE_DIR" "$INBOX_UNREAD" "$INBOX_READ"
: > "$TMUX_LOG"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$TMUX_LOG"

case "${1:-}" in
    has-session)
        [ "${2:-}" = "-t" ] && [ "${3:-}" = "repo" ]
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ]; then
            printf 'repo\t0\nrepo\t1\n'
            exit 0
        fi
        exit 0
        ;;
    display-message)
        target=""
        format=""
        shift
        while [ "$#" -gt 0 ]; do
            case "$1" in
                -t)
                    target="${2:-}"
                    shift 2
                    ;;
                -p)
                    shift
                    ;;
                *)
                    format="$1"
                    shift
                    ;;
            esac
        done
        case "$format:$target" in
            '#{window_id}:repo:1') printf '@1\n' ;;
            '#{pane_id}:%1') printf '%%1\n' ;;
            '#{pane_id}:%2') printf '%%2\n' ;;
            '#{window_index}:%1') printf '0\n' ;;
            '#{window_index}:%2') printf '1\n' ;;
            *) exit 1 ;;
        esac
        ;;
    show-option|switch-client|select-window|select-pane)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

run_switcher() {
    PATH="$FAKE_BIN:$PATH" \
    HOME="$TEST_HOME" \
    TMUX_LOG="$TMUX_LOG" \
        "$REPO_DIR/scripts/hook-based-switcher.sh" "$@"
}

assert_file_contains() {
    local needle="$1"
    local file="$2"
    local message="$3"

    if ! grep -Fxq -- "$needle" "$file"; then
        echo "Assertion failed: $message" >&2
        [ -f "$file" ] && cat "$file" >&2
        exit 1
    fi
}

assert_log_contains() {
    local needle="$1"
    local message="$2"

    if ! grep -Fq -- "$needle" "$TMUX_LOG"; then
        echo "Assertion failed: $message" >&2
        cat "$TMUX_LOG" >&2
        exit 1
    fi
}

assert_log_not_contains() {
    local needle="$1"
    local message="$2"

    if grep -Fq -- "$needle" "$TMUX_LOG"; then
        echo "Assertion failed: $message" >&2
        cat "$TMUX_LOG" >&2
        exit 1
    fi
}

run_switcher --state-dir "$STATE_DIR" --activate repo S
assert_file_contains repo "$STATE_DIR/expanded_sessions" "Enter on a session should expand it"
assert_file_contains repo:w0 "$STATE_DIR/expanded_windows" "session expansion should reveal window zero"
assert_file_contains repo:w1 "$STATE_DIR/expanded_windows" "session expansion should reveal window one"

run_switcher --state-dir "$STATE_DIR" --activate repo S
if [ -s "$STATE_DIR/expanded_sessions" ] || [ -s "$STATE_DIR/expanded_windows" ]; then
    echo "Assertion failed: activating an expanded session should collapse it and its windows" >&2
    exit 1
fi

run_switcher --state-dir "$STATE_DIR" --activate repo:w1 P
assert_file_contains repo "$STATE_DIR/expanded_sessions" "window activation should retain its parent session"
assert_file_contains repo:w1 "$STATE_DIR/expanded_windows" "Enter on a window should expand it"
run_switcher --state-dir "$STATE_DIR" --activate repo:w1 P
if grep -Fxq -- repo:w1 "$STATE_DIR/expanded_windows"; then
    echo "Assertion failed: activating the same window twice should collapse it" >&2
    exit 1
fi

cat > "$INBOX_UNREAD/201_repo_%1.json" <<'JSON'
{"id":"201_repo_%1","session":"repo","pane":"%1","label":"repo:0.1","agent":"codex","title":"Pane ready","done_at":201}
JSON

: > "$TMUX_LOG"
run_switcher --state-dir "$STATE_DIR" --activate repo:%1 P
assert_log_contains "switch-client -t repo" "pane activation should switch the client session"
assert_log_contains "select-window -t repo:0" "pane activation should select the containing window"
assert_log_contains "select-pane -t %1" "pane activation should select the exact pane"
if [ -f "$INBOX_UNREAD/201_repo_%1.json" ] || [ ! -f "$INBOX_READ/201_repo_%1.json" ]; then
    echo "Assertion failed: pane activation should mark matching done events read" >&2
    exit 1
fi

: > "$TMUX_LOG"
run_switcher --state-dir "$STATE_DIR" --activate repo:%99 P
assert_log_not_contains "switch-client" "a stale pane row must not move the client"
assert_log_not_contains "select-pane" "a stale pane row must not select another pane"

cat > "$INBOX_UNREAD/202_repo_%2.json" <<'JSON'
{"id":"202_repo_%2","session":"repo","pane":"%2","label":"repo:1.1","agent":"codex","title":"Inbox ready","done_at":202}
JSON

: > "$TMUX_LOG"
run_switcher --state-dir "$STATE_DIR" --activate 202_repo_%2 D
assert_log_contains "select-pane -t %2" "done-inbox activation should open its recorded pane"
if [ -f "$INBOX_UNREAD/202_repo_%2.json" ] || [ ! -f "$INBOX_READ/202_repo_%2.json" ]; then
    echo "Assertion failed: done-inbox activation should mark the event read" >&2
    exit 1
fi

cat > "$INBOX_UNREAD/203_repo_%99.json" <<'JSON'
{"id":"203_repo_%99","session":"repo","pane":"%99","label":"repo:9.9","agent":"codex","title":"Stale inbox row","done_at":203}
JSON

: > "$TMUX_LOG"
run_switcher --state-dir "$STATE_DIR" --activate 203_repo_%99 D
assert_log_not_contains "switch-client" "a stale done-inbox row must not move the client"
if [ -f "$INBOX_UNREAD/203_repo_%99.json" ] || [ ! -f "$INBOX_READ/203_repo_%99.json" ]; then
    echo "Assertion failed: a stale done-inbox row should still be cleared into read history" >&2
    exit 1
fi

: > "$TMUX_LOG"
run_switcher --state-dir "$STATE_DIR" --activate - G
run_switcher --state-dir "$STATE_DIR" --activate malformed Z
if [ -s "$TMUX_LOG" ]; then
    echo "Assertion failed: grouping and malformed rows should be safe no-ops" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

echo "switcher activation regression checks passed"
```

- [ ] **Step 2: Run the activation test and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-activation.sh
```

Expected: FAIL with exit status 2 because `--activate` is not a recognized switcher command.

- [ ] **Step 3: Add exact-target validation**

Append this function to `scripts/lib/selection-targets.sh` after `selection_tmux_target`:

```bash
selection_target_exists() {
    local sel_name="$1"
    local sel_type="$2"
    local scope target actual=""

    scope=$(selection_scope "$sel_name" "$sel_type") || return 1
    target=$(selection_tmux_target "$sel_name" "$sel_type") || return 1

    case "$scope" in
        session)
            tmux has-session -t "$target" 2>/dev/null
            ;;
        window)
            actual=$(tmux display-message -p -t "$target" "#{window_id}" 2>/dev/null || true)
            [ -n "$actual" ]
            ;;
        pane)
            actual=$(tmux display-message -p -t "$target" "#{pane_id}" 2>/dev/null || true)
            [ "$actual" = "$target" ]
            ;;
        *)
            return 1
            ;;
    esac
}
```

- [ ] **Step 4: Add activation dispatch and its internal command**

Add this function after `mark_selection_done_read` in `scripts/hook-based-switcher.sh`:

```bash
activate_selection() {
    local sel_name="$1"
    local sel_type="$2"
    local scope=""

    case "$sel_type" in
        D)
            done_inbox_open "$sel_name"
            return 0
            ;;
        G)
            return 0
            ;;
    esac

    scope=$(selection_scope "$sel_name" "$sel_type" 2>/dev/null) || return 0
    selection_target_exists "$sel_name" "$sel_type" || return 0

    case "$scope" in
        session|window)
            toggle_expand "$sel_name" "$sel_type"
            ;;
        pane)
            if selection_switch_client "$sel_name" "$sel_type"; then
                mark_selection_done_read "$sel_name" "$sel_type"
            fi
            ;;
    esac

    return 0
}
```

Add `--activate` to the three-argument branch in `parse_args`, then dispatch it before `--toggle-expand`:

```bash
    --activate)
        activate_selection "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
```

In `done_inbox_open`, keep the existing mark-read call but require both the
recorded session and a live resolved window before switching the client:

```bash
    done_inbox_mark_read "$id"

    [ -n "$pane" ] || return 0
    win_idx=$(tmux display-message -p -t "$pane" "#{window_index}" 2>/dev/null || true)
    [ -n "$session" ] && [ -n "$win_idx" ] || return 0
    tmux switch-client -t "$session" 2>/dev/null || true
    tmux select-window -t "${session}:${win_idx}" 2>/dev/null || true
    tmux select-pane -t "$pane" 2>/dev/null || true
```

- [ ] **Step 5: Verify activation GREEN and existing scope behavior**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-activation.sh
/opt/homebrew/bin/bash tests/switcher-scope-list.sh
/opt/homebrew/bin/bash tests/switcher-done-inbox.sh
/opt/homebrew/bin/bash tests/switcher-agents-mode.sh
```

Expected: all four scripts PASS.

- [ ] **Step 6: Commit the activation dispatcher**

```bash
git add scripts/lib/selection-targets.sh scripts/lib/done-inbox.sh scripts/hook-based-switcher.sh tests/switcher-activation.sh
git commit -m "feat: add context-aware switcher activation"
```

### Task 2: Bind Enter and Exit Keys Without Accepting fzf

**Files:**
- Modify: `scripts/hook-based-switcher.sh:729-773`
- Modify: `tests/switcher-action-bindings.sh:29-41`
- Modify: `tests/switcher-popup-loop.sh:225-240,280-292`

- [ ] **Step 1: Add failing binding assertions**

Add these assertions after the current Ctrl-C assertion in `tests/switcher-action-bindings.sh`:

```bash
assert_contains 'activation_bind="execute-silent(bash $switcher_q --state-dir $state_dir_q --activate {2} {1})+reload(' "activation should dispatch and reload"
assert_contains '--bind="enter:$activation_bind"' "Enter should use context-aware activation"
assert_contains '--bind="double-click:$activation_bind"' "double-click should match Enter"
assert_contains '--bind="esc:abort,ctrl-g:ignore,ctrl-q:ignore,ctrl-d:delete-char"' "Esc should be the only normal exit binding"
assert_contains 'enter open/expand  esc close' "the header should explain activation and exit"

assert_not_contains '--bind="enter:accept' "Enter must not accept and exit"
assert_not_contains '--bind="double-click:accept' "double-click must not accept and exit"
```

Add these checks to the default Tree section of `tests/switcher-popup-loop.sh`:

```bash
assert_contains '--bind=enter:execute-silent(' "$FZF_LOG" "Enter should execute activation without accepting"
assert_contains '--activate {2} {1})+reload(' "$FZF_LOG" "Enter should reload after activation"
assert_contains '--bind=double-click:execute-silent(' "$FZF_LOG" "double-click should share persistent activation"
assert_contains '--bind=esc:abort,ctrl-g:ignore,ctrl-q:ignore,ctrl-d:delete-char' "$FZF_LOG" "only Esc should retain normal exit behavior"
```

- [ ] **Step 2: Run the binding tests and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
/opt/homebrew/bin/bash tests/switcher-popup-loop.sh
```

Expected: both scripts FAIL because Enter and double-click still use fzf defaults and the explicit exit bindings do not exist.

- [ ] **Step 3: Define the activation action and explicit exit keys**

After `switcher_q` and `state_dir_q` are built in `scripts/hook-based-switcher.sh`, add:

```bash
activation_bind="execute-silent(bash $switcher_q --state-dir $state_dir_q --activate {2} {1})+reload(bash $switcher_q --state-dir $state_dir_q --rows)"
```

Add these fzf bindings before the existing navigation bindings:

```bash
    --bind="enter:$activation_bind" \
    --bind="double-click:$activation_bind" \
    --bind="esc:abort,ctrl-g:ignore,ctrl-q:ignore,ctrl-d:delete-char" \
```

Change the header to this exact text so the compact popup remains readable:

```bash
    --header=$'\033[90menter open/expand  esc close  ctrl-f mode  tab expand/preview  ctrl-c interrupt  ctrl-x close  ctrl-p park  ctrl-w wait  ctrl-r reset\033[0m' \
```

Keep the post-fzf selection block as a defensive compatibility path. Do not add `accept`, `become`, `abort`, or a relaunch sentinel to `activation_bind`.

- [ ] **Step 4: Verify persistent activation GREEN**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
/opt/homebrew/bin/bash tests/switcher-popup-loop.sh
/opt/homebrew/bin/bash tests/switcher-activation.sh
```

Expected: all three scripts PASS; the fake fzf log contains explicit Enter, double-click, and Esc bindings.

- [ ] **Step 5: Commit the persistent activation UI**

```bash
git add scripts/hook-based-switcher.sh tests/switcher-action-bindings.sh tests/switcher-popup-loop.sh
git commit -m "feat: keep switcher open on activation"
```

### Task 3: Keep Close Confirmation Inside Switch Pane

**Files:**
- Modify: `scripts/hook-based-switcher.sh:410-447,491-503,638-655,763-767`
- Modify: `tests/switcher-close-actions.sh`
- Modify: `tests/switcher-popup-close-confirmation.sh`

- [ ] **Step 1: Replace the close binding test with the persistent contract**

Replace `tests/switcher-close-actions.sh` with:

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_FILE="$REPO_DIR/scripts/hook-based-switcher.sh"

ctrl_x_line=$(grep -F -- '--bind="ctrl-x:' "$SCRIPT_FILE")

case "$ctrl_x_line" in
    *'ctrl-x:execute(bash $switcher_q --popup-close {2} {1})+reload('*')'*) ;;
    *)
        echo "Assertion failed: Ctrl-X should run popup close interactively and reload" >&2
        echo "$ctrl_x_line" >&2
        exit 1
        ;;
esac

if [[ "$ctrl_x_line" == *"execute-silent"* ]] || [[ "$ctrl_x_line" == *"+abort"* ]]; then
    echo "Assertion failed: Ctrl-X must not silently execute or abort fzf" >&2
    echo "$ctrl_x_line" >&2
    exit 1
fi

if grep -Fq -- '--close-fzf-actions' "$SCRIPT_FILE"; then
    echo "Assertion failed: obsolete dynamic close actions should be removed" >&2
    exit 1
fi

echo "switcher close action regression checks passed"
```

- [ ] **Step 2: Replace the popup close confirmation test**

Replace `tests/switcher-popup-close-confirmation.sh` with:

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
TMUX_LOG="$TMP_DIR/tmux.log"
mkdir -p "$FAKE_BIN" "$TEST_HOME"
: > "$TMUX_LOG"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$TMUX_LOG"

case "${1:-}" in
    display-message)
        case "$*" in
            *'#{window_id}'*) printf '@1\n' ;;
            *'#{window_name}'*) printf 'build\n' ;;
            *'#{client_session}'*) printf 'other\n' ;;
            *'#{window_index}'*) printf '0\n' ;;
            *'#{pane_id}'*) printf '%%1\n' ;;
        esac
        ;;
    list-panes)
        printf '%%1\n'
        ;;
    has-session|kill-window|kill-pane|show-option|switch-client|select-window|select-pane)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

run_close() {
    local input="$1"
    local target="$2"
    local type="$3"

    printf '%s' "$input" | \
        PATH="$FAKE_BIN:$PATH" \
        HOME="$TEST_HOME" \
        TMUX_LOG="$TMUX_LOG" \
        bash "$REPO_DIR/scripts/hook-based-switcher.sh" \
            --popup-close "$target" "$type"
}

assert_log_contains() {
    local needle="$1"
    local message="$2"

    if ! grep -Fq -- "$needle" "$TMUX_LOG"; then
        echo "Assertion failed: $message" >&2
        cat "$TMUX_LOG" >&2
        exit 1
    fi
}

assert_log_not_contains() {
    local needle="$1"
    local message="$2"

    if grep -Fq -- "$needle" "$TMUX_LOG"; then
        echo "Assertion failed: $message" >&2
        cat "$TMUX_LOG" >&2
        exit 1
    fi
}

output=$(run_close $'n\n' repo:w0 P)
if [[ "$output" != *"Close window repo:0 (build) and all child panes? [y/N]"* ]]; then
    echo "Assertion failed: window close should prompt inside the popup terminal" >&2
    printf '%s\n' "$output" >&2
    exit 1
fi
assert_log_not_contains "kill-window" "rejecting close should preserve the window"
assert_log_not_contains "confirm-before" "popup close should not open tmux confirmation UI"

: > "$TMUX_LOG"
run_close $'y\n' repo:w0 P >/dev/null
assert_log_contains "kill-window -t repo:0" "accepting close should invoke the existing close helper"
assert_log_not_contains "confirm-before" "accepted popup close should still avoid tmux confirmation UI"

: > "$TMUX_LOG"
pane_output=$(run_close '' repo:%1 P)
assert_log_contains "kill-pane -t %1" "pane close should retain its immediate policy"
if [[ "$pane_output" == *"[y/N]"* ]]; then
    echo "Assertion failed: pane close should remain immediate" >&2
    exit 1
fi

: > "$TMUX_LOG"
stale_output=$(run_close $'y\n' repo:%99 P)
assert_log_not_contains "kill-pane" "a stale close target should be a no-op"
if [[ "$stale_output" == *"[y/N]"* ]]; then
    echo "Assertion failed: a stale close target should not prompt" >&2
    exit 1
fi

echo "switcher popup close confirmation regression checks passed"
```

- [ ] **Step 3: Run both close tests and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-close-actions.sh
/opt/homebrew/bin/bash tests/switcher-popup-close-confirmation.sh
```

Expected: the binding test FAILS because Ctrl-X still uses `execute-silent(...)+abort`; the popup test FAILS because confirmation is delegated to `tmux confirm-before -b`.

- [ ] **Step 4: Add the popup-local confirmation primitive and synchronous close**

Add this helper before `perform_popup_close` in `scripts/hook-based-switcher.sh`:

```bash
popup_confirm() {
    local prompt="$1"
    local answer=""

    printf '\n%s [y/N] ' "$prompt"
    IFS= read -r answer || return 1
    case "$answer" in
        y|Y) return 0 ;;
        *) return 1 ;;
    esac
}
```

Replace `perform_popup_close` with:

```bash
perform_popup_close() {
    local sel_name="$1"
    local sel_type="$2"
    local prompt=""

    selection_target_exists "$sel_name" "$sel_type" || return 0

    if selection_requires_confirmation "$sel_name" "$sel_type"; then
        prompt=$(selection_close_prompt "$sel_name" "$sel_type" 2>/dev/null || true)
        [ -n "$prompt" ] || return 0
        popup_confirm "$prompt" || return 0
    fi

    if ! bash "$SCRIPT_DIR/close-target.sh" "$sel_name" "$sel_type"; then
        printf '\nUnable to close the selected target.\n' >&2
    fi
    return 0
}
```

Delete `emit_close_fzf_actions`, remove `--close-fzf-actions` from `parse_args`, and remove its command-dispatch branch. Keep `perform_close` unchanged so non-popup callers retain tmux confirmation behavior.

- [ ] **Step 5: Replace Ctrl-X abort with execute-and-reload**

Change the Ctrl-X fzf binding to:

```bash
    --bind="ctrl-x:execute(bash $switcher_q --popup-close {2} {1})+reload(bash $switcher_q --state-dir $state_dir_q --rows)" \
```

`execute(...)` must be used because the command reads from the popup terminal. Do not append `abort` or request a wrapper relaunch.

- [ ] **Step 6: Verify popup close GREEN and non-popup compatibility**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-close-actions.sh
/opt/homebrew/bin/bash tests/switcher-popup-close-confirmation.sh
/opt/homebrew/bin/bash tests/switcher-close-confirmation.sh
/opt/homebrew/bin/bash tests/close-target-pane.sh
/opt/homebrew/bin/bash tests/close-target-window.sh
/opt/homebrew/bin/bash tests/close-target-session.sh
/opt/homebrew/bin/bash tests/close-target-session-next-inbox.sh
```

Expected: all seven scripts PASS. Popup session/window close reads `y/N` from stdin, pane close remains immediate, and the ordinary `--close` path still uses tmux confirmation.

- [ ] **Step 7: Commit persistent close behavior**

```bash
git add scripts/hook-based-switcher.sh tests/switcher-close-actions.sh tests/switcher-popup-close-confirmation.sh
git commit -m "feat: keep switcher open after close actions"
```

### Task 4: Keep Interrupt and Wait Actions Inside Switch Pane

**Files:**
- Modify: `scripts/hook-based-switcher.sh:425-455,491-503,642-655,763-767`
- Modify: `scripts/wait-target.sh:106-119`
- Modify: `tests/switcher-action-bindings.sh`
- Modify: `tests/switcher-popup-loop.sh:225-240`
- Create: `tests/switcher-popup-interactive-actions.sh`

- [ ] **Step 1: Add failing persistent interrupt/wait binding assertions**

Add these assertions to `tests/switcher-action-bindings.sh`:

```bash
assert_contains '--bind="ctrl-c:execute(bash $switcher_q --popup-interrupt {2} {1})+reload(' "Ctrl-C should prompt and reload without exiting"
assert_contains '--bind="ctrl-w:execute(bash $switcher_q --popup-wait {2} {1})+reload(' "Ctrl-W should prompt and reload without exiting"
assert_contains '--bind="ctrl-p:execute-silent(bash $switcher_q --popup-park {2} {1})+reload(' "Ctrl-P should validate, toggle, and reload without exiting"
assert_not_contains 'ctrl-c:execute-silent' "Ctrl-C needs the popup terminal for confirmation"
assert_not_contains 'ctrl-w:execute-silent' "Ctrl-W needs the popup terminal for minute input"
assert_not_contains '--interrupt-fzf-actions' "obsolete dynamic interrupt actions should be removed"
```

In the default Tree assertions in `tests/switcher-popup-loop.sh`, replace the
old Ctrl-C `execute-silent(...)+abort` expectations with:

```bash
assert_contains '--bind=ctrl-c:execute(' "$FZF_LOG" "popup Ctrl-C should use interactive execution"
assert_contains '--popup-interrupt {2} {1})+reload(' "$FZF_LOG" "Ctrl-C should return to a refreshed list"
assert_contains '--bind=ctrl-w:execute(' "$FZF_LOG" "popup Ctrl-W should use interactive execution"
assert_contains '--popup-wait {2} {1})+reload(' "$FZF_LOG" "Ctrl-W should return to a refreshed list"
assert_contains '--bind=ctrl-x:execute(' "$FZF_LOG" "popup Ctrl-X should use interactive execution"
assert_contains '--popup-close {2} {1})+reload(' "$FZF_LOG" "Ctrl-X should return to a refreshed list"
assert_contains '--bind=ctrl-p:execute-silent(' "$FZF_LOG" "popup Ctrl-P should remain non-interactive"
assert_contains '--popup-park {2} {1})+reload(' "$FZF_LOG" "Ctrl-P should return to a refreshed list"
assert_not_contains '--popup-interrupt {2} {1})+abort' "$FZF_LOG" "Ctrl-C must not exit the popup"
assert_not_contains '--popup-wait {2} {1})+abort' "$FZF_LOG" "Ctrl-W must not exit the popup"
assert_not_contains '--popup-close {2} {1})+abort' "$FZF_LOG" "Ctrl-X must not exit the popup"
assert_not_contains '--popup-park {2} {1})+abort' "$FZF_LOG" "Ctrl-P must not exit the popup"
```

Extend the existing fake-fzf fixture in the same test so it executes multiple
actions in one picker process. Add this variable beside `STATE_LOG`:

```bash
ACTION_LOG="$TMP_DIR/action.log"
```

In the fake tmux command, split `display-message` out of the current no-op
command group and use:

```bash
    display-message)
        case "$*" in
            *'#{window_id}'*) printf '@1\n' ;;
            *'#{window_name}'*) printf 'main\n' ;;
            *'#{window_index}'*) printf '0\n' ;;
            *'#{pane_id}'*) printf '%%1\n' ;;
        esac
        exit 0
        ;;
    has-session|show-option|switch-client|select-window|select-pane|run-shell|confirm-before)
        exit 0
        ;;
```

Add this branch to the `FAKE_FZF_ACTION` case in the fake fzf command:

```bash
        persistent-actions)
            bash "$TEST_INNER" --state-dir "$state_dir" --activate repo S
            printf 'n\n' | bash "$TEST_INNER" --popup-interrupt repo:%1 P
            printf '\n' | bash "$TEST_INNER" --popup-wait repo:%1 P
            printf 'n\n' | bash "$TEST_INNER" --popup-close repo:w0 P
            bash "$TEST_INNER" --popup-park repo:%1 P
            bash "$TEST_INNER" --popup-park repo:%1 P

            expanded="collapsed"
            relaunch="no-relaunch"
            grep -Fxq repo "$state_dir/expanded_sessions" && expanded="expanded"
            [ -f "$state_dir/relaunch" ] && relaunch="relaunch"
            printf 'ACTION|%s|%s|%s\n' "$state_dir" "$expanded" "$relaunch" >> "$ACTION_LOG"
            ;;
```

Clear `ACTION_LOG` in `reset_logs`, export it from `run_wrapper`, and add this
case after the default Tree case:

```bash
reset_logs
run_wrapper tree persistent-actions
assert_contains '|expanded|no-relaunch' "$ACTION_LOG" "activation and rejected actions should reuse fzf without a relaunch sentinel"
action_state_dir=$(cut -d'|' -f2 "$ACTION_LOG")
picker_state_dir=$(awk -F'|' 'NR == 1 { print $3 }' "$STATE_LOG")
if [ "$action_state_dir" != "$picker_state_dir" ]; then
    echo "Assertion failed: persistent actions should use the wrapper-owned state directory" >&2
    exit 1
fi
assert_single_state_dir_cleaned 1
```

The fake fzf return after these actions represents the final `Esc`: it should
produce one picker round, no relaunch sentinel, and normal wrapper cleanup.

- [ ] **Step 2: Write the failing interactive interrupt/wait test**

Create `tests/switcher-popup-interactive-actions.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
TMUX_LOG="$TMP_DIR/tmux.log"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
WAIT_DIR="$STATUS_DIR/wait"
PARKED_DIR="$STATUS_DIR/parked"

mkdir -p "$FAKE_BIN" "$PANE_DIR" "$WAIT_DIR" "$PARKED_DIR"
: > "$TMUX_LOG"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$TMUX_LOG"

case "${1:-}" in
    display-message)
        case "$*" in
            *'#{window_name}'*) printf 'main\n' ;;
            *'#{window_index}'*) printf '0\n' ;;
            *'#{client_session}'*) printf 'repo\n' ;;
            *'#{pane_id}'*) printf '%%1\n' ;;
        esac
        ;;
    list-panes)
        if [ "${2:-}" = "-a" ]; then
            printf 'repo\t%%1\t0\tmain\tbash\t\n'
        else
            printf '%%1\n'
        fi
        ;;
    show-option|send-keys|switch-client|select-window|select-pane|list-sessions|list-windows)
        exit 0
        ;;
    *)
        exit 0
        ;;
esac
EOF
chmod +x "$FAKE_BIN/tmux"

run_popup_action() {
    local input="$1"
    shift

    printf '%s' "$input" | \
        PATH="$FAKE_BIN:$PATH" \
        HOME="$TEST_HOME" \
        TMUX_LOG="$TMUX_LOG" \
        bash "$REPO_DIR/scripts/hook-based-switcher.sh" "$@"
}

assert_log_contains() {
    local needle="$1"
    local message="$2"

    if ! grep -Fq -- "$needle" "$TMUX_LOG"; then
        echo "Assertion failed: $message" >&2
        cat "$TMUX_LOG" >&2
        exit 1
    fi
}

assert_log_not_contains() {
    local needle="$1"
    local message="$2"

    if grep -Fq -- "$needle" "$TMUX_LOG"; then
        echo "Assertion failed: $message" >&2
        cat "$TMUX_LOG" >&2
        exit 1
    fi
}

printf 'working\n' > "$PANE_DIR/repo_%1.status"

interrupt_output=$(run_popup_action $'n\n' --popup-interrupt repo:%1 P)
if [[ "$interrupt_output" != *"Send Ctrl-C to pane %1 in repo:0? [y/N]"* ]]; then
    echo "Assertion failed: interrupt should confirm inside the popup terminal" >&2
    printf '%s\n' "$interrupt_output" >&2
    exit 1
fi
assert_log_not_contains "send-keys" "rejected interrupt should not send Ctrl-C"
assert_log_not_contains "confirm-before" "popup interrupt should not open tmux confirmation UI"

: > "$TMUX_LOG"
run_popup_action $'Y\n' --popup-interrupt repo:%1 P >/dev/null
assert_log_contains "send-keys -t %1 C-c" "accepted interrupt should invoke the existing interrupt helper"
assert_log_not_contains "confirm-before" "accepted interrupt should remain inside popup input"

: > "$TMUX_LOG"
run_popup_action $'Y\n' --popup-interrupt repo:%99 P >/dev/null
assert_log_not_contains "send-keys" "a stale interrupt target should be a no-op"

for invalid_input in $'\n' $'0\n' $'abc\n'; do
    rm -f "$WAIT_DIR/repo_%1.wait"
    printf 'working\n' > "$PANE_DIR/repo_%1.status"
    : > "$TMUX_LOG"
    run_popup_action "$invalid_input" --popup-wait repo:%1 P >/dev/null
    if [ -f "$WAIT_DIR/repo_%1.wait" ]; then
        echo "Assertion failed: empty, zero, and non-numeric wait input must not create wait state" >&2
        exit 1
    fi
    assert_log_not_contains "command-prompt" "popup wait should never open tmux command-prompt"
done

: > "$TMUX_LOG"
printf 'working\n' > "$PANE_DIR/repo_%1.status"
run_popup_action $'5\n' --popup-wait repo:%1 P >/dev/null
if [ ! -f "$WAIT_DIR/repo_%1.wait" ]; then
    echo "Assertion failed: a positive wait duration should create pane wait state" >&2
    exit 1
fi
if [ "$(cat "$PANE_DIR/repo_%1.status")" != "wait" ]; then
    echo "Assertion failed: a positive wait duration should mark the pane waiting" >&2
    exit 1
fi
assert_log_not_contains "command-prompt" "valid popup wait should still avoid tmux command-prompt"

: > "$TMUX_LOG"
cancel_output=$(run_popup_action '' --popup-wait repo:%1 P)
if [ -f "$WAIT_DIR/repo_%1.wait" ]; then
    echo "Assertion failed: Ctrl-W on a waiting pane should cancel its wait" >&2
    exit 1
fi
if [ "$(cat "$PANE_DIR/repo_%1.status")" != "done" ]; then
    echo "Assertion failed: cancelling pane wait should normalize its status" >&2
    exit 1
fi
if [[ "$cancel_output" == *"Wait time in minutes"* ]]; then
    echo "Assertion failed: cancelling an existing wait should not ask for minutes" >&2
    exit 1
fi
assert_log_not_contains "command-prompt" "wait cancellation should remain in the popup path"

: > "$TMUX_LOG"
run_popup_action $'5\n' --popup-wait repo:%99 P >/dev/null
if [ -f "$WAIT_DIR/repo_%99.wait" ]; then
    echo "Assertion failed: a stale wait target should not create state" >&2
    exit 1
fi

run_popup_action '' --popup-park repo:%99 P >/dev/null
if [ -f "$PARKED_DIR/repo_%99.parked" ]; then
    echo "Assertion failed: a stale park target should not create state" >&2
    exit 1
fi

echo "switcher popup interactive action checks passed"
```

- [ ] **Step 3: Run interrupt/wait tests and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
/opt/homebrew/bin/bash tests/switcher-popup-loop.sh
/opt/homebrew/bin/bash tests/switcher-popup-interactive-actions.sh
```

Expected: binding and popup-loop assertions FAIL on `execute-silent(...)+abort`; the interactive test FAILS because `--popup-wait` is not recognized and interrupt still delegates to tmux confirmation.

- [ ] **Step 4: Expose wait state and cancellation without changing legacy use**

Replace the final `main "$1" "$2"` in `scripts/wait-target.sh` with:

```bash
case "${1:-}" in
    --state)
        [ "$#" -eq 3 ] || exit 2
        selection_current_state "$2" "$3"
        ;;
    --cancel)
        [ "$#" -eq 3 ] || exit 2
        cancel_wait "$2" "$3"
        ;;
    *)
        [ "$#" -eq 2 ] || exit 2
        main "$1" "$2"
        ;;
esac
```

Do not change `prompt_wait`; direct sidebar/non-popup use must continue opening `tmux command-prompt`.

- [ ] **Step 5: Implement popup-local interrupt and wait input**

Replace `perform_popup_interrupt` in `scripts/hook-based-switcher.sh` with:

```bash
perform_popup_interrupt() {
    local sel_name="$1"
    local sel_type="$2"
    local prompt=""

    selection_target_exists "$sel_name" "$sel_type" || return 0

    prompt=$(selection_interrupt_prompt "$sel_name" "$sel_type" 2>/dev/null || true)
    [ -n "$prompt" ] || return 0
    popup_confirm "$prompt" || return 0

    if ! bash "$SCRIPT_DIR/interrupt-target.sh" "$sel_name" "$sel_type"; then
        printf '\nUnable to interrupt the selected target.\n' >&2
    fi
    return 0
}
```

Add the popup wait function immediately after it:

```bash
perform_popup_wait() {
    local sel_name="$1"
    local sel_type="$2"
    local state=""
    local wait_minutes=""

    selection_target_exists "$sel_name" "$sel_type" || return 0

    state=$(bash "$SCRIPT_DIR/wait-target.sh" --state "$sel_name" "$sel_type" 2>/dev/null || true)
    if [ "$state" = "wait" ]; then
        if ! bash "$SCRIPT_DIR/wait-target.sh" --cancel "$sel_name" "$sel_type"; then
            printf '\nUnable to cancel wait for the selected target.\n' >&2
        fi
        return 0
    fi

    printf '\nWait time in minutes: '
    IFS= read -r wait_minutes || return 0
    [ -n "$wait_minutes" ] || return 0
    if ! [[ "$wait_minutes" =~ ^[0-9]+$ ]] || [ "$wait_minutes" -eq 0 ]; then
        printf '\nInvalid wait time: %s\n' "$wait_minutes" >&2
        return 0
    fi

    if ! bash "$SCRIPT_DIR/wait-session-handler.sh" "$sel_name" "$wait_minutes"; then
        printf '\nUnable to wait the selected target.\n' >&2
    fi
    return 0
}
```

Add a non-interactive popup park wrapper beside these functions:

```bash
perform_popup_park() {
    local sel_name="$1"
    local sel_type="$2"

    selection_target_exists "$sel_name" "$sel_type" || return 0
    if ! bash "$SCRIPT_DIR/park-target.sh" "$sel_name" "$sel_type"; then
        printf '\nUnable to park the selected target.\n' >&2
    fi
    return 0
}
```

Add `--popup-wait` and `--popup-park` to the three-argument parser branch and dispatch them beside the other popup commands:

```bash
    --popup-wait)
        perform_popup_wait "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
    --popup-park)
        perform_popup_park "$SWITCHER_ARG1" "$SWITCHER_ARG2"
        exit 0
        ;;
```

Delete `emit_interrupt_fzf_actions`, remove `--interrupt-fzf-actions` from parsing, and remove its dispatch branch.

- [ ] **Step 6: Replace Ctrl-C and Ctrl-W aborts with interactive reloads**

Use these exact fzf bindings:

```bash
    --bind="ctrl-w:execute(bash $switcher_q --popup-wait {2} {1})+reload(bash $switcher_q --state-dir $state_dir_q --rows)" \
    --bind="ctrl-c:execute(bash $switcher_q --popup-interrupt {2} {1})+reload(bash $switcher_q --state-dir $state_dir_q --rows)" \
    --bind="ctrl-p:execute-silent(bash $switcher_q --popup-park {2} {1})+reload(bash $switcher_q --state-dir $state_dir_q --rows)" \
```

Keep Ctrl-R as the existing mode-aware `reload(...--reset-rows)`. Ctrl-P remains `execute-silent(...)+reload` because it needs no terminal input; the wrapper only adds stale-target validation.

- [ ] **Step 7: Verify interactive actions GREEN and legacy wait behavior**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
/opt/homebrew/bin/bash tests/switcher-popup-loop.sh
/opt/homebrew/bin/bash tests/switcher-popup-interactive-actions.sh
/opt/homebrew/bin/bash tests/interrupt-target.sh
/opt/homebrew/bin/bash tests/wait-target-prompt.sh
/opt/homebrew/bin/bash tests/wait-window-scope.sh
```

Expected: all six scripts PASS. Popup confirmation/input uses stdin; the existing direct wait helper still opens `tmux command-prompt`.

- [ ] **Step 8: Commit persistent interrupt and wait behavior**

```bash
git add scripts/hook-based-switcher.sh scripts/wait-target.sh tests/switcher-action-bindings.sh tests/switcher-popup-loop.sh tests/switcher-popup-interactive-actions.sh
git commit -m "feat: keep switcher open after target actions"
```

### Task 5: Document and Audit the Complete Interaction Contract

**Files:**
- Modify: `README.md:409-431`
- Modify: `tests/switcher-action-bindings.sh`
- Verify: `scripts/switcher-popup-loop.sh`
- Verify: all `tests/*.sh`

- [ ] **Step 1: Add a failing README contract check**

Define `README_FILE` beside `SCRIPT_FILE` in `tests/switcher-action-bindings.sh`:

```bash
README_FILE="$REPO_DIR/README.md"
```

Add this helper and its three assertions before the final success message:

```bash
assert_readme_contains() {
    local needle="$1"
    local message="$2"

    if ! grep -Fq -- "$needle" "$README_FILE"; then
        echo "Assertion failed: $message" >&2
        exit 1
    fi
}

assert_readme_contains '`Enter` on a session or window expands or collapses it' "README should explain group activation"
assert_readme_contains '`Enter` on a pane or recently-ready row opens the target, marks matching done events read, and keeps Switch Pane open' "README should explain persistent target activation"
assert_readme_contains '`Esc` is the only normal exit from Switch Pane' "README should explain the exit contract"
```

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
```

Expected: FAIL because the README still says Enter switches directly to sessions/windows and does not document persistent popup behavior.

- [ ] **Step 2: Update the Switch Pane usage documentation**

In the `Inside the popup switcher` list in `README.md`, replace the old Enter and action lifecycle bullets with these exact bullets while preserving the existing Tree/Agents descriptions and target-scope details:

```markdown
- `Enter` on a session or window expands or collapses it
- `Enter` on a pane or recently-ready row opens the target, marks matching done events read, and keeps Switch Pane open
- Double-click performs the same action as `Enter`
- `Esc` is the only normal exit from Switch Pane; `Ctrl-G` and `Ctrl-Q` are ignored, while `Ctrl-D` only deletes a query character
- In Tree, `Tab` keeps its existing expand/collapse behavior; in popup Agents, `Tab` shows or hides the pane preview
- `Ctrl-C` confirms and sends a soft interrupt (`C-c`), then returns to the refreshed list
- `Ctrl-X` closes the selected pane immediately; window/session targets confirm inside Switch Pane before closing, then the list refreshes
- `Ctrl-P` parks or unparks the selected session, window, or pane and refreshes the list
- `Ctrl-W` asks for wait minutes inside Switch Pane, or cancels an existing wait, then refreshes the list
- `Ctrl-R` resets tracked state and reloads the current view without changing its mode
```

Keep the generic `prefix + S` notation in the public README. The local user instruction is `~`, release it, then press `S`, because `~` is the configured tmux prefix.

- [ ] **Step 3: Verify documentation and fzf 0.44 compatibility**

Run:

```bash
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
fzf --version
if rg -n 'transform\(|--listen' scripts/hook-based-switcher.sh scripts/switcher-popup-loop.sh; then
    exit 1
fi
if rg -n -- '--popup-(close|interrupt|wait|park).*\+abort' scripts/hook-based-switcher.sh; then
    exit 1
fi
```

Expected: the test PASSes; fzf prints `0.44.1 (brew)`; both `rg` checks print nothing and return through the surrounding `if` without exiting 1.

- [ ] **Step 4: Run syntax and whitespace verification**

Run:

```bash
/opt/homebrew/bin/bash -n \
    scripts/hook-based-switcher.sh \
    scripts/lib/done-inbox.sh \
    scripts/lib/selection-targets.sh \
    scripts/wait-target.sh \
    tests/switcher-activation.sh \
    tests/switcher-action-bindings.sh \
    tests/switcher-close-actions.sh \
    tests/switcher-popup-close-confirmation.sh \
    tests/switcher-popup-interactive-actions.sh \
    tests/switcher-popup-loop.sh
git diff --check
```

Expected: both commands exit 0 with no output.

- [ ] **Step 5: Run the complete regression suite**

Run:

```bash
test_count=0
for test_script in tests/*.sh; do
    /opt/homebrew/bin/bash "$test_script"
    test_count=$((test_count + 1))
done
printf '%s test scripts passed\n' "$test_count"
```

Expected: every script PASSes and the final line is `59 test scripts passed`.

- [ ] **Step 6: Commit documentation and final contract checks**

```bash
git add README.md tests/switcher-action-bindings.sh
git commit -m "docs: explain persistent switch pane controls"
```

- [ ] **Step 7: Perform the live tmux acceptance check**

Reload the plugin from the current branch, then use the configured prefix by
pressing `~`, releasing it, and pressing `S`:

1. Press `Enter` on a session twice; it expands and collapses while the popup stays visible.
2. Expand a session, press `Enter` on a window, then on a pane; the underlying client moves to the pane while Switch Pane remains focused.
3. Press `Ctrl-F` to enter Agents and press `Enter` on an agent pane; the target changes and the popup remains.
4. Press `Ctrl-C` and answer `n`; press `Ctrl-W` and submit an empty value; both return to the list.
5. Press `Ctrl-P` twice on a safe test pane; parked state toggles and the list reloads both times.
6. Press `Ctrl-G`, `Ctrl-Q`, and `Ctrl-D` with an empty query; none closes Switch Pane.
7. Press `Esc`; Switch Pane closes once and returns keyboard focus to the selected pane.

Expected: every non-Esc interaction keeps Switch Pane open. The only unavoidable exception is destroying the final tmux target or externally terminating the client/server.

- [ ] **Step 8: Record final repository evidence**

Run:

```bash
git status --short --branch
git log --oneline -5
```

Expected: the branch is clean and the latest commits correspond to activation dispatch, persistent activation UI, persistent close, persistent interrupt/wait, and documentation.
