#!/usr/bin/env python3

from __future__ import annotations

import errno
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


RECORD_TYPE = "tmux_agent_status_v1"
PRESTATE_SCHEMA = 1
PRESTATE_MAX_AGE_SECONDS = 300
PRESTATE_FILENAME = ".tmux-agent-status-restore-v1.json"
UUID_RE = re.compile(r"^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$")
ASCII_INDEX_RE = re.compile(r"^[0-9]+$")
UNSAFE_EXPANSION_RE = re.compile(r"\$(?!HOME\b|HOSTNAME\b|\{HOME\}|\{HOSTNAME\})")
PANE_SEPARATOR = "\x1f"
TMUX_ESCAPED_PANE_SEPARATOR = r"\037"
LIST_PANES_FORMAT = (
    "#{session_name}\x1f#{window_index}\x1f#{pane_index}\x1f#{pane_id}\x1f"
    "#{pane_pid}\x1f#{pane_current_path}\x1f#{pane_current_command}\x1f#{pane_dead}"
)
DEFAULT_SHELLS = {"sh", "bash", "zsh", "fish", "ksh", "dash", "tcsh", "csh"}


@dataclass(frozen=True)
class PaneRecord:
    session: str
    window_index: str
    pane_index: str
    pane_id: str
    pane_pid: int
    cwd: str
    current_command: str
    dead: str


def eprint(message: str) -> None:
    print(message, file=sys.stderr)


def run_tmux(*args: str) -> str:
    result = subprocess.run(
        ["tmux", *args],
        check=True,
        text=True,
        capture_output=True,
    )
    return result.stdout


def read_tmux_option(name: str) -> str:
    result = subprocess.run(
        ["tmux", "show-option", "-gqv", name],
        check=False,
        text=True,
        capture_output=True,
    )
    if result.returncode != 0:
        return ""
    return result.stdout.strip()


def run_ps_snapshot() -> str:
    result = subprocess.run(
        ["ps", "-eo", "pid=,ppid=,args="],
        check=True,
        text=True,
        capture_output=True,
    )
    return result.stdout


def parse_panes(raw: str) -> list[PaneRecord]:
    panes: list[PaneRecord] = []
    for line in raw.splitlines():
        if not line:
            continue
        fields = line.split(PANE_SEPARATOR)
        if len(fields) != 8:
            fields = line.split(TMUX_ESCAPED_PANE_SEPARATOR)
        if len(fields) != 8:
            continue
        try:
            pane_pid = int(fields[4].strip())
        except ValueError:
            continue
        panes.append(
            PaneRecord(
                session=fields[0],
                window_index=fields[1],
                pane_index=fields[2],
                pane_id=fields[3],
                pane_pid=pane_pid,
                cwd=fields[5],
                current_command=fields[6],
                dead=fields[7],
            )
        )
    return panes


def list_all_panes() -> list[PaneRecord]:
    return parse_panes(run_tmux("list-panes", "-a", "-F", LIST_PANES_FORMAT))


def parse_process_tree(raw: str) -> tuple[dict[int, list[int]], dict[int, str]]:
    children: dict[int, list[int]] = {}
    commands: dict[int, str] = {}
    for line in raw.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        parts = stripped.split(None, 2)
        if len(parts) < 3:
            continue
        try:
            pid = int(parts[0])
            ppid = int(parts[1])
        except ValueError:
            continue
        commands[pid] = parts[2]
        children.setdefault(ppid, []).append(pid)
    return children, commands


def command_basename(args: str) -> str:
    stripped = args.strip()
    if not stripped:
        return ""
    return Path(stripped.split(None, 1)[0]).name


def is_codex_command(args: str) -> bool:
    return command_basename(args) == "codex"


def has_codex_descendant(root_pid: int, children: dict[int, list[int]], commands: dict[int, str]) -> bool:
    stack = list(children.get(root_pid, ()))
    seen: set[int] = set()
    while stack:
        pid = stack.pop()
        if pid in seen:
            continue
        seen.add(pid)
        if is_codex_command(commands.get(pid, "")):
            return True
        stack.extend(children.get(pid, ()))
    return False


def home_dir() -> Path:
    return Path(os.environ.get("HOME", "~")).expanduser()


def status_dir_from_env() -> Path:
    return home_dir() / ".cache" / "tmux-agent-status"


def canonical_cwd(path: str) -> str:
    return str(Path(path).resolve(strict=False))


def load_agent_marker(status_dir: Path, session: str, pane_id: str) -> str:
    path = status_dir / "panes" / f"{session}_{pane_id}.agent"
    try:
        return path.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeError):
        return ""


def load_session_id(status_dir: Path, session: str, pane_id: str) -> str | None:
    path = status_dir / "meta" / f"{session}_{pane_id}.json"
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError):
        return None
    if not isinstance(payload, dict):
        return None
    if payload.get("session") != session or payload.get("pane") != pane_id:
        return None
    session_id = payload.get("session_id")
    if not isinstance(session_id, str) or not UUID_RE.fullmatch(session_id):
        return None
    return session_id


def iter_snapshot_native_lines(snapshot_bytes: bytes) -> Iterable[bytes]:
    prefix = f"{RECORD_TYPE}\t".encode("utf-8")
    for line in snapshot_bytes.splitlines(keepends=True):
        if line.startswith(prefix):
            continue
        yield line


def atomic_write(path: Path, data: bytes, mode: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.tmp.", dir=str(path.parent))
    try:
        os.fchmod(fd, stat.S_IMODE(mode))
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp_name, path)
        fsync_directory(path.parent)
    except Exception:
        try:
            os.unlink(tmp_name)
        except FileNotFoundError:
            pass
        raise


def fsync_directory(directory: Path) -> None:
    unsupported_errnos = {
        errno.EBADF,
        errno.EINVAL,
        getattr(errno, "ENOTSUP", errno.EINVAL),
        getattr(errno, "EOPNOTSUPP", errno.EINVAL),
    }
    flags = os.O_RDONLY | getattr(os, "O_DIRECTORY", 0)
    dir_fd: int | None = None
    try:
        dir_fd = os.open(directory, flags)
        os.fsync(dir_fd)
    except OSError as exc:
        if exc.errno not in unsupported_errnos:
            raise
    finally:
        if dir_fd is not None:
            os.close(dir_fd)


def safe_expand_resurrect_dir(raw_value: str) -> Path | None:
    if not raw_value:
        return None
    if raw_value.startswith("~"):
        if raw_value == "~":
            raw_value = str(home_dir())
        elif raw_value.startswith("~/"):
            raw_value = str(home_dir() / raw_value[2:])
        else:
            return None
    if "~" in raw_value:
        return None
    if UNSAFE_EXPANSION_RE.search(raw_value):
        return None

    hostname = os.environ.get("HOSTNAME") or os.uname().nodename
    expanded = (
        raw_value.replace("${HOME}", str(home_dir()))
        .replace("$HOME", str(home_dir()))
        .replace("${HOSTNAME}", hostname)
        .replace("$HOSTNAME", hostname)
    )
    return Path(expanded)


def resolve_resurrect_dir() -> Path:
    configured = safe_expand_resurrect_dir(read_tmux_option("@resurrect-dir"))
    if configured is not None:
        return configured

    legacy = home_dir() / ".tmux" / "resurrect"
    if legacy.exists():
        return legacy

    xdg_data_home = os.environ.get("XDG_DATA_HOME")
    if xdg_data_home:
        return Path(xdg_data_home) / "tmux" / "resurrect"
    return home_dir() / ".local" / "share" / "tmux" / "resurrect"


def fingerprint_for_path(path: Path) -> dict[str, int]:
    stat_result = path.stat()
    return {
        "device": int(stat_result.st_dev),
        "inode": int(stat_result.st_ino),
        "mtime_ns": int(stat_result.st_mtime_ns),
        "size": int(stat_result.st_size),
    }


def resolve_snapshot_path(resurrect_dir: Path, snapshot_arg: str | None = None) -> Path:
    if snapshot_arg:
        return Path(snapshot_arg).expanduser().resolve(strict=True)
    snapshot_link = resurrect_dir / "last"
    return snapshot_link.resolve(strict=True)


def is_dead(dead_value: str) -> bool:
    return dead_value.strip() not in {"", "0"}


def save_snapshot(snapshot_path: Path) -> None:
    status_dir = status_dir_from_env()
    snapshot_stat = snapshot_path.stat()
    snapshot_bytes = snapshot_path.read_bytes()
    panes = list_all_panes()
    children, commands = parse_process_tree(run_ps_snapshot())
    records: list[dict[str, str]] = []
    seen: set[tuple[str, str, str, str, str]] = set()
    for pane in panes:
        if is_dead(pane.dead):
            continue
        if load_agent_marker(status_dir, pane.session, pane.pane_id) != "codex":
            continue
        session_id = load_session_id(status_dir, pane.session, pane.pane_id)
        if session_id is None:
            continue
        if not has_codex_descendant(pane.pane_pid, children, commands):
            continue
        key = (pane.session, pane.window_index, pane.pane_index, pane.cwd, session_id)
        if key in seen:
            continue
        seen.add(key)
        records.append(
            {
                "cwd": pane.cwd,
                "pane_index": pane.pane_index,
                "session": pane.session,
                "session_id": session_id,
                "window_index": pane.window_index,
            }
        )
    records.sort(key=lambda item: (item["session"], int(item["window_index"]), int(item["pane_index"])))

    output = b"".join(iter_snapshot_native_lines(snapshot_bytes))
    if output and not output.endswith(b"\n") and records:
        output += b"\n"
    for record in records:
        output += (
            f"{RECORD_TYPE}\t".encode("utf-8")
            + json.dumps(record, sort_keys=True, separators=(",", ":")).encode("utf-8")
            + b"\n"
        )

    atomic_write(snapshot_path, output, snapshot_stat.st_mode)


def prestate_path(resurrect_dir: Path) -> Path:
    return resurrect_dir / PRESTATE_FILENAME


def save_pre_restore_state(snapshot_arg: str | None = None) -> None:
    panes = list_all_panes()
    resurrect_dir = resolve_resurrect_dir()
    resurrect_dir.mkdir(parents=True, exist_ok=True)
    snapshot_path = resolve_snapshot_path(resurrect_dir, snapshot_arg)
    payload = {
        "schema": PRESTATE_SCHEMA,
        "timestamp": int(time.time()),
        "pane_ids": [pane.pane_id for pane in panes],
        "snapshot": {
            "real_path": str(snapshot_path),
            "fingerprint": fingerprint_for_path(snapshot_path),
        },
    }
    atomic_write(
        prestate_path(resurrect_dir),
        json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8"),
        0o600,
    )


def parse_snapshot_records(snapshot_path: Path) -> list[dict[str, str]]:
    records: list[dict[str, str]] = []
    prefix = f"{RECORD_TYPE}\t"
    for line in snapshot_path.read_text(encoding="utf-8").splitlines():
        if not line.startswith(prefix):
            continue
        try:
            payload = json.loads(line[len(prefix) :])
        except json.JSONDecodeError:
            continue
        if not isinstance(payload, dict):
            continue
        session = payload.get("session")
        window_index = payload.get("window_index")
        pane_index = payload.get("pane_index")
        cwd = payload.get("cwd")
        session_id = payload.get("session_id")
        if not all(isinstance(value, str) for value in (session, window_index, pane_index, cwd, session_id)):
            continue
        if not is_valid_tmux_index(window_index) or not is_valid_tmux_index(pane_index):
            continue
        records.append(
            {
                "session": session,
                "window_index": window_index,
                "pane_index": pane_index,
                "cwd": cwd,
                "session_id": session_id,
            }
        )
    return records


def is_valid_tmux_index(value: str) -> bool:
    return ASCII_INDEX_RE.fullmatch(value) is not None


def restore_targets(snapshot_path: Path) -> list[dict[str, str]]:
    grouped_records: dict[tuple[str, str, str], set[tuple[str, str]]] = {}
    for record in parse_snapshot_records(snapshot_path):
        session_id = record["session_id"]
        if not UUID_RE.fullmatch(session_id):
            continue
        target = (record["session"], record["window_index"], record["pane_index"])
        grouped_records.setdefault(target, set()).add((record["cwd"], session_id))

    resolved: list[dict[str, str]] = []
    for target in sorted(
        grouped_records,
        key=lambda item: (item[0], len(item[1]), item[1], len(item[2]), item[2]),
    ):
        mappings = grouped_records[target]
        if len(mappings) != 1:
            continue
        cwd, session_id = next(iter(mappings))
        resolved.append(
            {
                "session": target[0],
                "window_index": target[1],
                "pane_index": target[2],
                "cwd": cwd,
                "session_id": session_id,
            }
        )
    return resolved


def allowed_shells() -> set[str]:
    shells = set(DEFAULT_SHELLS)
    env_shell = os.environ.get("SHELL")
    if env_shell:
        shells.add(Path(env_shell).name)
    return shells


def is_supported_shell(command: str) -> bool:
    return Path(command).name in allowed_shells()


def load_prestate(path: Path) -> dict[str, object]:
    return json.loads(path.read_text(encoding="utf-8"))


def send_resume_to_pane(pane_id: str, session_id: str) -> None:
    try:
        run_tmux("send-keys", "-t", pane_id, "-l", "--", f"codex resume {session_id}")
    except (OSError, subprocess.SubprocessError) as exc:
        eprint(f"codex-resurrect.py: send literal failed for {pane_id}: {exc}")
        return

    try:
        run_tmux("send-keys", "-t", pane_id, "C-m")
    except (OSError, subprocess.SubprocessError) as exc:
        eprint(f"codex-resurrect.py: send enter failed for {pane_id}: {exc}")


def post_restore(snapshot_arg: str | None = None) -> None:
    resurrect_dir = resolve_resurrect_dir()
    state_path = prestate_path(resurrect_dir)
    if not state_path.exists():
        return

    try:
        snapshot_path = resolve_snapshot_path(resurrect_dir, snapshot_arg)
        prestate = load_prestate(state_path)
        if prestate.get("schema") != PRESTATE_SCHEMA:
            return
        timestamp = prestate.get("timestamp")
        age_seconds = time.time() - timestamp if isinstance(timestamp, int) else None
        if age_seconds is None or age_seconds < 0 or age_seconds > PRESTATE_MAX_AGE_SECONDS:
            return

        snapshot_info = prestate.get("snapshot")
        if not isinstance(snapshot_info, dict):
            return
        real_path = snapshot_info.get("real_path")
        fingerprint = snapshot_info.get("fingerprint")
        if not isinstance(real_path, str) or not isinstance(fingerprint, dict):
            return
        current_real = str(snapshot_path)
        if real_path != current_real:
            return
        if fingerprint_for_path(snapshot_path) != fingerprint:
            return

        old_pane_ids_raw = prestate.get("pane_ids")
        if not isinstance(old_pane_ids_raw, list):
            return
        old_pane_ids = {pane_id for pane_id in old_pane_ids_raw if isinstance(pane_id, str)}

        panes = list_all_panes()
        panes_by_coord = {
            (pane.session, pane.window_index, pane.pane_index): pane for pane in panes
        }
        children, commands = parse_process_tree(run_ps_snapshot())
        for record in restore_targets(snapshot_path):
            target = (record["session"], record["window_index"], record["pane_index"])
            session_id = record["session_id"]
            pane = panes_by_coord.get(target)
            if pane is None:
                continue
            if pane.pane_id in old_pane_ids:
                continue
            if is_dead(pane.dead):
                continue
            if canonical_cwd(pane.cwd) != canonical_cwd(record["cwd"]):
                continue
            if not is_supported_shell(pane.current_command):
                continue
            if has_codex_descendant(pane.pane_pid, children, commands):
                continue
            send_resume_to_pane(pane.pane_id, session_id)
    finally:
        try:
            state_path.unlink()
        except FileNotFoundError:
            pass


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        raise ValueError("missing mode")
    mode = argv[1]
    if mode == "save":
        if len(argv) != 3:
            raise ValueError("save requires snapshot path")
        save_snapshot(Path(argv[2]).expanduser().resolve(strict=True))
        return 0
    if mode == "pre-restore":
        snapshot_arg = argv[2] if len(argv) > 2 else None
        save_pre_restore_state(snapshot_arg)
        return 0
    if mode == "post-restore":
        snapshot_arg = argv[2] if len(argv) > 2 else None
        post_restore(snapshot_arg)
        return 0
    raise ValueError(f"unsupported mode: {mode}")


if __name__ == "__main__":
    try:
        raise SystemExit(main(sys.argv))
    except Exception as exc:
        eprint(f"codex-resurrect.py: {exc}")
        raise SystemExit(1)
