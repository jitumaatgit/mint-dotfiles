"""Tests for home/.local/bin/checkmate-due-notify.

The script is one file with no importable module name, so it is loaded by path.
Every case drives the same entry point the timer does -- `run(cfg, now, ...)` --
with an injected clock and stubbed transport and state. That is what makes the
DST and dry-run cases observable at all: `--dry-run` skips the state write, and
`main()` reads the real clock, so neither can prove the alert-once rule.

Run: python3 tests/checkmate_due_notify_test.py
"""

import contextlib
import datetime as dt
import importlib.machinery
import importlib.util
import io
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "home/.local/bin/checkmate-due-notify"
_loader = importlib.machinery.SourceFileLoader("checkmate_due_notify", str(SCRIPT))
_spec = importlib.util.spec_from_loader(_loader.name, _loader)
notify = importlib.util.module_from_spec(_spec)
_loader.exec_module(notify)


class VaultTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.vault = self.root / "vault"
        self.vault.mkdir()
        # No topic: run() never publishes to ntfy, because `send` is stubbed.
        self.cfg = notify.Config(
            self.root / "config.json", {"vault": str(self.vault), "topic": "test"}
        )

    def tearDown(self):
        self.tmp.cleanup()

    def note(self, text, name="note.md"):
        path = self.vault / name
        path.write_text(text, encoding="utf-8")
        return path

    def run_at(self, now, state=None, sent=None, **kwargs):
        """Run one scan at `now`, wired to an in-memory state and transport."""
        state = {} if state is None else state
        sent = [] if sent is None else sent

        def save(new_state):
            state.clear()
            state.update(new_state)

        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            notify.run(
                self.cfg,
                now,
                send=lambda *args, **opts: sent.append(args),
                load=lambda: state,
                save=save,
                **kwargs,
            )
        return sent, state


class ParseTests(unittest.TestCase):
    def test_timed_and_date_only_forms(self):
        self.assertEqual(notify.parse_due("2026-11-15 13:00"), dt.datetime(2026, 11, 15, 13, 0))
        # A bare date is a day: 23:59 local, matching daily_task_brief.py.
        self.assertEqual(notify.parse_due("2026-11-15"), dt.datetime(2026, 11, 15, 23, 59))

    def test_unparseable_values_are_none(self):
        # `{date}` is what a template carries before rendering; `T` and `12pm`
        # are shapes the renderer refuses, so no reader may silently accept them.
        for raw in ("{date} 12:00", "noon", "2026-11-15T13:00", "2026-13-01"):
            self.assertIsNone(notify.parse_due(raw), raw)


class ScanTests(VaultTestCase):
    def test_only_open_overdue_tasks_are_found(self):
        self.note(
            "- [ ] overdue @due(2026-11-15 12:00)\n"
            "- [x] done @due(2026-11-15 12:00)\n"
            "- [ ] future @due(2026-12-01 12:00)\n"
            "- [ ] no due\n"
            "prose @due(2026-11-15 12:00)\n"
        )
        found = list(
            notify.scan(self.vault, self.cfg.ignore_globs, dt.datetime(2026, 11, 15, 12, 0), [])
        )
        self.assertEqual([task[4] for task in found], ["overdue"])

    def test_a_task_is_overdue_at_its_due_minute(self):
        self.note("- [ ] x @due(2026-11-15 12:00)\n")
        before = dt.datetime(2026, 11, 15, 11, 59)
        at = dt.datetime(2026, 11, 15, 12, 0)
        self.assertEqual(list(notify.scan(self.vault, [], before, [])), [])
        self.assertEqual(len(list(notify.scan(self.vault, [], at, []))), 1)

    def test_a_date_only_task_is_overdue_at_the_end_of_its_day(self):
        """Same instant as the brief: not at 23:58, yes at 23:59."""
        self.note("- [ ] x @due(2026-11-15)\n")
        before = dt.datetime(2026, 11, 15, 23, 58)
        at = dt.datetime(2026, 11, 15, 23, 59)
        self.assertEqual(list(notify.scan(self.vault, [], before, [])), [])
        self.assertEqual(len(list(notify.scan(self.vault, [], at, []))), 1)

    def test_templates_are_skipped_by_default(self):
        templates = self.vault / "docs/50-templates"
        templates.mkdir(parents=True)
        (templates / "dailynote-template.md").write_text("- [ ] x @due({date} 12:00)\n")

        warn = []
        found = list(
            notify.scan(self.vault, self.cfg.ignore_globs, dt.datetime(2026, 11, 15), warn)
        )
        self.assertEqual((found, warn), ([], []))


class AlertOnceTests(VaultTestCase):
    def test_fall_back_repeat_hour_alerts_once(self):
        """2026-11-01 01:30 happens twice; the clock is not the dedup guard."""
        self.note("- [ ] ambiguous @due(2026-11-01 01:30)\n")
        state, sent = {}, []
        first_pass = dt.datetime(2026, 11, 1, 1, 30)

        self.run_at(first_pass, state, sent)
        self.assertEqual(len(sent), 1)

        # The wall clock repeats: 01:15 is again before 01:30, so `due > now`
        # is true and the task reads as not-yet-overdue for 30 minutes.
        self.run_at(dt.datetime(2026, 11, 1, 1, 15), state, sent)
        self.assertEqual(len(sent), 1)

        # Second 01:30: the comparison is true again. The state suppresses the
        # repeat -- this call proves the comparison, the next proves the state.
        self.run_at(first_pass, state, sent)
        self.assertEqual(len(sent), 1)

        # With the state gone the same instant alerts again: dedup, not the
        # clock, is what kept the second pass quiet.
        self.run_at(first_pass, {}, sent)
        self.assertEqual(len(sent), 2)


class DryRunTests(VaultTestCase):
    def test_dry_run_sends_nothing_and_writes_no_state(self):
        self.note("- [ ] x @due(2026-11-15 12:00)\n")
        sent, saved = [], []

        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            notify.run(
                self.cfg,
                dt.datetime(2026, 11, 15, 12, 0),
                dry_run=True,
                send=lambda *args, **opts: sent.append(args),
                load=lambda: {},
                save=saved.append,
            )
        self.assertEqual((sent, saved), ([], []))


if __name__ == "__main__":
    unittest.main()
