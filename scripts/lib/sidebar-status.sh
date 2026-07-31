#!/usr/bin/env bash

[[ -n "${_SIDEBAR_STATUS_LOADED:-}" ]] && return 0
_SIDEBAR_STATUS_LOADED=1

sidebar_status_is_animated() {
    case "${1:-}" in
        working|tool-running) return 0 ;;
        *) return 1 ;;
    esac
}
