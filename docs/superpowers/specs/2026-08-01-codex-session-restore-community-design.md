# Codex Session Restore and Selective Community Port Design

## Goal

Extend the local `yuxh-codex-manager` branch with safe Codex conversation
restore and the community features that materially improve the local workflow,
without regressing the existing pane-level done inbox, fine-grained Codex
states, interrupt action, or low-intrusion defaults.

## Compatibility Baseline

The following local behavior is an invariant, not an implementation detail:

- The popup tree view remains the default and keeps the compact 60x14 size.
- `tool-running` and `waiting-approval` remain first-class statuses everywhere.
- The persistent done inbox remains the source of truth for unread/read state,
  notifications, and mark-read behavior.
- `ctrl-c` continues to interrupt the selected target and `ctrl-x` continues to
  close using the current local confirmation policy.
- Sidebar creation, sidebar key bindings, status-line integration, and polling
  remain opt-in/low-intrusion exactly as they are today.
- Existing tmux-resurrect hooks are preserved when integration is enabled.
- The full pre-change test suite must continue to pass.

## Codex Restore Architecture

### Snapshot

The plugin gains an opt-in `@agent-codex-session-restore` option. It defaults to
`off`, so installing or updating the plugin never starts commands after a
restore without explicit consent.

When enabled, the plugin installs three handlers only when all three relevant
tmux-resurrect hook options are unset:

- `@resurrect-hook-post-save-layout`
- `@resurrect-hook-pre-restore-all`
- `@resurrect-hook-post-restore-all`

If any slot is already configured, every existing value is left untouched and
the README-provided manual chaining setup must be used. tmux-resurrect stores a
hook as one shell string and appends hook arguments at evaluation time, so
blindly concatenating commands can redirect the state-file argument away from
an existing hook. An explicitly set empty option is treated as occupied and is
not overwritten.

The post-save-layout handler enumerates live tmux panes and appends versioned,
namespaced records to the tmux-resurrect state file passed as its argument:

```text
tmux_agent_status_v1\t{"session":"project","window_index":"1","pane_index":"0","cwd":"/work/project","session_id":"00000000-0000-0000-0000-000000000000"}
```

tmux-resurrect ignores unknown line types. Keeping the mapping in the same
snapshot ensures it participates in snapshot de-duplication, tracks historical
backups, and is removed by the same retention policy. The handler removes old
`tmux_agent_status_v1` records before appending, so repeated invocation is
idempotent.

Only panes that satisfy all of these conditions are recorded:

1. The pane has a hook-written `.agent` marker equal to `codex`.
2. Its metadata JSON contains a valid UUID `session_id`.
3. A Codex process is currently a descendant of the pane shell.

The transient tmux pane ID is deliberately not used as the restore key.
`session:window_index.pane_index` survives tmux-resurrect reconstruction,
whereas `%pane_id` may change after reboot.

### Restore

The pre-restore handler resolves the current tmux-resurrect `last` snapshot and
atomically records the current pane IDs plus the snapshot identity in a
short-lived cache file. The locally supported post-restore-all handler requires
that fresh pre-state, re-enumerates panes, and only considers pane IDs that did
not exist before restore. It matches stable coordinates from the namespaced
snapshot records and sends `codex resume <UUID>` to the newly resolved pane ID.
The temporary pre-state is consumed after the attempt, so calling only the post
handler fails closed.

Automatic resume is skipped when any safety condition fails:

- The snapshot record or UUID is invalid.
- Fresh pre-restore state for the same snapshot is unavailable.
- The resolved pane existed before restore.
- The target pane no longer exists or its restored working directory differs.
- The pane is dead, is not sitting at a supported shell, or already has a
  Codex descendant process.

Commands are passed to `tmux send-keys` as literal arguments. Snapshot values
are never evaluated as shell syntax. Snapshot and pre-state writes use a
temporary file plus atomic rename. Hook registration does not append `|| true`;
the hook-mode wrapper logs failures and returns zero because tmux-resurrect
appends the snapshot argument to the whole post-save command. Duplicate
session/pane pairs are de-duplicated, and an already-running Codex process is
never started a second time.

## Selective Community Port

### Port: PR #36 popup Agents view

Port only the popup/window switcher portion:

- Add a flat Agents view containing every tracked agent pane.
- Sort actionable states first: `waiting-approval`/`ask`, `done`,
  `tool-running`, `working`, `wait`, then `parked`.
- Add `ctrl-f` mode switching and a pane preview in popup Agents mode.
- Preserve the tree view, done-inbox rows, target actions, and mark-read logic.
- Add `@agent-switcher-default-mode`, defaulting to `tree`.

The upstream implementation uses fzf `transform(...)` and Unix-socket
`--listen`, both incompatible with the installed fzf 0.44.1 and an existing
regression test. The local port will use an abort/relaunch sentinel for popup
mode, keep `ctrl-r` manual refresh, and will not add either incompatible
feature. Tree mode retains the existing compact popup; Agents mode may relaunch
into the larger preview geometry.

Agents rows require a pane `.agent` marker, so ordinary shell panes cannot be
misclassified by an inherited session status. The Agents view does not repeat
done-inbox event rows; selecting the corresponding live pane still marks its
events read, and switching back to Tree shows any remaining unread events.

Do not port the community sidebar-agents collector mode. It duplicates the
local persistent done inbox, heavily overlaps the customized collector, and
does not benefit the current sidebar-disabled configuration.

### Port: PR #39 active sidebar selection

Port the isolated selection helper and its focused test. When an enabled
sidebar observes the active client target change, selection follows the exact
pane, then the containing window, then the session/worktree fallback. This is
inactive when the sidebar is disabled and does not alter collector data.

### Port: PR #40 macOS process scan and sidebar lifecycle fixes

Replace the collector's `pgrep -a` primary scan with a `ps` command-line scan.
macOS `pgrep` cannot provide the command line needed to distinguish agent
types. Use the existing `ps -eo pid=,ppid=,args=` shape to remain compatible
with the local process tests. Process-derived identity only fills a missing or
generic agent name; it never overwrites a hook-written `codex` or `claude`
identity.

Port the isolated sidebar lifecycle fix as well. A destroyed pane can leave the
current sidebar process reparented to PID 1 because the existing INT/TERM/HUP
trap runs cleanup and then returns to the main loop. Termination signals must
exit after cleanup, and a low-frequency liveness check must exit when the
sidebar pane no longer exists or a preview process becomes orphaned. This is a
resource-leak fix and does not change rendered data or default sidebar usage.

Do not port the unmerged glyph status bar, sidebar mode additions, two-frame
cache, or unrelated label truncation. The status line is disabled locally, the
UI would replace richer local output, and those changes have no upstream
checks.

### Do not port

- PR #38: local close behavior already implements the useful result.
- PR #37 Devin hook: no current Devin requirement; a future implementation
  should reuse the payload-aware local hook rather than copy the simpler
  upstream hook.

## Testing Strategy

Every behavior change follows red-green-refactor:

- Sidebar spinner tests prove both `working` and `tool-running` animate.
- Sidebar selection tests cover pane, window, session, inbox-duplicate, and
  worktree fallbacks.
- Collector tests prove process discovery works when `pgrep -a` is unavailable.
- Sidebar lifecycle tests destroy an isolated pane and prove the process and
  client registration terminate within the bounded liveness interval.
- Snapshot tests use fake `tmux` and `ps` commands to prove stable coordinates,
  live-Codex filtering, UUID validation, idempotent namespaced records, and
  preservation of native tmux-resurrect lines.
- Restore tests prove exact-pane routing and all safety skips, and inspect
  `tmux send-keys` arguments to rule out shell evaluation. They also prove
  pre-existing panes and post-only/stale invocations never resume Codex.
- Plugin tests prove restore integration is off by default and preserves
  pre-existing tmux-resurrect hook commands by refusing partial registration.
- Switcher tests cover status ordering, mode persistence, popup relaunch,
  preview wiring, default tree behavior, done-inbox preservation, `ctrl-c`, and
  fzf 0.44 compatibility.
- The complete repository test suite runs after each feature task and once more
  during the final audit.

## Documentation and Activation

README documentation will describe the opt-in restore setting, required
tmux-resurrect ordering/installation, namespaced snapshot records, occupied
hook handling, safety skips, manual diagnostics, and the Agents view controls.
No user dotfile is changed from the feature branch; activation can be applied
after the branch is integrated.
