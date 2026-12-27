"""Manage journal-agent task selection, repeat periods, and run logs."""

from datetime import datetime, timezone
import json
import math
import os
import pathlib
import re
import sys
import tempfile
import time

UNIT_SECONDS = {
    "s": 1,
    "m": 60,
    "h": 3600,
    "d": 86400,
    "w": 604800,
}

# Match `- [AI:O]`, `- [AI:R]`, and `- [AI:R <period>]`.
TASK_LINE_RE = re.compile(r"^- (\[AI:(?:(O)|(R)(?:\s+([^\]]+?))?)\s*\])")
PERIOD_TOKEN_RE = re.compile(r"(\d+)([smhdw])", re.IGNORECASE)

DEFAULT_REMINDERS_HEADER = """# Reminders

Mobile reminders pulled by the Minimal Alarm app via the GitHub API.
Active lines start with `- [ ]`. Checked lines (`- [x]`) are ignored.

## Active
"""


def parse_period(raw: str) -> int:
    """Parse a period like '1d' or '1d12h' into seconds."""
    compact = re.sub(r"\s+", "", raw.strip())
    if not compact:
        raise ValueError("empty period")

    pos = 0
    total = 0
    for match in PERIOD_TOKEN_RE.finditer(compact):
        if match.start() != pos:
            raise ValueError(f"invalid period syntax: {raw!r}")
        count = int(match.group(1))
        unit = match.group(2).lower()
        total += count * UNIT_SECONDS[unit]
        pos = match.end()

    if pos != len(compact) or total <= 0:
        raise ValueError(f"invalid period: {raw!r}")
    return total


def format_duration(seconds: int) -> str:
    """Format seconds as a short string like '1d2h30m'."""
    remaining = max(0, int(seconds))
    if remaining == 0:
        return "0s"

    parts = []
    for unit, size in (
        ("w", 604800),
        ("d", 86400),
        ("h", 3600),
        ("m", 60),
        ("s", 1),
    ):
        if remaining >= size:
            count, remaining = divmod(remaining, size)
            parts.append(f"{count}{unit}")
    return "".join(parts)


def task_key(task_lines: list[str]) -> str:
    """Build a stable key from task text without its [AI:...] marker."""
    if not task_lines:
        return ""
    first = re.sub(r"^- \[AI:[^\]]*\]\s*", "", task_lines[0].strip())
    rest = [line.strip() for line in task_lines[1:] if line.strip()]
    joined = " ".join([first, *rest]).strip()
    return re.sub(r"\s+", " ", joined)


def load_state(state_path: pathlib.Path) -> dict:
    """Load repeat-task state JSON, or return an empty state."""
    empty = {"version": 1, "tasks": {}}
    if not state_path.exists():
        return empty
    try:
        data = json.loads(state_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"Warning: ignoring corrupt state file {state_path}: {exc}", file=sys.stderr)
        return empty
    if not isinstance(data, dict) or not isinstance(data.get("tasks"), dict):
        print(f"Warning: resetting invalid state file {state_path}", file=sys.stderr)
        return empty
    return {"version": 1, "tasks": dict(data["tasks"])}


def save_state(state_path: pathlib.Path, state: dict) -> None:
    """Write repeat-task state JSON atomically."""
    state_path.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(state, indent=2, sort_keys=True) + "\n"
    fd, tmp_name = tempfile.mkstemp(
        prefix=".repeat-state-", suffix=".tmp", dir=str(state_path.parent)
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(payload)
        os.replace(tmp_name, state_path)
    except BaseException:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise


def get_now() -> float:
    """Return current epoch seconds, or JOURNAL_AGENT_NOW when set."""
    override = os.environ.get("JOURNAL_AGENT_NOW", "").strip()
    if override:
        return float(override)
    return time.time()


def find_section_bounds(all_lines: list[str], heading_prefix: str) -> tuple[int | None, int | None]:
    """Return (start, end) line indices for a level-2 markdown section."""
    start = None
    for idx, line in enumerate(all_lines):
        if line.startswith(heading_prefix):
            start = idx + 1
            break
    if start is None:
        return None, None
    end = len(all_lines)
    for idx in range(start, len(all_lines)):
        if all_lines[idx].startswith("## "):
            end = idx
            break
    return start, end


def collect_task_block(all_lines: list[str], idx: int, end: int) -> list[str]:
    """Return task lines starting at idx, including indented continuation lines."""
    t_end = idx + 1
    while t_end < end and re.match(r"^  +\S", all_lines[t_end]):
        t_end += 1
    return all_lines[idx:t_end]


def parse_task_header(line: str) -> tuple[str, str, str, int | None] | None:
    """Parse a task line header into (kind, marker, period_raw, period_seconds)."""
    match = TASK_LINE_RE.match(line)
    if not match:
        return None
    marker = match.group(1)
    if match.group(2) is not None:
        return "O", marker, "", None
    period_raw = (match.group(4) or "").strip()
    if not period_raw:
        return "R", marker, "", None
    period_seconds = parse_period(period_raw)
    return "R", marker, period_raw, period_seconds


def cmd_pick(journal_file: pathlib.Path, state_file: pathlib.Path) -> int:
    """Resume a task in In-Progress, or move the top due task from TODO."""
    lines = journal_file.read_text(encoding="utf-8").splitlines(keepends=True)

    inprog_start, inprog_end = find_section_bounds(lines, "## In-Progress")
    if inprog_start is not None and inprog_end is not None:
        idx = inprog_start
        while idx < inprog_end:
            block = collect_task_block(lines, idx, inprog_end)
            try:
                parsed = parse_task_header(lines[idx])
            except ValueError as exc:
                print(
                    f"Warning: skipping task on line {idx + 1} with {exc}",
                    file=sys.stderr,
                )
                idx += len(block)
                continue
            if parsed is not None:
                kind, marker, period_raw, _ = parsed
                print("RESUMED")
                print(kind)
                print(marker)
                print(period_raw)
                for offset, t_line in enumerate(block):
                    print(f"{idx + offset + 1}:{t_line.rstrip()}")
                return 0
            idx += 1

    todo_start, todo_end = find_section_bounds(lines, "## TODO")
    if todo_start is None or todo_end is None or inprog_start is None:
        return 0

    state = load_state(state_file)
    now = get_now()

    selected = None
    idx = todo_start
    while idx < todo_end:
        block = collect_task_block(lines, idx, todo_end)
        try:
            parsed = parse_task_header(lines[idx])
        except ValueError as exc:
            print(
                f"Warning: skipping task on line {idx + 1} with {exc}",
                file=sys.stderr,
            )
            idx += len(block)
            continue

        if parsed is None:
            idx += 1
            continue

        kind, marker, period_raw, period_seconds = parsed
        if kind == "R" and period_seconds is not None:
            key = task_key(block)
            entry = state["tasks"].get(key)
            if isinstance(entry, dict):
                last_run = entry.get("last_run_epoch")
                if isinstance(last_run, (int, float)):
                    elapsed = now - float(last_run)
                    if elapsed < period_seconds:
                        wait_str = format_duration(math.ceil(period_seconds - elapsed))
                        summary = key[:80]
                        print(
                            f"Skipping repeat task (next due in {wait_str}): {marker} {summary}",
                            file=sys.stderr,
                        )
                        idx += len(block)
                        continue

        selected = (idx, idx + len(block), kind, marker, period_raw)
        break

    if selected is None:
        return 0

    t_start, t_end, kind, marker, period_raw = selected
    task_lines = [line if line.endswith("\n") else line + "\n" for line in lines[t_start:t_end]]
    updated = lines[:t_start] + lines[t_end:]

    # Recompute In-Progress bounds after removing the task from TODO.
    inprog_start, inprog_end = find_section_bounds(updated, "## In-Progress")
    insert_at = inprog_start
    while insert_at < inprog_end and updated[insert_at].strip() == "":
        insert_at += 1

    prefix = ["\n"] if insert_at == inprog_start else []
    suffix = ["\n"] if insert_at < len(updated) and updated[insert_at].strip() != "" else []

    updated = updated[:insert_at] + prefix + task_lines + suffix + updated[insert_at:]
    journal_file.write_text("".join(updated), encoding="utf-8")

    print("MOVED")
    print(kind)
    print(marker)
    print(period_raw)
    for offset, t_line in enumerate(task_lines):
        print(f"{insert_at + len(prefix) + offset + 1}:{t_line.rstrip()}")
    return 0


def cmd_record(
    journal_file: pathlib.Path,
    state_file: pathlib.Path,
    run_started_epoch: str,
    agy_status: str,
    task_kind: str,
    task_period: str,
    raw_task: str,
) -> int:
    """Record a completed repeat task run in repeat-state.json."""
    if task_kind != "R" or str(agy_status) != "0":
        return 0

    clean_lines = [re.sub(r"^\d+:", "", line) for line in raw_task.splitlines()]
    target_key = task_key(clean_lines)
    if not target_key:
        return 0

    lines = journal_file.read_text(encoding="utf-8").splitlines(keepends=True)
    inprog_start, inprog_end = find_section_bounds(lines, "## In-Progress")
    if inprog_start is not None and inprog_end is not None:
        idx = inprog_start
        while idx < inprog_end:
            block = collect_task_block(lines, idx, inprog_end)
            if TASK_LINE_RE.match(lines[idx]) and task_key(block) == target_key:
                # Task is still in In-Progress, so it was not finished.
                return 0
            idx += len(block) if TASK_LINE_RE.match(lines[idx]) else 1

    started = float(run_started_epoch)
    state = load_state(state_file)
    state["tasks"][target_key] = {
        "last_run_epoch": int(started),
        "last_run_iso": datetime.fromtimestamp(started, tz=timezone.utc).isoformat(),
        "period": task_period.strip() or None,
    }
    save_state(state_file, state)
    return 0


def cmd_log(
    journal_file: pathlib.Path,
    log_file: pathlib.Path,
    run_started: str,
    run_finished: str,
    task_status: str,
    agy_status: str,
    raw_task: str,
) -> int:
    """Append a fenced execution log block under ## Journal -> ### Execution Logs."""
    raw_log = log_file.read_text(encoding="utf-8", errors="replace")
    normalized = raw_log.replace("\r\n", "\n").replace("\r", "\n")
    cleaned_log = re.sub(r"\x1b\[[0-9;?]*[ -/]*[@-~]", "", normalized).strip("\n")
    if not cleaned_log.strip():
        cleaned_log = "(no output)"

    clean_task_lines = [re.sub(r"^\d+:", "", line) for line in raw_task.splitlines()]
    clean_task = "\n".join(clean_task_lines).strip()

    header = (
        f"[{run_started} -> {run_finished}] status={task_status} exit={agy_status}\n"
        f"Task: {clean_task}\n\n"
    )
    block_content = header + cleaned_log

    runs = [len(m.group(0)) for m in re.finditer(r"`+", block_content)]
    fence = "`" * max(3, (max(runs) + 1) if runs else 3)
    fenced = (
        [f"{fence}text\n"]
        + [line + "\n" for line in block_content.splitlines()]
        + [f"{fence}\n"]
    )

    lines = journal_file.read_text(encoding="utf-8").splitlines(keepends=True)
    lines = [line if line.endswith("\n") else line + "\n" for line in lines]

    j_start = None
    for idx, line in enumerate(lines):
        if re.match(r"^## Journal(?:\s|$|\{)", line):
            j_start = idx + 1
            break

    if j_start is None:
        if lines and lines[-1].strip() != "":
            lines.append("\n")
        lines.append("## Journal\n")
        j_start = len(lines)
        j_end = len(lines)
    else:
        j_end = len(lines)
        for idx in range(j_start, len(lines)):
            if lines[idx].startswith("## "):
                j_end = idx
                break

    logs_start = None
    for idx in range(j_start, j_end):
        if re.match(r"^### Execution Logs(?:\s|$|\{)", lines[idx]):
            logs_start = idx + 1
            break

    if logs_start is not None:
        insert_at = j_end
        for idx in range(logs_start, j_end):
            if lines[idx].startswith("### ") or lines[idx].startswith("## "):
                insert_at = idx
                break
        while insert_at > logs_start and lines[insert_at - 1].strip() == "":
            del lines[insert_at - 1]
            insert_at -= 1
        prefix = ["\n"]
        suffix = ["\n"] if insert_at < len(lines) and lines[insert_at].strip() != "" else []
        lines = lines[:insert_at] + prefix + fenced + suffix + lines[insert_at:]
    else:
        insert_at = j_end
        while insert_at > j_start and lines[insert_at - 1].strip() == "":
            del lines[insert_at - 1]
            insert_at -= 1
        prefix = ["\n"]
        suffix = ["\n"] if insert_at < len(lines) and lines[insert_at].strip() != "" else []
        section = ["### Execution Logs\n", "\n"] + fenced
        lines = lines[:insert_at] + prefix + section + suffix + lines[insert_at:]

    journal_file.write_text("".join(lines), encoding="utf-8")
    return 0


def cmd_remind(
    reminders_file: pathlib.Path,
    message: str,
    timestamp_iso: str = "",
) -> int:
    """Append an active reminder line under ## Active in reminders.md."""
    clean_message = re.sub(r"\s+", " ", message).strip()
    if not clean_message:
        print("Reminder message must not be empty.", file=sys.stderr)
        return 2

    ts = timestamp_iso.strip()
    if not ts:
        ts = datetime.fromtimestamp(get_now(), tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    entry = f"- [ ] {ts} | {clean_message}\n"

    if reminders_file.exists():
        raw = reminders_file.read_text(encoding="utf-8")
        lines = raw.splitlines(keepends=True) if raw.strip() else []
    else:
        lines = []

    if not lines:
        lines = DEFAULT_REMINDERS_HEADER.splitlines(keepends=True)

    lines = [line if line.endswith("\n") else line + "\n" for line in lines]

    active_start, active_end = find_section_bounds(lines, "## Active")
    if active_start is None or active_end is None:
        if lines and lines[-1].strip() != "":
            lines.append("\n")
        lines.extend(["## Active\n", "\n", entry])
    else:
        insert_at = active_end
        while insert_at > active_start and lines[insert_at - 1].strip() == "":
            insert_at -= 1
        prefix = ["\n"] if insert_at == active_start else []
        suffix = ["\n"] if active_end < len(lines) and lines[active_end].strip() != "" else []
        if insert_at < active_end:
            lines = lines[:insert_at] + prefix + [entry] + suffix + lines[active_end:]
        else:
            lines = lines[:insert_at] + prefix + [entry] + suffix + lines[insert_at:]

    reminders_file.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        prefix=".reminders-", suffix=".tmp", dir=str(reminders_file.parent)
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write("".join(lines))
        os.replace(tmp_name, reminders_file)
    except BaseException:
        if os.path.exists(tmp_name):
            os.unlink(tmp_name)
        raise

    print(entry.rstrip("\n"))
    return 0


def main(argv: list[str]) -> int:
    """Dispatch pick, record, log, or remind subcommands."""
    if len(argv) < 2:
        print("Usage: journal_tasks.py <pick|record|log|remind> ...", file=sys.stderr)
        return 2

    cmd = argv[1]
    if cmd == "pick" and len(argv) == 4:
        return cmd_pick(pathlib.Path(argv[2]), pathlib.Path(argv[3]))
    if cmd == "record" and len(argv) == 9:
        return cmd_record(
            pathlib.Path(argv[2]),
            pathlib.Path(argv[3]),
            argv[4],
            argv[5],
            argv[6],
            argv[7],
            argv[8],
        )
    if cmd == "log" and len(argv) == 9:
        return cmd_log(
            pathlib.Path(argv[2]),
            pathlib.Path(argv[3]),
            argv[4],
            argv[5],
            argv[6],
            argv[7],
            argv[8],
        )
    if cmd == "remind" and len(argv) in (4, 5):
        ts = argv[4] if len(argv) == 5 else ""
        return cmd_remind(pathlib.Path(argv[2]), argv[3], ts)

    print(f"Invalid command or argument count: {argv[1:]}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
