#!/usr/bin/env bash

# Pane-level completion inbox and notification helpers.

_DONE_INBOX_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=require-bash4.sh
source "$_DONE_INBOX_LIB_DIR/require-bash4.sh"
require_bash4 "$@"

[[ -n "${_DONE_INBOX_LOADED:-}" ]] && return 0
_DONE_INBOX_LOADED=1

STATUS_DIR="${STATUS_DIR:-$HOME/.cache/tmux-agent-status}"
PANE_DIR="${PANE_DIR:-$STATUS_DIR/panes}"
META_DIR="${META_DIR:-$STATUS_DIR/meta}"
DONE_INBOX_DIR="$STATUS_DIR/done-inbox"
DONE_INBOX_UNREAD_DIR="$DONE_INBOX_DIR/unread"
DONE_INBOX_READ_DIR="$DONE_INBOX_DIR/read"
mkdir -p "$DONE_INBOX_UNREAD_DIR" "$DONE_INBOX_READ_DIR"

done_inbox_active_status() {
    case "$1" in
        working|tool-running|waiting-approval|ask|wait) return 0 ;;
        *) return 1 ;;
    esac
}

done_inbox_enabled() {
    local value=""
    value=$(tmux show-option -gqv "@agent-done-inbox" 2>/dev/null || true)
    case "$value" in
        off|false|no|0) return 1 ;;
        *) return 0 ;;
    esac
}

done_inbox_notifications_enabled() {
    local value=""

    if [ "${TMUX_AGENT_STATUS_NOTIFY:-}" = "0" ] || [ "${TMUX_AGENT_STATUS_NOTIFY:-}" = "off" ]; then
        return 1
    fi

    value=$(tmux show-option -gqv "@agent-pane-done-notify" 2>/dev/null || true)
    case "$value" in
        off|false|no|0) return 1 ;;
        *) return 0 ;;
    esac
}

done_inbox_sound_enabled() {
    local value=""

    value=$(tmux show-option -gqv "@agent-pane-done-sound" 2>/dev/null || true)
    case "$value" in
        off|false|no|0) return 1 ;;
        *) return 0 ;;
    esac
}

done_inbox_should_suppress_legacy_done_sound() {
    done_inbox_notifications_enabled || return 1
    [ "$(done_inbox_unread_count)" -gt 0 ] 2>/dev/null
}

done_inbox_pane_details() {
    local session="$1"
    local pane="$2"
    local details=""
    local win_idx="" pane_idx="" title="" cwd="" cmd=""

    details=$(tmux display-message -p -t "$pane" "#{window_index}"$'\t'"#{pane_index}"$'\t'"#{pane_title}"$'\t'"#{pane_current_path}"$'\t'"#{pane_current_command}" 2>/dev/null || true)
    if [ -n "$details" ]; then
        IFS=$'\t' read -r win_idx pane_idx title cwd cmd <<< "$details"
    fi

    [ -n "$win_idx" ] || win_idx="?"
    [ -n "$pane_idx" ] || pane_idx="${pane#%}"
    printf '%s\t%s\t%s\t%s\t%s\n' "${session}:${win_idx}.${pane_idx}" "$title" "$cwd" "$cmd" "$win_idx"
}

done_inbox_remove_unread_for_pane() {
    local session="$1"
    local pane="$2"

    [ -n "$session" ] || return 0
    [ -n "$pane" ] || return 0

    python3 - "$DONE_INBOX_UNREAD_DIR" "$session" "$pane" <<'PY'
import glob
import json
import os
import sys

directory, session, pane = sys.argv[1:4]
for path in glob.glob(os.path.join(directory, "*.json")):
    try:
        with open(path, encoding="utf-8") as fh:
            entry = json.load(fh)
    except Exception:
        continue
    if entry.get("session") == session and entry.get("pane") == pane:
        try:
            os.remove(path)
        except FileNotFoundError:
            pass
PY
}

done_inbox_record_transition() {
    local session="$1"
    local pane="$2"
    local agent="$3"
    local previous_status="$4"
    local new_status="$5"
    local payload_file="${6:-}"

    done_inbox_enabled || return 0
    [ "$new_status" = "done" ] || return 0
    done_inbox_active_status "$previous_status" || return 0
    [ -n "$session" ] || return 0
    [ -n "$pane" ] || return 0

    local details label title cwd cmd win_idx
    details=$(done_inbox_pane_details "$session" "$pane")
    IFS=$'\t' read -r label title cwd cmd win_idx <<< "$details"

    local done_at id pane_slug output_file tmp_file
    done_at=$(date +%s)
    pane_slug="${pane#%}"
    pane_slug="${pane_slug//[^A-Za-z0-9_.-]/_}"
    id="${done_at}_${session}_${pane_slug}_$$"
    output_file="$DONE_INBOX_UNREAD_DIR/${id}.json"
    tmp_file="${output_file}.tmp"

    done_inbox_remove_unread_for_pane "$session" "$pane"

    python3 - "$output_file" "$tmp_file" "$payload_file" \
        "$id" "$session" "$pane" "$label" "$agent" "$title" "$cwd" "$cmd" "$done_at" <<'PY'
import json
import os
import sys

(
    output_path,
    tmp_path,
    payload_path,
    event_id,
    session,
    pane,
    label,
    agent,
    title,
    cwd,
    command,
    done_at,
) = sys.argv[1:13]

payload = {}
if payload_path:
    try:
        with open(payload_path, encoding="utf-8") as fh:
            payload = json.load(fh)
    except Exception:
        payload = {}

payload_cwd = payload.get("cwd")
if not cwd and isinstance(payload_cwd, str):
    cwd = payload_cwd

entry = {
    "id": event_id,
    "session": session,
    "pane": pane,
    "label": label,
    "agent": agent,
    "title": title,
    "cwd": cwd,
    "command": command,
    "done_at": int(done_at),
}

for key in ("session_id", "turn_id", "model"):
    value = payload.get(key)
    if value not in (None, ""):
        entry[key] = value

os.makedirs(os.path.dirname(output_path), exist_ok=True)
with open(tmp_path, "w", encoding="utf-8") as fh:
    json.dump(entry, fh, sort_keys=True, separators=(",", ":"))
    fh.write("\n")
os.replace(tmp_path, output_path)
PY

    done_inbox_notify "$output_file"
}

done_inbox_notify() {
    local entry_file="$1"

    done_inbox_notifications_enabled || return 0
    [ -f "$entry_file" ] || return 0

    local title body
    IFS=$'\t' read -r title body < <(python3 - "$entry_file" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    entry = json.load(fh)

label = entry.get("label") or entry.get("pane") or "pane"
agent = entry.get("agent") or "agent"
title = entry.get("title") or entry.get("cwd") or ""
print(f"Agent done: {label}\t{agent} · {title}")
PY
)

    if command -v osascript >/dev/null 2>&1; then
        osascript - "$title" "$body" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
  display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
    elif command -v notify-send >/dev/null 2>&1; then
        notify-send "$title" "$body" >/dev/null 2>&1 || true
    fi

    if done_inbox_sound_enabled; then
        "$_DONE_INBOX_LIB_DIR/../play-sound.sh" </dev/null >/dev/null 2>&1 &
        disown 2>/dev/null || true
    fi
}

done_inbox_unread_count() {
    python3 - "$DONE_INBOX_UNREAD_DIR" <<'PY'
import glob
import json
import os
import sys

directory = sys.argv[1]
seen = set()
for path in glob.glob(os.path.join(directory, "*.json")):
    try:
        with open(path, encoding="utf-8") as fh:
            entry = json.load(fh)
    except Exception:
        continue
    key = (entry.get("session") or "", entry.get("pane") or "")
    seen.add(key)
print(len(seen))
PY
}

done_inbox_list_unread() {
    local limit="${1:-20}"

    python3 - "$DONE_INBOX_UNREAD_DIR" "$limit" <<'PY'
import glob
import json
import os
import sys
import time

directory = sys.argv[1]
limit = int(sys.argv[2])
now = int(time.time())
entries = []

for path in glob.glob(os.path.join(directory, "*.json")):
    try:
        with open(path, encoding="utf-8") as fh:
            entry = json.load(fh)
    except Exception:
        continue
    entry["_path"] = path
    entry.setdefault("id", os.path.splitext(os.path.basename(path))[0])
    entries.append(entry)

entries.sort(key=lambda item: int(item.get("done_at") or 0), reverse=True)

deduped = []
seen = set()
for entry in entries:
    key = (entry.get("session") or "", entry.get("pane") or "")
    if key in seen:
        continue
    seen.add(key)
    deduped.append(entry)

for entry in deduped[:limit]:
    done_at = int(entry.get("done_at") or 0)
    age = max(0, now - done_at)
    if age < 60:
        age_text = f"{age}s"
    elif age < 3600:
        age_text = f"{age // 60}m"
    else:
        age_text = f"{age // 3600}h"
    fields = [
        entry.get("id", ""),
        entry.get("label", ""),
        entry.get("agent", ""),
        age_text,
        entry.get("title", "") or entry.get("cwd", ""),
    ]
    print("\t".join(str(field).replace("\t", " ") for field in fields))
PY
}

done_inbox_status_details() {
    local limit="${1:-3}"
    local count=0
    local total
    total=$(done_inbox_unread_count)

    [ "$total" -gt 0 ] 2>/dev/null || return 0

    local line id label agent age title
    local segments=()
    while IFS=$'\t' read -r id label agent age title; do
        [ -n "$id" ] || continue
        [ -n "$label" ] || label="$id"
        segments+=("#[fg=green,bold]ready:${label}#[default]")
        count=$((count + 1))
    done < <(done_inbox_list_unread "$limit")

    [ "${#segments[@]}" -gt 0 ] || return 0
    printf '%s' "${segments[*]}"
    if [ "$total" -gt "$count" ]; then
        printf ' #[fg=colour244]+%s#[default]' "$((total - count))"
    fi
}

done_inbox_mark_read() {
    local id="$1"
    local source_file="$DONE_INBOX_UNREAD_DIR/${id}.json"
    local dest_file="$DONE_INBOX_READ_DIR/${id}.json"
    local session="" pane=""

    [ -f "$source_file" ] || return 0
    mkdir -p "$DONE_INBOX_READ_DIR"

    IFS=$'\t' read -r session pane < <(python3 - "$source_file" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        entry = json.load(fh)
except Exception:
    entry = {}

print("\t".join([entry.get("session", ""), entry.get("pane", "")]))
PY
)
    if [ -n "$session" ] && [ -n "$pane" ]; then
        done_inbox_mark_pane_read "$session" "$pane"
        return 0
    fi

    python3 - "$source_file" "$dest_file" <<'PY' || return 0
import json
import os
import sys
import time

source, dest = sys.argv[1:3]
with open(source, encoding="utf-8") as fh:
    entry = json.load(fh)
entry["read_at"] = int(time.time())
tmp = dest + ".tmp"
os.makedirs(os.path.dirname(dest), exist_ok=True)
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(entry, fh, sort_keys=True, separators=(",", ":"))
    fh.write("\n")
os.replace(tmp, dest)
os.remove(source)
PY
}

done_inbox_mark_pane_read() {
    local session="$1"
    local pane="$2"

    [ -n "$session" ] || return 0
    [ -n "$pane" ] || return 0

    python3 - "$DONE_INBOX_UNREAD_DIR" "$DONE_INBOX_READ_DIR" "$session" "$pane" <<'PY'
import glob
import json
import os
import sys
import time

unread_dir, read_dir, session, pane = sys.argv[1:5]
os.makedirs(read_dir, exist_ok=True)

for source in glob.glob(os.path.join(unread_dir, "*.json")):
    try:
        with open(source, encoding="utf-8") as fh:
            entry = json.load(fh)
    except Exception:
        continue
    if entry.get("session") != session or entry.get("pane") != pane:
        continue
    entry["read_at"] = int(time.time())
    dest = os.path.join(read_dir, os.path.basename(source))
    tmp = dest + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(entry, fh, sort_keys=True, separators=(",", ":"))
        fh.write("\n")
    os.replace(tmp, dest)
    os.remove(source)
PY
}

done_inbox_open() {
    local id="$1"
    local source_file="$DONE_INBOX_UNREAD_DIR/${id}.json"
    local pane session win_idx

    [ -f "$source_file" ] || return 0
    IFS=$'\t' read -r session pane win_idx < <(python3 - "$source_file" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    entry = json.load(fh)
print("\t".join([entry.get("session", ""), entry.get("pane", ""), ""]))
PY
)

    done_inbox_mark_read "$id"

    [ -n "$pane" ] || return 0
    win_idx=$(tmux display-message -p -t "$pane" "#{window_index}" 2>/dev/null || true)
    [ -n "$session" ] && tmux switch-client -t "$session" 2>/dev/null || true
    [ -n "$session" ] && [ -n "$win_idx" ] && tmux select-window -t "${session}:${win_idx}" 2>/dev/null || true
    tmux select-pane -t "$pane" 2>/dev/null || true
}

done_inbox_switcher_rows() {
    local line id label agent age title
    local emitted=0

    while IFS=$'\t' read -r id label agent age title; do
        [ -n "$id" ] || continue
        if [ "$emitted" -eq 0 ]; then
            printf 'G\t-\t\033[90mRECENTLY READY\033[0m\n'
            emitted=1
        fi
        printf 'D\t%s\t\033[1;32m✓\033[0m  [ready] %s  \033[2m%s %s\033[0m  %s\n' \
            "$id" "$label" "$agent" "$age" "$title"
    done < <(done_inbox_list_unread 20)
}
