# Persistent Switch Pane Interaction Design

## Goal

Make Switch Pane a persistent control surface: after it is opened with `~`
then `S` in the current tmux configuration, navigation and target actions keep
the popup open. `Esc` is the only key that closes the Switch Pane workflow.

The change also makes `Enter` context-sensitive. On a session or window row it
expands or collapses that branch; on a pane or done-inbox row it activates the
target without closing the popup.

## User-Visible Behavior

### Enter and Mouse Activation

- On a session row, `Enter` expands or collapses the session.
- On a window row, `Enter` expands or collapses the window.
- On a pane row, `Enter` switches the underlying tmux client to that pane,
  marks its done events read, refreshes the list, and leaves Switch Pane open.
- On a recently-ready/done-inbox row, `Enter` opens its recorded target, marks
  the event read, refreshes the list, and leaves Switch Pane open.
- On a grouping or stale row that cannot be activated, `Enter` is a no-op apart
  from a safe refresh.
- Double-click performs the same context-sensitive activation as `Enter`; it
  must not use fzf's default accept-and-exit behavior.

Tree mode owns session/window expansion. Agents mode remains a flat pane list,
so activation there always follows pane semantics.

### Actions That Stay Open

- `Ctrl-P` toggles parked state and reloads the list.
- `Ctrl-R` performs the existing status reset/refresh and reloads the list.
- `Ctrl-C` asks for confirmation inside the popup, sends an interrupt when
  confirmed, and then returns to the list.
- `Ctrl-X` keeps the existing close policy: closing a session or window asks
  for confirmation, while closing a pane is immediate. It then returns to the
  list using a valid fallback target if the active target was closed.
- `Ctrl-W` cancels an existing wait immediately. Otherwise it asks for a
  positive number of minutes inside the popup, applies the wait, and returns to
  the list.
- `Tab`, `Ctrl-F`, preview scrolling, query editing, and the existing Tree versus
  Agents mode behavior retain their current meanings.
- The header documents `Enter` as open/expand and `Esc` as close, alongside the
  existing action hints.

Rejecting a confirmation, submitting an empty prompt, entering an invalid wait
duration, or encountering a target that disappeared must leave Switch Pane
open. A short error may be shown during the action, but the user returns to a
refreshed list rather than to the shell.

### Exit Rules

At the UI level, `Esc` is the only user action that ends Switch Pane. This
assumes the tmux client and server remain alive; destroying the final tmux
target or externally terminating the popup necessarily ends it. fzf defaults
that would otherwise exit are explicitly neutralized:

- `Ctrl-G` and `Ctrl-Q` do nothing.
- `Ctrl-D` retains delete-character behavior without treating an empty query as
  end-of-file/abort.
- `Ctrl-C` is the interrupt action described above.
- `Enter` and double-click use the activation dispatcher described above.

Switching between popup modes may continue to use the existing internal
abort-and-relaunch mechanism when geometry changes. That relaunch is contained
by `switcher-popup-loop.sh`, preserves the Switch Pane workflow, and is not a
user-visible exit. Only `Esc` ends the wrapper loop.

## Compatibility Baseline

The following behavior is invariant:

- Tree remains the default popup mode and keeps its current compact geometry.
- Agents remains a flat pane view with its existing preview and larger geometry.
- `Tab` expansion, `Ctrl-F` mode switching, status ordering, done-inbox state,
  and target labels remain unchanged.
- `Ctrl-C`, `Ctrl-X`, `Ctrl-W`, and `Ctrl-P` retain their existing target
  semantics and confirmation policies; only their popup lifecycle changes.
- The implementation remains compatible with the installed fzf 0.44.1 and the
  repository's current Bash 4+ runtime. It must not depend on newer generic
  `transform(...)` or `--listen` behavior.
- No tmux configuration, shell configuration, or default plugin option changes
  are part of this work.

## Architecture

### Persistent fzf Event Loop

`hook-based-switcher.sh` continues to emit the authoritative Tree or Agents
rows. Instead of letting fzf's default `accept` action produce a selection and
terminate, all activation and action keys receive explicit bindings.

Non-interactive actions use fzf `execute-silent(...)` followed by `reload(...)`.
Interactive actions use `execute(...)`, which temporarily hands the popup
terminal to a small prompt, then redraws fzf and reloads the rows. This avoids
opening a competing tmux `confirm-before` or `command-prompt` input surface
while fzf owns the popup terminal.

The existing post-fzf selection handling remains as a defensive compatibility
path, but normal `Enter` and double-click events no longer reach it. An actual
`Esc` produces no selection and allows the popup wrapper to finish.

### Activation Dispatcher

`hook-based-switcher.sh` gains an internal activation command that receives the
row type and target identifier emitted by fzf. It uses `selection_scope` so a
`P` row is correctly distinguished as a window (`session:wN`) or exact pane
(`session:%N`), then dispatches as follows:

1. Session and window rows call the existing expansion-state operation, using
   the popup loop's persistent state directory.
2. Pane rows resolve the exact pane through `selection-targets.sh`, switch the
   client, and mark matching done events read.
3. Done-inbox rows call the existing done-inbox open path and mark the event
   read.
4. Grouping, malformed, or stale rows return successfully without changing the
   client.

After every branch, fzf reloads from the current mode. Expansion state therefore
survives pane activation and all other non-exit actions for the lifetime of the
popup.

### Interactive Action Boundary

The popup-specific close, interrupt, and wait entry points live alongside the
existing popup action functions in `hook-based-switcher.sh`. They only own
terminal input, validation, and dispatch. Existing helper scripts such as
`close-target.sh`, `interrupt-target.sh`, and `wait-session-handler.sh` remain
the source of truth for applying target changes.

The popup paths do not call tmux `confirm-before` or `command-prompt`:

- Close prints an in-popup `y/N` prompt only for session/window targets, then
  invokes the existing close helper when accepted.
- Interrupt always prints an in-popup `y/N` prompt, then invokes the existing
  interrupt helper when accepted.
- Wait checks the target's current state first. An existing wait is cancelled;
  otherwise the popup reads and validates a positive integer minute value and
  invokes the existing wait handler.

Confirmation accepts only an explicit affirmative answer. Empty, negative,
zero, non-numeric, cancelled, or end-of-input responses perform no destructive
action. Each command returns control to fzf regardless of success, and fzf
reloads the list.

### Popup Wrapper Contract

`switcher-popup-loop.sh` continues to own the temporary state directory and the
Tree/Agents relaunch sentinel. Persistent actions must not create that sentinel
or terminate the wrapper. `Esc` leaves no relaunch request, so the wrapper
removes its state and exits normally.

## Data Flow

For pane activation, the path is:

```text
Enter/double-click
  -> fzf execute-silent activation command
  -> resolve exact pane and switch underlying tmux client
  -> update done-inbox read state
  -> fzf reload current mode
  -> popup remains focused
```

For an interactive action, the path is:

```text
Ctrl-C / Ctrl-X / Ctrl-W
  -> fzf execute interactive command
  -> prompt and validate inside popup terminal
  -> existing target helper (only when confirmed/valid)
  -> return to fzf and reload current mode
  -> popup remains focused
```

## Error Handling

- Targets are re-resolved when an action runs; a pane deleted after row
  generation is treated as stale and does not close the popup.
- Helper failures must not become fzf aborts. The action may report a concise
  message, then returns so the refreshed list reflects actual state.
- If closing the active target requires a fallback, the existing selection
  helper remains responsible for choosing it.
- Popup temporary state is still cleaned only when the wrapper genuinely ends.
- Shell arguments remain positional and quoted; row contents are never evaluated
  as shell source.

## Testing Strategy

Implementation follows red-green-refactor and adds focused coverage before
changing production bindings:

- Binding tests prove `Enter` and double-click dispatch plus reload instead of
  accept, `Esc` remains the exit, `Ctrl-G`/`Ctrl-Q` cannot abort, and `Ctrl-D`
  only edits the query.
- Dispatcher tests prove session/window expansion, pane switch plus mark-read,
  done-inbox activation, and safe no-op behavior for grouping/stale rows.
- Popup-loop tests use fake fzf behavior to prove activations and actions retain
  the same wrapper/state directory, while `Esc` ends and cleans up the loop.
- Interactive-action tests cover close yes/no, interrupt yes/no, valid/empty/
  invalid wait input, and cancellation of an already-waiting target.
- Existing action tests are updated to require reload-and-remain-open rather
  than action-and-abort.
- The complete repository test suite, `git diff --check`, and an isolated live
  tmux smoke test run before completion.

## Non-Goals

- Persisting tmux sessions across a machine reboot is separate work.
- Changing status detection, pane naming, row sorting, or Agents visibility is
  outside this interaction change.
- Adding a second exit key or an automatic timeout is intentionally excluded.
- Upgrading fzf or adopting a socket-driven live event model is not required.
