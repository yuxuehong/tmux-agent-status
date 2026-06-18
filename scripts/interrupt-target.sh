#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/session-status.sh
source "$SCRIPT_DIR/lib/session-status.sh"
# shellcheck source=lib/selection-targets.sh
source "$SCRIPT_DIR/lib/selection-targets.sh"

sel_name="${1:-}"
sel_type="${2:-}"

[ -n "$sel_name" ] || exit 0
[ -n "$sel_type" ] || exit 0

session="$(selection_session "$sel_name" "$sel_type")"

while IFS= read -r pane_id; do
    [ -n "$pane_id" ] || continue
    tmux send-keys -t "$pane_id" C-c 2>/dev/null || true
    if [ -n "$session" ]; then
        echo "working" > "$PANE_DIR/${session}_${pane_id}.status" 2>/dev/null || true
    fi
done < <(selection_list_panes "$sel_name" "$sel_type")

if [ -n "$session" ]; then
    recompute_session_status "$session" >/dev/null 2>&1 || true
fi

touch "$REFRESH_FILE" 2>/dev/null || true
