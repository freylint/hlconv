"""Unit tests for journal_tasks.py."""

import contextlib
import io
import json
import os
import pathlib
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
        self.journal.write_text(make_journal(["- [AI:O] One-shot task", "- [AI:R] Repeat task"]), encoding="utf-8")
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "O", "[AI:O]", ""])
        self.assertTrue(lines[4].endswith("- [AI:O] One-shot task"))

    def test_repeat_with_period_runs_when_never_recorded(self) -> None:
        self.journal.write_text(make_journal(["- [AI:R 1d] Daily check"]), encoding="utf-8")
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "R", "[AI:R 1d]", "1d"])
        self.assertTrue(lines[4].endswith("- [AI:R 1d] Daily check"))

    def test_skips_not_due_repeat_and_picks_next_task(self) -> None:
        self.journal.write_text(
            make_journal(["- [AI:R 1d] Daily check", "- [AI:O] Next task"]),
            encoding="utf-8",
        )
        key = journal_tasks.task_key(["- [AI:R 1d] Daily check"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000 + 3600)
        self.assertEqual(rc, 0)
        self.assertIn("Skipping repeat task (next due in 23h):", err)
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "O", "[AI:O]", ""])
        self.assertTrue(lines[4].endswith("- [AI:O] Next task"))
        content = self.journal.read_text(encoding="utf-8")
        self.assertIn("- [AI:R 1d] Daily check", content.split("## In-Progress")[0])

    def test_only_not_due_repeat_leaves_journal_untouched(self) -> None:
        original = make_journal(["- [AI:R 1d] Daily check"])
        self.journal.write_text(original, encoding="utf-8")
        key = journal_tasks.task_key(["- [AI:R 1d] Daily check"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000 + 86399)
        self.assertEqual(rc, 0)
        self.assertEqual(out, "")
        self.assertIn("Skipping repeat task (next due in 1s):", err)
        self.assertEqual(self.journal.read_text(encoding="utf-8"), original)

    def test_due_at_exact_period_boundary(self) -> None:
        self.journal.write_text(make_journal(["- [AI:R 1d] Daily check"]), encoding="utf-8")
        key = journal_tasks.task_key(["- [AI:R 1d] Daily check"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000 + 86400)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(out.splitlines()[:4], ["MOVED", "R", "[AI:R 1d]", "1d"])

    def test_in_progress_repeat_always_resumed(self) -> None:
        self.journal.write_text(
            make_journal(["- [AI:O] Later"], ["- [AI:R 1d] Daily check"]),
            encoding="utf-8",
        )
        key = journal_tasks.task_key(["- [AI:R 1d] Daily check"])
        journal_tasks.save_state(self.state, {"version": 1, "tasks": {key: {"last_run_epoch": 1000}}})

        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1005)
        self.assertEqual(rc, 0)
        self.assertEqual(err, "")
        self.assertEqual(out.splitlines()[:4], ["RESUMED", "R", "[AI:R 1d]", "1d"])

    def test_invalid_period_warns_and_does_not_block_below(self) -> None:
        self.journal.write_text(
            make_journal(["- [AI:R bogus] Bad period", "- [AI:O] Good task"]),
            encoding="utf-8",
        )
        rc, out, err = self.run_cmd(["pick", str(self.journal), str(self.state)], now=1000)
        self.assertEqual(rc, 0)
        self.assertIn("Warning: skipping task on line", err)
        self.assertEqual(out.splitlines()[:4], ["MOVED", "O", "[AI:O]", ""])

    def test_multiline_task_and_period_added_later(self) -> None:
        self.journal.write_text(
            make_journal(["- [AI:R] Multi-line task\n  with details"]),
            encoding="utf-8",
        )
        rc, out, _ = self.run_cmd(["pick", str(self.journal), str(self.state)], now=5000)
        self.assertEqual(rc, 0)
        lines = out.splitlines()
        self.assertEqual(lines[:4], ["MOVED", "R", "[AI:R]", ""])
        raw_task = "\n".join(lines[4:])
        self.assertIn("  with details", raw_task)

        # Simulate agent moving task back to TODO.
        self.journal.write_text(
            make_journal(["- [AI:R 1d] Multi-line task\n  with details"]),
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
        raw_task = "10:- [AI:R 1d] Check things"
        # Non-zero exit does not record.
        self.journal.write_text(make_journal(["- [AI:R 1d] Check things"]), encoding="utf-8")
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "1", "R", "1d", raw_task])
        self.assertFalse(self.state.exists())

        # Kind O does not record.
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "0", "O", "", "10:- [AI:O] One"])
        self.assertFalse(self.state.exists())

        # Still in In-Progress does not record.
        self.journal.write_text(make_journal([], ["- [AI:R 1d] Check things"]), encoding="utf-8")
        self.run_cmd(["record", str(self.journal), str(self.state), "2000", "0", "R", "1d", raw_task])
        self.assertFalse(self.state.exists())

        # Moved out of In-Progress with exit 0 records.
        self.journal.write_text(make_journal(["- [AI:R 1d] Check things"]), encoding="utf-8")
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
                "10:- [AI:R 1d] Check things",
            ]
        )
        self.assertEqual(rc, 0)
        content = self.journal.read_text(encoding="utf-8")
        self.assertIn("### Execution Logs", content)
        self.assertIn("Task: - [AI:R 1d] Check things", content)
        self.assertIn("Done.", content)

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
