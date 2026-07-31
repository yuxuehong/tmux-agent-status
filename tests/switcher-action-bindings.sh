#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT_FILE="$REPO_DIR/scripts/hook-based-switcher.sh"
WRAPPER_FILE="$REPO_DIR/scripts/switcher-popup-loop.sh"

assert_contains() {
    local needle="$1"
    local message="$2"

    if ! grep -Fq -- "$needle" "$SCRIPT_FILE"; then
        echo "Assertion failed: $message" >&2
        exit 1
    fi
}

assert_not_contains() {
    local needle="$1"
    local message="$2"

    if grep -Fq -- "$needle" "$SCRIPT_FILE"; then
        echo "Assertion failed: $message" >&2
        exit 1
    fi
}

assert_contains '--bind="ctrl-x:' "switcher should use ctrl-x for close"
assert_contains '--bind="ctrl-p:' "switcher should use ctrl-p for park"
assert_contains '--bind="ctrl-w:' "switcher should use ctrl-w for wait"
assert_contains 'ctrl-x close  ctrl-p park  ctrl-w wait' "switcher header should advertise control-key actions"
assert_contains '--bind="ctrl-f:' "switcher should expose the Tree/Agents mode toggle"
assert_contains '--bind="ctrl-c:' "switcher should retain ctrl-c interrupt"

assert_not_contains '--bind="x:' "plain x should not be bound in the switcher"
assert_not_contains '--bind="p:' "plain p should not be bound in the switcher"
assert_not_contains '--bind="w:' "plain w should not be bound in the switcher"
assert_not_contains '--bind="alt-x:' "alt-x should no longer be bound in the switcher"
assert_not_contains 'transform(' "switcher should avoid fzf transform action for fzf 0.44 compatibility"
assert_not_contains '--listen' "switcher should avoid fzf listen mode for fzf 0.44 compatibility"

if [ ! -f "$WRAPPER_FILE" ]; then
    echo "Assertion failed: popup switcher should have a relaunch wrapper" >&2
    exit 1
fi
if grep -Fq -- 'transform(' "$WRAPPER_FILE"; then
    echo "Assertion failed: popup wrapper should avoid fzf transform actions" >&2
    exit 1
fi
if grep -Fq -- '--listen' "$WRAPPER_FILE"; then
    echo "Assertion failed: popup wrapper should avoid fzf listen mode" >&2
    exit 1
fi

echo "switcher action binding regression checks passed"
