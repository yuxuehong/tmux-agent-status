#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

source "$REPO_DIR/scripts/lib/sidebar-status.sh"

assert_animated() {
    local status="$1"
    if ! sidebar_status_is_animated "$status"; then
        echo "FAIL: expected '$status' to be animated" >&2
        exit 1
    fi
}

assert_not_animated() {
    local status="$1"
    if sidebar_status_is_animated "$status"; then
        echo "FAIL: expected '$status' not to be animated" >&2
        exit 1
    fi
}

assert_animated "working"
assert_animated "tool-running"
assert_not_animated "done"
assert_not_animated "wait"

if grep -Fq '[[ "" == "working"' "$REPO_DIR/scripts/sidebar.sh"; then
    echo "FAIL: sidebar contains a fixed empty spinner status comparison" >&2
    exit 1
fi

echo "sidebar spinner status regression checks passed"
