#!/usr/bin/env bash

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_HOME="$TMP_DIR/home"
FAKE_BIN="$TMP_DIR/bin"
STATUS_DIR="$TEST_HOME/.cache/tmux-agent-status"
PANE_DIR="$STATUS_DIR/panes"
META_DIR="$STATUS_DIR/meta"
SNAPSHOT_FILE="$TMP_DIR/save-state.txt"
TMUX_LOG="$TMP_DIR/tmux.log"
PS_LOG="$TMP_DIR/ps.log"

mkdir -p "$FAKE_BIN" "$PANE_DIR" "$META_DIR"

cat > "$FAKE_BIN/tmux" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$TMUX_LOG"

if [ "${1:-}" = "list-panes" ] && [ "${2:-}" = "-a" ] && [ "${3:-}" = "-F" ]; then
    python3 - <<'PY'
rows = [
    ("zeta", "3", "0", "%1", "100", "/work/zeta", "zsh", "0"),
    ("zeta", "3", "1", "%2", "200", "/work/zeta", "zsh", "0"),
    ("zeta", "3", "2", "%3", "300", "/work/zeta", "zsh", "0"),
    ("zeta", "3", "3", "%4", "400", "/work/zeta", "zsh", "0"),
    ("zeta", "3", "4", "%5", "500", "/work/zeta", "zsh", "0"),
    ("zeta", "3", "5", "%6", "600", "/work/zeta", "zsh", "1"),
    ("alpha", "1", "2", "%7", "700", "/work/alpha", "bash", "0"),
    ("beta", "4", "0", "%8", "800", "/work/beta", "zsh", "0"),
    ("theta", "5", "0", "%9", "900", "/work/theta", "zsh", "0"),
    ("omega", "6", "0", "%10", "1000", "/work/omega", "zsh", "0"),
    ("iota", "7", "0", "%11", "1100", "/work/iota", "zsh", "0"),
    ("kappa", "8", "0", "%12", "1200", "/work/kappa", "zsh", "0"),
    ("gamma", "9", "0", "%13", "1300", "/work/gamma", "zsh", "0", "extra"),
]
for row in rows:
    print(r"\037".join(row))
PY
    exit 0
fi

exit 1
EOF
chmod +x "$FAKE_BIN/tmux"

cat > "$FAKE_BIN/ps" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >> "$PS_LOG"

if [ "$#" -ne 2 ] || [ "$1" != "-eo" ] || [ "$2" != "pid=,ppid=,args=" ]; then
    exit 1
fi

cat <<'OUT'
  100     1 -zsh
  101   100 /opt/homebrew/bin/codex --model gpt-5
  200     1 -zsh
  201   200 /usr/local/bin/codex --model gpt-5
  300     1 -zsh
  301   300 claude --model opus
  400     1 -zsh
  401   400 /opt/homebrew/bin/codex --model gpt-5
  500     1 -zsh
  501   500 /opt/homebrew/bin/codex --model gpt-5
  600     1 -zsh
  601   600 /opt/homebrew/bin/codex --model gpt-5
  700     1 -bash
  701   700 /Applications/Codex.app/Contents/MacOS/codex resume
  800     1 -zsh
  801   800 /opt/homebrew/bin/codex --model gpt-5
  900     1 -zsh
  901   900 /opt/homebrew/bin/codex --model gpt-5
 1000     1 -zsh
 1001  1000 /usr/bin/grep codex
 1100     1 -zsh
 1101  1100 /opt/homebrew/bin/codex --model gpt-5
 1200     1 -zsh
 1201  1200 /opt/homebrew/bin/codex --model gpt-5
 1300     1 -zsh
 1301  1300 /opt/homebrew/bin/codex --model gpt-5
OUT
EOF
chmod +x "$FAKE_BIN/ps"

cat > "$PANE_DIR/zeta_%1.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/zeta_%2.agent" <<'EOF'
claude
EOF
cat > "$PANE_DIR/zeta_%3.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/zeta_%4.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/zeta_%5.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/zeta_%6.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/alpha_%7.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/beta_%8.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/theta_%9.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/omega_%10.agent" <<'EOF'
codex
EOF
python3 - "$PANE_DIR/iota_%11.agent" <<'PY'
from pathlib import Path
import sys

Path(sys.argv[1]).write_bytes(b"\xff\xfe")
PY
cat > "$PANE_DIR/kappa_%12.agent" <<'EOF'
codex
EOF
cat > "$PANE_DIR/gamma_%13.agent" <<'EOF'
codex
EOF

cat > "$META_DIR/zeta_%1.json" <<'EOF'
{"session":"zeta","pane":"%1","session_id":"11111111-1111-1111-1111-111111111111","cwd":"/work/zeta","prompt_length":99}
EOF
cat > "$META_DIR/zeta_%2.json" <<'EOF'
{"session":"zeta","pane":"%2","session_id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","cwd":"/work/zeta"}
EOF
cat > "$META_DIR/zeta_%3.json" <<'EOF'
{"session":"zeta","pane":"%3","session_id":"33333333-3333-3333-3333-333333333333","cwd":"/work/zeta"}
EOF
cat > "$META_DIR/zeta_%4.json" <<'EOF'
{"session_id":
EOF
cat > "$META_DIR/zeta_%5.json" <<'EOF'
{"session":"zeta","pane":"%5","session_id":"not-a-uuid","cwd":"/work/zeta"}
EOF
cat > "$META_DIR/zeta_%6.json" <<'EOF'
{"session":"zeta","pane":"%6","session_id":"66666666-6666-6666-6666-666666666666","cwd":"/work/zeta"}
EOF
cat > "$META_DIR/alpha_%7.json" <<'EOF'
{"session":"alpha","pane":"%7","session_id":"22222222-2222-2222-2222-222222222222","cwd":"/work/alpha","turn_id":"turn-secret"}
EOF
cat > "$META_DIR/beta_%8.json" <<'EOF'
{"session":"wrong-session","pane":"%8","session_id":"88888888-8888-8888-8888-888888888888","cwd":"/work/beta"}
EOF
cat > "$META_DIR/theta_%9.json" <<'EOF'
[]
EOF
cat > "$META_DIR/omega_%10.json" <<'EOF'
{"session":"omega","pane":"%10","session_id":"aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb","cwd":"/work/omega"}
EOF
cat > "$META_DIR/iota_%11.json" <<'EOF'
{"session":"iota","pane":"%11","session_id":"bbbbbbbb-1111-2222-3333-cccccccccccc","cwd":"/work/iota"}
EOF
python3 - "$META_DIR/kappa_%12.json" <<'PY'
from pathlib import Path
import sys

Path(sys.argv[1]).write_bytes(b"\xff\xfe")
PY
cat > "$META_DIR/gamma_%13.json" <<'EOF'
{"session":"gamma","pane":"%13","session_id":"13131313-1313-1313-1313-131313131313","cwd":"/work/gamma"}
EOF

python3 - "$SNAPSHOT_FILE" <<'PY'
from pathlib import Path
import sys

payload = (
    b"pane\t%1\talpha\n"
    b"window\t1\tmain\n"
    b"state\tzoomed\n"
    b"tmux_agent_status_v1\t{\"session\":\"old\",\"window_index\":\"9\",\"pane_index\":\"9\",\"cwd\":\"/old\",\"session_id\":\"99999999-9999-9999-9999-999999999999\"}\n"
    b"tmux_agent_status_v1\t{\"session\":\"old2\",\"window_index\":\"8\",\"pane_index\":\"8\",\"cwd\":\"/old2\",\"session_id\":\"88888888-8888-8888-8888-888888888888\"}\n"
)
Path(sys.argv[1]).write_bytes(payload)
PY
chmod 640 "$SNAPSHOT_FILE"

python3 - "$REPO_DIR/scripts/lib/codex-resurrect.py" <<'PY'
import runpy
import sys

parse_panes = runpy.run_path(sys.argv[1])["parse_panes"]
cwd = r"/work/literal\037path"
raw = "\x1f".join(("legacy", "10", "0", "%14", "1400", cwd, "zsh", "0"))
panes = parse_panes(raw)
if len(panes) != 1 or panes[0].cwd != cwd:
    raise SystemExit(f"actual-0x1f compatibility failed: {panes!r}")
PY

PATH="$FAKE_BIN:$PATH" \
HOME="$TEST_HOME" \
TMUX_LOG="$TMUX_LOG" \
PS_LOG="$PS_LOG" \
"$REPO_DIR/scripts/codex-resurrect.sh" save "$SNAPSHOT_FILE"

python3 - "$SNAPSHOT_FILE" <<'PY'
from pathlib import Path
import sys

data = Path(sys.argv[1]).read_bytes()
record_count = sum(
    line.startswith(b"tmux_agent_status_v1\t")
    for line in data.splitlines()
)
if record_count != 2:
    raise SystemExit(f"unexpected record_count={record_count}: {data!r}")
expected = (
    b"pane\t%1\talpha\n"
    b"window\t1\tmain\n"
    b"state\tzoomed\n"
    b"tmux_agent_status_v1\t{\"cwd\":\"/work/alpha\",\"pane_index\":\"2\",\"session\":\"alpha\",\"session_id\":\"22222222-2222-2222-2222-222222222222\",\"window_index\":\"1\"}\n"
    b"tmux_agent_status_v1\t{\"cwd\":\"/work/zeta\",\"pane_index\":\"0\",\"session\":\"zeta\",\"session_id\":\"11111111-1111-1111-1111-111111111111\",\"window_index\":\"3\"}\n"
)
if data != expected:
    raise SystemExit(f"unexpected snapshot bytes: {data!r}")
PY

if [ "$(python3 - "$SNAPSHOT_FILE" <<'PY'
import os
import stat
import sys

print(f"{stat.S_IMODE(os.stat(sys.argv[1]).st_mode):o}")
PY
)" != "640" ]; then
    echo "Assertion failed: save should preserve snapshot mode" >&2
    exit 1
fi

if [ "$(wc -l < "$TMUX_LOG" | tr -d '[:space:]')" != "1" ]; then
    echo "Assertion failed: save should call tmux list-panes exactly once" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

if [ "$(cat "$TMUX_LOG")" != "list-panes -a -F #{session_name}#{window_index}#{pane_index}#{pane_id}#{pane_pid}#{pane_current_path}#{pane_current_command}#{pane_dead}" ]; then
    echo "Assertion failed: save should request stable pane coordinates with unit separators" >&2
    cat "$TMUX_LOG" >&2
    exit 1
fi

if [ "$(cat "$PS_LOG")" != "-eo pid=,ppid=,args=" ]; then
    echo "Assertion failed: save should use one full ps snapshot" >&2
    cat "$PS_LOG" >&2
    exit 1
fi

if grep -Fq '99999999-9999-9999-9999-999999999999' "$SNAPSHOT_FILE"; then
    echo "Assertion failed: save should replace stale namespaced records" >&2
    exit 1
fi

if grep -Eq '88888888-8888-8888-8888-888888888888|aaaaaaaa-1111-2222-3333-bbbbbbbbbbbb' "$SNAPSHOT_FILE"; then
    echo "Assertion failed: save should reject mismatched metadata ownership and grep-codex false positives" >&2
    cat "$SNAPSHOT_FILE" >&2
    exit 1
fi

if grep -F 'tmux_agent_status_v1	' "$SNAPSHOT_FILE" | grep -Eq 'prompt|turn_id|permission|pane_id|current_command'; then
    echo "Assertion failed: save should only persist stable coordinates, cwd, and session_id" >&2
    cat "$SNAPSHOT_FILE" >&2
    exit 1
fi

echo "resurrect save session map checks passed"
