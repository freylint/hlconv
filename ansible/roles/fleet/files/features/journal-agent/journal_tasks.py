"""Manage journal-agent task selection, repeat periods, and run logs."""

from datetime import datetime, timezone
import json
import math
import os
import pathlib
import re
import subprocess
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

# Match `AI - <task>` with optional trailing `AI R [period]`, `AI X`, or `AI D`.
TASK_PREFIX_RE = re.compile(r"^AI - (.+?)\s*$")
TRAILING_DONE_OR_DISABLED_RE = re.compile(r"^(.+?)\s+AI\s+([XD])$")
TRAILING_REPEAT_RE = re.compile(
    r"^(.+?)\s+AI\s+R(?:\s+((?:\d+[smhdwSMHDW](?:\s+\d+[smhdwSMHDW])*|\S+)))?$"
)
PERIOD_TOKEN_RE = re.compile(r"(\d+)([smhdw])", re.IGNORECASE)

SUMMARY_START_MARKER = "<<<IMPLEMENTATION_SUMMARY>>>"
SUMMARY_END_MARKER = "<<<END_IMPLEMENTATION_SUMMARY>>>"
FENCE_OPEN_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
FENCE_CLOSE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})[ \t]*$")
ANSI_ESCAPE_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
FILE_LINK_RE = re.compile(r"\[([^\]]+)\]\(file://[^)]+\)")
HEADING_RE = re.compile(r"^(#{1,6})\s+(.+?)\s*$")
IDLE_LINE_RE = re.compile(
    r"^root agent idle;\s*waiting for \d+ background task\(s\) to finish\.?$",
    re.IGNORECASE,
)
PROGRESS_LINE_PATTERNS = (
    re.compile(r"^Waiting \d+ seconds\b", re.IGNORECASE),
    re.compile(r"^I am (?:now )?waiting for\b", re.IGNORECASE),
    re.compile(r"^Running .+ in the background\b", re.IGNORECASE),
    re.compile(r"^GitHub Actions run .+ is (?:in_progress|queued)\b", re.IGNORECASE),
    re.compile(r"Waiting for .+ to finish\.$", re.IGNORECASE),
    re.compile(r"I will continue as soon as it finishes\.$", re.IGNORECASE),
    re.compile(r"Next, I will .+\.$", re.IGNORECASE),
)
IMPL_HEADING_KEYWORDS = (
    "what changed",
    "what i did",
    "what i found",
    "what i checked",
    "summary",
    "implementation",
    "changes",
    "blocked",
    "error",
    "result",
)
SKIP_HEADING_KEYWORDS = (
    "checks",
    "check",
    "commits",
    "commit",
    "git",
    "skipped",
    "unchecked",
    "journal and commits",
)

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


def strip_task_markers(line: str) -> str:
    """Strip leading `AI - ` and trailing `AI R [period]`, `AI X`, or `AI D`."""
    stripped = line.strip()
    match = TASK_PREFIX_RE.match(stripped)
    if not match:
        return stripped
    body = match.group(1).strip()
    done_match = TRAILING_DONE_OR_DISABLED_RE.match(body)
    if done_match:
        return done_match.group(1).strip()
    repeat_match = TRAILING_REPEAT_RE.match(body)
    if repeat_match:
        return repeat_match.group(1).strip()
    return body


def task_key(task_lines: list[str]) -> str:
    """Build a stable key from task text without its AI markers."""
    if not task_lines:
        return ""
    first = strip_task_markers(task_lines[0])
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


def _fence_state_step(
    line: str, in_fence: bool, fence_char: str, fence_len: int
) -> tuple[bool, str, int, bool]:
    """Advance CommonMark fence state for one line and report if it is a delimiter."""
    stripped = line.rstrip("\r\n")
    if not in_fence:
        match = FENCE_OPEN_RE.match(stripped)
        if match:
            delim, info = match.group(1), match.group(2)
            if delim[0] == "`" and "`" in info:
                return False, "", 0, False
            return True, delim[0], len(delim), True
        return False, "", 0, False

    match = FENCE_CLOSE_RE.match(stripped)
    if match and match.group(1)[0] == fence_char and len(match.group(1)) >= fence_len:
        return False, "", 0, True
    return True, fence_char, fence_len, False


def find_section_bounds(all_lines: list[str], heading_prefix: str) -> tuple[int | None, int | None]:
    """Return (start, end) line indices for a level-2 markdown section."""
    start = None
    in_fence, fence_char, fence_len = False, "", 0
    for idx, line in enumerate(all_lines):
        was_in_fence = in_fence
        in_fence, fence_char, fence_len, is_delim = _fence_state_step(
            line, in_fence, fence_char, fence_len
        )
        if was_in_fence or is_delim:
            continue
        if start is None:
            if line.startswith(heading_prefix):
                start = idx + 1
        elif line.startswith("## "):
            return start, idx
    if start is None:
        return None, None
    return start, len(all_lines)


def collect_task_block(all_lines: list[str], idx: int, end: int) -> list[str]:
    """Return task lines starting at idx, including indented continuation lines."""
    t_end = idx + 1
    while t_end < end and re.match(r"^  +\S", all_lines[t_end]):
        t_end += 1
    return all_lines[idx:t_end]


def parse_task_header(line: str) -> tuple[str, str, str, int | None] | None:
    """Parse a task line header into (kind, marker, period_raw, period_seconds)."""
    match = TASK_PREFIX_RE.match(line.rstrip("\r\n"))
    if not match:
        return None
    body = match.group(1).strip()
    if TRAILING_DONE_OR_DISABLED_RE.match(body):
        return None
    repeat_match = TRAILING_REPEAT_RE.match(body)
    if repeat_match:
        period_raw = (repeat_match.group(2) or "").strip()
        if not period_raw:
            return "R", "AI R", "", None
        period_seconds = parse_period(period_raw)
        return "R", f"AI R {period_raw}", period_raw, period_seconds
    return "O", "AI -", "", None


def is_actionable_task_line(line: str) -> bool:
    """Return True when line is an open or repeating AI task."""
    try:
        return parse_task_header(line) is not None
    except ValueError:
        return False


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
            if is_actionable_task_line(lines[idx]) and task_key(block) == target_key:
                # Task is still in In-Progress, so it was not finished.
                return 0
            idx += len(block) if is_actionable_task_line(lines[idx]) else 1

    started = float(run_started_epoch)
    state = load_state(state_file)
    state["tasks"][target_key] = {
        "last_run_epoch": int(started),
        "last_run_iso": datetime.fromtimestamp(started, tz=timezone.utc).isoformat(),
        "period": task_period.strip() or None,
    }
    save_state(state_file, state)
    return 0


def clean_raw_output(raw_text: str) -> str:
    """Normalize line endings and strip ANSI escape sequences."""
    normalized = raw_text.replace("\r\n", "\n").replace("\r", "\n")
    return ANSI_ESCAPE_RE.sub("", normalized).strip("\n")


def simplify_markdown_links(text: str) -> str:
    """Replace local file:// markdown links with their link text."""
    return FILE_LINK_RE.sub(r"\1", text)


def _collapse_and_cap(lines: list[str], max_lines: int, max_chars: int) -> str:
    """Collapse extra blank lines and cap output by lines and characters."""
    collapsed: list[str] = []
    blank_run = 0
    for line in lines:
        if line.strip() == "":
            blank_run += 1
            if blank_run == 1 and collapsed:
                collapsed.append("")
        else:
            blank_run = 0
            collapsed.append(line.rstrip())

    while collapsed and collapsed[-1] == "":
        collapsed.pop()

    if not collapsed:
        return ""

    clipped = False
    if len(collapsed) > max_lines:
        collapsed = collapsed[:max_lines]
        clipped = True

    text = "\n".join(collapsed)
    if len(text) > max_chars:
        text = text[:max_chars].rstrip()
        clipped = True

    if clipped:
        text = f"{text}\n... (truncated)"
    return text


def extract_marked_summary(cleaned_text: str) -> str | None:
    """Return the last non-empty summary between explicit summary markers."""
    pattern = re.compile(
        re.escape(SUMMARY_START_MARKER) + r"(.*?)" + re.escape(SUMMARY_END_MARKER),
        re.DOTALL,
    )
    matches = [m.group(1).strip() for m in pattern.finditer(cleaned_text)]
    non_empty = [m for m in matches if m]
    if not non_empty:
        return None

    out_lines: list[str] = []
    for raw_line in non_empty[-1].splitlines():
        if IDLE_LINE_RE.match(raw_line.strip()):
            continue
        line = simplify_markdown_links(raw_line)
        line = re.sub(r"^#{1,6}\s+", "", line)
        out_lines.append(line)

    result = _collapse_and_cap(out_lines, max_lines=40, max_chars=3000)
    return result or None


def _is_progress_line(line: str) -> bool:
    """Return True for transient wait/polling status lines."""
    stripped = line.strip()
    if not stripped:
        return False
    return any(pat.search(stripped) for pat in PROGRESS_LINE_PATTERNS)


def _strip_fenced_blocks(lines: list[str]) -> list[str]:
    """Remove fenced code blocks, falling back to non-delimiter lines if empty."""
    kept: list[str] = []
    fallback: list[str] = []
    in_fence, fence_char, fence_len = False, "", 0
    for line in lines:
        was_in_fence = in_fence
        in_fence, fence_char, fence_len, is_delim = _fence_state_step(
            line, in_fence, fence_char, fence_len
        )
        if not is_delim:
            fallback.append(line)
        if not was_in_fence and not is_delim:
            kept.append(line)
    if any(item.strip() for item in kept):
        return kept
    return fallback


def _match_heading_keywords(heading: str, keywords: tuple[str, ...]) -> bool:
    """Match whole words or phrases against a lowercased heading."""
    lower = heading.lower()
    return any(re.search(rf"\b{re.escape(kw)}\b", lower) for kw in keywords)


def extract_fallback_summary(cleaned_text: str) -> str:
    """Build a short summary from unmarked agy output."""
    non_idle = [
        line for line in cleaned_text.splitlines() if not IDLE_LINE_RE.match(line.strip())
    ]
    lines = _strip_fenced_blocks(non_idle)

    intro: list[str] = []
    sections: list[tuple[str, list[str]]] = []
    current_heading: str | None = None
    current_body: list[str] = []

    for line in lines:
        h_match = HEADING_RE.match(line)
        if h_match:
            if current_heading is not None:
                sections.append((current_heading, current_body))
            current_heading = h_match.group(2).strip()
            current_body = []
        elif current_heading is None:
            intro.append(line)
        else:
            current_body.append(line)
    if current_heading is not None:
        sections.append((current_heading, current_body))

    impl_sections = [
        (h, body) for h, body in sections if _match_heading_keywords(h, IMPL_HEADING_KEYWORDS)
    ]
    if impl_sections:
        kept_sections = impl_sections
    else:
        kept_sections = [
            (h, body)
            for h, body in sections
            if not _match_heading_keywords(h, SKIP_HEADING_KEYWORDS)
        ]

    non_progress_intro = [line for line in intro if not _is_progress_line(line)]
    has_section_content = any(
        line.strip() for _, body in kept_sections for line in body
    )
    if any(line.strip() for line in non_progress_intro) or has_section_content:
        final_intro = non_progress_intro
    else:
        final_intro = intro
        if not kept_sections and sections:
            kept_sections = sections

    out_lines: list[str] = [simplify_markdown_links(line) for line in final_intro]
    for heading, body in kept_sections:
        body_clean = [simplify_markdown_links(line) for line in body]
        if any(line.strip() for line in body_clean):
            if out_lines and out_lines[-1].strip() != "":
                out_lines.append("")
            out_lines.append(f"{simplify_markdown_links(heading)}:")
            out_lines.extend(body_clean)

    result = _collapse_and_cap(out_lines, max_lines=25, max_chars=2000)
    return result or "(no summary output)"


def summarize_log(raw_log: str) -> str:
    """Summarize raw agy output into a concise implementation summary."""
    cleaned = clean_raw_output(raw_log)
    if not cleaned.strip():
        return "(no output)"
    marked = extract_marked_summary(cleaned)
    if marked is not None:
        return marked
    return extract_fallback_summary(cleaned)


def _run_git(cwd: pathlib.Path, args: list[str]) -> str | None:
    """Run git in cwd and return stdout on success, or None on error."""
    try:
        proc = subprocess.run(
            ["git", "-C", str(cwd), *args],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError:
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout


def _format_capped_list(items: list[str], limit: int) -> list[str]:
    """Indent up to limit items and append an overflow count if needed."""
    lines = [f"  {item}" for item in items[:limit]]
    if len(items) > limit:
        lines.append(f"  ... and {len(items) - limit} more")
    return lines


def _porcelain_excludes(line: str, sub_rel: str | None) -> bool:
    """Return True when a git status --porcelain line refers to sub_rel."""
    if not sub_rel or len(line) < 4:
        return False
    path_part = line[3:].strip()
    if " -> " in path_part:
        path_part = path_part.split(" -> ", 1)[1].strip()
    return path_part == sub_rel or path_part.startswith(sub_rel + "/")


def _collect_repo_changes(
    label: str,
    repo_dir: pathlib.Path,
    head_before: str,
    exclude_rel: str | None = None,
) -> list[str]:
    """Collect commit, changed-file, and uncommitted-file lines for one repo."""
    if not repo_dir.is_dir():
        return []
    head_now = (_run_git(repo_dir, ["rev-parse", "HEAD"]) or "").strip()
    lines: list[str] = []

    before = head_before.strip()
    if (
        before
        and head_now
        and before != head_now
        and _run_git(repo_dir, ["rev-parse", "--verify", f"{before}^{{commit}}"]) is not None
    ):
        log_out = _run_git(
            repo_dir, ["log", "--no-merges", "--format=%h %s", f"{before}..HEAD"]
        )
        commits = [line.strip() for line in (log_out or "").splitlines() if line.strip()]
        if commits:
            lines.append(f"- {label} commits ({len(commits)}):")
            lines.extend(_format_capped_list(commits, 10))

        diff_out = _run_git(repo_dir, ["diff", "--name-status", f"{before}..HEAD"])
        files: list[str] = []
        for raw in (diff_out or "").splitlines():
            if not raw.strip():
                continue
            parts = raw.split("\t")
            if exclude_rel and any(
                p == exclude_rel or p.startswith(exclude_rel + "/") for p in parts[1:]
            ):
                continue
            files.append(" ".join(parts))
        if files:
            lines.append(f"- {label} files ({len(files)}):")
            lines.extend(_format_capped_list(files, 20))

    if exclude_rel is not None or label == "Repo":
        status_out = _run_git(repo_dir, ["status", "--porcelain"])
        uncommitted = [
            line.rstrip()
            for line in (status_out or "").splitlines()
            if line.strip() and not _porcelain_excludes(line, exclude_rel)
        ]
        if uncommitted:
            lines.append(f"- Uncommitted files ({len(uncommitted)}):")
            lines.extend(_format_capped_list(uncommitted, 20))

    return lines


def collect_git_changes(
    repo_dir: pathlib.Path | None,
    repo_head_before: str,
    journal_dir: pathlib.Path | None,
    journal_head_before: str,
) -> list[str]:
    """Summarize git commits, changed files, and uncommitted files from this run."""
    if repo_dir is None and journal_dir is None:
        return []

    sub_rel: str | None = None
    if repo_dir is not None and journal_dir is not None:
        try:
            rel = journal_dir.resolve().relative_to(repo_dir.resolve()).as_posix()
            if rel and rel != ".":
                sub_rel = rel
        except ValueError:
            sub_rel = None

    lines: list[str] = []
    if repo_dir is not None:
        lines.extend(
            _collect_repo_changes("Repo", repo_dir, repo_head_before, exclude_rel=sub_rel)
        )
    if journal_dir is not None:
        lines.extend(
            _collect_repo_changes("Journal", journal_dir, journal_head_before)
        )

    return lines or ["- None"]


def cmd_log(
    journal_file: pathlib.Path,
    log_file: pathlib.Path,
    run_started: str,
    run_finished: str,
    task_status: str,
    agy_status: str,
    raw_task: str,
    repo_dir: pathlib.Path | None = None,
    repo_head_before: str = "",
    journal_dir: pathlib.Path | None = None,
    journal_head_before: str = "",
) -> int:
    """Append a fenced implementation summary block under ## Journal -> ### Execution Logs."""
    raw_log = log_file.read_text(encoding="utf-8", errors="replace")
    summary = summarize_log(raw_log)
    change_lines = collect_git_changes(
        repo_dir, repo_head_before, journal_dir, journal_head_before
    )

    clean_task_lines = [re.sub(r"^\d+:", "", line) for line in raw_task.splitlines()]
    clean_task = "\n".join(clean_task_lines).strip()

    parts = [
        f"[{run_started} -> {run_finished}] status={task_status} exit={agy_status}\n"
        f"Task: {clean_task}",
        f"Summary:\n{summary}",
    ]
    if change_lines:
        parts.append("Changes:\n" + "\n".join(change_lines))
    block_content = "\n\n".join(parts)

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
    in_fence, fence_char, fence_len = False, "", 0
    for idx, line in enumerate(lines):
        was_in_fence = in_fence
        in_fence, fence_char, fence_len, is_delim = _fence_state_step(
            line, in_fence, fence_char, fence_len
        )
        if was_in_fence or is_delim:
            continue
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
        in_fence, fence_char, fence_len = False, "", 0
        for idx in range(j_start, len(lines)):
            was_in_fence = in_fence
            in_fence, fence_char, fence_len, is_delim = _fence_state_step(
                lines[idx], in_fence, fence_char, fence_len
            )
            if was_in_fence or is_delim:
                continue
            if lines[idx].startswith("## "):
                j_end = idx
                break

    logs_start = None
    in_fence, fence_char, fence_len = False, "", 0
    for idx in range(j_start, j_end):
        was_in_fence = in_fence
        in_fence, fence_char, fence_len, is_delim = _fence_state_step(
            lines[idx], in_fence, fence_char, fence_len
        )
        if was_in_fence or is_delim:
            continue
        if re.match(r"^### Execution Logs(?:\s|$|\{)", lines[idx]):
            logs_start = idx + 1
            break

    if logs_start is not None:
        insert_at = j_end
        in_fence, fence_char, fence_len = False, "", 0
        for idx in range(logs_start, j_end):
            was_in_fence = in_fence
            in_fence, fence_char, fence_len, is_delim = _fence_state_step(
                lines[idx], in_fence, fence_char, fence_len
            )
            if was_in_fence or is_delim:
                continue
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
    if cmd == "log" and len(argv) >= 9:
        opts = {
            "--repo-dir": "",
            "--repo-head-before": "",
            "--journal-dir": "",
            "--journal-head-before": "",
        }
        extra = argv[9:]
        idx = 0
        while idx < len(extra):
            flag = extra[idx]
            if flag not in opts or idx + 1 >= len(extra):
                print(f"Invalid log option: {extra[idx:]}", file=sys.stderr)
                return 2
            opts[flag] = extra[idx + 1]
            idx += 2
        return cmd_log(
            pathlib.Path(argv[2]),
            pathlib.Path(argv[3]),
            argv[4],
            argv[5],
            argv[6],
            argv[7],
            argv[8],
            repo_dir=pathlib.Path(opts["--repo-dir"]) if opts["--repo-dir"] else None,
            repo_head_before=opts["--repo-head-before"],
            journal_dir=pathlib.Path(opts["--journal-dir"]) if opts["--journal-dir"] else None,
            journal_head_before=opts["--journal-head-before"],
        )
    if cmd == "remind" and len(argv) in (4, 5):
        ts = argv[4] if len(argv) == 5 else ""
        return cmd_remind(pathlib.Path(argv[2]), argv[3], ts)

    print(f"Invalid command or argument count: {argv[1:]}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
