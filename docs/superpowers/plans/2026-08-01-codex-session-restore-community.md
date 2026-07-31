# Codex Session Restore and Selective Community Port Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restore exact Codex conversations after tmux-resurrect reconstructs panes and selectively port compatible community UX fixes without regressing local behavior.

**Architecture:** Store versioned Codex pane mappings as namespaced records inside each tmux-resurrect snapshot, capture pre-restore pane identity, and resume only newly created safe shell panes after restore. Port community changes as isolated helpers and a popup-only Agents view, keeping the local tree/done-inbox path unchanged.

**Tech Stack:** Bash 4+, Python 3 standard library, tmux 3.4, tmux-resurrect hooks, fzf 0.44-compatible actions, standalone shell regression tests.

---

### Task 1: Repair sidebar spinner state handling

**Files:**
- Create: `scripts/lib/sidebar-status.sh`
- Modify: `scripts/sidebar.sh`
- Create: `tests/sidebar-spinner-statuses.sh`

- [ ] **Step 1: Write the failing spinner-status test**

Create `tests/sidebar-spinner-statuses.sh` that sources the new helper and checks the intended states plus the original regression:

```bash
#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_DIR/scripts/lib/sidebar-status.sh"

sidebar_status_is_animated working
sidebar_status_is_animated tool-running
! sidebar_status_is_animated done
! sidebar_status_is_animated wait

if grep -Fq '[[ "" == "working"' "$REPO_DIR/scripts/sidebar.sh"; then
    echo "Assertion failed: sidebar must not compare a fixed empty status" >&2
    exit 1
fi

echo "sidebar spinner status regression checks passed"
```

- [ ] **Step 2: Run the test and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/sidebar-spinner-statuses.sh
```

Expected: FAIL because `scripts/lib/sidebar-status.sh` does not exist.

- [ ] **Step 3: Add the minimal helper and use it at every queue site**

Create the guarded helper:

```bash
#!/usr/bin/env bash
[[ -n "${_SIDEBAR_STATUS_LOADED:-}" ]] && return 0
_SIDEBAR_STATUS_LOADED=1

sidebar_status_is_animated() {
    case "$1" in
        working|tool-running) return 0 ;;
        *) return 1 ;;
    esac
}
```

Source it near the other sidebar libraries. Replace the two session/window fallback checks with `sidebar_status_is_animated "$state"` and all six pane checks with `sidebar_status_is_animated "$pstatus"`. Do not alter icons, colors, counts, or layout math.

- [ ] **Step 4: Verify GREEN and run focused rendering tests**

Run:

```bash
/opt/homebrew/bin/bash tests/sidebar-spinner-statuses.sh
/opt/homebrew/bin/bash tests/sidebar-render.sh
/opt/homebrew/bin/bash tests/sidebar-multipane-hook-statuses.sh
```

Expected: all PASS.

- [ ] **Step 5: Commit**

```bash
git add scripts/lib/sidebar-status.sh scripts/sidebar.sh tests/sidebar-spinner-statuses.sh
git commit -m "fix: restore sidebar spinner animation"
```

### Task 2: Port active-target selection and harden sidebar lifecycle

**Files:**
- Create: `scripts/lib/sidebar-selection.sh`
- Modify: `scripts/sidebar.sh`
- Create: `tests/sidebar-active-selection.sh`
- Create: `tests/sidebar-pane-lifecycle.sh`

- [ ] **Step 1: Add the failing active-selection test**

Adapt upstream `tests/sidebar-active-selection.sh` verbatim for these cases: ignore an inbox duplicate before `SESS_START`, exact pane wins, window fallback wins, session fallback wins, and worktree `W` row matches its own session.

- [ ] **Step 2: Run active-selection test and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/sidebar-active-selection.sh
```

Expected: FAIL because `scripts/lib/sidebar-selection.sh` does not exist.

- [ ] **Step 3: Implement the isolated selection helper**

Add `sidebar_active_selection_index(current_session, current_pane, current_window)`. Iterate `SESS_START <= i < SEL_COUNT`; return an exact `P` pane token first, remember a matching `w<index>` row, remember an `S|W` session row, then return window or session fallback.

- [ ] **Step 4: Wire selection sync only to external target changes**

Source the helper from `sidebar.sh`, add `_sync_selected_to_current_client`, and call it only when `CUR_SESSION|CUR_PANE|CUR_WINDOW_INDEX` changes during collection. Preserve manual sidebar cursor movement between external changes.

- [ ] **Step 5: Verify selection GREEN**

Run:

```bash
/opt/homebrew/bin/bash tests/sidebar-active-selection.sh
/opt/homebrew/bin/bash tests/sidebar-client-signals.sh
/opt/homebrew/bin/bash tests/sidebar-preview-targets.sh
```

Expected: all PASS.

- [ ] **Step 6: Write the failing lifecycle test**

Create an isolated tmux socket, launch `sidebar.sh` in a pane, capture its process PID and registration file, kill the pane, and poll for at most 7 seconds. The test must fail unless the process exits and the registration file disappears. Its cleanup trap may use `KILL` only for the isolated leaked test PID.

- [ ] **Step 7: Run lifecycle test and verify RED**

Run:

```bash
/opt/homebrew/bin/bash tests/sidebar-pane-lifecycle.sh
```

Expected: FAIL because the current signal trap cleans up and returns to the loop, leaving a reparented process.

- [ ] **Step 8: Implement bounded liveness and exiting signal traps**

Change traps to:

```bash
trap cleanup EXIT
trap 'exit 0' INT TERM HUP
```

In the main loop, every five seconds verify `SELF_PANE` still appears in `tmux list-panes -a -F '#{pane_id}'`. In preview mode without `SELF_PANE`, exit if `ps -o ppid= -p $$` becomes PID 1. Treat terminal EOF as an exit, while ordinary `read -t` timeout continues the loop.

- [ ] **Step 9: Verify lifecycle GREEN and commit**

Run:

```bash
/opt/homebrew/bin/bash tests/sidebar-pane-lifecycle.sh
/opt/homebrew/bin/bash tests/sidebar-active-selection.sh
/opt/homebrew/bin/bash tests/sidebar-render.sh
```

Then commit:

```bash
git add scripts/lib/sidebar-selection.sh scripts/sidebar.sh tests/sidebar-active-selection.sh tests/sidebar-pane-lifecycle.sh
git commit -m "fix: keep sidebar selection and lifecycle in sync"
```

### Task 3: Use macOS-compatible process discovery without overwriting hook identity

**Files:**
- Modify: `scripts/lib/collect.sh`
- Create: `tests/collector-process-discovery.sh`

- [ ] **Step 1: Write the failing process-discovery test**

Use fake `tmux`, `ps`, and `pgrep` executables. `pgrep -a` must fail. Fake `ps -eo pid=,ppid=,args=` must contain a pane shell and Codex descendant. Run `sidebar-collector.sh --once` and assert its cache labels the pane `codex`. In a second case create a hook `.agent=claude` marker while process scanning sees Codex and assert the hook identity remains `claude`.

- [ ] **Step 2: Run test and verify RED**

```bash
/opt/homebrew/bin/bash tests/collector-process-discovery.sh
```

Expected: FAIL because the collector currently depends on `pgrep -a` and can overwrite a specific marker.

- [ ] **Step 3: Make `ps` the primary source**

Read agent candidates from the already test-compatible shape:

```bash
ps -eo pid=,ppid=,args= 2>/dev/null |
    grep -E '(^|[[:space:]/])(claude|codex)([[:space:]]|$)'
```

Parse PID, ignore PPID, and retain the full command. Fill `KNOWN_AGENTS[key]` only when it is empty or exactly `agent`; never replace hook-written `codex`/`claude`. Do not add Devin in this task.

- [ ] **Step 4: Verify GREEN and run collector/status regressions**

```bash
/opt/homebrew/bin/bash tests/collector-process-discovery.sh
/opt/homebrew/bin/bash tests/sidebar-multipane-hook-statuses.sh
/opt/homebrew/bin/bash tests/status-line-codex-regression.sh
/opt/homebrew/bin/bash tests/parked-claude-stability.sh
```

Expected: all PASS.

- [ ] **Step 5: Commit**

```bash
git add scripts/lib/collect.sh tests/collector-process-discovery.sh
git commit -m "fix: discover agent processes reliably on macOS"
```

### Task 4: Implement versioned tmux-resurrect snapshot mapping

**Files:**
- Create: `scripts/codex-resurrect.sh`
- Create: `scripts/lib/codex-resurrect.py`
- Create: `tests/resurrect-save-session-map.sh`
- Create: `tests/resurrect-restore-session-map.sh`

- [ ] **Step 1: Write failing save-map tests**

The fake environment must provide two tmux panes, hook metadata and `.agent` files, plus a fake process tree. Assert that `codex-resurrect.sh save <state-file>`:

- preserves native `pane`, `window`, and `state` lines byte-for-byte;
- appends one `tmux_agent_status_v1<TAB>{json}` record for a live Codex pane;
- records session/window/pane indexes, cwd, and UUID but not `%pane_id`, prompt, command, turn, or permission data;
- skips Claude, stale Codex, malformed JSON, and non-UUID IDs;
- replaces prior namespaced records rather than duplicating them.

- [ ] **Step 2: Run save tests and verify RED**

```bash
/opt/homebrew/bin/bash tests/resurrect-save-session-map.sh
```

Expected: FAIL because the save handler does not exist.

- [ ] **Step 3: Implement the fail-soft wrapper**

`scripts/codex-resurrect.sh` resolves its directory and invokes `python3 scripts/lib/codex-resurrect.py "$@"`. Hook-mode commands log concise errors to stderr but return zero so optional metadata cannot break tmux-resurrect.

- [ ] **Step 4: Implement snapshot collection and atomic rewrite**

In Python:

```python
RECORD_TYPE = "tmux_agent_status_v1"
UUID_RE = re.compile(r"^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")
```

Run tmux with a unit-separator format containing session, window index, pane index, pane ID, pane PID, cwd, command, and dead flag. Parse one `ps -eo pid=,ppid=,args=` snapshot into a child map and require a Codex descendant. Validate marker and metadata ownership, sort/deduplicate records, filter old namespaced lines, write a same-directory temporary file with the original mode, `fsync`, and `os.replace`.

- [ ] **Step 5: Verify save GREEN**

```bash
/opt/homebrew/bin/bash tests/resurrect-save-session-map.sh
```

Expected: PASS.

- [ ] **Step 6: Write failing pre/post restore tests**

Build a fake `last` symlink containing native and namespaced records. Assert:

- `pre-restore` atomically records the real snapshot identity and existing pane IDs;
- `post-restore` resolves the new `%pane_id` by stable coordinates;
- only a new live shell pane with matching canonical cwd receives literal `codex resume <UUID>` plus Enter;
- an existing pane, missing target, dead pane, cwd mismatch, non-shell pane, invalid UUID, already-running Codex, stale/missing pre-state, and second post invocation send nothing;
- duplicate record/session targets send only once.

- [ ] **Step 7: Run restore tests and verify RED**

```bash
/opt/homebrew/bin/bash tests/resurrect-restore-session-map.sh
```

Expected: FAIL because pre/post restore are not implemented.

- [ ] **Step 8: Implement snapshot resolution and safe restore**

Resolve `@resurrect-dir` with only `~`, `$HOME`, and `$HOSTNAME` expansion; otherwise use existing `~/.tmux/resurrect` or `${XDG_DATA_HOME:-~/.local/share}/tmux/resurrect`. Pre-state includes schema version, real snapshot path/stat fingerprint, timestamp, and pane IDs. Post requires a matching fingerprint younger than five minutes, consumes pre-state in `finally`, checks a shell allowlist plus `$SHELL`, canonical cwd, pane liveness, and absence of a Codex descendant. Invoke tmux without a shell:

```python
run_tmux("send-keys", "-t", pane_id, "-l", "--", f"codex resume {session_id}")
run_tmux("send-keys", "-t", pane_id, "C-m")
```

- [ ] **Step 9: Verify restore GREEN and security checks**

```bash
/opt/homebrew/bin/bash tests/resurrect-save-session-map.sh
/opt/homebrew/bin/bash tests/resurrect-restore-session-map.sh
git diff --check
```

Expected: all PASS and no whitespace errors.

- [ ] **Step 10: Commit**

```bash
git add scripts/codex-resurrect.sh scripts/lib/codex-resurrect.py tests/resurrect-save-session-map.sh tests/resurrect-restore-session-map.sh
git commit -m "feat: preserve Codex sessions in tmux-resurrect snapshots"
```

### Task 5: Register restore hooks safely and document activation

**Files:**
- Modify: `tmux-agent-status.tmux`
- Modify: `README.md`
- Modify: `hooks/codex-hook.sh`
- Create: `tests/resurrect-hook-registration.sh`

- [ ] **Step 1: Write the failing registration test**

With fake tmux logging, assert default startup never reads/sets resurrect hook options. With `@agent-codex-session-restore=on`, assert all three empty hooks are set to the correct `save`, `pre-restore`, and `post-restore` handler commands. Reload and assert values are not duplicated. For each hook occupied in turn, assert all original values remain byte-for-byte unchanged and no partial registration occurs.

- [ ] **Step 2: Run registration test and verify RED**

```bash
/opt/homebrew/bin/bash tests/resurrect-hook-registration.sh
```

Expected: FAIL because the plugin does not know the restore option.

- [ ] **Step 3: Implement opt-in all-or-nothing registration**

Read `@agent-codex-session-restore`, default `off`. Only when `on|true`:

1. Read all three hook options.
2. If all are empty, set commands pointing to `scripts/codex-resurrect.sh`.
3. If all already equal the plugin commands, do nothing.
4. Otherwise change none and display one concise conflict message.

Do not append shell strings and do not change default key/status/sidebar settings.

- [ ] **Step 4: Verify registration GREEN and startup invariants**

```bash
/opt/homebrew/bin/bash tests/resurrect-hook-registration.sh
/opt/homebrew/bin/bash tests/plugin-low-intrusion-defaults.sh
```

Expected: all PASS.

- [ ] **Step 5: Document exact activation and limitations**

Add README configuration:

```tmux
set -g @plugin 'tmux-plugins/tmux-resurrect'
set -g @agent-codex-session-restore 'on'
```

Document hook-slot conflict behavior, the three manual handler commands, local-only Codex store requirement, UUID/live-process filtering, safety skips, `@resurrect-processes` double-start avoidance, and that wait/park/inbox state is not replayed. Correct the stale `codex-hook.sh` header that says payload is ignored.

- [ ] **Step 6: Run documentation/startup checks and commit**

```bash
/opt/homebrew/bin/bash tests/readme-codex-feature-flag.sh
/opt/homebrew/bin/bash tests/resurrect-hook-registration.sh
git diff --check
```

Then:

```bash
git add tmux-agent-status.tmux README.md hooks/codex-hook.sh tests/resurrect-hook-registration.sh
git commit -m "feat: integrate Codex restore with tmux-resurrect"
```

### Task 6: Port the fzf 0.44-compatible popup Agents view

**Files:**
- Modify: `scripts/hook-based-switcher.sh`
- Create: `scripts/switcher-popup-loop.sh`
- Modify: `tmux-agent-status.tmux`
- Modify: `README.md`
- Modify: `.github/workflows/ci.yml`
- Create: `tests/switcher-agents-mode.sh`
- Create: `tests/switcher-popup-loop.sh`
- Adapt: `tests/plugin-low-intrusion-defaults.sh`
- Adapt: `tests/switcher-action-bindings.sh`

- [ ] **Step 1: Write failing Agents-row and mode tests**

Use fake tmux pane rows plus status/agent markers. Assert:

- invalid/missing mode is Tree;
- set/toggle persists in the popup state directory;
- Agents rows require `.agent`, exclude `agent-sidebar`, and keep actual pane targets;
- priority is approval/ask, done, tool-running, working, wait, parked;
- equal-priority rows retain tmux order;
- `--reset-rows` stays in Agents mode;
- Tree still emits deduplicated `RECENTLY READY`, while Agents does not delete unread JSON.

- [ ] **Step 2: Run mode test and verify RED**

```bash
/opt/homebrew/bin/bash tests/switcher-agents-mode.sh
```

Expected: FAIL because mode commands and Agents rows do not exist.

- [ ] **Step 3: Implement mode state and flat rows without replacing Tree**

Add `MODE_FILE`, `current_mode`, `set_mode`, `toggle_mode`, local status priority, `get_agents_rows`, and `emit_rows_for_mode`. Extend argument dispatch with `--rows-tree`, `--rows-agents`, `--set-mode`, `--toggle-mode`, and `--request-relaunch`. Route `--rows` and `--reset-rows` through `emit_rows_for_mode`. Keep every local done-inbox, interrupt, close, park, wait, selection, and mark-read branch.

- [ ] **Step 4: Verify row/mode GREEN and local actions**

```bash
/opt/homebrew/bin/bash tests/switcher-agents-mode.sh
/opt/homebrew/bin/bash tests/switcher-done-inbox.sh
/opt/homebrew/bin/bash tests/interrupt-target.sh
/opt/homebrew/bin/bash tests/switcher-close-actions.sh
```

Expected: all PASS.

- [ ] **Step 5: Write failing popup-loop tests**

Assert Tree launches a 60x14 popup with preview hidden, Agents launches 75%x60% with preview, and a relaunch sentinel preserves mode. Assert source contains `ctrl-f`, `ctrl-c interrupt`, and no `transform(` or `--listen`.

- [ ] **Step 6: Run popup tests and verify RED**

```bash
/opt/homebrew/bin/bash tests/switcher-popup-loop.sh
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
```

Expected: FAIL because no wrapper or `ctrl-f` binding exists.

- [ ] **Step 7: Implement abort/relaunch popup flow**

Create one temporary state directory per invocation. The wrapper launches compact Tree or expanded Agents geometry based on `mode` and `preview-hidden`; the inner `ctrl-f` binding writes the next state/relaunch sentinel and aborts fzf. Build a static Tab binding before fzf starts: Tree toggles expansion and reloads, Agents toggles preview via relaunch. Keep `ctrl-r` manual refresh. Never use fzf `transform` or Unix-socket `--listen`.

When the display method is `window` and no popup wrapper state is present,
`ctrl-f` uses `execute-silent(toggle-mode)+reload(rows)` without relaunch;
preview resizing remains a popup-only capability.

- [ ] **Step 8: Update plugin binding without changing low-intrusion defaults**

Add `@agent-switcher-default-mode`, default `tree`. Popup bindings run `switcher-popup-loop.sh`; window display continues to run the inner switcher. Preserve `key_enabled`, popup-first default, disabled sidebar/park defaults, status interval behavior, hook indexes, and daemon guards. Update CI/static expectations only for this wrapper path.

- [ ] **Step 9: Verify popup GREEN and fzf 0.44 smoke behavior**

```bash
/opt/homebrew/bin/bash tests/switcher-popup-loop.sh
/opt/homebrew/bin/bash tests/switcher-action-bindings.sh
/opt/homebrew/bin/bash tests/plugin-low-intrusion-defaults.sh
/opt/homebrew/bin/bash tests/switcher-done-inbox.sh
fzf --version
```

Expected: all tests PASS; fzf reports 0.44.1; source contains no unsupported actions.

- [ ] **Step 10: Document controls and commit**

Document Tree/Agents semantics, `ctrl-f`, Agents preview Tab behavior, `ctrl-r`, status ordering, and the default-mode option without adopting upstream sidebar-first defaults.

```bash
git add scripts/hook-based-switcher.sh scripts/switcher-popup-loop.sh tmux-agent-status.tmux README.md .github/workflows/ci.yml tests/switcher-agents-mode.sh tests/switcher-popup-loop.sh tests/plugin-low-intrusion-defaults.sh tests/switcher-action-bindings.sh
git commit -m "feat: add popup Agents view without local regressions"
```

### Task 7: Full regression, smoke tests, and completion audit

**Files:**
- Modify only files required by verified failures.

- [ ] **Step 1: Run every shell test in an isolated process**

List `tests/*.sh`, then launch each with `/opt/homebrew/bin/bash` in its own process so lifecycle tests cannot terminate the batch runner. Record total, passed, failed, and every exit code. Expected: zero failures.

- [ ] **Step 2: Run syntax and repository checks**

```bash
git diff --check yuxh-codex-manager...HEAD
git status --short
```

Run `bash -n` with Bash 5 for every changed `.sh` file and Python bytecode compilation for `scripts/lib/codex-resurrect.py`, directing bytecode cache to a temporary directory outside the repository. Expected: no syntax errors and no unexpected worktree files.

- [ ] **Step 3: Run a real isolated tmux smoke test**

Use a temporary tmux socket, non-default window/pane base indexes, a fake `codex` executable, and a temporary resurrect directory. Exercise save handler, pre-restore state, changed pane IDs, and post-restore. Assert exactly one expected UUID reaches the fake Codex log and no command reaches the pre-existing pane. Destroy only the temporary socket afterward.

- [ ] **Step 4: Audit every compatibility invariant**

Check the design requirements one by one against current files and test evidence: default compact Tree, no auto sidebar/key theft/status interval change, fine-grained statuses, persistent inbox, Ctrl-C, close confirmations, safe opt-in restore, occupied-hook preservation, Agents ordering, fzf 0.44 compatibility, and skipped community scope.

- [ ] **Step 5: Request final specification and code-quality review**

Provide reviewers the design path, this plan, base SHA `4d702c4`, current HEAD, and full verification output. Fix every Critical/Important issue and re-run affected plus full tests.

- [ ] **Step 6: Final commit if review fixes were needed**

```bash
git add -u
git commit -m "fix: address final integration review"
```

Do not merge, push, edit the user's active dotfiles, or delete the worktree until the finishing workflow presents the user with integration choices.
