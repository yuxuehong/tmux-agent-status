#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

source "$REPO_DIR/scripts/lib/sidebar-selection.sh"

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

run_case() {
    local expected="$1"
    local current_session="$2"
    local current_pane="$3"
    local current_window="$4"
    local message="$5"

    local actual
    actual="$(sidebar_active_selection_index "$current_session" "$current_pane" "$current_window")"
    assert_eq "$actual" "$expected" "$message"
}

SEL_NAMES=("repo:w2" "repo:%4" "repo:%4" "repo:w2" "repo" "worktree-child")
SEL_TYPES=("P" "P" "P" "P" "S" "W")
SESS_START=2
SEL_COUNT=${#SEL_NAMES[@]}

run_case 2 "repo" "%4" "2" \
    "active selection should ignore inbox duplicates before SESS_START and prefer the exact pane match"

SEL_NAMES=("repo:w9" "repo:w2" "repo")
SEL_TYPES=("P" "P" "S")
SESS_START=0
SEL_COUNT=${#SEL_NAMES[@]}

run_case 1 "repo" "%missing" "2" \
    "active selection should fall back to the current window row when the exact pane is absent"

SEL_NAMES=("repo:w9" "repo" "other")
SEL_TYPES=("P" "S" "S")
SESS_START=0
SEL_COUNT=${#SEL_NAMES[@]}

run_case 1 "repo" "%missing" "5" \
    "active selection should fall back to the session row when pane and window rows are absent"

SEL_NAMES=("repo" "worktree-child" "other")
SEL_TYPES=("S" "W" "W")
SESS_START=0
SEL_COUNT=${#SEL_NAMES[@]}

run_case 1 "worktree-child" "%missing" "3" \
    "worktree rows should match their own current session"

echo "sidebar active selection regression checks passed"
