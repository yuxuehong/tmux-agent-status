#!/usr/bin/env bash

# Relaunch the switcher popup when mode or preview geometry changes.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INNER="$SCRIPT_DIR/hook-based-switcher.sh"

state_dir=$(mktemp -d "${TMPDIR:-/tmp}/tmux-agent-status-switcher.XXXXXX")
trap 'rm -rf "$state_dir"' EXIT

initial_mode="${TMUX_AGENT_SWITCHER_MODE:-tree}"
case "$initial_mode" in
    tree|agents) ;;
    *) initial_mode="tree" ;;
esac
printf '%s\n' "$initial_mode" > "$state_dir/mode"

if [ "$initial_mode" = "agents" ]; then
    printf '0\n' > "$state_dir/preview-hidden"
else
    printf '1\n' > "$state_dir/preview-hidden"
fi

while :; do
    rm -f "$state_dir/relaunch"

    mode=$(< "$state_dir/mode")
    case "$mode" in
        tree|agents) ;;
        *)
            mode="tree"
            printf 'tree\n' > "$state_dir/mode"
            ;;
    esac

    preview_hidden=$(< "$state_dir/preview-hidden")
    case "$preview_hidden" in
        0|1) ;;
        *)
            if [ "$mode" = "agents" ]; then
                preview_hidden=0
            else
                preview_hidden=1
            fi
            printf '%s\n' "$preview_hidden" > "$state_dir/preview-hidden"
            ;;
    esac
    if [ "$mode" = "tree" ]; then
        preview_hidden=1
        printf '1\n' > "$state_dir/preview-hidden"
    fi

    if [ "$preview_hidden" = "1" ]; then
        popup_width=60
        popup_height=14
    else
        popup_width="75%"
        popup_height="60%"
    fi

    printf -v popup_command 'env TMUX_AGENT_SWITCHER_STATE_DIR=%q %q' \
        "$state_dir" "$INNER"
    tmux display-popup -E \
        -w "$popup_width" -h "$popup_height" \
        -T " Switch Pane " \
        -S fg=colour250 -s fg=colour250 \
        "$popup_command" || true

    [ -f "$state_dir/relaunch" ] || break
done
