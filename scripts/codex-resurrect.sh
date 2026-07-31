#!/usr/bin/env bash

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PYTHON_BIN="${PYTHON_BIN:-python3}"

run_hook_mode() {
    local mode="$1"
    shift || true

    if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
        printf 'codex-resurrect: missing python3 for %s\n' "$mode" >&2
        return 0
    fi

    if ! "$PYTHON_BIN" "$SCRIPT_DIR/lib/codex-resurrect.py" "$mode" "$@"; then
        printf 'codex-resurrect: %s failed\n' "$mode" >&2
    fi

    return 0
}

case "${1:-}" in
    save|pre-restore|post-restore)
        mode="$1"
        shift || true
        run_hook_mode "$mode" "$@"
        ;;
    *)
        printf 'usage: %s {save|pre-restore|post-restore} [args]\n' "${0##*/}" >&2
        exit 1
        ;;
esac
