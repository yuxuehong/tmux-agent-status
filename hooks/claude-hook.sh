#!/usr/bin/env bash

# Claude Code hook for tmux-agent-status. Reuses the Codex hook
# implementation because Claude and Codex expose the same useful lifecycle
# events for this plugin: SessionStart, UserPromptSubmit, PreToolUse,
# PostToolUse, and Stop.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AGENT_NAME=claude exec "$SCRIPT_DIR/codex-hook.sh" "$@"
