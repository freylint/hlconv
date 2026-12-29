"""Unit tests for journal_tasks.py."""

import contextlib
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import journal_tasks


SAMPLE_HEADER = """---
title: "Journal"
---

## TODO {#sec-todo}

"""


def make_journal(todo_lines: list[str], inprog_lines: list[str] | None = None, tail: str = "") -> str:
    """Build a test journal.qmd string."""
    inprog = "\n".join(inprog_lines or [])
    if inprog:
        inprog += "\n"
    todo = "\n".join(todo_lines)
    if todo:
        todo += "\n"
    return (
        SAMPLE_HEADER
        + todo
        + "\n## In-Progress {#sec-inprogress}\n\n"
        + inprog
        + "\n## Completed {#sec-complete}\n"
        + tail
    )


class ParsePeriodTests(unittest.TestCase):
    """Tests for parse_period."""

    def test_valid_units_and_compounds(self) -> None:
        self.assertEqual(journal_tasks.parse_period("30s"), 30)
        self.assertEqual(journal_tasks.parse_period("15m"), 900)
        self.assertEqual(journal_tasks.parse_period("12h"), 43200)
        self.assertEqual(journal_tasks.parse_period("1d"), 86400)
        self.assertEqual(journal_tasks.parse_period("1w"), 604800)
        self.assertEqual(journal_tasks.parse_period("1d12h"), 129600)
        self.assertEqual(journal_tasks.parse_period("1d 12h"), 129600)
        self.assertEqual(journal_tasks.parse_period("2D"), 172800)

    def test_invalid_periods(self) -> None:
        for bad in ("", "   ", "0d", "bogus", "1y", "-1d", "d1", "1d foo"):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    journal_tasks.parse_period(bad)


class PickRecordLogTests(unittest.TestCase):
    """Tests for pick, record, and log subcommands."""

    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.tmp.name)
        self.journal = self.root / "journal.qmd"
        self.state = self.root / "state" / "repeat-state.json"

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def run_cmd(self, args: list[str], now: int | None = None) -> tuple[int, str, str]:
        stdout_buf = io.StringIO()
        stderr_buf = io.StringIO()
        old_now = os.environ.get("JOURNAL_AGENT_NOW")
        try:
            if now is not None:
                os.environ["JOURNAL_AGENT_NOW"] = str(now)
            else:
                os.environ.pop("JOURNAL_AGENT_NOW", None)
            with contextlib.redirect_stdout(stdout_buf), contextlib.redirect_stderr(stderr_buf):
                rc = journal_tasks.main(["journal_tasks.py", *args])
        finally:
            if old_now is None:
                os.environ.pop("JOURNAL_AGENT_NOW", None)
            else:
                os.environ["JOURNAL_AGENT_NOW"] = old_now
        return rc, stdout_buf.getvalue(), stderr_buf.getvalue()

    def test_plain_o_and_r_unchanged(self) -> None:
        self.journal.write_text(
            make_journal(["AI - One-shot task", "AI - Repeat task AI R"]),
            encoding="utf-8",
        )
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "O", "AI -", ""])
        self.assertTrue(lines[4].endswith("AI - One-shot task"))

    def test_repeat_with_period_runs_when_never_recorded(self) -> None:
        self.journal.write_text(make_journal(["AI - Daily check AI R 1d"]), encoding="utf-8")
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "R", "AI R 1d", "1d"])
        self.assertTrue(lines[4].endswith("AI - Daily check AI R 1d"))

    def test_skips_not_due_repeat_and_picks_next_task(self) -> None:
        self.journal.write_text(
            make_journal(["AI - Daily check AI R 1d", "AI - Next task"]),
            encoding="utf-8",
        )
        key = journal_tasks.task_key(["AI - Daily check AI R 1d"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000 + 3600)
        self.assertEqual(rc, 0)
        self.assertIn("Skipping repeat task (next due in 23h):", err)
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "O", "AI -", ""])
        self.assertTrue(lines[4].endswith("AI - Next task"))
        content = self.journal.read_text(encoding="utf-8")
        self.assertIn("AI - Daily check AI R 1d", content.split("## In-Progress")[0])

    def test_only_not_due_repeat_leaves_journal_untouched(self) -> None:
        original = make_journal(["AI - Daily check AI R 1d"])
        self.journal.write_text(original, encoding="utf-8")
        key = journal_tasks.task_key(["AI - Daily check AI R 1d"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000 + 86399)
        self.assertEqual(rc, 0)
        self.assertEqual(out, "")
        self.assertIn("Skipping repeat task (next due in 1s):", err)
        self.assertEqual(self.journal.read_text(encoding="utf-8"), original)

    def test_due_at_exact_period_boundary(self) -> None:
        self.journal.write_text(make_journal(["AI - Daily check AI R 1d"]), encoding="utf-8")
        key = journal_tasks.task_key(["AI - Daily check AI R 1d"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000 + 86400)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(out.splitlines()[:4], ["MOVED", "R", "AI R 1d", "1d"])

    def test_in_progress_repeat_always_resumed(self) -> None:
        self.journal.write_text(
            make_journal(["AI - Later"], ["AI - Daily check AI R 1d"]),
            encoding="utf-8",
        )
        key = journal_tasks.task_key(["AI - Daily check AI R 1d"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1005)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(out.splitlines()[:4], ["RESUMED", "R", "AI R 1d", "1d"])

    def test_invalid_period_warns_and_does_not_block_below(self) -> None:
        self.journal.write_text(
            make_journal(["AI - Bad period AI R bogus", "AI - Good task"]),
            encoding="utf-8",
        )
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertIn("Warning: skipping task on line", err)
        self.assertEqual(out.splitlines()[:4], ["MOVED", "O", "AI -", ""])

    def test_skips_done_disabled_and_old_bracket_tasks(self) -> None:
        self.journal.write_text(
            make_journal(
                [
                    "AI - Done item AI X",
                    "AI - Paused item AI D",
                    "- [AI:O] Legacy open",
                    "- [AI:R] Legacy repeat",
                    "- [AI:R 1d] Legacy daily",
                    "AI - Active item",
                ]
            ),
            encoding="utf-8",
        )
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "O", "AI -", ""])
        self.assertTrue(lines[4].endswith("AI - Active item"))

    def test_compound_periods_with_and_without_spaces(self) -> None:
        for marker in ("1d12h", "1d 12h"):
            with self.subTest(marker=marker):
                self.journal.write_text(
                    make_journal([f"AI - Check logs AI R {marker}"]),
                    encoding="utf-8",
                )
                rc, out, err = self.run_cmd(
                    ["pick", str(self.journal), str(self.state)], now=1000
                )
                self.assertEqual(rc, 0)
                self.assertEqual(err, "")
                self.assertEqual(
                    out.splitlines()[:4], ["MOVED", "R", f"AI R {marker}", marker]
                )
                self.assertEqual(
                    journal_tasks.task_key([f"AI - Check logs AI R {marker}"]),
                    "Check logs",
                )

    def test_task_text_with_inline_ai_tokens(self) -> None:
        self.journal.write_text(
            make_journal(["AI - Move AI X tasks under Today. AI R"]),
            encoding="utf-8",
        )
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(out.splitlines()[:4], ["MOVED", "R", "AI R", ""])
        self.assertEqual(
            journal_tasks.task_key(["AI - Move AI X tasks under Today. AI R"]),
            "Move AI X tasks under Today.",
        )

        self.journal.write_text(
            make_journal(["AI - Move AI X tasks under Today."]),
            encoding="utf-8",
        )
        rc2, out2, err2 = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc2, 0)
        self.assertEqual(err2, "")
        self.assertEqual(out2.splitlines()[:4], ["MOVED", "O", "AI -", ""])
        self.assertEqual(
            journal_tasks.task_key(["AI - Move AI X tasks under Today."]),
            "Move AI X tasks under Today.",
        )

    def test_multiline_task_and_period_added_later(self) -> None:
        self.journal.write_text(
            make_journal(["AI - Multi-line task AI R\n  with details"]),
            encoding="utf-8",
        )
        rc, out, _ = self.run_cmd(["pick", str(self.journal), str(self.state)], now=5000)
        self.assertEqual(rc, 0)
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "R", "AI R", ""])
        raw_task = "\n".join(lines[4:])
        self.assertIn("  with details", raw_task)

        # Simulate agent moving task back to TODO.
        self.journal.write_text(
            make_journal(["AI - Multi-line task AI R 1d\n  with details"]),
            encoding="utf-8",
        )
        rc, _, _ = self.run_cmd(
            ["record", str(self.journal), str(self.state), "5000", "0", "R", "", raw_task]
        )
        self.assertEqual(rc, 0)

        # Now with period 1d added, it should reuse the recorded epoch and skip at +1h.
        rc, out2, err2 = self.run_cmd(["pick", str(self.journal), str(self.state)], now=5000 + 3600)
        self.assertEqual(rc, 0)
        self.assertEqual(out2, "")
        self.assertIn("Skipping repeat task (next due in 23h):", err2)

    def test_record_guards(self) -> None:
        raw_task = "10:AI - Check things AI R 1d"
        # Non-zero exit does not record.
        self.journal.write_text(make_journal(["AI - Check things AI R 1d"]), encoding="utf-8")
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "1", "R", "1d", raw_task])
        self.assertFalse(self.state.exists())

        # Kind O does not record.
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "0", "O", "", "10:AI - One"])
        self.assertFalse(self.state.exists())

        # Still in In-Progress does not record.
        self.journal.write_text(make_journal([], ["AI - Check things AI R 1d"]), encoding="utf-8")
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "0", "R", "1d", raw_task])
        self.assertFalse(self.state.exists())

        # Moved out of In-Progress with exit 0 records.
        self.journal.write_text(make_journal(["AI - Check things AI R 1d"]), encoding="utf-8")
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "0", "R", "1d", raw_task])
        data = json.loads(self.state.read_text(encoding="utf-8"))
        self.assertEqual(data["tasks"]["Check things"]["last_run_epoch"], 2000)
        self.assertEqual(data["tasks"]["Check things"]["period"], "1d")

    def test_log_appends_execution_log(self) -> None:
        self.journal.write_text(make_journal([], [], "\n## Journal\n"), encoding="utf-8")
        log_file = self.root / "agy.log"
        log_file.write_text("Done.\n", encoding="utf-8")
        rc, _, _ = self.run_cmd(
            [
                "log",
                str(self.journal),
                str(log_file),
                "2026-12-27 12:00:00 EST",
                "2026-12-27 12:01:00 EST",
                "MOVED",
                "0",
                "10:AI - Check things AI R 1d",
            ]
        )
        self.assertEqual(rc, 0)
        content = self.journal.read_text(encoding="utf-8")
        self.assertIn("### Execution Logs", content)
        self.assertIn("Task: AI - Check things AI R 1d", content)
        self.assertIn("Summary:\nDone.", content)

    def test_log_extracts_marked_summary_and_cleans_noise(self) -> None:
        self.journal.write_text(make_journal([], [], "\n## Journal\n"), encoding="utf-8")
        log_file = self.root / "agy.log"
        log_file.write_text(
            "\x1b[32mroot agent idle; waiting for 1 background task(s) to finish\x1b[0m\n"
            "Waiting 20 seconds for checks.\n"
            "<<<IMPLEMENTATION_SUMMARY>>>\n"
            "<<<END_IMPLEMENTATION_SUMMARY>>>\n"
            "<<<IMPLEMENTATION_SUMMARY>>>\n"
            "## What changed\n"
            "root agent idle; waiting for 2 background task(s) to finish\n"
            "- Updated [journal_tasks.py](file:///tmp/repo/journal_tasks.py#L10).\n"
            "- Ran unit tests (`5 of 5 passed`).\n"
            "<<<END_IMPLEMENTATION_SUMMARY>>>\n",
            encoding="utf-8",
        )
        rc, _, _ = self.run_cmd(
            [
                "log",
                str(self.journal),
                str(log_file),
                "2026-12-28 10:00:00 EST",
                "2026-12-28 10:01:00 EST",
                "MOVED",
                "0",
                "10:AI - Improve logs",
            ]
        )
        self.assertEqual(rc, 0)
        content = self.journal.read_text(encoding="utf-8")
        self.assertIn("Summary:\nWhat changed\n- Updated journal_tasks.py.\n- Ran unit tests (`5 of 5 passed`).", content)
        self.assertNotIn("root agent idle", content)
        self.assertNotIn("Waiting 20 seconds", content)
        self.assertNotIn("file://", content)

    def test_log_fallback_summary_filters_chatter_and_checks(self) -> None:
        self.journal.write_text(make_journal([], [], "\n## Journal\n"), encoding="utf-8")
        log_file = self.root / "agy.log"
        log_file.write_text(
            "root agent idle; waiting for 1 background task(s) to finish\n"
            "Waiting 30 seconds for build to finish.\n"
            "I am now waiting for `cicd.yml` to finish.\n"
            "I updated [home.nix](file:///repo/home.nix) to pass git flags.\n"
            "\n"
            "### What changed\n"
            "- Added summary extraction in [journal_tasks.py](file:///repo/journal_tasks.py).\n"
            "\n"
            "### Checks\n"
            "- Ran `unittest`:\n"
            "```text\n"
            "OK\n"
            "```\n"
            "\n"
            "### Skipped\n"
            "- Skipped device install.\n",
            encoding="utf-8",
        )
        rc, _, _ = self.run_cmd(
            [
                "log",
                str(self.journal),
                str(log_file),
                "2026-12-28 10:00:00 EST",
                "2026-12-28 10:01:00 EST",
                "MOVED",
                "0",
                "10:AI - Improve logs",
            ]
        )
        self.assertEqual(rc, 0)
        content = self.journal.read_text(encoding="utf-8")
        self.assertIn("I updated home.nix to pass git flags.", content)
        self.assertIn("What changed:\n- Added summary extraction in journal_tasks.py.", content)
        self.assertNotIn("root agent idle", content)
        self.assertNotIn("Waiting 30 seconds", content)
        self.assertNotIn("I am now waiting", content)
        self.assertNotIn("Checks:", content)
        self.assertNotIn("Skipped device install", content)
        self.assertNotIn("file://", content)

    def test_log_fallback_keeps_wait_line_when_only_output(self) -> None:
        summary = journal_tasks.summarize_log(
            "root agent idle; waiting for 1 background task(s) to finish\n"
            "I am waiting for `install.sh` to finish.\n"
        )
        self.assertEqual(summary, "I am waiting for `install.sh` to finish.")

    def test_log_empty_output(self) -> None:
        self.assertEqual(journal_tasks.summarize_log("   \n\x1b[0m\n"), "(no output)")

    def test_log_truncates_long_summary(self) -> None:
        lines = [f"- Item {i}" for i in range(60)]
        raw = "<<<IMPLEMENTATION_SUMMARY>>>\n" + "\n".join(lines) + "\n<<<END_IMPLEMENTATION_SUMMARY>>>\n"
        summary = journal_tasks.summarize_log(raw)
        self.assertTrue(summary.endswith("... (truncated)"))
        self.assertIn("- Item 0", summary)
        self.assertNotIn("- Item 59", summary)

    def test_log_collects_git_changes_and_excludes_submodule(self) -> None:
        repo_dir = self.root / "repo"
        journal_dir = repo_dir / "journal"
        repo_dir.mkdir()
        journal_dir.mkdir()

        def git(cwd: pathlib.Path, *args: str) -> str:
            proc = subprocess.run(
                ["git", "-C", str(cwd), *args],
                capture_output=True,
                text=True,
                check=True,
            )
            return proc.stdout.strip()

        for d in (repo_dir, journal_dir):
            git(d, "init")
            git(d, "config", "user.name", "Test")
            git(d, "config", "user.email", "test@example.com")

        (journal_dir / "journal.qmd").write_text(make_journal([], [], "\n## Journal\n"), encoding="utf-8")
        git(journal_dir, "add", "journal.qmd")
        git(journal_dir, "commit", "-m", "Init journal")
        journal_before = git(journal_dir, "rev-parse", "HEAD")

        (repo_dir / "app.py").write_text("print('v1')\n", encoding="utf-8")
        git(repo_dir, "add", "app.py")
        git(repo_dir, "commit", "-m", "Init repo")
        repo_before = git(repo_dir, "rev-parse", "HEAD")

        # No changes yet -> - None.
        self.assertEqual(
            journal_tasks.collect_git_changes(repo_dir, repo_before, journal_dir, journal_before),
            ["- None"],
        )

        # Make a repo commit, an uncommitted file, and a journal commit.
        (repo_dir / "app.py").write_text("print('v2')\n", encoding="utf-8")
        git(repo_dir, "add", "app.py")
        git(repo_dir, "commit", "-m", "Update app")
        (repo_dir / "notes.txt").write_text("draft\n", encoding="utf-8")
        (journal_dir / "extra.txt").write_text("note\n", encoding="utf-8")
        git(journal_dir, "add", "extra.txt")
        git(journal_dir, "commit", "-m", "Add note")

        log_file = self.root / "agy.log"
        log_file.write_text("<<<IMPLEMENTATION_SUMMARY>>>\n- Updated app.py\n<<<END_IMPLEMENTATION_SUMMARY>>>\n", encoding="utf-8")

        rc, _, _ = self.run_cmd(
            [
                "log",
                str(journal_dir / "journal.qmd"),
                str(log_file),
                "2026-12-28 10:00:00 EST",
                "2026-12-28 10:01:00 EST",
                "MOVED",
                "0",
                "10:AI - Update app",
                "--repo-dir",
                str(repo_dir),
                "--repo-head-before",
                repo_before,
                "--journal-dir",
                str(journal_dir),
                "--journal-head-before",
                journal_before,
            ]
        )
        self.assertEqual(rc, 0)
        content = (journal_dir / "journal.qmd").read_text(encoding="utf-8")
        self.assertIn("Changes:\n- Repo commits (1):\n", content)
        self.assertIn("Update app", content)
        self.assertIn("M app.py", content)
        self.assertIn("- Uncommitted files (1):\n  ?? notes.txt", content)
        self.assertIn("- Journal commits (1):", content)
        self.assertIn("A extra.txt", content)
        self.assertNotIn("?? journal/", content)

    def test_log_ignores_headings_inside_fenced_blocks(self) -> None:
        initial = make_journal(
            [],
            [],
            "\n## Journal\n\n### Execution Logs\n\n"
            "````text\n"
            "[old run]\n"
            "### What changed\n"
            "## Fake heading\n"
            "````\n",
        )
        self.journal.write_text(initial, encoding="utf-8")
        log_file = self.root / "agy.log"
        log_file.write_text("<<<IMPLEMENTATION_SUMMARY>>>\n- Second run.\n<<<END_IMPLEMENTATION_SUMMARY>>>\n", encoding="utf-8")
        rc, _, _ = self.run_cmd(
            [
                "log",
                str(self.journal),
                str(log_file),
                "2026-12-28 10:05:00 EST",
                "2026-12-28 10:06:00 EST",
                "MOVED",
                "0",
                "10:AI - Next task",
            ]
        )
        self.assertEqual(rc, 0)
        content = self.journal.read_text(encoding="utf-8")
        first_close = content.index("\n````\n")
        second_open = content.index("\n```text\n")
        self.assertLess(first_close, second_open)

    def test_find_section_bounds_ignores_fenced_headings(self) -> None:
        lines = [
            "## TODO\n",
            "```markdown\n",
            "## In-Progress\n",
            "```\n",
            "AI - Real todo\n",
            "## In-Progress\n",
        ]
        start, end = journal_tasks.find_section_bounds(lines, "## TODO")
        self.assertEqual((start, end), (1, 5))

    def test_log_rejects_invalid_option(self) -> None:
        self.journal.write_text(make_journal([], [], "\n## Journal\n"), encoding="utf-8")
        log_file = self.root / "agy.log"
        log_file.write_text("Done.\n", encoding="utf-8")
        rc, _, err = self.run_cmd(
            [
                "log",
                str(self.journal),
                str(log_file),
                "2026-12-28 10:00:00 EST",
                "2026-12-28 10:01:00 EST",
                "MOVED",
                "0",
                "10:AI - Task",
                "--unknown-flag",
                "val",
            ]
        )
        self.assertEqual(rc, 2)
        self.assertIn("Invalid log option", err)

    def test_remind_creates_and_appends_reminders(self) -> None:
        reminders = self.root / "reminders.md"
        rc, out, err = self.run_cmd(
            ["remind", str(reminders), "Schedule appointments"],
            now=1766850000,
        )
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(out.strip(), "- [ ] 2025-12-27T15:40:00Z | Schedule appointments")
        text = reminders.read_text(encoding="utf-8")
        self.assertIn("## Active\n\n- [ ] 2025-12-27T15:40:00Z | Schedule appointments\n", text)

        rc2, out2, _ = self.run_cmd(
            ["remind", str(reminders), "Call dentist", "2026-12-27T18:00:00Z"]
        )
        self.assertEqual(rc2, 0)
        self.assertEqual(out2.strip(), "- [ ] 2026-12-27T18:00:00Z | Call dentist")
        text2 = reminders.read_text(encoding="utf-8")
        self.assertIn(
            "- [ ] 2025-12-27T15:40:00Z | Schedule appointments\n- [ ] 2026-12-27T18:00:00Z | Call dentist\n",
            text2,
        )

    def test_remind_inserts_before_following_section(self) -> None:
        reminders = self.root / "reminders.md"
        reminders.write_text(
            "# Reminders\n\n## Active\n\n- [ ] 2026-12-27T10:00:00Z | First\n\n## Completed\n\n- [x] Old\n",
            encoding="utf-8",
        )
        rc, _, _ = self.run_cmd(
            ["remind", str(reminders), "Second", "2026-12-27T11:00:00Z"]
        )
        self.assertEqual(rc, 0)
        self.assertEqual(
            reminders.read_text(encoding="utf-8"),
            "# Reminders\n\n## Active\n\n- [ ] 2026-12-27T10:00:00Z | First\n"
            "- [ ] 2026-12-27T11:00:00Z | Second\n\n## Completed\n\n- [x] Old\n",
        )

    def test_remind_adds_active_section_when_missing(self) -> None:
        reminders = self.root / "reminders.md"
        reminders.write_text("# Reminders\n\nNotes.\n", encoding="utf-8")
        rc, _, _ = self.run_cmd(
            ["remind", str(reminders), "Buy milk", "2026-12-27T12:00:00Z"]
        )
        self.assertEqual(rc, 0)
        self.assertEqual(
            reminders.read_text(encoding="utf-8"),
            "# Reminders\n\nNotes.\n\n## Active\n\n- [ ] 2026-12-27T12:00:00Z | Buy milk\n",
        )

    def test_remind_collapses_whitespace_and_rejects_empty(self) -> None:
        reminders = self.root / "reminders.md"
        rc_empty, _, err_empty = self.run_cmd(["remind", str(reminders), "   \n\t  "])
        self.assertEqual(rc_empty, 2)
        self.assertIn("empty", err_empty.lower())
        self.assertFalse(reminders.exists())

        rc, out, _ = self.run_cmd(
            ["remind", str(reminders), "Line one\n  line   two", "2026-12-27T12:00:00Z"]
        )
        self.assertEqual(rc, 0)
        self.assertEqual(out.strip(), "- [ ] 2026-12-27T12:00:00Z | Line one line two")


if __name__ == "__main__":
    unittest.main()
